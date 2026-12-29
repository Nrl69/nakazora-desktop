#include "compressjob.h"
#include "toolrun.h"

#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QSet>
#include <QStandardPaths>

#include <algorithm>

// the archives being made right now: a second run can't take a name that the first hasn't written yet
static QSet<QString> &beingMade()
{
    static QSet<QString> s;
    return s;
}

// 7z names the parts of a split archive name.zip.001, .002...
static QString partName(const QString &archive, int i)
{
    return QStringLiteral("%1.%2").arg(archive).arg(i, 3, 10, QLatin1Char('0'));
}

static QStringList whatIsThere(const QString &archive, bool split)
{
    if (!split)
        return QFile::exists(archive) ? QStringList{archive} : QStringList{};
    QStringList out;
    for (int i = 1; QFile::exists(partName(archive, i)); ++i)
        out << partName(archive, i);
    return out;
}

// Only for after the tool was started: start() made sure that neither the archive nor any part it could write was
// there, so whatever has those names afterwards is this run's.
static void removeMade(const QString &archive, bool split)
{
    for (const QString &f : whatIsThere(archive, split))
        QFile::remove(f);
}

CompressJob::~CompressJob()
{
    if (m_reserved)
        beingMade().remove(m_archive);
}

CompressJob::CompressJob(const QStringList &inputs, const QString &archive, Format format, QObject *parent)
    : KJob(parent), m_inputs(inputs), m_archive(archive), m_format(format)
{
    setCapabilities(Killable);
    m_timer.setInterval(250);
    connect(&m_timer, &QTimer::timeout, this, &CompressJob::sample);
}

bool CompressJob::available(Format format)
{
    return !QStandardPaths::findExecutable(format == Zip || format == SevenZ ? QStringLiteral("7z") : QStringLiteral("bsdtar")).isEmpty();
}

QString CompressJob::suffix(Format format)
{
    switch (format) {
    case Zip: return QStringLiteral(".zip");
    case SevenZ: return QStringLiteral(".7z");
    case TarGz: return QStringLiteral(".tar.gz");
    case TarXz: return QStringLiteral(".tar.xz");
    case TarZst: return QStringLiteral(".tar.zst");
    }
    return {};
}

bool CompressJob::split() const
{
    return m_splitMb > 0 && (m_format == Zip || m_format == SevenZ);
}

void CompressJob::fail(const QString &text)
{
    setError(UserDefinedError);
    setErrorText(text);
    QMetaObject::invokeMethod(this, [this] { emitResult(); }, Qt::QueuedConnection);
}

