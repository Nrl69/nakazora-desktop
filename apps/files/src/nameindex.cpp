#include "nameindex.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QCoreApplication>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QSet>
#include <QStandardPaths>

#include <algorithm>
#include <condition_variable>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <mutex>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <thread>
#include <unistd.h>
#include <vector>

// The file: a first line "SFIDX1 <built, seconds> <entries> <root>", then one block per folder: a line that starts
// with the byte 1 and holds the folder's path, then a line per entry (a folder's name ends in "/"). After all of it
// comes the same again with A-Z turned into a-z: the half that is searched. An offset found there is the same
// offset in the first half, where the names are spelled as they are.
namespace
{
constexpr char kDirMark = '\x01';
const QByteArray kMagic = QByteArrayLiteral("SFIDX1 ");

QString indexDir()
{
    return QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + QStringLiteral("/index");
}

QString fileFor(const QString &root)
{
    return indexDir() + QLatin1Char('/') + QString::fromLatin1(QCryptographicHash::hash(root.toUtf8(), QCryptographicHash::Sha1).toHex().left(16)) + QStringLiteral(".idx");
}

void foldAscii(char *p, size_t n)
{
    for (size_t i = 0; i < n; ++i)
        if (p[i] >= 'A' && p[i] <= 'Z')
            p[i] += 32;
}

// the mount table's fourth and following fields write space, tab, newline and backslash as \ooo
QByteArray unescaped(QByteArray s)
{
    for (qsizetype i = s.indexOf('\\'); i >= 0 && i + 3 < s.size(); i = s.indexOf('\\', i + 1))
        s.replace(i, 4, QByteArray(1, char(s.mid(i + 1, 3).toInt(nullptr, 8))));
    return s;
}

QSet<QByteArray> mountPoints()
{
    QSet<QByteArray> out;
    QFile table(QStringLiteral("/proc/self/mountinfo"));
    if (table.open(QIODevice::ReadOnly))
        for (const QByteArray &line : table.readAll().split('\n')) {
            const QList<QByteArray> f = line.split(' ');
            if (f.size() > 4)
                out.insert(unescaped(f.at(4)));
        }
    return out;
}

// A folder whose program marked it as a cache (bford.info/cachedir): gradle's and uv's hold tens of thousands of folders
bool markedAsCache(const QByteArray &tag)
{
    QFile f(QFile::decodeName(tag));
    return f.open(QIODevice::ReadOnly) && f.read(43) == "Signature: 8a477f597d28d172789f06886806bc55";
}

// folders that are listed but not gone into: caches, version control innards, bins, snapshots
bool skipInside(const char *name)
{
    static const char *const names[] = {".git", ".hg", ".svn", "node_modules", "__pycache__", ".cache", ".snapshots", "$RECYCLE.BIN",
                                        "System Volume Information", "lost+found", "Trash"};
    for (const char *n : names)
        if (strcmp(name, n) == 0)
            return true;
    return strncmp(name, ".Trash-", 7) == 0 || strncmp(name, ".starfiles-", 11) == 0;
}

std::mutex &buildLock()
{
    static std::mutex m;
    return m;
}

std::mutex &slowLock()
{
    static std::mutex m;
    return m;
}

const QString kHelperFlag = QStringLiteral("--index-drive");
constexpr char kScopeName[] = "starfiles-index-";

// Walks a slow drive in the helper (see ranAsHelper). For a worker thread: it waits for it.
void buildInHelper(const QString &root)
{
    const QString self = QCoreApplication::applicationFilePath();
    static std::atomic_int count{0};
    const QString unit = QLatin1String(kScopeName) + QStringLiteral("%1-%2").arg(getpid()).arg(++count);
    QProcess p;
    p.setProcessChannelMode(QProcess::ForwardedChannels);
    p.start(QStringLiteral("systemd-run"), {QStringLiteral("--user"), QStringLiteral("--scope"), QStringLiteral("--quiet"), QStringLiteral("--collect"),
                                            QStringLiteral("--unit=") + unit, QStringLiteral("-p"), QStringLiteral("MemoryAccounting=yes"),
                                            QStringLiteral("--"), self, kHelperFlag, root});
    if (p.waitForStarted() && p.waitForFinished(-1) && p.exitStatus() == QProcess::NormalExit && p.exitCode() == 0)
        return;
    // no systemd here, or it refused: the drive stays out of the search, its records would fill the memory for good
    // (tests have no systemd and tiny drives)
    if (!qEnvironmentVariableIsSet("STARFILES_INDEX_SLOW")) {
        qWarning("search index: %s was not read, systemd-run could not start the helper for it", qPrintable(root));
        return;
    }
    p.start(self, {kHelperFlag, root});
    if (!p.waitForStarted() || !p.waitForFinished(-1) || p.exitCode() != 0)
        qWarning("search index: %s could not be read", qPrintable(root));
}

// Gives back what the walk left in memory. Only ever in the scope made for it: the same request in the app's own group
// would throw out what the whole desktop has cached.
void handMemoryBack()
{
    QFile own(QStringLiteral("/proc/self/cgroup"));
    if (!own.open(QIODevice::ReadOnly))
        return;
    const QByteArray group = own.readAll().trimmed().split('\n').value(0).mid(3); // "0::/user.slice/..."
    if (!group.mid(group.lastIndexOf('/') + 1).startsWith(kScopeName)) {
        qWarning("search index: not in a scope of its own, the memory stays in use until the system needs it");
        return;
    }
    const int fd = ::open(("/sys/fs/cgroup" + group + "/memory.reclaim").constData(), O_WRONLY | O_CLOEXEC);
    static constexpr char all[] = "8G swappiness=0";
    // EAGAIN: there was less than that to give back, which is what is expected
    if (fd < 0 || (::write(fd, all, sizeof all - 1) < 0 && errno != EAGAIN))
        qWarning("search index: the memory could not be given back (%s)", strerror(errno));
    if (fd >= 0)
        ::close(fd);
}
}

