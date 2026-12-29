#include "unfinished.h"
#include "filejob.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QStandardPaths>

#include <cerrno>
#include <csignal>
#include <cstdio>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace
{
QString folder() { return QStandardPaths::writableLocation(QStandardPaths::StateLocation) + QStringLiteral("/unfinished"); }

// "<process>-<hash of the file>"
QString noteFor(const QByteArray &file)
{
    return QStringLiteral("%1/%2-%3").arg(folder()).arg(QCoreApplication::applicationPid())
        .arg(QString::fromLatin1(QCryptographicHash::hash(file, QCryptographicHash::Sha1).toHex().first(16)));
}

bool write(const QByteArray &file, const QByteArray &text, QIODevice::OpenMode how, bool now = false)
{
    QFile f(noteFor(file));
    if (QDir().mkpath(folder()) && f.open(how) && f.write(text) == text.size() && f.flush() && (!now || ::fsync(f.handle()) == 0))
        return true;
    qWarning() << "an unfinished file couldn't be noted:" << f.errorString();
    return false;
}

// the process that made a note is still at work (a number is used again after a while: only this program counts)
bool atWork(qint64 pid)
{
    if (pid <= 0 || ::kill(pid_t(pid), 0) != 0)
        return false;
    const auto name = [](const QString &who) {
        QFile f(QStringLiteral("/proc/%1/comm").arg(who));
        return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray();
    };
    return name(QString::number(pid)) == name(QStringLiteral("self"));
}

enum class There { Yes, No, Unknown };
There there(const QByteArray &path)
{
    struct stat st;
    if (::lstat(path.constData(), &st) == 0)
        return There::Yes;
    return errno == ENOENT ? There::No : There::Unknown;
}

// or not there
bool isEmpty(const QByteArray &path)
{
    const Disk::Fd dir(::open(path.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC));
    return !dir || Disk::namesIn(dir.fd).empty();
}
}

void Unfinished::add(const QByteArray &file, const QByteArray &target)
{
    write(file, file + '\0' + target + '\0', QIODevice::WriteOnly | QIODevice::Truncate);
}

void Unfinished::whole(const QByteArray &file) { write(file, "whole", QIODevice::WriteOnly | QIODevice::Append); }

bool Unfinished::aside(const QByteArray &file, const QByteArray &target)
{
    // (on the disk before the file goes: without its note nobody would look for it under a hidden name)
    if (write(file, file + '\0' + target + '\0' + "aside", QIODevice::WriteOnly | QIODevice::Truncate, true))
        return true;
    done(file);
    return false;
}

void Unfinished::done(const QByteArray &file) { QFile::remove(noteFor(file)); }

QByteArray Unfinished::putBack(int dir, const QByteArray &file, const QByteArray &name)
{
    const qsizetype dot = name.lastIndexOf('.');
    const QByteArray stem = dot > 0 ? name.left(dot) : name, ending = dot > 0 ? name.mid(dot) : QByteArray();
    for (int n = 0; n < 1000; ++n) {
        const QByteArray to = n == 0 ? name : stem + (n == 1 ? QByteArray(" (recovered)") : " (recovered " + QByteArray::number(n) + ')') + ending;
        const int e = Disk::moveTo(dir, file, dir, to);
        if (e == 0)
            return to;
        if (e != EEXIST && e != ENOTEMPTY)
            break;
    }
    return {};
}

void Unfinished::cleanUp()
{
    const QFileInfoList notes = QDir(folder()).entryInfoList(QDir::Files);
    for (const QFileInfo &note : notes) {
        if (atWork(note.fileName().section(QLatin1Char('-'), 0, 0).toLongLong()))
            continue;
        QFile f(note.filePath());
        if (!f.open(QIODevice::ReadOnly))
            continue;
        const QList<QByteArray> said = f.readAll().split('\0');
        const QByteArray file = said.value(0), target = said.value(1), state = said.value(2);
        const qsizetype cut = file.lastIndexOf('/');
        const QByteArray name = file.mid(cut + 1), in = file.left(qMax<qsizetype>(cut, 1));
        const auto remove = [](const QByteArray &path) { return ::unlink(path.constData()) == 0 || errno == ENOENT; };
        // only ever a hidden file of ours: the name says so
        if (said.size() < 3 || !file.startsWith('/') || !name.startsWith(".starfiles-")) {
            f.remove(); // the note itself was cut short: its file had not been begun
            continue;
        }
        if (target.isEmpty()) {
            const There made = there(file);
            // (without the folder it was made in, or with nothing in that, the drive isn't connected)
            if (made == There::Unknown || (made == There::No && isEmpty(in)) || (made == There::Yes && !remove(file)))
                continue;
            f.remove();
            continue;
        }
        const There made = there(file), old = there(target);
        if (state == "aside" && made == There::Yes) {
            const Disk::Fd dir(::open(in.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC));
            if (dir && !putBack(dir.fd, name, target.mid(target.lastIndexOf('/') + 1)).isEmpty())
                f.remove();
            continue;
        }
        // with neither of them there the drive may just not be connected now; without its target a file that wasn't
        // whole is left alone
        if (made == There::Unknown || old == There::Unknown || (old == There::No && (made == There::No || state != "whole")))
            continue;
        if (old == There::No) {
            if (Disk::moveTo(AT_FDCWD, file, AT_FDCWD, target) != 0)
                continue;
        } else if (made == There::Yes && !remove(file)) {
            continue;
        }
        remove(file + ".tmp"); // 7z's own, from a change made on the new file
        f.remove();
    }
}
