#include "diskusage.h"
#include "treemap.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QPointer>
#include <QUrl>
#include <algorithm>
#include <dirent.h>
#include <fcntl.h>
#include <map>
#include <set>
#include <sys/stat.h>
#include <unistd.h>

namespace {
constexpr int kBigPerFolder = 200;
constexpr int kMaxGroups = 5000;

bool dots(const char *n)
{
    return n[0] == '.' && (n[1] == 0 || (n[1] == '.' && n[2] == 0));
}

// reads a whole file (or only its first `limit` bytes) into a hash; empty on a read error
QByteArray hashOf(const QString &path, qint64 limit, QCryptographicHash::Algorithm algo, const std::atomic_bool &stop)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return {};
    QCryptographicHash h(algo);
    QByteArray buf(1 << 20, Qt::Uninitialized);
    qint64 left = limit > 0 ? limit : std::numeric_limits<qint64>::max();
    while (left > 0 && !stop.load()) {
        const qint64 got = f.read(buf.data(), std::min<qint64>(buf.size(), left));
        if (got < 0)
            return {};
        if (got == 0)
            break;
        h.addData(QByteArrayView(buf.constData(), got));
        left -= got;
    }
    return stop.load() ? QByteArray() : h.result();
}
}

DiskUsage::DiskUsage(QObject *parent)
    : QObject(parent)
{
}

DiskUsage::~DiskUsage()
{
    m_stop = true;
    if (m_worker.joinable())
        m_worker.join();
}

void DiskUsage::setBusy(bool on)
{
    if (on != m_busy) {
        m_busy = on;
        Q_EMIT busyChanged();
    }
}

void DiskUsage::startWork(std::function<void()> work)
{
    m_stop = true;
    if (m_worker.joinable())
        m_worker.join(); // the last one stops at its next file
    m_stop = false;
    setBusy(true);
    m_worker = std::thread(std::move(work));
}

void DiskUsage::cancel()
{
    m_stop = true;
}

std::unique_ptr<DiskUsage::Node> DiskUsage::scanTree(const QString &path, const std::atomic_bool &stop, const std::function<void(qint64, qint64)> &progress)
{
    const std::string root = QFile::encodeName(path).toStdString();
    struct stat rootSt;
    if (::stat(root.c_str(), &rootSt) != 0 || !S_ISDIR(rootSt.st_mode))
        return nullptr;
    auto top = std::make_unique<Node>();
    top->name = path;
    std::vector<std::pair<std::string, Node *>> todo{{root, top.get()}};
    std::set<std::pair<dev_t, ino_t>> linked; // a file with several names counts once
    qint64 files = 0, bytes = 0;
    QElapsedTimer clock;
    clock.start();
    while (!todo.empty() && !stop.load()) {
        auto [dir, node] = std::move(todo.back());
        todo.pop_back();
        DIR *d = ::opendir(dir.c_str());
        if (!d)
            continue;
        const int fd = ::dirfd(d);
        while (const dirent *e = ::readdir(d)) {
            if (stop.load())
                break;
            if (dots(e->d_name))
                continue;
            struct stat st;
            if (::fstatat(fd, e->d_name, &st, AT_SYMLINK_NOFOLLOW) != 0)
                continue;
            const qint64 used = qint64(st.st_blocks) * 512;
            if (S_ISDIR(st.st_mode)) {
                if (st.st_dev != rootSt.st_dev)
                    continue; // another drive or a network mount inside is not entered
                auto child = std::make_unique<Node>();
                child->name = QFile::decodeName(e->d_name);
                child->parent = node;
                child->size = used; // the folder's own blocks
                todo.emplace_back(dir + '/' + e->d_name, child.get());
                node->dirs.push_back(std::move(child));
            } else {
                if (st.st_nlink > 1 && !S_ISDIR(st.st_mode) && !linked.insert({st.st_dev, st.st_ino}).second)
                    continue;
                ++node->files;
                node->big.emplace_back(QFile::decodeName(e->d_name), used);
                ++files;
                bytes += used;
            }
        }
        ::closedir(d);
        // only the biggest files of a folder are kept by name
        auto &big = node->big;
        if (big.size() > size_t(kBigPerFolder)) {
            std::nth_element(big.begin(), big.begin() + kBigPerFolder, big.end(), [](const auto &a, const auto &b) { return a.second > b.second; });
            for (auto it = big.begin() + kBigPerFolder; it != big.end(); ++it) {
                node->otherSize += it->second;
                ++node->otherCount;
            }
            big.resize(kBigPerFolder);
        }
        if (progress && clock.elapsed() > 200) {
            clock.restart();
            progress(files, bytes);
        }
    }
    if (stop.load())
        return nullptr;
    // sizes and file counts summed up from the deepest folders (children always come after their parent in `all`)
    std::vector<Node *> all{top.get()};
    for (size_t i = 0; i < all.size(); ++i)
        for (auto &c : all[i]->dirs)
            all.push_back(c.get());
    for (Node *n : all) {
        for (const auto &f : n->big)
            n->size += f.second;
        n->size += n->otherSize;
    }
    for (auto it = all.rbegin(); it != all.rend(); ++it) {
        if (Node *p = (*it)->parent) {
            p->size += (*it)->size;
            p->files += (*it)->files;
        }
    }
    return top;
}

