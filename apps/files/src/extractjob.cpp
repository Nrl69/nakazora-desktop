#include "extractjob.h"
#include "toolrun.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QThread>

#include <utility>

#include <fcntl.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

namespace {
// bytes a process has read / written so far (Linux /proc/<pid>/io); -1 when it can't be read
qint64 procIo(qint64 pid, const char *key)
{
    QFile f(QStringLiteral("/proc/%1/io").arg(pid));
    if (!f.open(QIODevice::ReadOnly))
        return -1;
    const QByteArray prefix = QByteArray(key) + ':';
    // readAll: a /proc file reports size 0, so atEnd()/readLine() would stop before the first line
    const QList<QByteArray> lines = f.readAll().split('\n');
    for (const QByteArray &line : lines) {
        if (line.startsWith(prefix))
            return line.mid(prefix.size()).trimmed().toLongLong();
    }
    return -1;
}

// bytes the system still holds in memory and has to write to the drives (Dirty + Writeback of /proc/meminfo)
qint64 waitingToBeWritten()
{
    QFile f(QStringLiteral("/proc/meminfo"));
    if (!f.open(QIODevice::ReadOnly))
        return -1;
    qint64 kb = 0;
    const QList<QByteArray> lines = f.readAll().split('\n');
    for (const QByteArray &line : lines) {
        if (line.startsWith("Dirty:") || line.startsWith("Writeback:"))
            kb += line.mid(line.indexOf(':') + 1).trimmed().split(' ').value(0).toLongLong();
    }
    return kb * 1024;
}

// bytes written to a drive since it was plugged in (7th number of its /sys stat file, in 512-byte sectors)
qint64 writtenToDrive(const QString &statFile)
{
    QFile f(statFile);
    if (statFile.isEmpty() || !f.open(QIODevice::ReadOnly))
        return -1;
    const QList<QByteArray> n = f.readAll().simplified().split(' ');
    return n.size() > 6 ? n.at(6).toLongLong() * 512 : -1;
}

// A later part of a split RAR ("name.part2.rar") is unpacked from its first part when that is in the same folder.
// Started from a later part, the tools only see the parts from there on: the file that began in an earlier part
// can't be read, and 7z calls that "Data Error in encrypted file. Wrong password?", which reads as a wrong
// password although the password is right.
QString firstVolume(const QString &archive)
{
    static const QRegularExpression part(QStringLiteral("^(.*)\\.part(\\d+)\\.rar$"), QRegularExpression::CaseInsensitiveOption);
    const QFileInfo fi(archive);
    const auto m = part.match(fi.fileName());
    if (!m.hasMatch() || m.captured(2).toInt() <= 1)
        return archive;
    // part1, part01, part001...: matched by number, not by spelling
    const QFileInfoList files = fi.dir().entryInfoList(QDir::Files);
    for (const QFileInfo &p : files)
        if (const auto pm = part.match(p.fileName()); pm.hasMatch() && pm.captured(1) == m.captured(1) && pm.captured(2).toInt() == 1)
            return p.absoluteFilePath();
    return archive;
}

// A locked file that couldn't be opened is left behind as an empty file (bsdtar stopped at its question, 7z with a
// wrong password). The next try keeps what is already there, so those stubs would stay empty for good: remove the
// ones this run made. Only empty files born in this run go; anything that was there before is older (by its change
// time: 7z gives even a stub the date stored in the archive).
void dropStubs(const QString &folder, const QStringList &names, const QDateTime &since)
{
    const QDir dest(folder);
    for (const QString &name : names) {
        const QFileInfo fi(dest.absoluteFilePath(name));
        if (fi.isFile() && !fi.isSymLink() && fi.size() == 0 && fi.metadataChangeTime() >= since
                && fi.absoluteFilePath().startsWith(dest.absolutePath() + QLatin1Char('/')))
            QFile::remove(fi.absoluteFilePath());
    }
}

// the files this run made, see ExtractJob::removeWritten
bool removeMade(const QString &folder, const QStringList &names, const QDateTime &started)
{
    const QDir dest(folder);
    const QString root = dest.absolutePath() + QLatin1Char('/');
    // the kernel stamps files with a clock that runs up to one tick (10 ms at the slowest setting) behind the one
    // this run's start was read from
    const QDateTime since = started.addMSecs(-10);
    bool sure = true;
    for (QString name : names) {
        QFileInfo fi(dest.absoluteFilePath(name));
        // bsdtar puts what went wrong behind the name ("x name: Unsupported ZIP compression method (9: ...)")
        for (int at; !fi.exists() && (at = name.lastIndexOf(QLatin1String(": "))) > 0;) {
            name.truncate(at);
            fi = QFileInfo(dest.absoluteFilePath(name));
        }
        if (!fi.isFile() || fi.isSymLink() || !fi.absoluteFilePath().startsWith(root))
            continue;
        const QDateTime born = fi.birthTime();
        if (!born.isValid())
            sure = false; // this drive doesn't say when a file was made: it may be this run's, it may be older
        else if (born >= since)
            sure = QFile::remove(fi.absoluteFilePath()) && sure;
    }
    return sure;
}
}