QList<NameIndex::Root> NameIndex::roots()
{
    QList<Root> out;
    if (const QByteArray named = qgetenv("STARFILES_INDEX_ROOTS"); !named.isEmpty()) {
        for (const QByteArray &p : named.split(':'))
            if (!p.isEmpty())
                out.append({QDir::cleanPath(QFile::decodeName(p)), false});
        for (const QByteArray &p : qgetenv("STARFILES_INDEX_SLOW").split(':'))
            if (!p.isEmpty())
                out.append({QDir::cleanPath(QFile::decodeName(p)), true});
        return out;
    }
    static const QSet<QByteArray> fast{"btrfs", "ext4", "ext3", "ext2", "xfs", "f2fs", "bcachefs", "zfs", "jfs", "reiserfs"};
    static const QSet<QByteArray> slow{"ntfs3", "ntfs", "fuseblk", "exfat", "vfat", "msdos", "hfsplus", "udf"};
    // system corners that are mounted on their own: nothing a person looks for by name lives there
    static const char *const notThese[] = {"/boot", "/efi", "/var", "/srv", "/root", "/tmp", "/proc", "/sys", "/dev", "/snap", "/nix"};
    QSet<QPair<quint64, quint64>> seen; // the same folder mounted twice is indexed once
    QFile table(QStringLiteral("/proc/self/mountinfo"));
    if (!table.open(QIODevice::ReadOnly))
        return out;
    for (const QByteArray &line : table.readAll().split('\n')) {
        const qsizetype dash = line.indexOf(" - ");
        const QList<QByteArray> f = line.split(' ');
        if (dash < 0 || f.size() < 5)
            continue;
        const QByteArray type = line.mid(dash + 3).split(' ').value(0);
        const bool isSlow = slow.contains(type);
        if (!isSlow && !fast.contains(type))
            continue;
        const QByteArray at = unescaped(f.at(4));
        bool wanted = !(at.startsWith("/run/") && !at.startsWith("/run/media/")) && at != "/run";
        for (const char *n : notThese)
            if (at == n || at.startsWith(QByteArray(n) + '/'))
                wanted = false;
        struct stat st;
        if (!wanted || ::stat(at.constData(), &st) != 0 || seen.contains({quint64(st.st_dev), quint64(st.st_ino)}))
            continue;
        seen.insert({quint64(st.st_dev), quint64(st.st_ino)});
        out.append({QFile::decodeName(at), isSlow});
    }
    // the drive the home folder is on comes first: with more hits than are shown, the user's own files are among them;
    // slow drives last: each of their hits is looked up on the drive before it is shown
    const QString home = QDir::homePath();
    std::stable_sort(out.begin(), out.end(), [&](const Root &a, const Root &b) {
        auto holdsHome = [&](const Root &r) { return home == r.path || home.startsWith(r.path == QLatin1String("/") ? r.path : r.path + QLatin1Char('/')); };
        if (a.slow != b.slow)
            return b.slow;
        const int la = holdsHome(a) ? int(a.path.size()) : -1, lb = holdsHome(b) ? int(b.path.size()) : -1;
        return la > lb;
    });
    return out;
}

