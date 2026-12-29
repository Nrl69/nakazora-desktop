#include "tags.h"
#include "dirwatch.h"

#include <QColor>
#include <QCoreApplication>
#include <QFile>
#include <QMutexLocker>
#include <QPointer>
#include <QStorageInfo>
#include <QThreadPool>

#include <cerrno>
#include <cstring>
#include <sys/xattr.h>

namespace {
constexpr char kAttr[] = "user.xdg.tags";
// one worker read takes this many files; the rest wait for the next round, so a big folder doesn't hold a thread long
constexpr int kBatch = 2000;
}

Tags *Tags::instance()
{
    static Tags *t = new Tags; // lives as long as the app (used from the render thread up to the end)
    return t;
}

Tags::Tags()
{
    moveToThread(qApp->thread());
}

const QStringList &Tags::colourNames()
{
    static const QStringList names{QStringLiteral("Red"), QStringLiteral("Orange"), QStringLiteral("Yellow"), QStringLiteral("Green"),
                                   QStringLiteral("Blue"), QStringLiteral("Purple"), QStringLiteral("Grey")};
    return names;
}

QColor Tags::colourOf(const QString &tag)
{
    static const QHash<QString, QColor> colours{
        {QStringLiteral("Red"), QColor(0xe5, 0x53, 0x4b)},    {QStringLiteral("Orange"), QColor(0xec, 0x8e, 0x2c)},
        {QStringLiteral("Yellow"), QColor(0xe6, 0xc5, 0x3f)}, {QStringLiteral("Green"), QColor(0x57, 0xb0, 0x5f)},
        {QStringLiteral("Blue"), QColor(0x53, 0x9b, 0xf5)},   {QStringLiteral("Purple"), QColor(0xb0, 0x83, 0xf0)},
        {QStringLiteral("Grey"), QColor(0x8b, 0x94, 0x9e)}};
    return colours.value(tag);
}

QStringList Tags::readFrom(const QString &path, int *err)
{
    const QByteArray p = QFile::encodeName(path);
    char buf[4096];
    const ssize_t n = ::getxattr(p.constData(), kAttr, buf, sizeof(buf));
    if (err)
        *err = n < 0 ? errno : 0;
    if (n <= 0)
        return {};
    QStringList out;
    for (const QString &t : QString::fromUtf8(buf, int(n)).split(QLatin1Char(','), Qt::SkipEmptyParts)) {
        const QString s = t.trimmed();
        if (!s.isEmpty() && !out.contains(s))
            out.append(s);
    }
    return out;
}

int Tags::writeTo(const QString &path, const QStringList &tags)
{
    const QByteArray p = QFile::encodeName(path);
    if (tags.isEmpty()) {
        if (::removexattr(p.constData(), kAttr) < 0 && errno != ENODATA)
            return errno;
        return 0;
    }
    const QByteArray v = tags.join(QLatin1Char(',')).toUtf8();
    return ::setxattr(p.constData(), kAttr, v.constData(), size_t(v.size()), 0) < 0 ? errno : 0;
}

QStringList Tags::peek(const QString &path, bool *known)
{
    QMutexLocker lock(&m_lock);
    if (auto it = m_cache.constFind(path); it != m_cache.constEnd()) {
        if (known)
            *known = true;
        return *it;
    }
    if (known)
        *known = false;
    if (!m_pending.contains(path)) {
        m_pending.insert(path);
        m_queue.append(path);
        lock.unlock();
        schedule();
    }
    return {};
}

void Tags::want(const QStringList &paths)
{
    {
        QMutexLocker lock(&m_lock);
        for (const QString &p : paths)
            if (!m_cache.contains(p) && !m_pending.contains(p)) {
                m_pending.insert(p);
                m_queue.append(p);
            }
    }
    schedule();
}

bool Tags::busy()
{
    QMutexLocker lock(&m_lock);
    return m_running || !m_queue.isEmpty();
}

void Tags::forgetFolder(const QString &dir)
{
    if (dir.isEmpty())
        return;
    const QString prefix = dir.endsWith(QLatin1Char('/')) ? dir : dir + QLatin1Char('/');
    QMutexLocker lock(&m_lock);
    for (auto it = m_cache.begin(); it != m_cache.end();) {
        // only the folder's own items, not deeper ones
        if (it.key().startsWith(prefix) && it.key().indexOf(QLatin1Char('/'), prefix.size()) < 0)
            it = m_cache.erase(it);
        else
            ++it;
    }
}