ExtractJob::ExtractJob(const QString &archive, const QString &destDir, QObject *parent)
    : KJob(parent)
    , m_archive(archive)
    , m_dest(destDir)
{
    m_timer.setInterval(250);
    connect(&m_timer, &QTimer::timeout, this, &ExtractJob::sample);
    connect(&m_proc, &QProcess::readyReadStandardError, this, &ExtractJob::onOutput);
    connect(&m_proc, &QProcess::readyReadStandardOutput, this, &ExtractJob::onOutput);
    connect(&m_proc, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) {
            m_timer.stop();
            if (m_stopping) {
                stopped();
                return;
            }
            setError(KJob::UserDefinedError);
            m_errors = tr("%1 couldn't be started.").arg(m_proc.program());
            setErrorText(m_errors);
            emitResult();
        }
    });
    connect(&m_proc, &QProcess::finished, this, &ExtractJob::ended);
}

void ExtractJob::stopped()
{
    setError(KilledJobError);
    emitResult();
}

void ExtractJob::ended(int code, QProcess::ExitStatus st)
{
    m_timer.stop();
    if (m_stopping) {
        stopped();
        return;
    }
    // the last line may have no line end
    m_pending += '\n';
    m_pendingOut += '\n';
    onOutput();
    // unrar's result: 0 fine, 1 warnings that stopped nothing, 11 a password is needed. A set whose first parts
    // are missing ends with 6 (a part couldn't be opened) and says which files it had to leave out: every file
    // that starts in the parts that are there has been unpacked, so that counts as done, with a note.
    const bool partsMissing = m_rar && m_errors.contains(QLatin1String("previous volume"));
    // a password is wanted: unrar says so with 11, bsdtar by asking (onOutput) or by naming the encryption,
    // 7z (which was given one) by calling it wrong
    m_needsPassword = m_needsPassword || (m_rar && code == 11)
                      || (!m_rar && !m_sevenZ && m_errors.contains(QLatin1String("ncrypted")))
                      || (m_sevenZ && code != 0 && (m_errors.contains(QLatin1String("Wrong password")) || m_errors.contains(QLatin1String("in encrypted file"))));
    if (m_needsPassword) {
        setError(KJob::UserDefinedError);
        setErrorText(tr("This archive needs a password."));
        ToolRun::onDrive(m_far, this, [dest = m_dest, names = std::exchange(m_touched, {}), since = m_startedAt.addSecs(-2)] {
            dropStubs(dest, names, since);
            return true;
        }, [this](bool) { emitResult(); });
        return;
    }
    const bool ok = st == QProcess::NormalExit
                    && (code == 0 || ((m_rar || m_sevenZ) && code == 1) || (m_rar && code == 6 && partsMissing));
    if (ok) {
        if (partsMissing) {
            static const QLatin1String lead("previous volume to unpack ");
            const QStringList said = m_errors.split(QLatin1Char('\n'));
            for (const QString &line : said)
                if (const int at = line.indexOf(lead); at >= 0)
                    m_skipped << line.mid(at + lead.size()).trimmed();
            m_warning = tr("%1 files unpacked, %2 left out: those are stored in earlier parts (part1.rar, part2.rar…) that are not in this folder.")
                            .arg(m_files).arg(m_skipped.size());
        }
        setProcessedAmount(Bytes, qulonglong(m_archiveSize));
        setPercent(100);
        if (m_members.isEmpty()) {
            startFlush();
            return;
        }
        // a few items pulled out to be looked at: they can be read right away, written to the drive or not
        emitResult();
        return;
    }
    if (error() == 0) {
        setError(KJob::UserDefinedError);
        setErrorText(m_errors.isEmpty() ? tr("The archive couldn't be unpacked.") : m_errors);
    }
    emitResult();
}