void DiskUsage::scan(const QString &path)
{
    QPointer<DiskUsage> self(this);
    startWork([this, self, path] {
        auto tree = scanTree(path, m_stop, [self](qint64 files, qint64 bytes) {
            QMetaObject::invokeMethod(self, [self, files, bytes] { if (self) Q_EMIT self->scanProgress(files, bytes); }, Qt::QueuedConnection);
        });
        const bool cancelled = m_stop.load();
        QString error;
        if (!tree && !cancelled)
            error = tr("“%1” can't be read.").arg(path);
        std::shared_ptr<Node> shared(tree.release());
        QMetaObject::invokeMethod(self, [self, shared, path, error, cancelled]() mutable {
            if (!self)
                return;
            if (shared) {
                QMutexLocker lock(&self->m_lock);
                self->m_root.reset(new Node);
                std::swap(*self->m_root, *shared); // keeps the children's parent pointers (they point at nodes, not at the root holder)
                for (auto &c : self->m_root->dirs)
                    c->parent = self->m_root.get();
                self->m_rootPath = path;
            }
            self->setBusy(false);
            if (!cancelled)
                Q_EMIT self->scanDone(path, error);
        }, Qt::QueuedConnection);
    });
}

const DiskUsage::Node *DiskUsage::find(const QString &path) const
{
    if (!m_root)
        return nullptr;
    QString rel;
    if (path == m_rootPath)
        return m_root.get();
    const QString prefix = m_rootPath.endsWith(QLatin1Char('/')) ? m_rootPath : m_rootPath + QLatin1Char('/');
    if (!path.startsWith(prefix))
        return nullptr;
    const Node *n = m_root.get();
    for (const QString &part : path.mid(prefix.size()).split(QLatin1Char('/'), Qt::SkipEmptyParts)) {
        const Node *next = nullptr;
        for (const auto &c : n->dirs)
            if (c->name == part) {
                next = c.get();
                break;
            }
        if (!next)
            return nullptr;
        n = next;
    }
    return n;
}

QVariantMap DiskUsage::folder(const QString &path) const
{
    QMutexLocker lock(&m_lock);
    const Node *n = find(path);
    if (!n)
        return {};
    struct Item {
        QString name;
        qint64 size;
        bool dir;
        qint64 count;
    };
    std::vector<Item> items;
    for (const auto &c : n->dirs)
        items.push_back({c->name, c->size, true, c->files});
    for (const auto &f : n->big)
        items.push_back({f.first, f.second, false, 1});
    std::sort(items.begin(), items.end(), [](const Item &a, const Item &b) { return a.size > b.size; });
    if (n->otherCount > 0)
        items.push_back({n->otherCount == 1 ? tr("1 other file") : tr("%1 other files").arg(n->otherCount), n->otherSize, false, n->otherCount});
    const QString base = path.endsWith(QLatin1Char('/')) ? path : path + QLatin1Char('/');
    QVariantList list;
    for (const Item &i : items)
        list.append(QVariantMap{{QStringLiteral("name"), i.name}, {QStringLiteral("path"), i.count == 1 || i.dir ? base + i.name : QString()},
                                {QStringLiteral("size"), i.size}, {QStringLiteral("dir"), i.dir}, {QStringLiteral("count"), i.count}});
    const QString parent = n == m_root.get() ? QString() : QFileInfo(path).absolutePath();
    return {{QStringLiteral("path"), path}, {QStringLiteral("parent"), parent}, {QStringLiteral("size"), n->size},
            {QStringLiteral("files"), n->files}, {QStringLiteral("items"), list}};
}

