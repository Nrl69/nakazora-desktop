#include "foldersizes.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMutexLocker>
#include <QPointer>
#include <QStandardPaths>
#include <QThread>

#include <dirent.h>
#include <fcntl.h>
#include <string>
#include <sys/stat.h>
#include <unordered_set>
#include <vector>

namespace {
// a folder counted longer ago than this is counted again the next time it is shown
constexpr qint64 kFreshFor = 24 * 3600;
// past this many folders the cache starts again (each is a path and three numbers)
constexpr int kKeep = 50000;
}

FolderSizes *FolderSizes::instance()
{
    static FolderSizes *s = new FolderSizes; // used from the render thread until the end
    return s;
}

FolderSizes::FolderSizes()
{
    moveToThread(qApp->thread());
    m_file = QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + QStringLiteral("/foldersizes.json");
    m_saveTimer.setSingleShot(true);
    m_saveTimer.setInterval(3000);
    connect(&m_saveTimer, &QTimer::timeout, this, &FolderSizes::save);
    connect(qApp, &QCoreApplication::aboutToQuit, this, [this] {
        if (m_stop)
            m_stop->store(true);
        save();
    });
    load();
}

qint64 FolderSizes::lookup(const QString &path) const
{
    QMutexLocker lock(&m_lock);
    return m_cache.value(path).bytes;
}

void FolderSizes::request(const QList<Item> &items, bool force)
{
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    QList<Item> todo;
    {
        QMutexLocker lock(&m_lock);
        for (const Item &it : items) {
            const auto k = m_cache.constFind(it.path);
            if (!force && k != m_cache.constEnd() && k->bytes >= 0 && k->mtime == it.mtime && now - k->counted < kFreshFor)
                continue;
            todo.append(it);
        }
    }
    m_queue = todo;
    // the folder being counted now is left to finish only if it is still wanted
    if (!m_running.isEmpty()) {
        const bool wanted = std::any_of(m_queue.cbegin(), m_queue.cend(), [this](const Item &i) { return i.path == m_running; });
        if (wanted)
            m_queue.erase(std::remove_if(m_queue.begin(), m_queue.end(), [this](const Item &i) { return i.path == m_running; }), m_queue.end());
        else if (m_stop)
            m_stop->store(true);
    }
    pump();
    if (m_queue.isEmpty() && m_running.isEmpty())
        Q_EMIT idle();
}

void FolderSizes::cancel()
{
    m_queue.clear();
    if (m_stop)
        m_stop->store(true);
}

void FolderSizes::pump()
{
    if (!m_running.isEmpty() || m_queue.isEmpty())
        return;
    const Item item = m_queue.takeFirst();
    m_running = item.path;
    auto stop = std::make_shared<std::atomic_bool>(false);
    m_stop = stop;
    QPointer<FolderSizes> self(this);
    QThread *t = QThread::create([self, item, stop] {
        const qint64 bytes = count(item.path, *stop);
        const bool stopped = stop->load();
        QMetaObject::invokeMethod(qApp, [self, item, bytes, stopped] {
            if (!self)
                return;
            self->m_running.clear();
            if (!stopped && bytes >= 0) {
                {
                    QMutexLocker lock(&self->m_lock);
                    self->m_cache.insert(item.path, {item.mtime, bytes, QDateTime::currentSecsSinceEpoch()});
                }
                self->m_dirty = true;
                self->m_saveTimer.start();
                Q_EMIT self->ready(item.path, bytes);
            }
            self->pump();
            if (self->m_queue.isEmpty() && self->m_running.isEmpty())
                Q_EMIT self->idle();
        }, Qt::QueuedConnection);
    });
    connect(t, &QThread::finished, t, &QObject::deleteLater);
    t->start(QThread::IdlePriority);
}

qint64 FolderSizes::count(const QString &path, const std::atomic_bool &stop)
{
    const std::string root = QFile::encodeName(path).toStdString();
    struct stat rootSt;
    if (::stat(root.c_str(), &rootSt) != 0 || !S_ISDIR(rootSt.st_mode))
        return -1;
    qint64 bytes = 0;
    std::vector<std::string> todo{root};
    // a file with several names is counted once (as du and KIO do); one drive, so the inode number tells them apart
    std::unordered_set<ino_t> linked;
    while (!todo.empty() && !stop.load()) {
        const std::string dir = std::move(todo.back());
        todo.pop_back();
        DIR *d = ::opendir(dir.c_str());
        if (!d)
            continue; // unreadable: left out
        const int fd = ::dirfd(d);
        while (const dirent *e = ::readdir(d)) {
            if (stop.load())
                break;
            const char *n = e->d_name;
            if (n[0] == '.' && (n[1] == 0 || (n[1] == '.' && n[2] == 0)))
                continue;
            struct stat st;
            if (::fstatat(fd, n, &st, AT_SYMLINK_NOFOLLOW) != 0)
                continue;
            if (S_ISDIR(st.st_mode)) {
                // another drive or a network mount inside is not entered
                if (st.st_dev == rootSt.st_dev)
                    todo.push_back(dir + '/' + n);
            } else if (S_ISREG(st.st_mode)) {
                if (st.st_nlink > 1 && !linked.insert(st.st_ino).second)
                    continue;
                bytes += st.st_size;
            }
        }
        ::closedir(d);
    }
    return bytes;
}

void FolderSizes::load()
{
    QFile f(m_file);
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    QMutexLocker lock(&m_lock);
    for (auto it = o.begin(); it != o.end(); ++it) {
        const QJsonArray a = it.value().toArray();
        if (a.size() == 3)
            m_cache.insert(it.key(), {qint64(a.at(0).toDouble()), qint64(a.at(1).toDouble(-1)), qint64(a.at(2).toDouble())});
    }
}

void FolderSizes::save()
{
    if (!m_dirty)
        return;
    m_dirty = false;
    QJsonObject o;
    {
        QMutexLocker lock(&m_lock);
        if (m_cache.size() > kKeep)
            m_cache.clear();
        for (auto it = m_cache.cbegin(); it != m_cache.cend(); ++it)
            o.insert(it.key(), QJsonArray{double(it->mtime), double(it->bytes), double(it->counted)});
    }
    QDir().mkpath(QFileInfo(m_file).absolutePath());
    QFile f(m_file + QStringLiteral(".tmp"));
    if (!f.open(QIODevice::WriteOnly) || f.write(QJsonDocument(o).toJson(QJsonDocument::Compact)) < 0) {
        qWarning() << "could not save folder sizes to" << m_file << f.errorString();
        return;
    }
    f.close();
    QFile::remove(m_file);
    if (!f.rename(m_file))
        qWarning() << "could not save folder sizes to" << m_file << f.errorString();
}
