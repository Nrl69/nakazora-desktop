#include "dirwatch.h"

#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QHash>
#include <QSet>
#include <QTextStream>
#include <atomic>
#include <cerrno>
#include <condition_variable>
#include <dirent.h>
#include <linux/magic.h>
#include <mutex>
#include <poll.h>
#include <sys/eventfd.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/vfs.h>
#include <thread>
#include <unistd.h>

// the mount table writes space, tab, newline and backslash as \ooo
QByteArray unescapedMount(QByteArray at)
{
    for (qsizetype i = at.indexOf('\\'); i >= 0 && i + 3 < at.size(); i = at.indexOf('\\', i + 1))
        at.replace(i, 4, QByteArray(1, char(at.mid(i + 1, 3).toInt(nullptr, 8))));
    return at;
}

QByteArray mountType(const QString &path)
{
    const QByteArray p = QFile::encodeName(QDir::cleanPath(path)) + '/';
    QFile table(QStringLiteral("/proc/self/mountinfo"));
    if (!table.open(QIODevice::ReadOnly))
        return {};
    qsizetype best = -1;
    QByteArray type;
    for (const QByteArray &line : table.readAll().split('\n')) {
        const qsizetype sep = line.indexOf(" - ");
        const QList<QByteArray> f = line.left(sep).split(' ');
        if (sep < 0 || f.size() < 5)
            continue;
        QByteArray at = unescapedMount(f.at(4));
        if (!at.endsWith('/'))
            at += '/';
        if (at.size() < best || !p.startsWith(at))
            continue;
        best = at.size(); // the innermost mount, and of two at one place the later one, which hides the other
        type = line.mid(sep + 3).split(' ').first();
    }
    return type;
}

bool onShare(const QString &path)
{
    if (qEnvironmentVariableIsSet("STARFILES_SHARE")) // test aid: this folder counts as one
        return (QFile::encodeName(QDir::cleanPath(path)) + '/').startsWith(qgetenv("STARFILES_SHARE") + '/');
    const QByteArray type = mountType(path);
    return (type.startsWith("fuse") && type != "fuseblk") // fuseblk: a disk of this computer (ntfs-3g)
        || type.startsWith("nfs") || type == "cifs" || type.startsWith("smb") || type == "9p";
}

// What the thread and the DirWatch share. The thread may outlive the DirWatch: it then finds no owner to tell.
struct DirWatch::Link {
    std::mutex lock;
    std::condition_variable ended;
    DirWatch *owner = nullptr;
    bool done = false;
    std::atomic_bool stop{false};
    std::atomic_bool relist{false};
    int wake = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);

    ~Link()
    {
        if (wake >= 0)
            close(wake);
    }
    void rouse()
    {
        const uint64_t one = 1;
        if (wake >= 0 && write(wake, &one, sizeof one) < 0) {
            // the counter is full: it is awake already
        }
    }
};

DirWatch::DirWatch(QObject *parent)
    : QObject(parent)
{
}

DirWatch::~DirWatch()
{
    const std::shared_ptr<Link> link = m_link;
    stop();
    if (!link)
        return;
    // at the end of the program a thread still running could trip over what is being torn down: give it a moment
    std::unique_lock l(link->lock);
    link->ended.wait_for(l, std::chrono::milliseconds(200), [&] { return link->done; });
}

void DirWatch::open(const QString &dir)
{
    stop();
    m_dir = dir;
    m_link = std::make_shared<Link>();
    m_link->owner = this;
    std::thread([link = m_link, dir] {
        run(link, dir);
        std::lock_guard l(link->lock);
        link->done = true;
        link->ended.notify_all();
    }).detach();
}

void DirWatch::relist()
{
    if (!m_link) {
        if (!m_dir.isNull())
            open(m_dir);
        return;
    }
    m_link->relist = true;
    m_link->rouse();
}

void DirWatch::stop()
{
    if (!m_link)
        return;
    {
        std::lock_guard l(m_link->lock);
        m_link->owner = nullptr;
    }
    m_link->stop = true;
    m_link->rouse();
    m_link.reset();
}

int DirWatch::bigFolder()
{
    return qEnvironmentVariableIsSet("STARFILES_BIG_FOLDER") ? qEnvironmentVariableIntValue("STARFILES_BIG_FOLDER") : 20000;
}

bool DirWatch::isLocalDisk(const QString &path)
{
    struct statfs fs;
    if (statfs(QFile::encodeName(path).constData(), &fs) != 0)
        return false;
    switch (static_cast<unsigned long>(fs.f_type)) {
    case NFS_SUPER_MAGIC:
    case SMB_SUPER_MAGIC:
    case 0xFF534D42UL: // cifs
    case 0xFE534D42UL: // smb2
    case 0x65735546UL: // fuse (sshfs, ntfs-3g, rclone ...): changes from elsewhere are not reported
    case 0x6B414653UL: // afs
    case 0x73757245UL: // coda
    case 0x564C:       // ncp
    case 0x01021997UL: // v9fs
        return false;
    default:
        return true;
    }
}