bool ExtractJob::canUnlock()
{
    return !QStandardPaths::findExecutable(QStringLiteral("7z")).isEmpty();
}

bool ExtractJob::available()
{
    return !QStandardPaths::findExecutable(QStringLiteral("bsdtar")).isEmpty();
}

// A RAR split over several files ("name.part1.rar", "name.part2.rar", ...) is read as a whole, whichever part was
// picked: the size of all its parts. Any other archive: its own size.
qint64 ExtractJob::rarSetSize(const QString &archive)
{
    const QFileInfo fi(archive);
    static const QRegularExpression part(QStringLiteral("^(.*)\\.part\\d+\\.rar$"), QRegularExpression::CaseInsensitiveOption);
    const auto m = part.match(fi.fileName());
    if (!m.hasMatch())
        return fi.size();
    qint64 total = 0;
    const QFileInfoList files = fi.dir().entryInfoList(QDir::Files);
    for (const QFileInfo &p : files)
        if (const auto pm = part.match(p.fileName()); pm.hasMatch() && pm.captured(1) == m.captured(1))
            total += p.size();
    return total > 0 ? total : fi.size();
}

ExtractJob::Look ExtractJob::lookAt(const QString &archive)
{
    Look found{firstVolume(archive)};
    QFile f(found.archive);
    found.rar = f.open(QIODevice::ReadOnly) && f.read(4) == "Rar!";
    found.size = found.rar ? rarSetSize(found.archive) : f.size();
    return found;
}

void ExtractJob::start()
{
    setTotalAmount(Files, 0);
    m_far = onShare(m_archive) || onShare(m_dest);
    ToolRun::onDrive(m_far, this, [archive = m_archive] { return lookAt(archive); }, [this](const Look &found) { launch(found); });
}

void ExtractJob::launch(const Look &found)
{
    if (m_stopping)
        return;
    m_archive = found.archive;
    m_rar = found.rar && !QStandardPaths::findExecutable(QStringLiteral("unrar")).isEmpty();
    m_archiveSize = m_members.isEmpty() ? found.size : qMax<qint64>(1, m_memberBytes);
    m_clock.start();
    m_startedAt = QDateTime::currentDateTime();
    ToolRun::startsIn(m_proc, m_dest);
    // nothing is overwritten without being asked: a file that is already there stays as it is (-k, -o-).
    // unrar: -p- fails on a password instead of waiting for one, -y goes on past a missing part instead of asking,
    // -idp leaves the percentages out of its output
    m_sevenZ = (m_forceSevenZ || !m_password.isEmpty()) && canUnlock();
    if (m_sevenZ) {
        // -bb1 names each file ("- name") on its output, -bsp0 leaves the percentages out; the whole archive
        // skips files that are already there (-aos), chosen items are written over (-aoa)
        m_rar = false;
        // -spd: a "*" or "?" in a chosen name is that letter, not a pattern
        QStringList args{QStringLiteral("x"), QStringLiteral("-y"), QStringLiteral("-spd"), QStringLiteral("-bsp0"), QStringLiteral("-bb1"),
                         m_members.isEmpty() ? QStringLiteral("-aos") : QStringLiteral("-aoa"), QStringLiteral("-o") + m_dest, QStringLiteral("--"), m_archive};
        args += m_members;
        m_proc.start(QStringLiteral("7z"), args);
        if (!m_password.isEmpty())
            m_proc.write(m_password.toUtf8() + '\n');
    } else if (!m_members.isEmpty()) {
        // chosen items: "--" ends the switches (a name may start with "-"); bsdtar reads the names as patterns,
        // so its special characters are escaped
        QStringList args;
        if (m_rar) {
            args = {QStringLiteral("x"), QStringLiteral("-o+"), QStringLiteral("-p-"), QStringLiteral("-y"), QStringLiteral("-idp"), QStringLiteral("--"), m_archive};
            args += m_members;
        } else {
            args = {QStringLiteral("-x"), QStringLiteral("-v"), QStringLiteral("-f"), m_archive, QStringLiteral("--")};
            static const QRegularExpression special(QStringLiteral("([\\\\*?\\[])"));
            for (QString m : std::as_const(m_members))
                args << m.replace(special, QStringLiteral("\\\\\\1"));
        }
        m_proc.start(m_rar ? QStringLiteral("unrar") : QStringLiteral("bsdtar"), args);
    } else if (m_rar)
        m_proc.start(QStringLiteral("unrar"), {QStringLiteral("x"), QStringLiteral("-o-"), QStringLiteral("-p-"), QStringLiteral("-y"), QStringLiteral("-idp"), m_archive});
    else
        m_proc.start(QStringLiteral("bsdtar"), {QStringLiteral("-x"), QStringLiteral("-v"), QStringLiteral("-k"), QStringLiteral("-f"), m_archive});
    m_proc.closeWriteChannel(); // a question from the tool gets no answer: it gives up instead of waiting
    m_timer.start();
}

