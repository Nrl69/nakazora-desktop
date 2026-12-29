#include "archiveeditjob.h"
#include "tags.h"
#include "toolrun.h"
#include "unfinished.h"

#include <QFile>
#include <QFileInfo>
#include <QRandomGenerator>
#include <QCoreApplication>
#include <QStandardPaths>

#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <dirent.h>
#include <memory>
#include <sys/stat.h>
#include <utility>

// What the folder itself says: after a rename that failed halfway, asking for the file can still give the answer from
// before (the system remembers it)
static bool isListed(const QString &path)
{
    const qsizetype cut = path.lastIndexOf(QLatin1Char('/')) + 1;
    const QByteArray name = QFile::encodeName(path.mid(cut));
    const std::unique_ptr<DIR, int (*)(DIR *)> dir(opendir(QFile::encodeName(path.left(cut)).constData()), closedir);
    while (const dirent *e = dir ? readdir(dir.get()) : nullptr)
        if (name == e->d_name)
            return true;
    return false;
}

// what a run that didn't finish left: the new file, and 7z's work file from a change made on that one
static bool cleanUp(const QString &file, const QString &archive)
{
    QFile::remove(file + QStringLiteral(".tmp"));
    // with the archive gone as well the drive may have been pulled out: then the next start looks again
    if (QFile::remove(file) || (!QFileInfo::exists(file) && QFileInfo::exists(archive)))
        Unfinished::done(file);
    return true;
}

// Every change worked: the new file becomes the archive in one step. Answers with what went wrong.
static QString putInPlace(const QString &file, const QString &archivePath)
{
    const QByteArray made = QFile::encodeName(file);
    const QByteArray archive = QFile::encodeName(archivePath);
    struct stat was = {};
    const bool known = stat(archive.constData(), &was) == 0;
    if (!known && errno == ENOENT) { // deleted or renamed meanwhile: it stays that way
        cleanUp(file, archivePath);
        return ArchiveEditJob::tr("The archive is no longer there.");
    }
    // The tags come before the permissions: a file that may not be written takes none.
    if (Tags::instance()->canTag(QUrl::fromLocalFile(QFileInfo(archivePath).absolutePath())))
        if (const QStringList tags = Tags::readFrom(archivePath); !tags.isEmpty())
            if (const int err = Tags::writeTo(file, tags)) {
                cleanUp(file, archivePath);
                return ArchiveEditJob::tr("The archive's tags couldn't be kept: %1").arg(QString::fromLocal8Bit(strerror(err)));
            }
    if (known)
        chmod(made.constData(), was.st_mode & 07777); // who may read it stays the same (some drives don't know that)
    Unfinished::whole(file);
    // A drive can take the old file away first and then fail to give the new one its name. Then the new file is all
    // there is: it gets the free name, or stays.
    if (std::rename(made.constData(), archive.constData()) != 0) {
        if (isListed(archivePath)) {
            cleanUp(file, archivePath);
            return ArchiveEditJob::tr("The changed archive couldn't be put in place.");
        }
        if (std::rename(made.constData(), archive.constData()) != 0)
            return ArchiveEditJob::tr("If “%1” is missing now, it is the hidden file “%2” beside it: rename that to “%1”.").arg(QFileInfo(archivePath).fileName(), QFileInfo(file).fileName());
    }
    Unfinished::done(file);
    return {};
}

ArchiveEditJob::ArchiveEditJob(const QString &archive, QObject *parent)
    : KJob(parent), m_archive(archive)
{
    setCapabilities(Killable);
    m_timer.setInterval(250);
    connect(&m_timer, &QTimer::timeout, this, &ArchiveEditJob::sample);
    connect(&m_proc, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart)
            finish(tr("%1 couldn't be started.").arg(m_proc.program()));
    });
    connect(&m_proc, &QProcess::finished, this, [this](int code, QProcess::ExitStatus st) {
        const QString said = QString::fromUtf8(m_proc.readAllStandardError()).trimmed();
        if (m_stopping) {
            finish(QString(), KilledJobError);
            return;
        }
        // 7z ends with 1 for a warning (a file it couldn't read while adding): the archive would lack something
        if (st != QProcess::NormalExit || code != 0) {
            QString why;
            for (const QString &line : said.split(QLatin1Char('\n'), Qt::SkipEmptyParts))
                if (!line.startsWith(QLatin1String("---")) && !line.contains(QLatin1String("WARNINGS")))
                    why = line.trimmed();
            finish(why.isEmpty() ? tr("The archive couldn't be changed.") : why);
            return;
        }
        next();
    });
}