void Tags::schedule()
{
    if (!m_scheduled.exchange(true))
        QMetaObject::invokeMethod(this, &Tags::pump, Qt::QueuedConnection);
}

void Tags::pump()
{
    m_scheduled = false;
    if (m_running)
        return;
    QStringList batch;
    {
        QMutexLocker lock(&m_lock);
        batch = m_queue.mid(0, kBatch);
        m_queue.remove(0, batch.size());
    }
    if (batch.isEmpty())
        return;
    m_running = true;
    QPointer<Tags> self(this);
    QThreadPool::globalInstance()->start([self, batch] {
        QHash<QString, QStringList> read;
        read.reserve(batch.size());
        for (const QString &p : batch)
            read.insert(p, readFrom(p));
        QMetaObject::invokeMethod(qApp, [self, read, batch] {
            if (!self)
                return;
            {
                QMutexLocker lock(&self->m_lock);
                for (auto it = read.cbegin(); it != read.cend(); ++it) {
                    self->m_cache.insert(it.key(), it.value());
                    self->m_pending.remove(it.key());
                }
            }
            self->m_running = false;
            Q_EMIT self->ready(batch);
            self->pump();
        }, Qt::QueuedConnection);
    });
}

bool Tags::canTag(const QUrl &folder) const
{
    if (!folder.isLocalFile())
        return false;
    // these keep no extended attributes (or not for us): FAT sticks, network and FUSE mounts
    static const QSet<QByteArray> none{"vfat", "msdos", "exfat", "fat", "iso9660", "udf", "cifs", "smb3", "nfs", "nfs4", "fuse.sshfs", "fuseblk"};
    if (onShare(folder.toLocalFile())) // not asked: it can take many seconds to answer
        return !none.contains(mountType(folder.toLocalFile()));
    const QStorageInfo st(folder.toLocalFile());
    return st.isValid() && !none.contains(st.fileSystemType());
}

void Tags::setTag(const QList<QUrl> &urls, const QString &tag, bool on)
{
    change(urls, tag, on ? 1 : 0);
}

void Tags::clearColours(const QList<QUrl> &urls)
{
    change(urls, QString(), -1);
}

bool Tags::allHave(const QList<QUrl> &urls, const QString &tag)
{
    if (urls.isEmpty())
        return false;
    for (const QUrl &u : urls) {
        bool known = false;
        if (!peek(u.toLocalFile(), &known).contains(tag))
            return false;
    }
    return true;
}

void Tags::change(const QList<QUrl> &urls, const QString &tag, int how)
{
    QStringList paths;
    for (const QUrl &u : urls)
        if (u.isLocalFile())
            paths.append(u.toLocalFile());
    if (paths.isEmpty())
        return;
    QPointer<Tags> self(this);
    QThreadPool::globalInstance()->start([self, paths, tag, how] {
        QHash<QString, QStringList> now;
        QString error;
        for (const QString &p : paths) {
            // read again right before writing: what another app set since must not be lost
            int rerr = 0;
            QStringList tags = readFrom(p, &rerr);
            if (rerr != 0 && rerr != ENODATA) {
                if (error.isEmpty())
                    error = QStringLiteral("%1: %2").arg(p, QString::fromLocal8Bit(strerror(rerr)));
                continue;
            }
            if (how == 1 && !tags.contains(tag))
                tags.append(tag);
            else if (how == 0)
                tags.removeAll(tag);
            else if (how == -1)
                tags.erase(std::remove_if(tags.begin(), tags.end(), [](const QString &t) { return colourNames().contains(t); }), tags.end());
            if (const int werr = writeTo(p, tags)) {
                if (error.isEmpty())
                    error = QStringLiteral("%1: %2").arg(p, QString::fromLocal8Bit(strerror(werr)));
                continue;
            }
            now.insert(p, tags);
        }
        QMetaObject::invokeMethod(qApp, [self, now, error] {
            if (!self)
                return;
            {
                QMutexLocker lock(&self->m_lock);
                for (auto it = now.cbegin(); it != now.cend(); ++it)
                    self->m_cache.insert(it.key(), it.value());
            }
            if (!now.isEmpty())
                Q_EMIT self->ready(now.keys());
            if (!error.isEmpty())
                Q_EMIT self->failed(error);
        }, Qt::QueuedConnection);
    });
}
