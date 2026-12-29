#include "trashbin.h"
#include "dirwatch.h"
#include "filejob.h"

#include <KConfig>
#include <KConfigGroup>
#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QHash>
#include <QPointer>
#include <QRandomGenerator>
#include <QSet>
#include <QStandardPaths>
#include <kdirnotify.h>

#include <algorithm>
#include <cstring>
#include <functional>
#include <fcntl.h>
#include <mutex>
#include <optional>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

using namespace Disk;

namespace
{
constexpr char kInfo[] = ".trashinfo";

QString tr(const char *text) { return QCoreApplication::translate("BinJob", text); }

QByteArray unescaped(QByteArray s) // the mount table writes space, tab, newline and backslash as \ooo
{
    for (qsizetype i = s.indexOf('\\'); i >= 0 && i + 3 < s.size(); i = s.indexOf('\\', i + 1))
        s.replace(i, 4, QByteArray(1, char(s.mid(i + 1, 3).toInt(nullptr, 8))));
    return s;
}

struct Mount {
    QByteArray at;
    bool real = true;     // a drive, not memory or one of the kernel's own
    bool network = false;
};

// in the order of the table: of two at the same place the later one is what is seen there
QList<Mount> mounts()
{
    static const QSet<QByteArray> none{"proc", "sysfs", "devtmpfs", "devpts", "tmpfs", "ramfs", "cgroup", "cgroup2", "pstore", "efivarfs", "securityfs",
                                       "debugfs", "tracefs", "configfs", "fusectl", "bpf", "mqueue", "hugetlbfs", "autofs", "binfmt_misc", "nsfs", "squashfs",
                                       "erofs", "overlay", "rpc_pipefs", "iso9660", "fuse.portal", "fuse.gvfsd-fuse", "fuse.snapfuse"};
    static const QSet<QByteArray> far{"nfs", "nfs4", "cifs", "smb3", "smbfs", "ncpfs", "afs", "ceph", "9p", "glusterfs", "fuse"};
    QList<Mount> out;
    QFile table(QStringLiteral("/proc/self/mountinfo"));
    if (table.open(QIODevice::ReadOnly))
        for (const QByteArray &line : table.readAll().split('\n')) {
            const qsizetype dash = line.indexOf(" - ");
            const QList<QByteArray> f = line.split(' ');
            if (dash < 0 || f.size() < 5)
                continue;
            const QByteArray type = line.mid(dash + 3).split(' ').value(0);
            out.append({unescaped(f.at(4)), !none.contains(type), far.contains(type) || type.startsWith("fuse.")});
        }
    if (qEnvironmentVariableIsSet("STARFILES_BINS_ONLY")) {
        const QList<QByteArray> only = qgetenv("STARFILES_BINS_ONLY").split(':');
        for (Mount &m : out)
            m.real = m.real && only.contains(m.at);
    }
    for (const QByteArray &p : qgetenv("STARFILES_BINS_NETWORK").split(':'))
        for (Mount &m : out)
            if (m.at == p)
                m.network = true;
    return out;
}

QString homeBin() { return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/Trash"); }

bool ownFolder(const QByteArray &path)
{
    struct stat st;
    return ::lstat(path.constData(), &st) == 0 && S_ISDIR(st.st_mode) && st.st_uid == ::getuid();
}

// the bin of a drive: .Trash/<user> where the administrator made a .Trash for everybody (which must be sticky and no
// link, says the specification), else .Trash-<user>
QString binAt(const QByteArray &top)
{
    const QByteArray stem = top == "/" ? QByteArray() : top;
    struct stat st;
    const QByteArray shared = stem + "/.Trash";
    if (::lstat(shared.constData(), &st) == 0 && S_ISDIR(st.st_mode) && (st.st_mode & S_ISVTX)) {
        const QByteArray mine = shared + '/' + QByteArray::number(::getuid());
        if (ownFolder(mine) || (::mkdir(mine.constData(), 0700) == 0 && ownFolder(mine)))
            return QFile::decodeName(mine);
    }
    return QFile::decodeName(stem + "/.Trash-" + QByteArray::number(::getuid()));
}

std::mutex dirsLock;
QHash<quint64, QString> binDirs; // of the bins looked at so far, by the number in their items' addresses

TrashBin::Bin noted(const TrashBin::Bin &bin)
{
    std::lock_guard l(dirsLock);
    binDirs.insert(bin.id, bin.dir);
    return bin;
}

TrashBin::Bin binOf(const Mount &m)
{
    return noted({binAt(m.at), QFile::decodeName(m.at), mountId(AT_FDCWD, m.at.constData(), 0), m.network});
}

// the bin's two folders, opened: what is done to its items goes through these, so it can't end up anywhere else
struct Opened {
    Fd files, info;
    explicit operator bool() const { return files && info; }
};

Opened openBin(const TrashBin::Bin &bin, bool make = false)
{
    Opened o;
    const QByteArray dir = QFile::encodeName(bin.dir);
    const bool home = bin.top.isEmpty();
    if (make) {
        if (home)
            QDir().mkpath(QFileInfo(bin.dir).absolutePath());
        ::mkdir(dir.constData(), 0700);
    }
    if (!home && !ownFolder(dir))
        return o;
    const Fd at(::open(dir.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | (home ? 0 : O_NOFOLLOW)));
    if (!at)
        return o;
    for (auto [name, fd] : {std::pair{"files", &o.files}, std::pair{"info", &o.info}}) {
        if (make)
            ::mkdirat(at.fd, name, 0700);
        *fd = Fd(::openat(at.fd, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW));
    }
    return o;
}

// what the last listings said (shared with the views' copies): each bin's, and the last folder's that was looked into
std::mutex listedLock;
QHash<QString, QList<FileItem>> lastListed;

QList<FileItem> remember(const QString &what, const QList<FileItem> &items)
{
    std::lock_guard l(listedLock);
    lastListed.insert(what, items);
    return items;
}

struct Note {
    QString origin;
    QString deleted;
};

// what is in info/<name>.trashinfo
QByteArray noteText(const Opened &o, const QByteArray &name)
{
    const Fd fd(::openat(o.info.fd, (name + kInfo).constData(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK));
    if (!fd)
        return {};
    QByteArray text(64 * 1024, Qt::Uninitialized);
    text.truncate(qMax<ssize_t>(0, ::read(fd.fd, text.data(), size_t(text.size()))));
    return text;
}

// what that says; nothing when it isn't one
std::optional<Note> readNote(const Opened &o, const TrashBin::Bin &bin, const QByteArray &name)
{
    Note note;
    bool path = false;
    for (const QByteArray &line : noteText(o, name).split('\n')) {
        if (!path && line.startsWith("Path=")) {
            QString p = QFile::decodeName(QByteArray::fromPercentEncoding(line.mid(5).trimmed()));
            path = !p.isEmpty();
            if (!p.startsWith(QLatin1Char('/')))
                p = (bin.top == QLatin1String("/") ? QString() : bin.top) + QLatin1Char('/') + p;
            note.origin = QDir::cleanPath(p);
        } else if (note.deleted.isEmpty() && line.startsWith("DeletionDate=")) {
            note.deleted = QString::fromLatin1(line.mid(13).trimmed());
        }
    }
    return path ? std::optional(note) : std::nullopt;
}

QUrl urlOf(quint64 id, const QString &inside)
{
    QUrl u;
    u.setScheme(QStringLiteral("trash"));
    u.setPath(QLatin1Char('/') + QString::number(id) + QLatin1Char('-') + inside);
    return u;
}

// trash:/<id>-<name>/<rest>, taken apart and checked: `name` is an item of that bin, `rest` a way down inside it
struct Item {
    TrashBin::Bin bin;
    QByteArray name;
    QByteArray rest;
};

std::optional<Item> itemOf(const QUrl &url)
{
    if (url.scheme() != QLatin1String("trash"))
        return {};
    const QString path = QDir::cleanPath(url.path());
    const qsizetype dash = path.indexOf(QLatin1Char('-'));
    bool ok = false;
    const quint64 id = dash > 1 ? path.mid(1, dash - 1).toULongLong(&ok) : 0;
    if (!ok)
        return {};
    Item item;
    const QString inside = path.mid(dash + 1);
    item.name = QFile::encodeName(inside.section(QLatin1Char('/'), 0, 0));
    item.rest = QFile::encodeName(inside.section(QLatin1Char('/'), 1));
    if (!plainName(item.name))
        return {};
    if (id == 0) {
        item.bin = {homeBin(), QString(), 0, false};
        return item;
    }
    for (const Mount &m : mounts())
        if (m.real && mountId(AT_FDCWD, m.at.constData(), 0) == id) {
            item.bin = binOf(m);
            return item;
        }
    return {};
}

// the folder an item is in, opened without following a single link on the way (a link in a binned folder may lead anywhere)
Fd folderOf(const Opened &o, const Item &item, QByteArray *leaf)
{
    QList<QByteArray> way{item.name};
    if (!item.rest.isEmpty())
        way += item.rest.split('/');
    *leaf = way.takeLast();
    Fd at(::fcntl(o.files.fd, F_DUPFD_CLOEXEC, 0));
    for (const QByteArray &part : std::as_const(way)) {
        if (!at || !plainName(part))
            return {};
        at = Fd(::openat(at.fd, part.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW));
    }
    if (!plainName(*leaf))
        return {};
    return at;
}

// how the shown item reads: a link in the bin is only a link, what it points to isn't looked at
FileItem shown(const struct stat &st, const QString &as, const QUrl &url, const QString &localPath, const Note &note)
{
    auto *more = new FileItem::Remote;
    more->url = url;
    more->localPath = localPath;
    more->origin = note.origin;
    more->deleted = note.deleted;
    FileItem i;
    i.remote = more;
    i.name = as;
    i.isDir = S_ISDIR(st.st_mode);
    i.isLink = S_ISLNK(st.st_mode);
    i.size = qint64(st.st_size);
    i.mtime = qint64(st.st_mtim.tv_sec) * 1000;
    i.hasTime = true;
    return i;
}

// "photo.jpg", "photo (1).jpg", ...
QByteArray numbered(const QByteArray &name, int n)
{
    if (n == 0)
        return name;
    // a name used many times over: numbers are no longer tried one after the other
    const quint64 number = n < 50 ? quint64(n) : QRandomGenerator::global()->generate64() >> 1;
    const qsizetype dot = name.lastIndexOf('.');
    const QByteArray mark = " (" + QByteArray::number(number) + ')';
    return dot > 0 ? name.left(dot) + mark + name.mid(dot) : name + mark;
}

// room for the number and for ".trashinfo" within the 255 a name may have, cut between two letters
QByteArray shortened(const QByteArray &name)
{
    const qsizetype dot = name.lastIndexOf('.');
    const QByteArray end = dot > 0 && name.size() - dot <= 20 ? name.mid(dot) : QByteArray();
    qsizetype keep = 200 - end.size();
    while (keep > 0 && (uchar(name.at(keep)) & 0xc0) == 0x80)
        --keep;
    return name.left(keep) + end;
}

QString noBin() { return tr("this place has no recycle bin; Shift+Delete deletes it for good"); }

QString why(int e)
{
    switch (e) {
    case EACCES:
    case EPERM: return tr("you don't have permission to");
    case EROFS: return tr("the drive is read-only");
    case ENOSPC:
    case EDQUOT: return tr("the drive is full");
    case EBUSY: return tr("it is in use, or a drive is mounted there");
    case EINVAL: return tr("the bin itself is inside it");
    default: return QString::fromLocal8Bit(strerror(e));
    }
}
}

QList<TrashBin::Bin> TrashBin::bins()
{
    QList<Bin> out{{homeBin(), QString(), 0, false}};
    QSet<quint64> seen;
    const QList<Mount> all = mounts();
    for (auto m = all.crbegin(); m != all.crend(); ++m) { // from the end: what is mounted over something else counts
        if (!m->real)
            continue;
        // a network drive's own folders are only looked at by the thread that lists it
        Bin b = m->network ? Bin{QFile::decodeName(m->at) + QStringLiteral("/.Trash-%1").arg(::getuid()), QFile::decodeName(m->at), mountId(AT_FDCWD, m->at.constData(), 0), true} : binOf(*m);
        if (m->network)
            noted(b);
        if (seen.contains(b.id))
            continue;
        seen.insert(b.id);
        out.append(b);
    }
    // network drives last: one that doesn't answer keeps nothing else waiting
    std::stable_partition(out.begin(), out.end(), [](const Bin &b) { return !b.network; });
    return out;
}

QList<FileItem> TrashBin::list(const Bin &bin)
{
    // (STARFILES_BINS_HOLD: test aid, a network drive answers when this file is gone)
    if (const QByteArray hold = qgetenv("STARFILES_BINS_HOLD"); bin.network && !hold.isEmpty())
        while (::access(hold.constData(), F_OK) == 0)
            ::usleep(20000);
    QList<FileItem> out;
    const Opened o = openBin(bin);
    if (!o)
        return remember(bin.dir, out);
    for (const QByteArray &note : namesIn(o.info.fd)) {
        if (!note.endsWith(kInfo))
            continue;
        const QByteArray name = note.chopped(qsizetype(sizeof kInfo) - 1);
        struct stat st;
        if (!plainName(name) || ::fstatat(o.files.fd, name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0)
            continue; // a note without an item: being binned or restored right now, or left over
        const auto n = readNote(o, bin, name);
        if (!n)
            continue;
        const QString inBin = QFile::decodeName(name);
        out.append(shown(st, n->origin.section(QLatin1Char('/'), -1), urlOf(bin.id, inBin), bin.dir + QStringLiteral("/files/") + inBin, *n));
    }
    return remember(bin.dir, out);
}

QList<FileItem> TrashBin::listFolder(const QUrl &folder, QString *error)
{
    QList<FileItem> out;
    const auto item = itemOf(folder);
    const Opened o = item ? openBin(item->bin) : Opened();
    QByteArray leaf;
    const Fd parent = o ? folderOf(o, *item, &leaf) : Fd();
    const Fd dir(parent ? ::openat(parent.fd, leaf.constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW) : -1);
    if (!dir) {
        *error = tr("This folder is no longer in the recycle bin.");
        return out;
    }
    const Note top = readNote(o, item->bin, item->name).value_or(Note());
    const QString rest = item->rest.isEmpty() ? QString() : QLatin1Char('/') + QFile::decodeName(item->rest);
    const QString inBin = QFile::decodeName(item->name) + rest;
    for (const QByteArray &name : namesIn(dir.fd)) {
        struct stat st;
        if (::fstatat(dir.fd, name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0)
            continue;
        const QString n = QFile::decodeName(name);
        const QString inside = inBin + QLatin1Char('/') + n;
        FileItem i = shown(st, n, urlOf(item->bin.id, inside), item->bin.dir + QStringLiteral("/files/") + inside, {top.origin + rest + QLatin1Char('/') + n, top.deleted});
        i.isHidden = n.size() > 1 && n.startsWith(QLatin1Char('.'));
        out.append(i);
    }
    return remember(QStringLiteral("folder"), out);
}

bool TrashBin::hasItems(const Bin &bin)
{
    const Opened o = openBin(bin);
    if (!o)
        return false;
    const std::vector<QByteArray> notes = namesIn(o.info.fd);
    return std::any_of(notes.cbegin(), notes.cend(), [&o](const QByteArray &note) {
        struct stat st;
        return note.endsWith(kInfo) && ::fstatat(o.files.fd, note.chopped(qsizetype(sizeof kInfo) - 1).constData(), &st, AT_SYMLINK_NOFOLLOW) == 0;
    });
}

std::optional<TrashBin::Place> TrashBin::find(const QUrl &url)
{
    const auto item = itemOf(url);
    const Opened o = item ? openBin(item->bin) : Opened();
    QByteArray leaf;
    const Fd at = o ? folderOf(o, *item, &leaf) : Fd();
    struct stat st;
    if (!at || ::fstatat(at.fd, leaf.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0)
        return {};
    Place place{item->bin.dir + QStringLiteral("/files/") + QFile::decodeName(item->rest.isEmpty() ? item->name : item->name + '/' + item->rest), QFile::decodeName(leaf)};
    if (item->rest.isEmpty())
        if (const auto note = readNote(o, item->bin, item->name))
            place.name = note->origin.section(QLatin1Char('/'), -1);
    return place;
}

QString TrashBin::pathOf(const QUrl &url)
{
    const QString path = url.scheme() == QLatin1String("trash") ? QDir::cleanPath(url.path()) : QString();
    const qsizetype dash = path.indexOf(QLatin1Char('-'));
    bool ok = false;
    const quint64 id = dash > 1 ? path.mid(1, dash - 1).toULongLong(&ok) : 0;
    if (!ok)
        return {};
    std::lock_guard l(dirsLock);
    const QString dir = id == 0 ? homeBin() : binDirs.value(id);
    return dir.isEmpty() ? QString() : dir + QStringLiteral("/files/") + path.mid(dash + 1);
}

QUrl TrashBin::addressOf(const QString &path)
{
    const auto inside = [&path](const QString &dir) {
        const QString files = dir + QStringLiteral("/files/");
        return path.startsWith(files) ? path.mid(files.size()) : QString();
    };
    if (const QString in = inside(homeBin()); !in.isEmpty())
        return urlOf(0, in);
    std::lock_guard l(dirsLock);
    for (auto it = binDirs.cbegin(); it != binDirs.cend(); ++it)
        if (const QString in = inside(it.value()); !in.isEmpty())
            return urlOf(it.key(), in);
    return {};
}

std::optional<FileItem> TrashBin::known(const QUrl &url)
{
    if (url.isEmpty())
        return {};
    std::lock_guard l(listedLock);
    for (const QList<FileItem> &items : std::as_const(lastListed))
        for (const FileItem &i : items)
            if (i.remote->url == url)
                return i;
    return {};
}

struct BinJob::State {
    Kind kind;
    QList<Step> steps;
    std::atomic_bool cancel{false};
    std::function<void(qulonglong)> progress;
    // filled by the thread, read when the job has ended
    QList<Step> done;
    QList<Step> elsewhere;
    QList<QUrl> gone; // no longer in the bin
    QStringList problems;
    int failures = 0;

    void problem(const QString &path, const QString &reason)
    {
        ++failures;
        if (problems.size() < 5)
            problems.append(tr("“%1”: %2").arg(path.section(QLatin1Char('/'), -1), reason));
    }
    void throwAll();
    void throwOne(const QString &path, const TrashBin::Bin &bin);
    void restoreAll();
    void eraseAll();
    void emptyAll();
    void noteForDesktops() const;
};

// what KDE's desktop and other programs show the bin's icon by
void BinJob::State::noteForDesktops() const
{
    bool full = kind == Throw && !done.isEmpty();
    if (!full)
        for (const TrashBin::Bin &b : TrashBin::bins())
            if (!b.network && !full)
                if (const Opened o = openBin(b))
                    full = !namesIn(o.info.fd).empty();
    KConfig rc(QStringLiteral("trashrc"), KConfig::SimpleConfig);
    KConfigGroup group(&rc, QStringLiteral("Status"));
    if (group.readEntry("Empty", true) == full) {
        group.writeEntry("Empty", !full);
        rc.syncNow();
    }
}

void BinJob::State::throwAll()
{
    const QList<Mount> all = mounts();
    struct stat home;
    const TrashBin::Bin homeOne{homeBin(), QString(), 0, false};
    const bool homeKnown = bool(openBin(homeOne, true)) && ::stat(QFile::encodeName(homeOne.dir).constData(), &home) == 0;
    QHash<QString, std::optional<TrashBin::Bin>> byFolder; // most of the items come from one folder
    QList<QPair<QString, TrashBin::Bin>> plan;
    for (const Step &s : std::as_const(steps)) {
        const QFileInfo at(QDir::cleanPath(s.path));
        const QString given = at.path();
        if (!byFolder.contains(given)) {
            std::optional<TrashBin::Bin> bin;
            const QByteArray folder = QFile::encodeName(QFileInfo(given).canonicalFilePath());
            const Mount *on = nullptr;
            for (const Mount &m : all)
                if ((folder == m.at || folder.startsWith(m.at == "/" ? m.at : m.at + '/')) && (!on || m.at.size() >= on->at.size()))
                    on = &m;
            struct stat st;
            if (!folder.isEmpty() && ::stat(folder.constData(), &st) == 0) {
                if (homeKnown && st.st_dev == home.st_dev)
                    bin = homeOne;
                else if (on && on->real)
                    if (const TrashBin::Bin b = binOf(*on); openBin(b, true))
                        bin = b;
            }
            byFolder.insert(given, bin);
        }
        const auto &bin = byFolder[given];
        if (!bin) { // memory-backed folders, and drives whose top folder isn't the user's
            problem(s.path, noBin());
            continue;
        }
        plan.append({QDir::cleanPath(s.path), *bin});
    }
    qulonglong n = 0;
    for (const auto &[path, bin] : std::as_const(plan)) {
        if (cancel.load())
            return;
        throwOne(path, bin);
        progress(++n);
    }
}

void BinJob::State::throwOne(const QString &path, const TrashBin::Bin &bin)
{
    const QString folder = QFileInfo(QFileInfo(path).path()).canonicalFilePath();
    const QByteArray leaf = QFile::encodeName(QFileInfo(path).fileName());
    const QString real = (folder == QLatin1String("/") ? QString() : folder) + QLatin1Char('/') + QFile::decodeName(leaf);
    const QString binDir = QFileInfo(bin.dir).canonicalFilePath();
    if (!plainName(leaf))
        return problem(path, tr("this can't be put in the bin"));
    if (real == binDir || real.startsWith(binDir + QLatin1Char('/')))
        return problem(path, tr("it is in the recycle bin already"));
    const Opened o = openBin(bin);
    const Fd from(::open(QFile::encodeName(folder).constData(), O_RDONLY | O_DIRECTORY | O_CLOEXEC));
    struct stat st;
    if (!o || !from || ::fstatat(from.fd, leaf.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0)
        return problem(path, why(errno));

    // the home bin notes the way that was gone (which may lead through a link), a drive's own bin where on the drive it was
    QString noted = path;
    if (!bin.top.isEmpty()) {
        const QString top = QFileInfo(bin.top).canonicalFilePath();
        noted = real.mid(top == QLatin1String("/") ? 1 : top.size() + 1);
    }
    const QByteArray text = "[Trash Info]\nPath=" + QFile::encodeName(noted).toPercentEncoding("/") + "\nDeletionDate="
        + QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-ddThh:mm:ss")).toLatin1() + '\n';
    QByteArray base = leaf;
    for (int n = 0; n < 1000; ++n) {
        const QByteArray name = numbered(base, n);
        // the note comes first, and only if nobody has that name: two programs can't pick the same one
        const Fd note(::openat(o.info.fd, (name + kInfo).constData(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600));
        if (!note) {
            if (errno == EEXIST)
                continue;
            if (errno == ENAMETOOLONG && base.size() > 200) {
                base = shortened(base);
                continue;
            }
            return problem(path, why(errno));
        }
        int e = ::write(note.fd, text.constData(), size_t(text.size())) == text.size() ? 0 : errno ? errno : ENOSPC;
        if (e == 0)
            e = moveTo(from.fd, leaf, o.files.fd, name);
        if (e == 0) {
            done.append({path, urlOf(bin.id, QFile::decodeName(name)), text});
            return;
        }
        ::unlinkat(o.info.fd, (name + kInfo).constData(), 0);
        if (e == EEXIST || e == ENOTEMPTY)
            continue; // an item without a note has the name
        if (e == EXDEV) // the same drive by its number, but mounted a second time: it can't be moved across
            return problem(path, noBin());
        return problem(path, why(e));
    }
    problem(path, tr("the bin has too many items with this name"));
}

void BinJob::State::restoreAll()
{
    qulonglong n = 0;
    for (const Step &s : std::as_const(steps)) {
        if (cancel.load())
            return;
        progress(n++);
        const auto item = itemOf(s.inBin);
        const Opened o = item ? openBin(item->bin) : Opened();
        QByteArray leaf;
        const Fd from = o ? folderOf(o, *item, &leaf) : Fd();
        struct stat st;
        if (!from || ::fstatat(from.fd, leaf.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0 || (!s.note.isEmpty() && noteText(o, item->name) != s.note)) {
            problem(s.path.isEmpty() ? s.inBin.path() : s.path, tr("it is no longer in the bin"));
            continue;
        }
        QString to = s.path;
        if (to.isEmpty()) {
            const auto note = readNote(o, item->bin, item->name);
            if (!note) {
                problem(s.inBin.path(), tr("where it came from isn't known; drag it to where you want it"));
                continue;
            }
            to = note->origin + (item->rest.isEmpty() ? QString() : QLatin1Char('/') + QFile::decodeName(item->rest));
        }
        const QFileInfo target(to);
        // the folder it was in may be gone too
        if (!QDir().mkpath(target.path())) {
            problem(to, tr("its folder %1 can't be made again").arg(target.path()));
            continue;
        }
        const int e = moveTo(from.fd, leaf, AT_FDCWD, QFile::encodeName(to));
        if (e == 0) {
            if (item->rest.isEmpty())
                ::unlinkat(o.info.fd, (item->name + kInfo).constData(), 0);
            done.append({to, s.inBin});
            gone.append(s.inBin);
        } else if (e == EXDEV) {
            elsewhere.append({to, s.inBin});
        } else if (e == EEXIST || e == ENOTEMPTY) {
            problem(to, tr("something with this name is there now; it stays in the bin"));
        } else {
            problem(to, why(e));
        }
    }
}

void BinJob::State::eraseAll()
{
    qulonglong n = 0;
    for (const Step &s : std::as_const(steps)) {
        if (cancel.load())
            return;
        progress(n++);
        const auto item = itemOf(s.inBin);
        const Opened o = item ? openBin(item->bin) : Opened();
        QByteArray leaf;
        const Fd at = o ? folderOf(o, *item, &leaf) : Fd();
        if (!at) {
            problem(s.inBin.path(), tr("it is no longer in the bin"));
            continue;
        }
        if (kind == Forget) {
            struct stat st;
            if (::fstatat(at.fd, leaf.constData(), &st, AT_SYMLINK_NOFOLLOW) == 0 || errno != ENOENT)
                continue;
        } else if (const int e = eraseTree(at.fd, leaf, {cancel})) {
            if (e == ECANCELED)
                return;
            problem(s.inBin.path(), why(e));
            continue;
        }
        if (item->rest.isEmpty())
            ::unlinkat(o.info.fd, (item->name + kInfo).constData(), 0);
        gone.append(s.inBin);
    }
}

void BinJob::State::emptyAll()
{
    qulonglong n = 0;
    for (TrashBin::Bin bin : TrashBin::bins()) {
        if (bin.network)
            bin.dir = binAt(QFile::encodeName(bin.top));
        const Opened o = openBin(bin);
        if (!o)
            continue;
        for (const QByteArray &name : namesIn(o.files.fd)) {
            if (cancel.load())
                return;
            const int e = eraseTree(o.files.fd, name, {cancel});
            if (e == ECANCELED)
                return;
            if (e != 0)
                problem(QFile::decodeName(name), why(e));
            progress(++n);
        }
        for (const QByteArray &note : namesIn(o.info.fd)) {
            struct stat st;
            const QByteArray name = note.endsWith(kInfo) ? note.chopped(qsizetype(sizeof kInfo) - 1) : note;
            if (::fstatat(o.files.fd, name.constData(), &st, AT_SYMLINK_NOFOLLOW) != 0) // what could not be deleted keeps its note
                ::unlinkat(o.info.fd, note.constData(), 0);
        }
        ::unlink(QFile::encodeName(bin.dir + QStringLiteral("/directorysizes")).constData()); // others' note of how big its folders are
    }
}

BinJob::BinJob(Kind kind, QList<Step> steps)
    : m_state(std::make_shared<State>())
{
    m_state->kind = kind;
    m_state->steps = std::move(steps);
    setCapabilities(Killable);
}

static QList<BinJob::Step> stepsFor(const QList<QUrl> &urls, bool inBin)
{
    QList<BinJob::Step> out;
    for (const QUrl &u : urls)
        out.append(inBin ? BinJob::Step{QString(), u} : BinJob::Step{u.toLocalFile(), QUrl()});
    return out;
}

BinJob *BinJob::throwAway(const QList<QUrl> &urls) { return new BinJob(Throw, stepsFor(urls, false)); }
BinJob *BinJob::restore(const QList<QUrl> &inBin) { return new BinJob(Restore, stepsFor(inBin, true)); }
BinJob *BinJob::restoreTo(const QList<Step> &steps) { return new BinJob(Restore, steps); }
BinJob *BinJob::erase(const QList<QUrl> &inBin) { return new BinJob(Erase, stepsFor(inBin, true)); }
BinJob *BinJob::forget(const QList<QUrl> &inBin) { return new BinJob(Forget, stepsFor(inBin, true)); }
BinJob *BinJob::empty() { return new BinJob(Empty, {}); }

QList<BinJob::Step> BinJob::done() const { return m_state->done; }
QList<BinJob::Step> BinJob::elsewhere() const { return m_state->elsewhere; }
bool BinJob::cancelled() const { return m_state->cancel.load(); }

// the thread is told to stop and ends the job itself: what was done until then is known, and can be undone
bool BinJob::doKill()
{
    m_state->cancel.store(true);
    return false;
}

void BinJob::start()
{
    if (!m_state->steps.isEmpty())
        setTotalAmount(KJob::Files, qulonglong(m_state->steps.size()));
    auto s = m_state;
    s->progress = [self = QPointer<BinJob>(this), last = QElapsedTimer()](qulonglong n) mutable {
        if (last.isValid() && last.elapsed() < 100)
            return;
        last.start();
        QMetaObject::invokeMethod(qApp, [self, n] {
            if (self)
                self->setProcessedAmount(KJob::Files, n);
        }, Qt::QueuedConnection);
    };
    aside([s] {
        switch (s->kind) {
        case Throw: s->throwAll(); break;
        case Restore: s->restoreAll(); break;
        case Erase:
        case Forget: s->eraseAll(); break;
        case Empty: s->emptyAll(); break;
        }
        s->noteForDesktops();
        return true;
    }).then(this, [this, s](bool) {
        const QUrl root(QStringLiteral("trash:/"));
        // every window that shows the bin looks again, ours and Dolphin's
        if (!s->gone.isEmpty())
            OrgKdeKDirNotifyInterface::emitFilesRemoved(s->gone);
        if (!s->done.isEmpty() || !s->gone.isEmpty() || s->kind == Empty)
            OrgKdeKDirNotifyInterface::emitFilesAdded(root);
        if (s->failures > 0) {
            QString text = s->problems.join(QLatin1Char('\n'));
            if (s->failures > s->problems.size())
                text += QLatin1Char('\n') + tr("and %1 more").arg(s->failures - s->problems.size());
            setError(UserDefinedError);
            setErrorText(text);
        } else if (s->cancel.load()) {
            setError(KilledJobError);
        }
        emitResult();
    });
}