ArchiveEditJob::~ArchiveEditJob()
{
    if (!m_done && !m_new.isEmpty())
        ToolRun::onDrive(m_far, qApp, [file = m_new, archive = m_archive] { return cleanUp(file, archive); }, [](bool) {});
}

bool ArchiveEditJob::available()
{
    return !QStandardPaths::findExecutable(QStringLiteral("7z")).isEmpty();
}

// 7z adds ".7z" to a name without an ending, and drops a dot at the end of one: with one more dot it takes the name
// as it is
static QString nameFor7z(const QString &path)
{
    const QString name = path.section(QLatin1Char('/'), -1);
    return !name.contains(QLatin1Char('.')) || name.endsWith(QLatin1Char('.')) ? path + QLatin1Char('.') : path;
}

// -spd: a "*" or "?" in a name is that letter, not a pattern; -bd -bso0 -bsp0: no chatter; -y: never stops to ask
static QStringList sevenZ(const QString &command)
{
    return {command, QStringLiteral("-spd"), QStringLiteral("-bd"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), QStringLiteral("-y")};
}

void ArchiveEditJob::remove(const QStringList &members)
{
    if (!members.isEmpty())
        m_steps.append({sevenZ(QStringLiteral("d")), members, QString()});
}

void ArchiveEditJob::rename(const QStringList &pairs)
{
    if (!pairs.isEmpty())
        m_steps.append({sevenZ(QStringLiteral("rn")), pairs, QString()});
}

void ArchiveEditJob::add(const QString &cwd, const QStringList &names)
{
    if (names.isEmpty())
        return;
    // -snl: a link is stored as a link (7z would otherwise walk through it)
    m_steps.append({sevenZ(QStringLiteral("a")) << QStringLiteral("-snl"), names, cwd});
}

void ArchiveEditJob::start()
{
    m_far = onShare(m_archive) || std::any_of(m_steps.cbegin(), m_steps.cend(), [](const Step &s) { return !s.cwd.isEmpty() && onShare(s.cwd); });
    if (m_steps.isEmpty()) {
        QMetaObject::invokeMethod(this, [this] { finish(QString()); }, Qt::QueuedConnection);
        return;
    }
    using Found = QPair<QString, qint64>;
    ToolRun::onDrive(m_far, this, [given = m_archive] {
        const QFileInfo fi(QFileInfo(given).canonicalFilePath());
        return fi.isFile() ? Found{fi.filePath(), fi.size()} : Found{};
    }, [this](const Found &found) { begin(found.first, found.second); });
}

void ArchiveEditJob::begin(const QString &real, qint64 size)
{
    if (m_stopping) {
        finish(QString(), KilledJobError);
        return;
    }
    if (real.isEmpty()) {
        QMetaObject::invokeMethod(this, [this] { finish(tr("The archive is no longer there.")); }, Qt::QueuedConnection);
        return;
    }
    Q_EMIT description(this, tr("Changing the archive"), qMakePair(tr("Source"), m_archive.section(QLatin1Char('/'), -1)), qMakePair(tr("Destination"), m_archive));
    m_far = m_far || onShare(real); // a link here can lead to a file there
    m_archive = real;
    m_size = qMax<qint64>(1, size);
    // with the same ending (7z knows some old tars only by that), but not the whole name: that may be as long as a name
    // can be
    const qsizetype cut = real.lastIndexOf(QLatin1Char('/')) + 1;
    m_new = real.left(cut) + QStringLiteral(".starfiles-edit-%1").arg(QRandomGenerator::global()->generate(), 8, 16, QLatin1Char('0'));
    if (const qsizetype dot = real.lastIndexOf(QLatin1Char('.')); dot >= cut && real.size() - dot > 1 && real.size() - dot <= 10)
        m_new += real.mid(dot);
    Unfinished::add(m_new, real);
    setTotalAmount(Bytes, qulonglong(m_size) * qulonglong(m_steps.size()));
    m_timer.start();
    next();
}

