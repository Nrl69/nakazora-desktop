#include "filejob.h"
#include "dirwatch.h"
#include "unfinished.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QHash>
#include <QLocale>
#include <QPointer>
#include <QRandomGenerator>
#include <QSet>
#include <QUrl>
#include <kdirnotify.h>

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <linux/fs.h>
#include <linux/magic.h>
#include <linux/stat.h>
#include <mutex>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/statvfs.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
#include <sys/xattr.h>

using Disk::Fd;

quint64 Disk::mountId(int fd, const char *path, int flags)
{
    struct statx sx;
    // AT_STATX_DONT_SYNC: the kernel knows this one, a server isn't asked
    if (::syscall(SYS_statx, fd, path, flags | AT_NO_AUTOMOUNT | AT_STATX_DONT_SYNC, STATX_MNT_ID_UNIQUE, &sx) != 0)
        return 0;
    return sx.stx_mnt_id;
}

bool Disk::plainName(const QByteArray &name) { return !name.isEmpty() && name != "." && name != ".." && !name.contains('/'); }

QString Disk::foldedName(const QByteArray &name)
{
    QString key = QFile::decodeName(name).normalized(QString::NormalizationForm_C).toCaseFolded();
    qsizetype end = key.size();
    while (end > 1 && (key.at(end - 1) == QLatin1Char('.') || key.at(end - 1) == QLatin1Char(' ')))
        --end;
    key.truncate(end);
    return key;
}

QString Disk::foldedPath(const QString &path)
{
    QStringList parts = path.split(QLatin1Char('/'));
    for (QString &p : parts)
        p = Disk::foldedName(QFile::encodeName(p));
    return parts.join(QLatin1Char('/'));
}

std::vector<QByteArray> Disk::namesIn(int fd, int *error)
{
    std::vector<QByteArray> out;
    int e = 0;
    const int own = ::openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    DIR *d = own >= 0 ? ::fdopendir(own) : nullptr;
    if (d) {
        errno = 0;
        while (const dirent *de = ::readdir(d)) {
            if (strcmp(de->d_name, ".") != 0 && strcmp(de->d_name, "..") != 0)
                out.emplace_back(de->d_name);
            errno = 0;
        }
        e = errno;
        ::closedir(d);
    } else {
        e = errno;
        if (own >= 0)
            ::close(own);
    }
    if (error)
        *error = e;
    return out;
}

// A folder that may not be written to can't change its parent: it is made writable for the moment.
int Disk::moveTo(int fromFd, const QByteArray &from, int toFd, const QByteArray &to)
{
    auto move = [&] {
        if (::renameat2(fromFd, from.constData(), toFd, to.constData(), RENAME_NOREPLACE) == 0)
            return 0;
        if (errno != EINVAL && errno != ENOSYS && errno != ENOTSUP)
            return errno;
        // a drive that doesn't know "don't replace" (sshfs), or a folder moved into itself: looked at first
        struct stat st;
        if (::fstatat(toFd, to.constData(), &st, AT_SYMLINK_NOFOLLOW) == 0)
            return EEXIST;
        if (errno != ENOENT)
            return errno;
        return ::renameat(fromFd, from.constData(), toFd, to.constData()) == 0 ? 0 : errno;
    };
    int e = move();
    struct stat st;
    if (e == EACCES && ::fstatat(fromFd, from.constData(), &st, AT_SYMLINK_NOFOLLOW) == 0 && S_ISDIR(st.st_mode) && !(st.st_mode & S_IWUSR)
        && st.st_uid == ::getuid() && ::fchmodat(fromFd, from.constData(), (st.st_mode & 07777) | S_IWUSR, 0) == 0) {
        e = move();
        ::fchmodat(e == 0 ? toFd : fromFd, (e == 0 ? to : from).constData(), st.st_mode & 07777, 0);
    }
    return e;
}