bool ExtractJob::doKill()
{
    m_timer.stop();
    m_flushing = false;
    m_stopping = true;
    if (m_far && m_proc.state() != QProcess::NotRunning) {
        m_proc.kill(); // busy with a network drive it can take long to go: the job ends when it has
        return false;
    }
    m_proc.disconnect(this);
    m_proc.kill();
    m_proc.waitForFinished(500);
    return true;
}

// bsdtar names the files on its error output ("x name") next to its complaints; unrar names them on its normal
// output ("Extracting  name  OK") and complains on the error output
void ExtractJob::onOutput()
{
    m_pending += m_proc.readAllStandardError();
    m_pendingOut += m_proc.readAllStandardOutput();
    // bsdtar asks for a password over and over when it gets no answer: stop it at the first question
    if (!m_rar && !m_sevenZ && !m_needsPassword && m_pending.contains("Enter passphrase")) {
        m_needsPassword = true;
        // the question follows the name of the locked file on the same line: "x name" + "Enter passphrase:"
        const QByteArray before = m_pending.left(m_pending.indexOf("Enter passphrase"));
        const QByteArray last = before.mid(before.lastIndexOf('\n') + 1);
        if (last.startsWith("x "))
            m_touched.append(QString::fromUtf8(last.mid(2)));
        m_proc.kill();
    }
    const bool namesOnOutput = m_rar || m_sevenZ;
    takeLines(m_pending, !namesOnOutput);
    if (namesOnOutput)
        takeLines(m_pendingOut, true);
}

void ExtractJob::takeLines(QByteArray &pending, bool names)
{
    static const QLatin1String rarFile("Extracting  "), rarOk("OK");
    int nl;
    while ((nl = pending.indexOf('\n')) >= 0) {
        const QString line = QString::fromUtf8(pending.left(nl));
        pending.remove(0, nl + 1);
        QString name;
        if (!names)
            ; // an error line
        else if (m_sevenZ) {
            if (line.startsWith(QLatin1String("- ")))
                name = line.mid(2);
        } else if (!m_rar && line.startsWith(QLatin1String("x ")))
            name = line.mid(2);
        else if (m_rar && line.startsWith(rarFile)) {
            name = line.mid(rarFile.size()).trimmed();
            if (name.endsWith(rarOk))
                name = name.chopped(rarOk.size()).trimmed();
        }
        if (!name.isEmpty()) {
            if (m_touched.size() < 20000)
                m_touched.append(name);
            ++m_files;
            Q_EMIT description(this, tr("Extracting"), qMakePair(tr("Source"), name), qMakePair(tr("Destination"), m_dest));
        } else if (!(names && (m_rar || m_sevenZ)) && !line.trimmed().isEmpty() && m_errors.size() < 20000) {
            m_errors += (m_errors.isEmpty() ? QString() : QStringLiteral("\n")) + line.trimmed();
        }
    }
}

void ExtractJob::removeWritten(QObject *context, const std::function<void(bool)> &then)
{
    if (m_touched.size() >= 20000) { // the list stopped there: more was written than is known
        then(false);
        return;
    }
    ToolRun::onDrive(m_far, context, [dest = m_dest, names = std::exchange(m_touched, {}), started = m_startedAt] { return removeMade(dest, names, started); }, then);
}