void ArchiveEditJob::next()
{
    if (++m_at >= m_steps.size()) {
        m_timer.stop();
        // whatever comes of it, the new file is dealt with there
        ToolRun::onDrive(m_far, this, [file = std::exchange(m_new, QString()), archive = m_archive] { return putInPlace(file, archive); },
                         [this](const QString &error) { finish(error); });
        return;
    }
    const Step &s = m_steps.at(m_at);
    setProcessedAmount(Bytes, qulonglong(m_size) * qulonglong(m_at));
    QStringList args = s.args;
    if (m_at == 0) // read the archive, leave it alone, write what comes out to the new file
        args << QStringLiteral("-u-") << QStringLiteral("-u!") + m_new;
    args << QStringLiteral("--") << (m_at == 0 ? nameFor7z(m_archive) : m_new); // "--" ends the switches and the @listfile reading
    args += s.names;
    ToolRun::startsIn(m_proc, s.cwd.isEmpty() ? m_archive.left(qMax<qsizetype>(1, m_archive.lastIndexOf(QLatin1Char('/')))) : s.cwd);
    m_proc.start(QStringLiteral("7z"), args);
    m_proc.closeWriteChannel(); // a question from the tool gets no answer: it gives up instead of waiting
}

void ArchiveEditJob::sample()
{
    // how far the step is: what the tool has written of the new archive
    QFile f(QStringLiteral("/proc/%1/io").arg(m_proc.processId()));
    if (m_at < 0 || m_proc.processId() <= 0 || !f.open(QIODevice::ReadOnly))
        return;
    for (const QByteArray &line : f.readAll().split('\n'))
        if (line.startsWith("wchar: ")) {
            const qint64 done = qMin(line.mid(7).trimmed().toLongLong(), m_size - 1);
            setProcessedAmount(Bytes, qMax(processedAmount(Bytes), qulonglong(m_size) * qulonglong(m_at) + qulonglong(done)));
        }
}

void ArchiveEditJob::finish(const QString &error, int code)
{
    if (m_done)
        return;
    m_done = true;
    m_timer.stop();
    if (error.isEmpty() && code != KilledJobError) {
        if (m_at >= 0)
            setProcessedAmount(Bytes, totalAmount(Bytes));
        emitResult();
        return;
    }
    setError(code);
    setErrorText(error);
    if (m_new.isEmpty()) {
        emitResult();
        return;
    }
    ToolRun::onDrive(m_far, this, [file = std::exchange(m_new, QString()), archive = m_archive] { return cleanUp(file, archive); }, [this](bool) { emitResult(); });
}

bool ArchiveEditJob::doKill()
{
    if (m_done)
        return false;
    m_timer.stop();
    if (m_far) {
        // it ends by itself: when the tool has, and what it left on the drive is gone
        m_stopping = true;
        m_proc.terminate();
        QTimer::singleShot(1500, &m_proc, &QProcess::kill);
        return false;
    }
    m_done = true;
    m_proc.disconnect(this);
    if (m_proc.state() != QProcess::NotRunning) {
        // asked to stop, 7z removes what it was writing itself; killed outright it leaves it
        m_proc.terminate();
        if (!m_proc.waitForFinished(1500)) {
            m_proc.kill();
            m_proc.waitForFinished(500);
        }
    }
    if (!m_new.isEmpty())
        cleanUp(std::exchange(m_new, QString()), m_archive);
    return true;
}