QVariantList DiskUsage::layout(const QVariantList &sizes, double width, double height) const
{
    QList<double> s;
    s.reserve(sizes.size());
    for (const QVariant &v : sizes)
        s.append(v.toDouble());
    QVariantList out;
    for (const QRectF &r : Treemap::layout(s, QRectF(0, 0, width, height)))
        out.append(QVariantMap{{QStringLiteral("x"), r.x()}, {QStringLiteral("y"), r.y()}, {QStringLiteral("w"), r.width()}, {QStringLiteral("h"), r.height()}});
    return out;
}

QVariantList DiskUsage::duplicates(const QString &path, const std::atomic_bool &stop, qint64 *wasted,
                                   const std::function<void(const QString &, qint64, qint64)> &progress)
{
    *wasted = 0;
    const std::string root = QFile::encodeName(path).toStdString();
    struct stat rootSt;
    if (::stat(root.c_str(), &rootSt) != 0 || !S_ISDIR(rootSt.st_mode))
        return {};
    struct File {
        QString path;
        qint64 size;
        qint64 mtime;
    };
    // one walk: every file by size (a second name of the same file is not a copy, it takes no space)
    std::map<qint64, std::vector<File>> bySize;
    std::set<std::pair<dev_t, ino_t>> seen;
    std::vector<std::string> todo{root};
    qint64 count = 0;
    QElapsedTimer clock;
    clock.start();
    while (!todo.empty() && !stop.load()) {
        const std::string dir = std::move(todo.back());
        todo.pop_back();
        DIR *d = ::opendir(dir.c_str());
        if (!d)
            continue;
        const int fd = ::dirfd(d);
        while (const dirent *e = ::readdir(d)) {
            if (dots(e->d_name))
                continue;
            struct stat st;
            if (::fstatat(fd, e->d_name, &st, AT_SYMLINK_NOFOLLOW) != 0)
                continue;
            if (S_ISDIR(st.st_mode)) {
                if (st.st_dev == rootSt.st_dev)
                    todo.push_back(dir + '/' + e->d_name);
            } else if (S_ISREG(st.st_mode) && st.st_size > 0 && seen.insert({st.st_dev, st.st_ino}).second) {
                bySize[st.st_size].push_back({QFile::decodeName(QByteArray::fromStdString(dir + '/' + e->d_name)), st.st_size, qint64(st.st_mtime)});
                ++count;
            }
        }
        ::closedir(d);
        if (progress && clock.elapsed() > 200) {
            clock.restart();
            progress(tr("Looking at files"), count, 0);
        }
    }
    std::vector<std::vector<File>> candidates;
    qint64 toRead = 0;
    for (auto &[size, files] : bySize)
        if (files.size() > 1) {
            toRead += qint64(files.size());
            candidates.push_back(std::move(files));
        }
    bySize.clear();
    // then the first 64 KB, then everything, for those still alike
    std::vector<std::vector<File>> groups;
    qint64 read = 0;
    for (auto &same : candidates) {
        if (stop.load())
            return {};
        std::map<QByteArray, std::vector<File>> byStart;
        for (File &f : same) {
            const QByteArray h = hashOf(f.path, 65536, QCryptographicHash::Md5, stop);
            if (!h.isEmpty())
                byStart[h].push_back(std::move(f));
            if (progress && clock.elapsed() > 200) {
                clock.restart();
                progress(tr("Comparing files"), read, toRead);
            }
        }
        read += qint64(same.size());
        for (auto &[h, files] : byStart) {
            if (files.size() < 2)
                continue;
            if (files.front().size <= 65536) { // the first 64 KB was all of it
                groups.push_back(std::move(files));
                continue;
            }
            std::map<QByteArray, std::vector<File>> byAll;
            for (File &f : files) {
                const QByteArray full = hashOf(f.path, 0, QCryptographicHash::Sha256, stop);
                if (!full.isEmpty())
                    byAll[full].push_back(std::move(f));
                if (progress && clock.elapsed() > 200) {
                    clock.restart();
                    progress(tr("Comparing files"), read, toRead);
                }
            }
            for (auto &[fh, alike] : byAll)
                if (alike.size() > 1)
                    groups.push_back(std::move(alike));
        }
    }
    if (stop.load())
        return {};
    // biggest waste first; in each group the newest copy first (the one kept unless chosen otherwise)
    std::sort(groups.begin(), groups.end(), [](const auto &a, const auto &b) { return a.front().size * qint64(a.size() - 1) > b.front().size * qint64(b.size() - 1); });
    QVariantList out;
    for (auto &g : groups) {
        *wasted += g.front().size * qint64(g.size() - 1);
        if (out.size() >= kMaxGroups)
            continue;
        std::sort(g.begin(), g.end(), [](const File &a, const File &b) { return a.mtime > b.mtime; });
        QVariantList files;
        for (const File &f : g)
            files.append(QVariantMap{{QStringLiteral("path"), f.path}, {QStringLiteral("mtime"), f.mtime}});
        out.append(QVariantMap{{QStringLiteral("size"), g.front().size}, {QStringLiteral("files"), files}});
    }
    return out;
}