void CompressJob::start()
{
    const QString name = QFileInfo(m_archive).fileName();
    if (m_inputs.isEmpty()) {
        fail(tr("Nothing to compress."));
        return;
    }
    if (beingMade().contains(m_archive)) {
        fail(tr("“%1” is already there.").arg(name));
        return;
    }
    beingMade().insert(m_archive);
    m_reserved = true;
    m_far = onShare(m_archive) || std::any_of(m_inputs.cbegin(), m_inputs.cend(), [](const QString &p) { return onShare(p); });
    Q_EMIT description(this, tr("Compressing"), qMakePair(tr("Source"), QFileInfo(m_inputs.first()).fileName()), qMakePair(tr("Destination"), m_archive));
    // How much there is to read (for the progress), whether the archive or a part this run could write is already
    // there, and what can't be packed this way: off the main thread, a big folder takes a while.
    struct Look {
        QString link;
        bool taken = false;
        qint64 total = 0;
    };
    // 7z stores a link as a link (it must: it would otherwise walk through every link inside a folder too), so a
    // chosen item that is itself a link, like a folder that lives on another drive, would give an archive with
    // nothing but the link in it. bsdtar can follow just the chosen ones (-H).
    const bool noLinks = m_format == Zip || m_format == SevenZ;
    const qint64 partBytes = split() ? qint64(m_splitMb) * 1024 * 1024 : 0;
    aside([inputs = m_inputs, archive = m_archive, noLinks, partBytes] {
        Look found;
        for (const QString &p : inputs)
            if (noLinks && QFileInfo(p).isSymLink()) {
                found.link = p;
                return found;
            }
        found.taken = QFile::exists(archive);
        if (found.taken)
            return found;
        for (const QString &p : inputs) {
            const QFileInfo fi(p);
            if (fi.isDir() && !fi.isSymLink()) {
                QDirIterator it(p, QDir::Files | QDir::Hidden | QDir::System, QDirIterator::Subdirectories);
                while (it.hasNext()) {
                    it.next();
                    found.total += it.fileInfo().size();
                }
            } else
                found.total += fi.size();
        }
        if (partBytes > 0) {
            // an archive is never much bigger than what goes in: a few parts more than that covers every case
            const int parts = int(qMin<qint64>(100000, found.total / partBytes + 8));
            for (int i = 1; i <= parts && !found.taken; ++i)
                found.taken = QFile::exists(partName(archive, i));
        }
        return found;
    }).then(this, [this, name](const Look &found) {
        if (m_killed)
            return;
        if (!found.link.isEmpty()) {
            fail(tr("“%1” is a link. A zip or 7z would hold only the link, not what it points to: choose one of the tar kinds, or compress the folder it points to.")
                     .arg(QFileInfo(found.link).fileName()));
        } else if (found.taken) {
            fail(split() ? tr("“%1” or parts of it are already there.").arg(name) : tr("“%1” is already there.").arg(name));
        } else {
            m_total = qMax<qint64>(1, found.total);
            launch();
        }
    });
}

void CompressJob::launch()
{
    const QDir parent = QFileInfo(m_inputs.first()).dir();
    // bsdtar reads "@name" as an archive to copy from and "-C" as "go to this folder" even among the names:
    // "./" in front makes them plain names (it is not stored as part of the name that is shown)
    const bool tar = m_format != Zip && m_format != SevenZ;
    QStringList names;
    for (const QString &p : std::as_const(m_inputs)) {
        const QString n = parent.relativeFilePath(p);
        names << (tar && (n.startsWith(QLatin1Char('@')) || n.startsWith(QLatin1Char('-'))) ? QStringLiteral("./") + n : n);
    }
    m_launched = true;
    ToolRun::startsIn(m_proc, parent.absolutePath());
    connect(&m_proc, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) {
            m_timer.stop();
            setError(m_killed ? int(KilledJobError) : int(UserDefinedError));
            setErrorText(tr("%1 couldn't be started.").arg(m_proc.program()));
            emitResult();
        }
    });
    connect(&m_proc, &QProcess::finished, this, &CompressJob::ended);
    setTotalAmount(Bytes, qulonglong(m_total));
    m_clock.start();
    QStringList args;
    if (m_format == Zip || m_format == SevenZ) {
        static const char *const levels[] = {"-mx=0", "-mx=1", "-mx=5", "-mx=9"};
        // -bd -bso0 -bsp0: no chatter; -y: never stops to ask; -spd: a "*" or "?" in a name is that letter, not a
        // pattern (it would pull in other files); -snl: a link is stored as a link, as bsdtar does (7z would
        // otherwise walk through it: one link to "/" inside the folder and the whole drive is packed);
        // "--" ends the switches and the @listfile reading
        args = {QStringLiteral("a"), m_format == Zip ? QStringLiteral("-tzip") : QStringLiteral("-t7z"), QString::fromLatin1(levels[m_level]),
                QStringLiteral("-spd"), QStringLiteral("-snl"), QStringLiteral("-bd"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), QStringLiteral("-y")};
        if (!m_password.isEmpty()) {
            // -p alone makes 7z ask on its input: the password is never an argument other programs could read.
            // 7z archives also hide their file names; zip gets AES instead of the weak old zip lock.
            args << QStringLiteral("-p") << (m_format == SevenZ ? QStringLiteral("-mhe=on") : QStringLiteral("-mem=AES256"));
        }
        if (m_splitMb > 0)
            args << QStringLiteral("-v%1m").arg(m_splitMb);
        args << QStringLiteral("--") << m_archive;
        args += names;
        m_proc.start(QStringLiteral("7z"), args);
        if (!m_password.isEmpty())
            m_proc.write(m_password.toUtf8() + '\n' + m_password.toUtf8() + '\n'); // asked twice (enter, verify)
    } else {
        const char *kind = m_format == TarGz ? "gzip" : m_format == TarXz ? "xz" : "zstd";
        static const int gz[] = {1, 1, 6, 9}, xz[] = {0, 1, 6, 9}, zst[] = {1, 1, 3, 19};
        const int level = (m_format == TarGz ? gz : m_format == TarXz ? xz : zst)[m_level];
        // -H: a chosen item that is a link is packed as what it points to (links inside stay links)
        args = {QStringLiteral("-c"), QStringLiteral("-H"), QStringLiteral("--") + QLatin1String(kind),
                QStringLiteral("--options"), QStringLiteral("%1:compression-level=%2").arg(QLatin1String(kind)).arg(level),
                QStringLiteral("-f"), m_archive, QStringLiteral("--")};
        args += names;
        m_proc.start(QStringLiteral("bsdtar"), args);
    }
    m_proc.closeWriteChannel(); // any other question gets no answer: the tool gives up instead of waiting
    m_timer.start();
}