qint64 NameIndex::builtAt(const QString &root)
{
    QFile f(fileFor(root));
    if (!f.open(QIODevice::ReadOnly))
        return 0;
    const QByteArray head = f.readLine(8192);
    if (!head.startsWith(kMagic))
        return 0;
    return head.mid(kMagic.size()).split(' ').value(0).toLongLong();
}

bool NameIndex::build(const Root &root, const std::atomic_bool &cancel)
{
    const QByteArray rootPath = QFile::encodeName(root.path);
    struct stat rootSt;
    if (::stat(rootPath.constData(), &rootSt) != 0 || !QDir().mkpath(indexDir()))
        return false;
    const QString final = fileFor(root.path);
    const QByteArray tmpName = QFile::encodeName(final + QStringLiteral(".new%1").arg(qint64(getpid())));
    FILE *out = fopen(tmpName.constData(), "w+");
    if (!out)
        return false;
    // the first line's numbers are written when they are known: room is kept for them
    const QByteArray headRoom = kMagic + QByteArray(40, ' ') + rootPath + '\n';
    fwrite(headRoom.constData(), 1, size_t(headRoom.size()), out);

    const QSet<QByteArray> mounts = mountPoints();
    std::mutex lock, writeLock;
    std::condition_variable wake;
    std::vector<QByteArray> todo{rootPath};
    int busy = 0;
    std::atomic<qint64> entries{0};
    std::atomic_bool failed{false};
    auto walker = [&] {
        // the lowest priority for the processor and for the drive: whatever else runs goes first
        setpriority(PRIO_PROCESS, id_t(syscall(SYS_gettid)), 19);
        syscall(SYS_ioprio_set, 1 /* this thread */, 0, (3 /* idle */ << 13));
        std::vector<QByteArray> found;
        QByteArray block;
        for (;;) {
            QByteArray dir;
            {
                std::unique_lock l(lock);
                wake.wait(l, [&] { return !todo.empty() || busy == 0 || cancel.load(); });
                if (todo.empty() || cancel.load())
                    break;
                dir = std::move(todo.back());
                todo.pop_back();
                ++busy;
            }
            found.clear();
            if (DIR *d = opendir(dir.constData())) {
                block.clear();
                block += kDirMark;
                block += dir;
                block += '\n';
                QByteArray path = dir;
                if (!path.endsWith('/'))
                    path += '/';
                const qsizetype stem = path.size();
                qint64 n = 0;
                bool cache = false;
                while (const dirent *de = readdir(d)) {
                    if (cancel.load())
                        break;
                    const char *nm = de->d_name;
                    if (nm[0] == '.' && (!nm[1] || (nm[1] == '.' && !nm[2])))
                        continue;
                    if (nm[0] == kDirMark || strchr(nm, '\n')) // can't be written as a line (and nobody names a file so)
                        continue;
                    unsigned char type = de->d_type;
                    path.truncate(stem);
                    path += nm;
                    if (type == DT_UNKNOWN) { // file systems that don't say (rare): ask
                        struct stat lst;
                        if (::lstat(path.constData(), &lst) != 0)
                            continue;
                        type = S_ISDIR(lst.st_mode) ? DT_DIR : DT_REG;
                    }
                    block += nm;
                    if (type == DT_DIR)
                        block += '/';
                    block += '\n';
                    ++n;
                    if (strcmp(nm, "CACHEDIR.TAG") == 0)
                        cache = markedAsCache(path);
                    if (type != DT_DIR || skipInside(nm) || mounts.contains(path))
                        continue;
                    // never onto another drive or into a snapshot (a btrfs subvolume has a device number of its own)
                    struct stat st;
                    if (::stat(path.constData(), &st) == 0 && st.st_dev == rootSt.st_dev)
                        found.push_back(path);
                }
                closedir(d);
                if (cache)
                    found.clear();
                if (n > 0) {
                    std::lock_guard w(writeLock);
                    if (fwrite(block.constData(), 1, size_t(block.size()), out) != size_t(block.size()))
                        failed.store(true);
                    entries += n;
                }
            }
            {
                std::lock_guard l(lock);
                for (QByteArray &f : found)
                    todo.push_back(std::move(f));
                --busy;
            }
            wake.notify_all();
        }
        wake.notify_all();
    };
    // side by side where the drive answers many at once; one reader where it has one head to move
    const int walkers = root.slow ? 1 : qBound(1, int(std::thread::hardware_concurrency()), 6);
    std::vector<std::thread> threads;
    for (int i = 0; i < walkers; ++i)
        threads.emplace_back(walker);
    for (std::thread &t : threads)
        t.join();

    bool ok = !cancel.load() && !failed.load();
    if (ok) {
        // the first line, then the second half: everything once more with A-Z as a-z
        QByteArray numbers = QByteArray::number(QDateTime::currentSecsSinceEpoch()) + ' ' + QByteArray::number(entries.load());
        numbers = numbers.leftJustified(40, ' ', true);
        const long half = ftell(out);
        ok = half > 0 && fseek(out, long(kMagic.size()), SEEK_SET) == 0 && fwrite(numbers.constData(), 1, 40, out) == 40;
        std::vector<char> buf(1 << 20);
        for (long at = 0; ok && at < half;) {
            const size_t want = size_t(qMin<long>(long(buf.size()), half - at));
            ok = fseek(out, at, SEEK_SET) == 0 && fread(buf.data(), 1, want, out) == want;
            foldAscii(buf.data(), want);
            ok = ok && fseek(out, 0, SEEK_END) == 0 && fwrite(buf.data(), 1, want, out) == want;
            at += long(want);
        }
        ok = ok && fflush(out) == 0;
    }
    fclose(out);
    // swapped in whole: a search that has the old file open keeps reading the old one
    if (!ok || std::rename(tmpName.constData(), QFile::encodeName(final).constData()) != 0) {
        ::unlink(tmpName.constData());
        return false;
    }
    return true;
}