void DiskUsage::findDuplicates(const QString &path)
{
    QPointer<DiskUsage> self(this);
    startWork([this, self, path] {
        qint64 wasted = 0;
        const QVariantList groups = duplicates(path, m_stop, &wasted, [self](const QString &stage, qint64 done, qint64 total) {
            QMetaObject::invokeMethod(self, [self, stage, done, total] { if (self) Q_EMIT self->duplicateProgress(stage, done, total); }, Qt::QueuedConnection);
        });
        const bool cancelled = m_stop.load();
        QMetaObject::invokeMethod(self, [self, path, groups, wasted, cancelled] {
            if (!self)
                return;
            self->setBusy(false);
            if (!cancelled)
                Q_EMIT self->duplicatesDone(path, groups, wasted, QString());
        }, Qt::QueuedConnection);
    });
}

void DiskUsage::checkBeforeTrash(const QVariantList &items, const QString &ticket)
{
    QPointer<DiskUsage> self(this);
    startWork([self, items, ticket] {
        auto same = [](const QString &path, qint64 size, qint64 mtime) {
            struct stat st;
            return ::lstat(QFile::encodeName(path).constData(), &st) == 0 && S_ISREG(st.st_mode) && qint64(st.st_size) == size && qint64(st.st_mtime) == mtime;
        };
        QList<QUrl> ok;
        int leftOut = 0;
        for (const QVariant &v : items) {
            const QVariantMap m = v.toMap();
            const QString path = m.value(QStringLiteral("path")).toString(), keep = m.value(QStringLiteral("keep")).toString();
            const qint64 size = m.value(QStringLiteral("size")).toLongLong();
            // never the copy that stays, and only while both are as the search found them
            if (path.isEmpty() || keep.isEmpty() || path == keep || !same(path, size, m.value(QStringLiteral("mtime")).toLongLong())
                || !same(keep, size, m.value(QStringLiteral("keepMtime")).toLongLong())) {
                ++leftOut;
                continue;
            }
            ok.append(QUrl::fromLocalFile(path));
        }
        QMetaObject::invokeMethod(self, [self, ticket, ok, leftOut] {
            if (!self)
                return;
            self->setBusy(false);
            Q_EMIT self->trashChecked(ticket, ok, leftOut);
        }, Qt::QueuedConnection);
    });
}