void CompressJob::ended(int code, QProcess::ExitStatus st)
{
    m_timer.stop();
    m_errors = QString::fromUtf8(m_proc.readAllStandardError()).trimmed();
    const bool ok = !m_killed && st == QProcess::NormalExit && code == 0;
    ToolRun::onDrive(m_far, this, [archive = m_archive, split = split(), ok] {
        if (ok)
            return whatIsThere(archive, split);
        removeMade(archive, split);
        return QStringList();
    }, [this](const QStringList &made) {
        m_made = made;
        if (!made.isEmpty()) {
            setProcessedAmount(Bytes, qulonglong(m_total));
        } else if (m_killed) {
            setError(KilledJobError);
        } else {
            setError(UserDefinedError);
            setErrorText(m_errors.isEmpty() ? tr("The archive couldn't be made.") : m_errors.section(QLatin1Char('\n'), -1));
        }
        emitResult();
    });
}

// how much the tool has read so far, from the kernel's count for the process
static qint64 readSoFar(qint64 pid)
{
    QFile f(QStringLiteral("/proc/%1/io").arg(pid));
    if (pid <= 0 || !f.open(QIODevice::ReadOnly))
        return -1;
    for (const QByteArray &line : f.readAll().split('\n'))
        if (line.startsWith("rchar: "))
            return line.mid(7).trimmed().toLongLong();
    return -1;
}

void CompressJob::sample()
{
    const qint64 read = readSoFar(m_proc.processId());
    if (read < 0)
        return;
    const qint64 now = m_clock.elapsed();
    const qint64 done = qMin(read, m_total - 1); // full only when the tool says it is done
    if (now > m_lastMs) {
        const double inst = double(done - m_last) * 1000.0 / double(now - m_lastMs);
        m_speed = m_speed > 0 ? m_speed * 0.85 + inst * 0.15 : inst; // smoothed, so the number doesn't jump
    }
    m_last = done;
    m_lastMs = now;
    setProcessedAmount(Bytes, qulonglong(qMax<qint64>(done, qint64(processedAmount(Bytes))))); // never backwards
    emitSpeed(qulonglong(qMax(0.0, m_speed)));
}

bool CompressJob::doKill()
{
    m_killed = true;
    m_timer.stop();
    if (m_far && m_launched) {
        m_proc.kill(); // busy with a network drive it can take long to go: the job ends when it has, and what it wrote
        return false;
    }
    m_proc.disconnect(this);
    if (m_proc.state() != QProcess::NotRunning) {
        m_proc.kill();
        m_proc.waitForFinished(500);
    }
    if (m_launched)
        removeMade(m_archive, split());
    return true;
}