// Second stage: wait until the drive has every unpacked file, showing how much is still to be written.
void ExtractJob::startFlush()
{
    m_flushing = true;
    m_flushTotal = qMax<qint64>(0, waitingToBeWritten());
    m_flushDone = 0;
    m_speed = 0;
    m_lastMs = m_clock.elapsed();
    struct stat st;
    if (!m_far && ::stat(QFile::encodeName(m_dest).constData(), &st) == 0) { // (a network drive has no such counters)
        const QString f = QStringLiteral("/sys/dev/block/%1:%2/stat").arg(major(st.st_dev)).arg(minor(st.st_dev));
        if (QFile::exists(f))
            m_devStat = f;
    }
    m_lastWritten = writtenToDrive(m_devStat);
    // Most drives get the files while they are unpacked and have next to nothing left by now: the card then stays
    // as it is for the moment the rest takes, instead of flashing a second stage.
    const qint64 worthShowing = qEnvironmentVariableIsSet("STARFILES_FLUSH_SHOW_MB") ? qEnvironmentVariableIntValue("STARFILES_FLUSH_SHOW_MB") * 1024LL * 1024 : 64LL * 1024 * 1024;
    if (m_flushTotal < worthShowing) {
        m_flushTotal = 0; // sampleFlush leaves the card alone
    } else {
        // the card's title follows this (FileOps::track)
        setProperty("phaseTitle", tr("Writing files to the drive"));
        Q_EMIT description(this, tr("Writing"), qMakePair(tr("Source"), QFileInfo(m_dest).fileName()), qMakePair(tr("Destination"), m_dest));
        setProcessedAmount(Bytes, 0);
        setTotalAmount(Bytes, qulonglong(m_flushTotal));
        setPercent(0);
        emitSpeed(0);
    }

    // syncfs returns when the drive that holds the folder has everything; it can't be interrupted, so it runs on
    // its own thread, which may outlive a cancelled job
    const QByteArray path = QFile::encodeName(m_dest);
    QThread *t = QThread::create([path] {
        const int fd = ::open(path.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        if (fd >= 0) {
            ::syncfs(fd);
            ::close(fd);
        }
    });
    connect(t, &QThread::finished, this, [this] {
        m_timer.stop();
        if (m_flushTotal > 0)
            setProcessedAmount(Bytes, qulonglong(m_flushTotal));
        setPercent(100);
        emitResult();
    });
    connect(t, &QThread::finished, t, &QObject::deleteLater);
    t->start();
    m_timer.start();
}

void ExtractJob::sampleFlush()
{
    const qint64 left = waitingToBeWritten();
    if (left < 0 || m_flushTotal <= 0)
        return;
    const qint64 now = m_clock.elapsed();
    // never backwards (other programs write too), never full before the drive says it is done
    m_flushDone = qBound(m_flushDone, m_flushTotal - left, m_flushTotal - 1);
    const qint64 written = writtenToDrive(m_devStat);
    if (written >= 0 && m_lastWritten >= 0 && now > m_lastMs) {
        const double inst = double(written - m_lastWritten) * 1000.0 / double(now - m_lastMs);
        m_speed = m_speed > 0 ? m_speed * 0.85 + inst * 0.15 : inst;
        emitSpeed(qulonglong(m_speed));
    }
    m_lastWritten = written;
    m_lastMs = now;
    setProcessedAmount(Bytes, qulonglong(m_flushDone));
}

void ExtractJob::sample()
{
    if (m_flushing) {
        sampleFlush();
        return;
    }
    // the whole archive: how much of it has been read. Chosen items: how much of them has been written.
    const qint64 read = procIo(m_proc.processId(), m_members.isEmpty() ? "rchar" : "wchar");
    if (read < 0 || m_archiveSize <= 0)
        return;
    const qint64 now = m_clock.elapsed();
    // Progress is how much of the archive has been read: it is exact whatever the archive holds, also when files that
    // are already there are skipped (what was written would then say nothing about how far it is)
    const qint64 done = qMin(read, m_archiveSize - 1);
    if (now > m_lastMs) {
        const double inst = double(done - m_lastRead) * 1000.0 / double(now - m_lastMs);
        m_speed = m_speed > 0 ? m_speed * 0.85 + inst * 0.15 : inst; // smoothed, so the number doesn't jump
    }
    m_lastRead = done;
    m_lastMs = now;
    setTotalAmount(Bytes, qulonglong(m_archiveSize));
    setProcessedAmount(Files, m_files);
    setProcessedAmount(Bytes, qulonglong(qMax<qint64>(done, processedAmount(Bytes)))); // never backwards
    emitSpeed(qulonglong(m_speed));
}