void NameIndex::refresh(int maxAgeSecs, bool slowToo, const std::atomic_bool &cancel)
{
    const QList<Root> all = roots();
    auto old = [](const Root &r, int secs) {
        const qint64 built = builtAt(r.path);
        return built == 0 || QDateTime::currentSecsSinceEpoch() - built > secs;
    };
    {
        // one build at a time: a second window that asks waits, then finds the index fresh
        std::lock_guard l(buildLock());
        for (const Root &r : all) {
            if (cancel.load())
                return;
            if (!r.slow && old(r, maxAgeSecs))
                build(r, cancel);
        }
    }
    if (!slowToo)
        return;
    std::lock_guard l(slowLock());
    for (const Root &r : all) {
        if (cancel.load())
            return;
        if (r.slow && old(r, 86400)) // once a day at most
            buildInHelper(r.path);
    }
}

bool NameIndex::ranAsHelper(int argc, char **argv, int *exitCode)
{
    if (argc != 3 || kHelperFlag != QLatin1String(argv[1]))
        return false;
    // A big disk takes many minutes, and the helper outlives the window that started it: a second one leaves it to the
    // first. What an interrupted one left behind goes.
    const QString root = QFile::decodeName(argv[2]);
    *exitCode = 0;
    QDir().mkpath(indexDir());
    const int lock = ::open(QFile::encodeName(fileFor(root) + QStringLiteral(".lock")).constData(), O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (lock < 0 || ::flock(lock, LOCK_EX | LOCK_NB) != 0)
        return true;
    const QString half = QFileInfo(fileFor(root)).fileName() + QStringLiteral(".new*");
    for (const QString &f : QDir(indexDir()).entryList({half}, QDir::Files))
        QFile::remove(indexDir() + QLatin1Char('/') + f);
    // test aid: the walk of a slow drive lasts as long as this file is there
    const QByteArray hold = qgetenv("STARFILES_INDEX_HOLD");
    while (!hold.isEmpty() && ::access(hold.constData(), F_OK) == 0)
        ::usleep(20000);
    const std::atomic_bool never{false};
    *exitCode = build({root, true}, never) ? 0 : 1;
    handMemoryBack();
    return true;
}

bool NameIndex::ready(bool slowToo)
{
    for (const Root &r : roots())
        if ((!r.slow || slowToo) && builtAt(r.path) == 0)
            return false;
    return true;
}

int NameIndex::search(const QString &needle, bool hidden, int limit, const std::atomic_bool &cancel,
                      const std::function<void(const QByteArray &path)> &found, bool *more)
{
    // A-Z match in either case. Other letters that have two cases (é, ж, ...) are tried as typed, all small and all
    // capital: the index folds only A-Z, so that every byte stays where it is.
    QList<QByteArray> needles;
    for (const QString &form : {needle, needle.toLower(), needle.toUpper()}) {
        QByteArray n = form.toUtf8();
        foldAscii(n.data(), size_t(n.size()));
        if (!n.isEmpty() && !n.contains('\n') && !n.contains('/') && !needles.contains(n))
            needles << n;
    }
    int count = 0;
    QList<Root> all; // the drives that have an index: only they take part in sharing out the limit
    for (const Root &r : roots())
        if (builtAt(r.path) > 0)
            all.append(r);
    for (qsizetype ri = 0; ri < all.size(); ++ri) {
        const Root &r = all.at(ri);
        if (needles.isEmpty() || count >= limit || cancel.load())
            break;
        // this drive's share: what is left, split among the drives still to come (what one doesn't use, the next may)
        const int share = count + qMax(1, (limit - count) / int(all.size() - ri));
        const QByteArray rootPath = QFile::encodeName(r.path);
        const int fd = ::open(QFile::encodeName(fileFor(r.path)).constData(), O_RDONLY | O_CLOEXEC);
        if (fd < 0)
            continue;
        struct stat st;
        const bool sized = ::fstat(fd, &st) == 0 && st.st_size > 0 && st.st_size % 2 == 0;
        void *map = sized ? ::mmap(nullptr, size_t(st.st_size), PROT_READ, MAP_PRIVATE, fd, 0) : MAP_FAILED;
        ::close(fd);
        if (map == MAP_FAILED)
            continue;
        const char *names = static_cast<const char *>(map);
        const size_t half = size_t(st.st_size) / 2;
        const char *fold = names + half;
        const char *firstEnd = static_cast<const char *>(memchr(names, '\n', half));
        QSet<size_t> given; // an entry found by two spellings of the needle is given once
        for (const QByteArray &n : std::as_const(needles)) {
            size_t at = firstEnd && memcmp(names, kMagic.constData(), size_t(kMagic.size())) == 0 ? size_t(firstEnd - names) + 1 : half;
            while (at < half && !cancel.load()) {
                if (count >= share) { // there may be more here than this drive's share
                    if (more && memmem(fold + at, half - at, n.constData(), size_t(n.size())))
                        *more = true;
                    break;
                }
                const char *hit = static_cast<const char *>(memmem(fold + at, half - at, n.constData(), size_t(n.size())));
                if (!hit)
                    break;
                const size_t pos = size_t(hit - fold);
                const char *before = static_cast<const char *>(memrchr(names, '\n', pos));
                const size_t start = before ? size_t(before - names) + 1 : 0;
                const char *after = static_cast<const char *>(memchr(names + pos, '\n', half - pos));
                const size_t end = after ? size_t(after - names) : half;
                at = end + 1;
                if (names[start] == kDirMark || given.contains(start))
                    continue; // found in a folder's path: its own line, in the folder above, is the entry
                // the folder: the nearest line before that starts with the mark
                size_t mark = start;
                const char *m = nullptr;
                while (mark > 0 && (m = static_cast<const char *>(memrchr(names, kDirMark, mark))) != nullptr) {
                    mark = size_t(m - names);
                    if (mark == 0 || names[mark - 1] == '\n')
                        break;
                    m = nullptr;
                }
                if (!m)
                    continue;
                const char *dirEnd = static_cast<const char *>(memchr(m, '\n', half - mark));
                const size_t nameEnd = end > start && names[end - 1] == '/' ? end - 1 : end;
                if (!dirEnd || pos + size_t(n.size()) > nameEnd) // the match took in the "/" that marks a folder
                    continue;
                QByteArray path(m + 1, dirEnd - (m + 1));
                // hidden is what starts with a dot below the drive's own folder (the way to that one doesn't count)
                if (!hidden && (names[start] == '.' || path.mid(rootPath.size()).contains("/.")))
                    continue;
                if (!path.endsWith('/'))
                    path += '/';
                path.append(names + start, qsizetype(nameEnd - start));
                given.insert(start);
                ++count;
                found(path);
            }
        }
        ::munmap(map, size_t(st.st_size));
    }
    return count;
}