int Disk::eraseTree(int at, const QByteArray &name, const Erasing &how, const QByteArray &inside)
{
    const QByteArray here = inside.isEmpty() ? name : inside + '/' + name;
    const auto kept = [&](int e) {
        if (how.kept)
            how.kept(here, e);
        return e;
    };
    const auto gone = [&] {
        if (how.gone)
            how.gone();
        return 0;
    };
    if (::unlinkat(at, name.constData(), 0) == 0 || errno == ENOENT)
        return gone();
    const int why = errno;
    struct stat st;
    if (::fstatat(at, name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0 || !S_ISDIR(st.st_mode))
        return kept(why);
    const quint64 drive = mountId(at, "", AT_EMPTY_PATH);
    if (mountId(at, name.constData(), AT_SYMLINK_NOFOLLOW) != drive)
        return kept(EBUSY);
    const bool closed = (st.st_mode & S_IRWXU) != S_IRWXU;
    if (closed)
        ::fchmodat(at, name.constData(), S_IRWXU, 0); // a folder that may not be read or written to could never be emptied
    const Fd dir(::openat(at, name.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW));
    const int unopened = errno;
    const auto stays = [&](int e) {
        if (closed)
            dir ? ::fchmod(dir.fd, st.st_mode & 07777) : ::fchmodat(at, name.constData(), st.st_mode & 07777, 0);
        return e;
    };
    if (!dir)
        return stays(kept(unopened));
    if (mountId(dir.fd, "", AT_EMPTY_PATH) != drive)
        return stays(kept(EBUSY));
    int failed = 0;
    for (const QByteArray &k : namesIn(dir.fd)) {
        if (how.cancel.load())
            return stays(ECANCELED);
        if (const int e = eraseTree(dir.fd, k, how, here)) {
            if (e == ECANCELED)
                return stays(e);
            failed = e;
        }
    }
    if (failed)
        return stays(failed);
    return ::unlinkat(at, name.constData(), AT_REMOVEDIR) == 0 ? gone() : stays(kept(errno));
}

namespace
{
QString tr(const char *text) { return QCoreApplication::translate("FileJob", text); }

QString why(int e)
{
    switch (e) {
    case EACCES:
    case EPERM: return tr("you don't have permission");
    case EROFS: return tr("the drive is read-only");
    case ENOSPC:
    case EDQUOT: return tr("the drive is full");
    case EFBIG: return tr("the drive can't hold a file this big");
    case ENOENT: return tr("it isn't there any more");
    case EEXIST:
    case ENOTEMPTY: return tr("something with this name is there");
    case EBUSY: return tr("it is in use, or a drive is mounted there");
    case EINVAL: return tr("the drive doesn't allow this name");
    case ENAMETOOLONG: return tr("the name is too long for the drive");
    case EIO: return tr("the drive reported an error");
    case EMFILE: return tr("the folders are too deep");
    default: return QString::fromLocal8Bit(strerror(e));
    }
}

// this drive won't take anything more
bool endsItAll(int e)
{
    static const QSet<int> all{ENOSPC, EDQUOT, EROFS, ENODEV, ENXIO, ENOTCONN, ESHUTDOWN, EHOSTDOWN, EHOSTUNREACH, ETIMEDOUT, ESTALE,
                                ECONNABORTED, ECONNREFUSED, ECONNRESET, ENETDOWN, ENETUNREACH};
    return all.contains(e);
}

using Identity = std::pair<dev_t, ino_t>;
Identity identity(const struct stat &st) { return {st.st_dev, st.st_ino}; }
Identity identity(int fd)
{
    struct stat st;
    return ::fstat(fd, &st) == 0 ? identity(st) : Identity();
}

qint64 changedAt(const struct stat &st) { return qint64(st.st_mtim.tv_sec) * 1000000000 + st.st_mtim.tv_nsec; }

// the folder `fd` is `who` or somewhere inside it
bool inside(int fd, const Identity &who)
{
    Identity last;
    for (Fd at(::fcntl(fd, F_DUPFD_CLOEXEC, 0)); at; at = Fd(::openat(at.fd, "..", O_PATH | O_DIRECTORY | O_CLOEXEC))) {
        const Identity now = identity(at.fd);
        if (now == who)
            return true;
        if (now == last) // the top
            return false;
        last = now;
    }
    return false;
}

// Files on the drive `fd` is on keep their number and the time of their last change of any kind (st_ctim). Others make up
// one or both when they read a file in again.
bool steady(int fd)
{
    struct statfs fs;
    if (::fstatfs(fd, &fs) != 0)
        return false;
    switch (quint32(fs.f_type)) {
    case BTRFS_SUPER_MAGIC:
    case EXT4_SUPER_MAGIC:
    case XFS_SUPER_MAGIC:
    case F2FS_SUPER_MAGIC:
    case TMPFS_MAGIC:
    case 0x7366746e: return true; // the last one: ntfs3
    default: return false;
    }
}

// The folder has one thing for both names. (The numbers of the files don't tell: some drives make them up for each name.)
bool isOneThere(int dir, const QByteArray &a, const QByteArray &b)
{
    struct stat st;
    if (::fstatat(dir, a.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0 || ::fstatat(dir, b.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0)
        return false;
    const std::vector<QByteArray> names = Disk::namesIn(dir);
    return a == b || std::find(names.cbegin(), names.cend(), a) == names.cend() || std::find(names.cbegin(), names.cend(), b) == names.cend();
}

// The drive a folder is on has Windows' rules for names. ":" is the one that matters: see FileOps::nameForDrive
bool windowsNames(int fd)
{
    struct statfs fs;
    struct stat st;
    if (::fstatfs(fd, &fs) != 0 || ::fstat(fd, &st) != 0)
        return false;
    // (test aid: the drive that is mounted here counts as one)
    const QByteArray aid = qgetenv("STARFILES_WINDOWS_DRIVE");
    struct stat top;
    if (!aid.isEmpty() && ::stat(aid.constData(), &top) == 0 && top.st_dev == st.st_dev)
        return true;
    switch (quint32(fs.f_type)) {
    case 0x7366746e: // ntfs3
    case 0x5346544e: // ntfs
    case EXFAT_SUPER_MAGIC:
    case MSDOS_SUPER_MAGIC: return true;
    case FUSE_SUPER_MAGIC: return major(st.st_dev) != 0; // on a drive of its own: ntfs-3g
    default: break;
    }
    return false;
}

QByteArray spareName() { return ".starfiles-copy-" + QByteArray::number(QRandomGenerator::system()->generate64(), 16).rightJustified(16, '0'); }

// Everything a file or folder has besides its contents, as far as its new drive can hold it
void bringAttributes(int in, int out, const struct stat &st)
{
    struct stat own;
    if (::fstat(out, &own) != 0)
        return;
    if ((own.st_uid != st.st_uid || own.st_gid != st.st_gid) && ::fchown(out, st.st_uid, st.st_gid) != 0)
        (void)!::fchown(out, uid_t(-1), st.st_gid);
    ::fstat(out, &own);
    mode_t mode = st.st_mode & 07777;
    if (own.st_uid != st.st_uid || own.st_gid != st.st_gid)
        mode &= 01777; // "run as its owner" would mean somebody else now
    const auto bring = [in, out](const QByteArray &name) {
        const ssize_t size = ::fgetxattr(in, name.constData(), nullptr, 0);
        QByteArray value(size > 0 ? size : 0, Qt::Uninitialized);
        const ssize_t got = size < 0 ? -1 : ::fgetxattr(in, name.constData(), value.data(), size_t(value.size()));
        if (got >= 0)
            ::fsetxattr(out, name.constData(), value.constData(), size_t(got), 0);
    };
    const ssize_t size = ::flistxattr(in, nullptr, 0);
    QByteArray names(size > 0 ? size : 0, Qt::Uninitialized);
    names.truncate(names.isEmpty() ? 0 : qMax<ssize_t>(0, ::flistxattr(in, names.data(), size_t(names.size()))));
    const QList<QByteArray> all = names.split('\0');
    // tags first: a file that is read-only by then doesn't take them. Access lists last: they are part of the permissions
    for (const QByteArray &n : all)
        if (n.startsWith("user."))
            bring(n);
    ::fchmod(out, mode);
    for (const QByteArray &n : all)
        if (n.startsWith("system.posix_acl_"))
            bring(n);
    const struct timespec times[2] = {st.st_atim, st.st_mtim};
    ::futimens(out, times);
}
}

struct FileJob::State {
    Kind kind;
    QList<Item> items;
    QByteArray data; // for MakeFile
    qint64 begun = 0; // for TakeBackCopies, like the next
    qint64 ended = 0;
    uint mode = 0; // for SetMode, like the next
    bool inside = false;

    std::atomic_bool cancel{false};
    std::atomic<qulonglong> bytes{0}, files{0}, totalBytes{0}, totalFiles{0};
    std::function<void()> counted; // how much there is to do is known
    std::mutex nowLock;
    QByteArray nowFrom, nowTo;

    // filled by the thread, read when the job has ended
    QList<Item> done;
    QStringList rest;
    QStringList replaced;
    QStringList problems;
    int failures = 0;
    bool stopped = false; // a drive is full or gone
    QSet<QString> partly;
    QList<QUrl> gone;     // for other programs, like the next
    QSet<QString> added;  // folders with something new in them
};

struct FileJob::Worker {
    // an open folder and its path, which is only for messages and to find the originals again
    struct Place {
        int fd;
        QByteArray path;
        Identity id = {}; // set for the originals of a transfer
        QByteArray child(const QByteArray &name) const { return path == "/" ? path + name : path + '/' + name; }
    };
    // "/a/b" as the opened /a and "b"
    struct Split {
        Fd dir;
        QByteArray path;
        QByteArray name;
        int error = 0;
        Place place() const { return {dir.fd, path}; }
    };

    State &s;

    // of the item that is being worked on
    QByteArray base;      // the folder it is in: messages leave it out
    bool windows = false; // it goes to a drive with Windows' rules for names
    bool arrived = false; // anything of it has
    Identity own;         // the folder made for it (a folder copied into itself doesn't go on into its own copy)
    Identity root;        // the item itself, when it is a folder

    // Copied to another drive, the originals are still to be deleted: up to a gigabyte or five seconds of them
    struct Original {
        QByteArray folder;
        Identity in; // that folder
        QByteArray name;
        struct stat st;
    };
    std::vector<Original> originals;
    std::vector<QByteArray> emptied; // the folders they were in, inner ones first
    qulonglong waitingBytes = 0;
    std::chrono::steady_clock::time_point waitingSince;
    Fd wentTo; // a folder on the drive they went to
    dev_t wentToDrive = 0;

    std::vector<char> buffer;
    int badReads = 0; // one after the other

    bool halt() const { return s.stopped || s.cancel.load(std::memory_order_relaxed); }

    bool problem(const QByteArray &path, const QString &reason)
    {
        ++s.failures;
        if (s.problems.size() < 10) {
            const bool within = !base.isEmpty() && path.startsWith(base) && path.size() > base.size();
            s.problems.append(tr("“%1”: %2").arg(QFile::decodeName(within ? path.mid(base.size()) : path.mid(path.lastIndexOf('/') + 1)), reason));
        }
        return false;
    }
    bool fails(const QByteArray &path, int e)
    {
        if (e == ECANCELED)
            return false;
        if (endsItAll(e))
            s.stopped = true;
        return problem(path, why(e));
    }

    void now(const QByteArray &from, const QByteArray &to)
    {
        std::lock_guard l(s.nowLock);
        s.nowFrom = from;
        s.nowTo = to;
    }

    static Split split(const QByteArray &whole)
    {
        const qsizetype cut = whole.lastIndexOf('/');
        Split out;
        out.path = cut > 0 ? whole.left(cut) : QByteArray("/");
        out.name = whole.mid(cut + 1);
        if (cut < 0 || !Disk::plainName(out.name)) {
            out.error = EINVAL;
            return out;
        }
        out.dir = Fd(::open(out.path.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC));
        if (!out.dir)
            out.error = errno;
        return out;
    }
    static Split split(const QString &whole) { return split(QFile::encodeName(QDir::cleanPath(whole))); }

    // where an item goes. `base` and `windows` are set by it
    bool openBoth(const Item &item, Split *from, Split *to)
    {
        *from = split(item.from);
        *to = split(item.to);
        base = from->path == "/" ? from->path : from->path + '/';
        if (from->error)
            return fails(QFile::encodeName(item.from), from->error);
        if (to->error)
            return fails(to->path, to->error);
        windows = windowsNames(to->dir.fd);
        to->name = nameThere(to->name);
        return true;
    }
    QByteArray nameThere(const QByteArray &name) const { return windows && name.contains(':') ? QByteArray(name).replace(":", "\xEA\x9E\x89") : name; }

    // how much there is to do: files, their bytes, and what they take up at least
    void count(int at, const QByteArray &name, bool sizes, qulonglong *space)
    {
        struct stat st;
        if (s.cancel.load() || ::fstatat(at, name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0)
            return;
        if (S_ISDIR(st.st_mode)) {
            if (const Fd dir(::openat(at, name.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)); dir)
                for (const QByteArray &n : Disk::namesIn(dir.fd))
                    count(dir.fd, n, sizes, space);
        } else {
            ++s.totalFiles;
            if (sizes && S_ISREG(st.st_mode)) {
                s.totalBytes += qulonglong(st.st_size);
                *space += qulonglong(qMin<qint64>(st.st_size, qint64(st.st_blocks) * 512));
            }
        }
    }

    // Counts, and sees that what goes to another drive has room there. false: it hasn't
    bool prepare()
    {
        struct Need {
            Fd on;
            qulonglong space = 0;
        };
        std::vector<std::pair<dev_t, Need>> needs;
        for (const Item &item : std::as_const(s.items)) {
            Split from = split(item.from), to = split(item.to);
            struct stat a, b;
            if (from.error || to.error || ::fstat(from.dir.fd, &a) != 0 || ::fstat(to.dir.fd, &b) != 0)
                continue; // it fails when its turn comes
            if (item.move && a.st_dev == b.st_dev && Disk::mountId(from.dir.fd, "", AT_EMPTY_PATH) == Disk::mountId(to.dir.fd, "", AT_EMPTY_PATH)) {
                ++s.totalFiles;
                continue;
            }
            qulonglong space = 0;
            count(from.dir.fd, from.name, true, &space);
            // (what replaces something makes room as well; and btrfs shares the data between its subvolumes, which look
            // like different drives)
            struct statfs fa, fb;
            const bool shares = ::fstatfs(from.dir.fd, &fa) == 0 && ::fstatfs(to.dir.fd, &fb) == 0 && fa.f_type == BTRFS_SUPER_MAGIC && fb.f_type == BTRFS_SUPER_MAGIC;
            if (item.clash == Replace || a.st_dev == b.st_dev || shares)
                continue;
            auto need = std::find_if(needs.begin(), needs.end(), [&b](const auto &n) { return n.first == b.st_dev; });
            if (need == needs.end())
                need = needs.insert(needs.end(), {b.st_dev, Need{std::move(to.dir), 0}});
            need->second.space += space;
        }
        for (const auto &[drive, need] : needs) {
            struct statvfs room;
            if (::fstatvfs(need.on.fd, &room) != 0 || room.f_blocks == 0) // (some network drives don't tell)
                continue;
            const qulonglong free = qulonglong(room.f_bavail) * room.f_frsize;
            if (need.space <= free)
                continue;
            const auto size = [](qulonglong n) { return QLocale().formattedDataSize(qint64(n), 1, QLocale::DataSizeTraditionalFormat); };
            ++s.failures;
            s.problems.append(tr("There isn't enough room: %1 needed, %2 free. Nothing was copied.").arg(size(need.space), size(free)));
            return false;
        }
        return true;
    }

    // 0 or the error; `copied`: how much there was up to the end of the file
    int contents(int in, int out, qulonglong *copied)
    {
        const auto add = [&](qulonglong n) {
            *copied += n;
            s.bytes += n;
        };
        if (::ioctl(out, FICLONE, in) == 0) { // the drive lets both share the data
            struct stat st;
            if (::fstat(out, &st) != 0)
                return errno;
            add(qulonglong(st.st_size));
            return 0;
        }
        for (;;) { // copied by the drive or the server itself, where it can
            if (halt())
                return ECANCELED;
            const ssize_t n = ::copy_file_range(in, nullptr, out, nullptr, 16 * 1024 * 1024, 0);
            if (n < 0 && errno == EINTR)
                continue;
            if (n <= 0)
                break;
            add(qulonglong(n));
        }
        // from where that stopped: all of it, or nothing, which shows that it really was the end
        if (buffer.empty())
            buffer.resize(1024 * 1024);
        for (;;) {
            if (halt())
                return ECANCELED;
            const ssize_t n = ::read(in, buffer.data(), buffer.size());
            if (n < 0 && errno == EINTR)
                continue;
            if (n < 0) {
                if (errno == EIO && ++badReads >= 20)
                    s.stopped = true; // not a bad spot: the drive is gone
                return errno;
            }
            badReads = 0;
            if (n == 0)
                return 0;
            for (ssize_t at = 0; at < n;) {
                const ssize_t w = ::write(out, buffer.data() + at, size_t(n - at));
                if (w < 0 && errno == EINTR)
                    continue;
                if (w < 0 && errno == EIO)
                    s.stopped = true;
                if (w <= 0)
                    return w < 0 ? errno : ENOSPC;
                at += w;
            }
            add(qulonglong(n));
        }
    }

    // Removes a noted file. When that fails (its drive is gone) it stays noted, for the next start
    static void giveUp(const Place &to, const QByteArray &hidden)
    {
        if (::unlinkat(to.fd, hidden.constData(), 0) == 0 || errno == ENOENT)
            Unfinished::done(to.child(hidden));
    }

    // One folder can be seen in two places, on two drives by their numbers. Then a file that was just made in one of them
    // shows up in the other as well, and what is about to be replaced by `name` is `name` itself.
    static bool isItself(const Place &from, const QByteArray &name, const QByteArray &as, const QByteArray &justMade)
    {
        struct stat st;
        return ::fstatat(from.fd, justMade.constData(), &st, AT_SYMLINK_NOFOLLOW) == 0 && Disk::foldedName(name) == Disk::foldedName(as);
    }

    // `hidden`, which is whole, becomes `as`
    bool takePlace(const Place &to, const QByteArray &hidden, const QByteArray &as)
    {
        const QByteArray file = to.child(hidden);
        Unfinished::whole(file);
        if (::renameat(to.fd, hidden.constData(), to.fd, as.constData()) != 0) {
            const int e = errno;
            // A drive can take the old file away first and then fail to give the new one its name. Then the new one is all
            // there is: it gets the free name, or stays. (Asked for by its name, the old one can still seem to be there.)
            int unread = 0;
            const std::vector<QByteArray> names = Disk::namesIn(to.fd, &unread);
            const auto isOld = [&, key = Disk::foldedName(as)](const QByteArray &n) { return n == as || (Disk::foldedName(n) == key && isOneThere(to.fd, n, as)); };
            if (std::any_of(names.cbegin(), names.cend(), isOld)) {
                giveUp(to, hidden);
                return fails(to.child(as), e);
            }
            if (unread || Disk::moveTo(to.fd, hidden, to.fd, as) != 0) // (the note stays: the next start tries again)
                return problem(to.child(as), tr("the new file is there under the hidden name “%1”").arg(QFile::decodeName(hidden)));
        }
        Unfinished::done(file);
        return true;
    }

    bool file(const Place &from, const QByteArray &name, const Place &to, const QByteArray &as, bool replace, bool move)
    {
        const QByteArray path = from.child(name);
        const Fd in(::openat(from.fd, name.constData(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK));
        struct stat st;
        if (!in || ::fstat(in.fd, &st) != 0)
            return fails(path, errno);
        if (!S_ISREG(st.st_mode))
            return problem(path, tr("it was changed meanwhile"));
        ::posix_fadvise(in.fd, 0, 0, POSIX_FADV_SEQUENTIAL);

        const bool hidden = replace || st.st_size >= 16 * 1024 * 1024;
        const QByteArray making = hidden ? spareName() : as;
        if (hidden)
            Unfinished::add(to.child(making), replace ? to.child(as) : QByteArray());
        Fd out(::openat(to.fd, making.constData(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600));
        if (!out) {
            const int e = errno;
            if (hidden)
                giveUp(to, making);
            return fails(path, e);
        }
        if (replace && move && isItself(from, name, as, making)) {
            giveUp(to, making);
            return problem(path, tr("it is the same file"));
        }
        struct stat made, after;
        const qulonglong before = s.bytes.load();
        qulonglong copied = 0;
        int e = ::fstat(out.fd, &made) == 0 ? 0 : errno;
        const bool known = e == 0;
        if (e == 0)
            e = contents(in.fd, out.fd, &copied);
        if (e == 0) {
            bringAttributes(in.fd, out.fd, st);
            if (::fstat(out.fd, &after) != 0)
                e = errno;
            else if (qulonglong(after.st_size) != copied)
                e = EIO;
        }
        if (::close(std::exchange(out.fd, -1)) != 0 && e == 0)
            e = errno;
        s.bytes = before + qulonglong(st.st_size); // one that grew, shrank or failed doesn't upset the sum
        if (e == 0 && hidden && !replace)
            e = Disk::moveTo(to.fd, making, to.fd, as);
        if (e != 0) {
            struct stat there;
            if (hidden)
                giveUp(to, making);
            else if (known && ::fstatat(to.fd, making.constData(), &there, AT_SYMLINK_NOFOLLOW) == 0 && identity(there) == identity(made))
                ::unlinkat(to.fd, making.constData(), 0); // the name still is the file that was made here
            return fails(path, e);
        }
        if (replace && !takePlace(to, making, as))
            return false;
        if (hidden && !replace)
            Unfinished::done(to.child(making));
        arrived = true;
        if (move)
            leaves(from, name, st, to, made.st_dev);
        return true;
    }

    // a link, or a pipe
    bool special(const Place &from, const QByteArray &name, const struct stat &st, const Place &to, const QByteArray &as, bool replace, bool move)
    {
        const QByteArray making = replace ? spareName() : as;
        if (replace)
            Unfinished::add(to.child(making), to.child(as));
        int e = 0;
        if (S_ISLNK(st.st_mode)) {
            QByteArray target(PATH_MAX, Qt::Uninitialized);
            const ssize_t n = ::readlinkat(from.fd, name.constData(), target.data(), size_t(target.size()));
            target.truncate(qMax<ssize_t>(n, 0));
            e = n < 0 || ::symlinkat(target.constData(), to.fd, making.constData()) != 0 ? errno : 0;
        } else {
            e = ::mkfifoat(to.fd, making.constData(), 0600) != 0 ? errno : 0;
        }
        if (e != 0) {
            if (replace)
                giveUp(to, making);
            return e == EPERM || e == EOPNOTSUPP || e == ENOSYS ? problem(from.child(name), tr("the drive can't hold links")) : fails(from.child(name), e);
        }
        (void)!::fchownat(to.fd, making.constData(), st.st_uid, st.st_gid, AT_SYMLINK_NOFOLLOW);
        if (!S_ISLNK(st.st_mode))
            ::fchmodat(to.fd, making.constData(), st.st_mode & 0777, 0);
        const struct timespec times[2] = {st.st_atim, st.st_mtim};
        ::utimensat(to.fd, making.constData(), times, AT_SYMLINK_NOFOLLOW);
        struct stat made;
        const int unknown = ::fstatat(to.fd, making.constData(), &made, AT_SYMLINK_NOFOLLOW) == 0 ? 0 : errno;
        if (replace && (unknown || (move && isItself(from, name, as, making)))) {
            giveUp(to, making);
            return unknown ? fails(from.child(name), unknown) : problem(from.child(name), tr("it is the same file"));
        }
        if (replace && !takePlace(to, making, as))
            return false;
        arrived = true;
        if (unknown)
            return fails(from.child(name), unknown);
        if (move)
            leaves(from, name, st, to, made.st_dev);
        return true;
    }

    // its copy is written, so the original can go soon
    void leaves(const Place &from, const QByteArray &name, const struct stat &st, const Place &to, dev_t drive)
    {
        if (!originals.empty() && drive != wentToDrive)
            letGo();
        if (originals.empty()) {
            waitingSince = std::chrono::steady_clock::now();
            waitingBytes = 0;
            wentTo = Fd(::fcntl(to.fd, F_DUPFD_CLOEXEC, 0));
            wentToDrive = drive;
        }
        originals.push_back({from.path, from.id, name, st});
        waitingBytes += qulonglong(st.st_size);
        if (waitingBytes >= (1ULL << 30) || std::chrono::steady_clock::now() - waitingSince >= std::chrono::seconds(5))
            letGo();
    }

    // Deletes the originals of what was copied to another drive, once that drive says that it has everything
    void letGo()
    {
        const std::vector<Original> gone = std::exchange(originals, {});
        const std::vector<QByteArray> folders = std::exchange(emptied, {});
        if (!gone.empty()) {
            if (const int e = !wentTo ? EMFILE : ::syncfs(wentTo.fd) != 0 ? errno : 0) {
                s.stopped = true;
                problem(gone.front().folder + '/' + gone.front().name, tr("the other drive didn't confirm the copy, so the original stays (%1)").arg(why(e)));
                return;
            }
        }
        QByteArray in;
        Fd dir;
        bool sure = false; // the drive's numbers tell one file from another
        for (const Original &o : gone) {
            const QByteArray path = o.folder + '/' + o.name;
            if (in != o.folder) {
                in = o.folder;
                dir = Fd(::open(in.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC));
                sure = dir && steady(dir.fd);
                if (!dir || (sure && identity(dir.fd) != o.in)) { // it has another name now, or something else has its name
                    dir = Fd();
                    problem(in, tr("it was moved or renamed while it was being copied, so the original stays"));
                }
            }
            if (!dir)
                continue;
            struct stat st;
            if (::fstatat(dir.fd, o.name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0) {
                if (errno != ENOENT)
                    fails(path, errno);
                continue;
            }
            // (deleting one of a file's names changes st_ctim of the others)
            const bool another = sure && (identity(st) != identity(o.st)
                || (o.st.st_nlink == 1 && (st.st_ctim.tv_sec != o.st.st_ctim.tv_sec || st.st_ctim.tv_nsec != o.st.st_ctim.tv_nsec)));
            if (another || st.st_size != o.st.st_size || changedAt(st) != changedAt(o.st) || (st.st_mode & S_IFMT) != (o.st.st_mode & S_IFMT)) {
                problem(path, tr("it was changed while it was being copied, so the original stays"));
                continue;
            }
            const int e = unlinkIn(dir.fd, o.name, 0);
            if (e != 0)
                problem(path, tr("it was copied, but the original can't be deleted: %1").arg(why(e)));
        }
        for (const QByteArray &f : folders) {
            const Split at = split(f);
            const int e = at.error ? at.error : unlinkIn(at.dir.fd, at.name, AT_REMOVEDIR);
            if (e != 0 && e != ENOENT && s.failures == 0 && !halt())
                problem(f, e == ENOTEMPTY || e == EEXIST ? tr("something new is in it, so it stays") : why(e));
        }
    }

    // Removes a moved original, also from a folder that is read-only
    static int unlinkIn(int dir, const QByteArray &name, int flags)
    {
        const auto remove = [&] { return ::unlinkat(dir, name.constData(), flags) == 0 ? 0 : errno; };
        int e = remove();
        struct stat st;
        if (e == EACCES && ::fstat(dir, &st) == 0 && st.st_uid == ::getuid() && (st.st_mode & S_IRWXU) != S_IRWXU && ::fchmod(dir, (st.st_mode & 07777) | S_IRWXU) == 0) {
            e = remove();
            ::fchmod(dir, st.st_mode & 07777);
        }
        return e;
    }

    bool folder(const Place &from, const QByteArray &name, const struct stat &st, const Place &to, const QByteArray &as, Clash clash, bool move, bool top)
    {
        const QByteArray path = from.child(name);
        const Fd in(::openat(from.fd, name.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW));
        if (!in)
            return fails(path, errno);
        if (top)
            root = identity(st);
        const bool made = ::mkdirat(to.fd, as.constData(), 0700) == 0;
        if (!made && errno != EEXIST)
            return fails(path, errno);
        if (!made && clash == Fail)
            return fails(path, EEXIST);
        const Fd out(::openat(to.fd, as.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW));
        if (!out)
            return fails(path, errno);
        if (!made && inside(out.fd, root)) // also what it goes on into: "a/a" onto "a" meets itself there
            return problem(path, tr("a folder can't go into itself"));
        if (made) {
            arrived = true;
            if (top)
                own = identity(out.fd);
        }
        int unread = 0;
        const std::vector<QByteArray> names = Disk::namesIn(in.fd, &unread);
        const Place inside{in.fd, path, identity(st)}, there{out.fd, to.child(as)};
        bool all = true;
        QMultiHash<QString, QByteArray> before; // the names that went in there
        for (const QByteArray &n : names) {
            if (halt())
                break;
            const QByteArray called = nameThere(n);
            Clash how = clash;
            if (clash == Replace) { // but not one of its own, which has the same name on that drive ("a" and "A")
                const QString key = Disk::foldedName(called);
                for (auto i = before.constFind(key); i != before.cend() && i.key() == key && how == Replace; ++i)
                    if (isOneThere(out.fd, *i, called))
                        how = Merge;
                before.insert(key, called);
            }
            all &= entry(inside, n, there, called, how, move);
        }
        if (unread)
            all = fails(path, unread);
        if (made)
            bringAttributes(in.fd, out.fd, st);
        if (move)
            emptied.push_back(path);
        return all && !halt();
    }

    // why nothing is given a hidden name now
    static QString notNoted() { return tr("the folder Nakazora Files keeps its own notes in can't be written to"); }

    // Only the way it is written changes, on a drive that doesn't tell "a" from "A": it can't be told that directly
    bool rewrite(const Place &from, const QByteArray &name, const Place &to, const QByteArray &as)
    {
        const QByteArray hidden = spareName();
        const QByteArray noted = from.child(hidden);
        if (!Unfinished::aside(noted, from.child(name)))
            return problem(from.child(name), notNoted());
        int e = Disk::moveTo(from.fd, name, from.fd, hidden);
        if (e == 0) {
            e = Disk::moveTo(from.fd, hidden, to.fd, as);
            if (e != 0 && Disk::moveTo(from.fd, hidden, from.fd, name) != 0)
                return problem(from.child(name), tr("it is there under the hidden name “%1”").arg(QFile::decodeName(hidden)));
        }
        Unfinished::done(noted);
        if (e != 0)
            return fails(from.child(name), e);
        arrived = true;
        return true;
    }

    // The link `name`, once it is in `to`, leads to the file `there` in that folder, or is one to that name
    static bool leadsTo(const Place &from, const QByteArray &name, const Place &to, const struct stat &there)
    {
        QByteArray target(PATH_MAX, Qt::Uninitialized);
        target.truncate(qMax<ssize_t>(0, ::readlinkat(from.fd, name.constData(), target.data(), size_t(target.size()))));
        struct stat st;
        return !target.isEmpty()
            && ((::fstatat(to.fd, target.constData(), &st, 0) == 0 && identity(st) == identity(there))
                || (::fstatat(to.fd, target.constData(), &st, AT_SYMLINK_NOFOLLOW) == 0 && identity(st) == identity(there)));
    }

    // One file, link or folder with all that is in it
    bool entry(const Place &from, const QByteArray &name, const Place &to, const QByteArray &as, Clash clash, bool move, bool top = false)
    {
        const QByteArray path = from.child(name);
        struct stat st, there;
        if (::fstatat(from.fd, name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0)
            return fails(path, errno);
        const bool dir = S_ISDIR(st.st_mode);
        if (dir && identity(st) == own)
            return true;
        now(path, to.child(as));
        const auto handled = [&](bool ok) {
            if (!dir)
                ++s.files;
            return ok;
        };
        if (top && dir && move && inside(to.fd, identity(st)))
            return problem(path, tr("a folder can't go into itself"));
        if (move) {
            const int e = Disk::moveTo(from.fd, name, to.fd, as);
            if (e == 0) {
                arrived = true;
                if (dir && top)
                    ++s.files;
                return handled(true);
            }
            if (e != EXDEV && e != EEXIST && e != ENOTEMPTY)
                return handled(fails(path, e));
        }
        const bool taken = ::fstatat(to.fd, as.constData(), &there, AT_SYMLINK_NOFOLLOW) == 0;
        if (taken && identity(there) == identity(st)) {
            if (move && identity(from.fd) == identity(to.fd) && name != as && QFile::decodeName(name).compare(QFile::decodeName(as), Qt::CaseInsensitive) == 0)
                return handled(rewrite(from, name, to, as));
            // (two names of one file, or one name reached by two ways: a copy would change nothing)
            return handled((!move && !top && clash != Fail && !dir) || problem(path, tr("it is the same file")));
        }
        if (taken && (clash == Fail || (clash == Merge && !dir)))
            return handled(fails(path, EEXIST));
        if (taken && S_ISLNK(st.st_mode) && leadsTo(from, name, to, there))
            return handled(problem(path, tr("it is a link to the same file")));
        if (move && dir && Disk::mountId(from.fd, name.constData(), AT_SYMLINK_NOFOLLOW) != Disk::mountId(from.fd, "", AT_EMPTY_PATH))
            return fails(path, EBUSY);
        const bool readOnly = [&] {
            struct statvfs fs;
            return top && move && ::fstatvfs(from.fd, &fs) == 0 && (fs.f_flag & ST_RDONLY);
        }();
        if (readOnly)
            return handled(problem(path, tr("it can't be moved off a drive that is read-only, only copied")));

        if (dir) {
            if (!taken || S_ISDIR(there.st_mode))
                return folder(from, name, st, to, as, clash, move, top);
            if (clash != Replace)
                return fails(path, EEXIST);
            // a file or a link is in the way: it steps aside until the folder is there
            const QByteArray hidden = spareName();
            const QByteArray noted = to.child(hidden);
            if (!Unfinished::aside(noted, to.child(as)))
                return problem(path, notNoted());
            if (const int e = Disk::moveTo(to.fd, as, to.fd, hidden)) {
                Unfinished::done(noted);
                return fails(path, e);
            }
            const bool before = arrived;
            const bool ok = move && Disk::moveTo(from.fd, name, to.fd, as) == 0 ? (arrived = true) : folder(from, name, st, to, as, Fail, move, top);
            if (ok) {
                giveUp(to, hidden);
                return true;
            }
            // not all of it is there, so the file stays: with its name if nothing is, else beside it
            ::unlinkat(to.fd, as.constData(), AT_REMOVEDIR);
            const QByteArray back = Unfinished::putBack(to.fd, hidden, as);
            if (back.isEmpty())
                return problem(to.child(as), tr("it is there under the hidden name “%1”").arg(QFile::decodeName(hidden)));
            Unfinished::done(noted);
            if (back == as) { // as if nothing had been tried
                arrived = before;
                if (!emptied.empty() && emptied.back() == path)
                    emptied.pop_back();
                return false;
            }
            return problem(to.child(as), tr("the file it was to replace is there as “%1”").arg(QFile::decodeName(back)));
        }
        if (taken && S_ISDIR(there.st_mode))
            return handled(problem(path, tr("a folder with this name is there")));
        const bool replace = clash == Replace && taken;
        if (move && replace) {
            if (::renameat(from.fd, name.constData(), to.fd, as.constData()) == 0) {
                arrived = true;
                return handled(true);
            }
            if (errno != EXDEV)
                return handled(fails(path, errno));
        }
        if (S_ISREG(st.st_mode))
            return handled(file(from, name, to, as, replace, move));
        if (S_ISLNK(st.st_mode) || S_ISFIFO(st.st_mode))
            return handled(special(from, name, st, to, as, replace, move));
        return handled(problem(path, tr("it isn't a file (a device or a socket)")));
    }

    void transferAll()
    {
        if (s.items.isEmpty() || !prepare())
            return;
        now(QFile::encodeName(s.items.constFirst().from), QFile::encodeName(s.items.constFirst().to));
        s.counted();
        for (const Item &item : std::as_const(s.items)) {
            if (halt())
                break;
            Split from, to;
            if (!openBoth(item, &from, &to))
                continue;
            arrived = false;
            own = root = {};
            Place in = from.place();
            in.id = identity(in.fd);
            entry(in, from.name, to.place(), to.name, item.clash, item.move, true);
            if (!arrived)
                continue;
            Item did = item;
            did.to = QFile::decodeName(to.place().child(to.name));
            s.added.insert(QFile::decodeName(to.path));
            s.done.append(did);
        }
        letGo();
        for (Item &item : s.done) {
            struct stat st;
            if (!item.move)
                continue;
            if (::lstat(QFile::encodeName(item.from).constData(), &st) == 0) {
                if (item.clash == Fail)
                    item.clash = Merge;
                s.partly.unite({item.from, item.to});
            } else if (errno == ENOENT || errno == ENOTDIR) {
                s.gone.append(QUrl::fromLocalFile(item.from));
            }
        }
        for (const Item &item : std::as_const(s.done))
            if (item.clash == Replace)
                s.replaced.append(item.to);
        // (one of them can have replaced another)
        QSet<QString> places;
        for (const QString &p : std::as_const(s.replaced))
            places.insert(Disk::foldedPath(p));
        s.done.removeIf([&places](const Item &i) { return i.clash == Replace || (!places.isEmpty() && places.contains(Disk::foldedPath(i.to))); });
    }

    void eraseAll()
    {
        for (const Item &item : std::as_const(s.items))
            if (const Split at = split(item.from); !at.error)
                count(at.dir.fd, at.name, false, nullptr);
        for (const Item &item : std::as_const(s.items)) {
            if (halt())
                return;
            const Split at = split(item.from);
            const QByteArray path = at.place().child(at.name);
            base = at.path == "/" ? at.path : at.path + '/';
            if (at.error) {
                if (at.error != ENOENT)
                    fails(path, at.error);
                continue;
            }
            now(path, {});
            const int e = Disk::eraseTree(at.dir.fd, at.name, {s.cancel, [this] { ++s.files; }, [&](const QByteArray &in, int e) { fails(at.place().child(in), e); }});
            if (e == 0)
                s.gone.append(QUrl::fromLocalFile(QFile::decodeName(path)));
        }
    }

    void make()
    {
        const Item &item = s.items.constFirst();
        const Split at = split(item.to);
        const QByteArray path = at.place().child(at.name);
        base = at.path + '/';
        if (at.error) {
            fails(path, at.error);
            return;
        }
        windows = windowsNames(at.dir.fd);
        const QByteArray name = nameThere(at.name);
        int e = 0;
        if (s.kind == MakeFolder) {
            e = ::mkdirat(at.dir.fd, name.constData(), 0777) == 0 ? 0 : errno;
        } else {
            Fd out(::openat(at.dir.fd, name.constData(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0666));
            if (!out) {
                e = errno;
            } else {
                for (qsizetype done = 0; done < s.data.size() && e == 0;) {
                    const ssize_t n = ::write(out.fd, s.data.constData() + done, size_t(s.data.size() - done));
                    if (n > 0)
                        done += n;
                    else if (n == 0 || errno != EINTR)
                        e = n == 0 ? ENOSPC : errno;
                }
                if (::close(std::exchange(out.fd, -1)) != 0 && e == 0)
                    e = errno;
                if (e != 0)
                    ::unlinkat(at.dir.fd, name.constData(), 0);
            }
        }
        if (e != 0) {
            fails(path, e);
            return;
        }
        s.added.insert(QFile::decodeName(at.path));
        s.done.append({{}, QFile::decodeName(at.place().child(name))});
    }

    void makeLinks()
    {
        for (const Item &item : std::as_const(s.items)) {
            if (halt())
                return;
            const Split at = split(item.to);
            const QByteArray path = at.place().child(at.name);
            base = at.path + '/';
            if (at.error) {
                fails(path, at.error);
                continue;
            }
            windows = windowsNames(at.dir.fd);
            const QByteArray name = nameThere(at.name);
            if (::symlinkat(QFile::encodeName(item.from).constData(), at.dir.fd, name.constData()) != 0) {
                errno == EPERM || errno == EOPNOTSUPP || errno == ENOSYS ? problem(path, tr("the drive can't hold links")) : fails(path, errno);
                continue;
            }
            s.added.insert(QFile::decodeName(at.path));
            s.done.append({item.from, QFile::decodeName(at.place().child(name))});
        }
    }

    void setMode(const Place &at, const QByteArray &name, bool top)
    {
        const QByteArray path = at.child(name);
        struct stat st;
        if (::fstatat(at.fd, name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0) {
            fails(path, errno);
            return;
        }
        if (S_ISLNK(st.st_mode)) // it has none of its own
            return;
        const bool dir = S_ISDIR(st.st_mode);
        const mode_t mode = !top && !dir && !(st.st_mode & 0111) ? s.mode & ~0111u : s.mode;
        const auto set = [&] {
            const int e = ::fchmodat(at.fd, name.constData(), mode, AT_SYMLINK_NOFOLLOW) == 0 ? 0 : errno;
            return e == ENOTSUP || e == ENOSYS ? (::fchmodat(at.fd, name.constData(), mode, 0) == 0 ? 0 : errno) : e;
        };
        if (dir && s.inside) { // what is in it first: with the new ones it may be closed (or only be open with them)
            if (::faccessat(at.fd, name.constData(), R_OK | X_OK, AT_EACCESS) != 0)
                set();
            const Fd in(::openat(at.fd, name.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW));
            int unread = in ? 0 : errno;
            if (in)
                for (const QByteArray &n : Disk::namesIn(in.fd, &unread)) {
                    if (halt())
                        return;
                    setMode({in.fd, path}, n, false);
                }
            if (unread)
                fails(path, unread);
        }
        if (const int e = set())
            fails(path, e);
    }

    bool sameContents(int a, const QByteArray &nameA, int b, const QByteArray &nameB)
    {
        const Fd one(::openat(a, nameA.constData(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW)), two(::openat(b, nameB.constData(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW));
        if (!one || !two)
            return false;
        buffer.resize(1024 * 1024);
        const size_t half = buffer.size() / 2;
        const auto fill = [half](int fd, char *to) {
            size_t got = 0;
            while (got < half) {
                const ssize_t n = ::read(fd, to + got, half - got);
                if (n < 0 && errno == EINTR)
                    continue;
                if (n < 0)
                    return ssize_t(-1);
                if (n == 0)
                    break;
                got += size_t(n);
            }
            return ssize_t(got);
        };
        for (;;) {
            const ssize_t n = fill(one.fd, buffer.data()), m = fill(two.fd, buffer.data() + half);
            if (n < 0 || n != m || s.cancel.load() || memcmp(buffer.data(), buffer.data() + half, size_t(n)) != 0)
                return false;
            if (n == 0)
                return true;
        }
    }

    // `nameB` has a tag that `nameA` hasn't, or another value for one
    static bool hasOtherTags(int a, const QByteArray &nameA, int b, const QByteArray &nameB)
    {
        const Fd one(::openat(a, nameA.constData(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW)), two(::openat(b, nameB.constData(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW));
        const auto valueOf = [](int fd, const QByteArray &name) {
            const ssize_t size = ::fgetxattr(fd, name.constData(), nullptr, 0);
            QByteArray value(qMax<ssize_t>(0, size), Qt::Uninitialized);
            return size >= 0 && ::fgetxattr(fd, name.constData(), value.data(), size_t(value.size())) == size ? value + '1' : QByteArray();
        };
        QByteArray names(qMax<ssize_t>(0, ::flistxattr(two.fd, nullptr, 0)), Qt::Uninitialized);
        names.truncate(names.isEmpty() ? 0 : qMax<ssize_t>(0, ::flistxattr(two.fd, names.data(), size_t(names.size()))));
        const QList<QByteArray> all = names.split('\0');
        return std::any_of(all.cbegin(), all.cend(), [&](const QByteArray &n) { return n.startsWith("user.") && valueOf(one.fd, n) != valueOf(two.fd, n); });
    }

    // Deletes the copy `as` of `name`, except for what isn't a copy any more. true: all of it is gone
    bool takeBack(int from, const QByteArray &name, int to, const QByteArray &as)
    {
        struct stat was, is;
        if (s.cancel.load() || ::fstatat(to, as.constData(), &is, AT_SYMLINK_NOFOLLOW) != 0 || ::fstatat(from, name.constData(), &was, AT_SYMLINK_NOFOLLOW) != 0
            || (was.st_mode & S_IFMT) != (is.st_mode & S_IFMT) || identity(was) == identity(is))
            return false;
        if (S_ISDIR(is.st_mode)) {
            const Fd before(::openat(from, name.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)), dir(::openat(to, as.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW));
            if (!before || !dir || Disk::mountId(dir.fd, "", AT_EMPTY_PATH) != Disk::mountId(to, "", AT_EMPTY_PATH))
                return false;
            QHash<QByteArray, QByteArray> names; // there -> here
            for (const QByteArray &n : Disk::namesIn(before.fd))
                names.insert(nameThere(n), n);
            const bool closed = (is.st_mode & S_IRWXU) != S_IRWXU;
            if (closed) // a copy of a read-only folder is one too
                ::fchmod(dir.fd, (is.st_mode & 07777) | S_IRWXU);
            bool all = true;
            for (const QByteArray &n : Disk::namesIn(dir.fd))
                all &= names.contains(n) && takeBack(before.fd, names.value(n), dir.fd, n);
            if (all && ::unlinkat(to, as.constData(), AT_REMOVEDIR) == 0)
                return true;
            if (closed)
                ::fchmod(dir.fd, is.st_mode & 07777);
            return false;
        }
        if (S_ISREG(is.st_mode)) {
            // Drives round times, by up to two seconds. Of a file that was older than that when it was copied, a changed copy
            // still shows by its time; else only the contents tell.
            if (is.st_size != was.st_size || std::abs(changedAt(is) - changedAt(was)) > 2000000000)
                return false;
            // The time can also have been put back. That shows in st_ctim, which nobody can set. (Giving it another name and
            // the old one again shows there too, so it isn't enough by itself.)
            const bool touched = s.ended > 0 && is.st_ctim.tv_sec > s.ended;
            if ((touched || was.st_mtim.tv_sec > s.begun - 4) && !sameContents(from, name, to, as))
                return false;
            if (touched && hasOtherTags(from, name, to, as))
                return false;
        } else if (S_ISLNK(is.st_mode)) {
            QByteArray a(PATH_MAX, Qt::Uninitialized), b(PATH_MAX, Qt::Uninitialized);
            a.truncate(qMax<ssize_t>(0, ::readlinkat(from, name.constData(), a.data(), size_t(a.size()))));
            b.truncate(qMax<ssize_t>(0, ::readlinkat(to, as.constData(), b.data(), size_t(b.size()))));
            if (a != b)
                return false;
        }
        if (::unlinkat(to, as.constData(), 0) != 0)
            return false;
        ++s.files;
        return true;
    }

    void takeBackAll()
    {
        for (const Item &item : std::as_const(s.items)) {
            if (halt())
                return;
            const Split to = split(item.to), from = split(item.from);
            struct stat st;
            if (to.error || ::fstatat(to.dir.fd, to.name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0)
                continue; // it is gone already
            windows = windowsNames(to.dir.fd);
            now(to.place().child(to.name), {});
            const bool gone = !from.error && takeBack(from.dir.fd, from.name, to.dir.fd, to.name);
            if (s.cancel.load())
                return;
            if (gone)
                s.gone.append(QUrl::fromLocalFile(item.to));
            else
                s.rest.append(item.to);
            s.done.append(item);
        }
    }

    void takeBackMade()
    {
        for (const Item &item : std::as_const(s.items)) {
            if (halt())
                return;
            const Split at = split(item.to);
            const QByteArray path = at.place().child(at.name);
            struct stat st;
            base = at.path + '/';
            if (at.error || ::fstatat(at.dir.fd, at.name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0)
                continue; // it is gone already
            bool ok = false;
            if (s.kind == TakeBackEmptyFile) {
                ok = !S_ISREG(st.st_mode) || st.st_size > 0 ? problem(path, tr("something is in it now, so it stays"))
                                                            : ::unlinkat(at.dir.fd, at.name.constData(), 0) == 0 || fails(path, errno);
            } else if (s.kind == TakeBackFolder) {
                ok = ::unlinkat(at.dir.fd, at.name.constData(), AT_REMOVEDIR) == 0
                    || (errno == ENOTEMPTY || errno == EEXIST ? problem(path, tr("something is in it now, so it stays")) : fails(path, errno));
            } else {
                QByteArray target(PATH_MAX, Qt::Uninitialized);
                target.truncate(qMax<ssize_t>(0, ::readlinkat(at.dir.fd, at.name.constData(), target.data(), size_t(target.size()))));
                ok = target != QFile::encodeName(item.from) ? problem(path, tr("it isn't the shortcut any more, so it stays"))
                                                           : ::unlinkat(at.dir.fd, at.name.constData(), 0) == 0 || fails(path, errno);
            }
            if (!ok)
                continue;
            s.gone.append(QUrl::fromLocalFile(item.to));
            s.done.append(item);
        }
    }

    void run()
    {
        switch (s.kind) {
        case Transfer: transferAll(); break;
        case Erase: eraseAll(); break;
        case MakeFolder:
        case MakeFile: make(); break;
        case MakeLinks: makeLinks(); break;
        case SetMode: {
            const Split at = split(s.items.constFirst().to);
            base = at.path + '/';
            if (at.error)
                fails(at.place().child(at.name), at.error);
            else
                setMode(at.place(), at.name, true);
            break;
        }
        case TakeBackCopies: takeBackAll(); break;
        case TakeBackFolder:
        case TakeBackLinks:
        case TakeBackEmptyFile: takeBackMade(); break;
        }
    }
};

FileJob::FileJob(Kind kind, const QList<Item> &items)
    : m_state(std::make_shared<State>())
{
    m_state->kind = kind;
    m_state->items = items;
    setCapabilities(Killable);
    if (kind != Transfer)
        setProgressUnit(KJob::Files);
}

FileJob *FileJob::transfer(const QList<Item> &items) { return new FileJob(Transfer, items); }

FileJob *FileJob::erase(const QStringList &paths)
{
    QList<Item> items;
    for (const QString &p : paths)
        items.append({p, {}});
    return new FileJob(Erase, items);
}

FileJob *FileJob::makeFolder(const QString &path) { return new FileJob(MakeFolder, {{{}, path}}); }

FileJob *FileJob::makeFile(const QString &path, const QByteArray &data)
{
    auto *job = new FileJob(MakeFile, {{{}, path}});
    job->m_state->data = data;
    return job;
}

FileJob *FileJob::makeLinks(const QList<Item> &items) { return new FileJob(MakeLinks, items); }

FileJob *FileJob::setMode(const QString &path, uint mode, bool inside)
{
    auto *job = new FileJob(SetMode, {{{}, path}});
    job->m_state->mode = mode;
    job->m_state->inside = inside;
    return job;
}

FileJob *FileJob::takeBackCopies(const QList<Item> &items, qint64 begun, qint64 ended)
{
    auto *job = new FileJob(TakeBackCopies, items);
    job->m_state->begun = begun;
    job->m_state->ended = ended;
    return job;
}

FileJob *FileJob::takeBackFolder(const QString &path) { return new FileJob(TakeBackFolder, {{{}, path}}); }
FileJob *FileJob::takeBackLinks(const QList<Item> &items) { return new FileJob(TakeBackLinks, items); }
FileJob *FileJob::takeBackEmptyFile(const QString &path) { return new FileJob(TakeBackEmptyFile, {{{}, path}}); }

QList<FileJob::Item> FileJob::done() const { return m_state->done; }
QStringList FileJob::rest() const { return m_state->rest; }
QStringList FileJob::replaced() const { return m_state->replaced; }
QSet<QString> FileJob::partly() const { return m_state->partly; }
bool FileJob::cancelled() const { return m_state->cancel.load(); }

QStringList FileJob::gone() const
{
    QStringList out;
    for (const QUrl &u : std::as_const(m_state->gone))
        out.append(u.toLocalFile());
    return out;
}

// the thread is told to stop and ends the job itself: what was done until then is known, and can be undone
bool FileJob::doKill()
{
    m_state->cancel.store(true);
    return false;
}

void FileJob::report()
{
    const State &s = *m_state;
    const qulonglong bytes = s.bytes.load(), total = s.totalFiles.load();
    if (s.kind == Transfer)
        setTotalAmount(KJob::Bytes, s.totalBytes.load());
    setTotalAmount(KJob::Files, total);
    {
        std::lock_guard l(m_state->nowLock);
        if (!s.nowFrom.isEmpty())
            Q_EMIT description(this, QString(), {tr("Source"), QFile::decodeName(s.nowFrom)}, {tr("Destination"), QFile::decodeName(s.nowTo)});
    }
    if (s.kind == Transfer)
        setProcessedAmount(KJob::Bytes, qMin(bytes, s.totalBytes.load()));
    setProcessedAmount(KJob::Files, qMin(s.files.load(), total));
    if (m_clock.elapsed() >= 1000) {
        emitSpeed(ulong(double(bytes > m_lastBytes ? bytes - m_lastBytes : 0) * 1000 / double(m_clock.restart())));
        m_lastBytes = bytes;
    }
}

// File managers that show these folders look again
void FileJob::tellOthers() const
{
    const State &s = *m_state;
    if (!s.gone.isEmpty())
        OrgKdeKDirNotifyInterface::emitFilesRemoved(s.gone.first(qMin<qsizetype>(s.gone.size(), 1000)));
    for (const QString &folder : s.added)
        OrgKdeKDirNotifyInterface::emitFilesAdded(QUrl::fromLocalFile(folder));
}

void FileJob::start()
{
    m_clock.start();
    m_timer.setInterval(100);
    connect(&m_timer, &QTimer::timeout, this, &FileJob::report);
    m_timer.start();
    auto s = m_state;
    s->counted = [self = QPointer<FileJob>(this)] {
        QMetaObject::invokeMethod(qApp, [self] {
            if (self)
                self->report();
        }, Qt::QueuedConnection);
    };
    aside([s] {
        Worker{*s}.run();
        return true;
    }).then(this, [this, s](bool) {
        m_timer.stop();
        report();
        tellOthers();
        if (s->failures > 0) {
            QString text = s->problems.join(QLatin1Char('\n'));
            if (s->failures > s->problems.size())
                text += QLatin1Char('\n') + tr("and %1 more").arg(s->failures - s->problems.size());
            if (s->stopped)
                text += QLatin1Char('\n') + tr("It stopped there.");
            else if (!s->cancel.load() && s->files.load() > (s->kind == Transfer ? qulonglong(s->failures) : 0)) // (there `files` counts them too)
                text += QLatin1Char('\n') + tr("Everything else is done.");
            setError(UserDefinedError);
            setErrorText(text);
        } else if (s->cancel.load()) {
            setError(KilledJobError);
        }
        emitResult();
    });
}