void DirWatch::run(std::shared_ptr<Link> link, const QString &dir)
{
    // to the main thread, unless another folder was opened by the time it gets there
    const auto tell = [&link](std::function<void(DirWatch *)> what) {
        std::lock_guard l(link->lock);
        if (DirWatch *w = link->owner)
            QMetaObject::invokeMethod(w, [w, link, what = std::move(what)] {
                if (w->m_link == link)
                    what(w);
            }, Qt::QueuedConnection);
    };

    const QByteArray base = QFile::encodeName(dir) + '/';
    int fd = -1;
    QSet<QString> dotHidden; // the names listed in the folder's .hidden file
    struct timespec seen = {}; // the folder's own time when it was last read
    bool local = true;
    bool retry = false; // the last look at it failed for a moment

    const auto itemOf = [&](const QString &name, const char *path, const struct stat &st, int at) {
        FileItem i = FileItem::fromStat(dir, name, path, st, at);
        i.isHidden |= !dotHidden.isEmpty() && dotHidden.contains(name);
        return i;
    };
    const auto follow = [&] {
        if (fd >= 0)
            close(fd);
        fd = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
        const uint32_t mask = IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO | IN_CLOSE_WRITE | IN_MODIFY | IN_ATTRIB
            | IN_DELETE_SELF | IN_MOVE_SELF | IN_ONLYDIR | IN_EXCL_UNLINK;
        if (fd >= 0 && inotify_add_watch(fd, base.constData(), mask) < 0) {
            close(fd); // no watches left, or the folder can't be read (which the listing finds out)
            fd = -1;
        }
        local = isLocalDisk(dir.isEmpty() ? QStringLiteral("/") : dir);
    };
    // reads the folder; false: it is gone or closed to us, or nobody waits for it any more. Any other failure (the
    // share's connection dropped) leaves the list as it is and the look is repeated; it is told only if `asked`:
    // somebody wants to see the folder now.
    const auto list = [&](bool first, bool asked) {
        const auto fail = [&](int e) {
            if (e != ENOENT && e != ENOTDIR && e != EACCES) {
                retry = true;
                if (asked)
                    tell([e](DirWatch *w) { Q_EMIT w->failed(e); });
                return true;
            }
            tell([e](DirWatch *w) {
                w->m_link.reset();
                Q_EMIT w->failed(e);
            });
            return false;
        };
        DIR *d = opendir(base.constData());
        if (!d)
            return fail(errno);
        retry = false;
        struct stat own;
        if (fstat(dirfd(d), &own) == 0)
            seen = own.st_mtim;
        dotHidden.clear();
        if (QFile f(dir + QStringLiteral("/.hidden")); f.exists() && f.open(QIODevice::ReadOnly | QIODevice::Text)) {
            QTextStream in(&f);
            for (QString line = in.readLine(); !line.isNull(); line = in.readLine())
                if (!line.isEmpty())
                    dotHidden.insert(line);
        }
        QList<FileItem> items;
        QElapsedTimer sent;
        sent.start();
        int broken = 0; // a share that drops while it is read must not pass for a folder with fewer files
        while (!link->stop) {
            errno = 0;
            const dirent *de = readdir(d);
            if (!de) {
                broken = errno;
                break;
            }
            const char *n = de->d_name;
            if (n[0] == '.' && (!n[1] || (n[1] == '.' && !n[2])))
                continue;
            struct stat st;
            if (fstatat(dirfd(d), n, &st, AT_SYMLINK_NOFOLLOW) != 0) {
                if (local || errno == ENOENT || errno == EACCES)
                    continue; // gone since, or not ours to see (a damaged file on a disk doesn't hide the others)
                broken = errno;
                break;
            }
            items.append(itemOf(QFile::decodeName(n), n, st, dirfd(d)));
            if (first && sent.elapsed() > 150) {
                tell([items](DirWatch *w) { Q_EMIT w->part(items); });
                items.clear();
                sent.restart();
            }
        }
        closedir(d);
        if (link->stop)
            return false;
        if (broken)
            return fail(broken);
        tell([items = std::move(items), first](DirWatch *w) { Q_EMIT w->listed(items, !first); });
        return true;
    };

    follow();
    if (!list(true, true)) {
        if (fd >= 0)
            close(fd);
        return;
    }

    alignas(struct inotify_event) char buf[64 * 1024];
    // changed in this batch: the name and its bytes (a name that isn't valid UTF-8 can't be made again from its text)
    QHash<QString, QByteArray> names;
    QHash<uint32_t, QByteArray> movedFrom; // cookie -> old name, waiting for its other half
    QHash<QString, QString> renamed;     // new name -> old name
    bool overflow = false;
    QElapsedTimer first, last;
    bool collecting = false;

    // hands over what was gathered; false: the folder can't be read any more
    const auto flush = [&] {
        collecting = false;
        // a rename's old half whose new half never came: the file left the folder
        for (auto it = movedFrom.cbegin(); it != movedFrom.cend(); ++it)
            names.insert(QFile::decodeName(it.value()), it.value());
        movedFrom.clear();
        if (overflow || names.size() > kMaxBatch) {
            names.clear();
            renamed.clear();
            overflow = false;
            return list(false, false);
        }
        QList<Change> out;
        out.reserve(names.size());
        for (auto it = names.cbegin(); it != names.cend(); ++it) {
            const QString &name = it.key();
            Change c;
            c.name = name;
            c.oldName = renamed.value(name);
            const QByteArray path = base + it.value();
            struct stat st;
            c.exists = lstat(path.constData(), &st) == 0;
            if (!c.exists && errno != ENOENT && errno != ENOTDIR && errno != EACCES) {
                retry = true; // no answer is not "gone": the folder is read again in a moment
                continue;
            }
            if (c.exists)
                c.item = itemOf(name, path.constData(), st, AT_FDCWD);
            out.append(c);
        }
        names.clear();
        renamed.clear();
        if (!out.isEmpty())
            tell([out](DirWatch *w) { Q_EMIT w->changed(out); });
        return true;
    };

    while (!link->stop) {
        pollfd fds[2] = {{link->wake, POLLIN, 0}, {fd, POLLIN, 0}};
        // gathering: a batch closes 40 ms after the last change, or 100 ms after the first (a steady stream of changes
        // still gets through ten times a second)
        int timeout = -1;
        if (collecting)
            timeout = int(qMax<qint64>(0, qMin(40 - last.elapsed(), 100 - first.elapsed())));
        else if (!local || fd < 0 || retry)
            timeout = 5000;
        const int r = poll(fds, fd >= 0 ? 2 : 1, timeout);
        if (r < 0) {
            if (errno == EINTR)
                continue;
            break;
        }
        if (link->stop)
            break;
        if (r == 0) {
            if (collecting) {
                if (!flush())
                    break;
                continue;
            }
            // nothing tells of changes made elsewhere: has the folder been changed since it was read?
            if (retry && fd < 0)
                follow(); // it could not be followed either while it was out of reach
            struct stat own;
            if ((retry || stat(base.constData(), &own) != 0 || own.st_mtim.tv_sec != seen.tv_sec || own.st_mtim.tv_nsec != seen.tv_nsec) && !list(false, false))
                break;
            continue;
        }
        if (fds[0].revents & POLLIN) {
            uint64_t n;
            if (read(link->wake, &n, sizeof n) < 0) {
                // somebody else's wake-up, already taken: the flags below say what is wanted
            }
            if (link->relist.exchange(false) && !list(false, true))
                break;
        }
        if (fd < 0 || !(fds[1].revents & POLLIN))
            continue;
        bool goneAway = false;
        for (;;) {
            const ssize_t len = read(fd, buf, sizeof buf);
            if (len <= 0)
                break;
            for (char *p = buf; p < buf + len;) {
                const auto *ev = reinterpret_cast<const inotify_event *>(p);
                p += sizeof(inotify_event) + ev->len;
                if (ev->mask & IN_Q_OVERFLOW) {
                    overflow = true;
                    continue;
                }
                if (ev->mask & (IN_DELETE_SELF | IN_MOVE_SELF | IN_IGNORED)) {
                    goneAway = true;
                    continue;
                }
                if (ev->len == 0)
                    continue;
                const QByteArray raw(ev->name);
                const QString name = QFile::decodeName(raw);
                if (raw == ".hidden" || names.size() > kMaxBatch)
                    overflow = true; // which names are hidden may have changed: all are looked at again
                if (ev->mask & IN_MOVED_FROM) {
                    movedFrom.insert(ev->cookie, raw);
                    continue;
                }
                if (ev->mask & IN_MOVED_TO) {
                    if (const auto it = movedFrom.constFind(ev->cookie); it != movedFrom.constEnd()) {
                        const QString old = QFile::decodeName(it.value());
                        const QString before = renamed.take(old);
                        renamed.insert(name, before.isEmpty() ? old : before);
                        if (before.isEmpty())
                            names.remove(old); // looked at through the rename
                        // else: renamed twice in one batch, it is the first name that was listed; the one in between is gone
                        movedFrom.erase(it);
                    }
                }
                names.insert(name, raw);
            }
        }
        if (goneAway) {
            // deleted, moved away or unmounted: whatever has its place now is shown, or that there is nothing
            names.clear();
            movedFrom.clear();
            renamed.clear();
            collecting = overflow = false;
            follow();
            if (!list(false, false))
                break;
            continue;
        }
        if (names.isEmpty() && movedFrom.isEmpty() && !overflow)
            continue;
        if (!collecting) {
            collecting = true;
            first.start();
        }
        last.start();
    }
    if (fd >= 0)
        close(fd);
}
