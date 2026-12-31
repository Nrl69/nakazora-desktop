#include "thumbstore.h"
#include "dirwatch.h"
#include "trashbin.h"

#include <KFileItem>
#include <KIO/PreviewJob>
#include <KIO/UDSEntry>
#include <QCryptographicHash>
#include <QFile>
#include <QFutureWatcher>
#include <QImageReader>
#include <QMimeDatabase>
#include <QMultiHash>
#include <QPixmap>
#include <QStandardPaths>
#include <QThreadPool>
#include <QtConcurrent/QtConcurrentRun>
#include <algorithm>
#include <fcntl.h>
#include <limits>
#include <sys/stat.h>

namespace {
// A file on a network share, with all that KIO would otherwise ask the share for on the main thread: its size, its
// time, and the mount it is on (KIO makes no previews of files on a remote one unless told to).
// (Asks the share itself, so not for the main thread.)
KFileItem shareItem(const QUrl &url, const QString &mime)
{
    KIO::UDSEntry e;
    e.fastInsert(KIO::UDSEntry::UDS_NAME, url.fileName());
    struct stat st = {};
    struct stat link = {};
    const QByteArray path = QFile::encodeName(url.toLocalFile());
    const bool there = stat(path.constData(), &st) == 0;
    e.fastInsert(KIO::UDSEntry::UDS_FILE_TYPE, there ? st.st_mode & S_IFMT : S_IFREG);
    e.fastInsert(KIO::UDSEntry::UDS_SIZE, st.st_size);
    e.fastInsert(KIO::UDSEntry::UDS_MODIFICATION_TIME, st.st_mtime);
    if (lstat(path.constData(), &link) == 0 && S_ISLNK(link.st_mode))
        e.fastInsert(KIO::UDSEntry::UDS_LINK_DEST, QFile::symLinkTarget(url.toLocalFile()));
    e.fastInsert(KIO::UDSEntry::UDS_MIME_TYPE, mime);
    struct statx mount = {};
    const bool known = statx(AT_FDCWD, path.constData(), AT_STATX_DONT_SYNC, STATX_MNT_ID_UNIQUE, &mount) == 0 && (mount.stx_mask & STATX_MNT_ID_UNIQUE);
    // an id no mount has counts as slow
    e.fastInsert(KIO::UDSEntry::UDS_MOUNT_ID, known ? static_cast<long long>(mount.stx_mnt_id) : std::numeric_limits<long long>::max());
    return KFileItem(e, url);
}
}

size_t qHash(const ThumbStore::Key &k, size_t seed)
{
    return qHashMulti(seed, k.url, k.mtime, k.box.width(), k.box.height(), k.crop);
}

ThumbStore::ThumbStore(QObject *parent)
    : QObject(parent)
{
    m_cache.setMaxCost(24 * 1024); // KiB of pixels: about 800 tiles at the default icon size
}

void ThumbStore::newFrame()
{
    m_queue.clear();
    m_queued.clear();
}

const QImage *ThumbStore::get(const Key &key)
{
    if (const QImage *img = m_cache.object(key))
        return img;
    if (!m_failed.contains(key) && !m_fetching.contains(key) && !m_queued.contains(key) && !m_redoing.contains(key)) {
        m_queued.insert(key);
        m_queue.append(key);
        // started from the event loop, so one frame's requests go out together
        QMetaObject::invokeMethod(this, &ThumbStore::pump, Qt::QueuedConnection);
    }
    return nullptr;
}

// the smallest freedesktop thumbnail size that is still sharp in the box
int ThumbStore::requestSize(const Key &key)
{
    const int px = qMax(key.box.width(), key.box.height());
    return px <= 128 ? 128 : (px <= 256 ? 256 : (px <= 512 ? 512 : 1024)); // 1024: a panorama row in the photos view
}

// the picture scaled to each key's box, for those still waiting in `waiting`
void ThumbStore::store(const QList<Key> &keys, const QImage &full, QSet<Key> &waiting)
{
    for (const Key &key : keys) {
        if (!waiting.remove(key))
            continue;
        QImage img = full.scaled(key.box, key.crop ? Qt::KeepAspectRatioByExpanding : Qt::KeepAspectRatio, Qt::SmoothTransformation);
        if (key.crop)
            img = img.copy((img.width() - key.box.width()) / 2, (img.height() - key.box.height()) / 2, key.box.width(), key.box.height());
        img = std::move(img).convertToFormat(img.hasAlphaChannel() ? QImage::Format_ARGB32_Premultiplied : QImage::Format_RGB32);
        m_cache.insert(key, new QImage(img), int(img.sizeInBytes() / 1024) + 1);
    }
}

bool ThumbStore::undersized(const QImage &got, int tier)
{
    return !got.isNull() && qMax(got.width(), got.height()) * 2 < tier;
}

QFuture<bool> ThumbStore::dropCached(const QUrl &url, int tier)
{
    // its own single thread: a few small reads and an unlink, never on the main thread
    static QThreadPool *pool = [] { auto *p = new QThreadPool; p->setMaxThreadCount(1); return p; }();
    return QtConcurrent::run(pool, [url, tier]() -> bool {
        if (!url.isLocalFile())
            return false;
        // where KIO keeps it (kio thumbnailcache_p.cpp: the tier folder, md5 of the encoded URL)
        const char *dir = tier <= 128 ? "normal" : tier <= 256 ? "large" : tier <= 512 ? "x-large" : "xx-large";
        const QByteArray uri = url.toEncoded(QUrl::RemovePassword | QUrl::FullyEncoded);
        const QString file = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation) + QStringLiteral("/thumbnails/")
            + QLatin1String(dir) + QLatin1Char('/') + QString::fromLatin1(QCryptographicHash::hash(uri, QCryptographicHash::Md5).toHex()) + QStringLiteral(".png");
        QImageReader cached(file, "png");
        const QSize had = cached.size();
        if (!had.isValid() || qMax(had.width(), had.height()) * 2 >= tier)
            return false;
        // small, so reading it whole is cheap (its text may come after the pixels)
        if (cached.read().text(QStringLiteral("Thumb::URI")) != QString::fromUtf8(uri))
            return false;
        // a picture that is itself this small has nothing better to give
        QImageReader source(url.toLocalFile());
        const QSize real = source.canRead() ? source.size() : QSize();
        if (real.isValid() && qMax(real.width(), real.height()) <= qMax(had.width(), had.height()) + 2)
            return false;
        return QFile::remove(file);
    });
}

// Of an item in the recycle bin KIO is given the file itself: asked for its address, KDE's own bin would start and look
// at every drive.
static QUrl fileOf(const QUrl &url)
{
    const QString path = TrashBin::pathOf(url);
    return path.isEmpty() ? url : QUrl::fromLocalFile(path);
}

void ThumbStore::pump()
{
    QHash<QString, bool> shares; // by folder: the mount table is read once for each
    const auto far = [&shares](const Key &k) {
        const QUrl url = fileOf(k.url);
        if (!url.isLocalFile())
            return false;
        const QString path = url.toLocalFile();
        const QString dir = path.left(path.lastIndexOf(QLatin1Char('/')) + 1);
        const auto it = shares.constFind(dir);
        return it != shares.constEnd() ? *it : *shares.insert(dir, onShare(dir));
    };
    // two jobs at a time, and two more for network shares: one that doesn't answer holds up only its own kind
    for (;;) {
        const auto first = std::find_if(m_queue.cbegin(), m_queue.cend(), [&](const Key &k) { return m_jobs[far(k)] < 2; });
        if (first == m_queue.cend())
            return;
        // a job makes one size: the first waiting item decides it, the others of that size ride along
        const int size = requestSize(*first);
        const bool share = far(*first);
        QList<QUrl> urls;
        QMultiHash<QUrl, Key> wanted;
        for (auto it = m_queue.begin(); it != m_queue.end() && urls.size() < 24;) {
            if (requestSize(*it) != size || far(*it) != share) {
                ++it;
                continue;
            }
            const QUrl url = fileOf(it->url);
            if (!wanted.contains(url))
                urls.append(url);
            wanted.insert(url, *it);
            m_queued.remove(*it);
            m_fetching.insert(*it);
            it = m_queue.erase(it);
        }
        ++m_jobs[share];
        withItems(urls, this, [this, wanted, size, share](const KFileItemList &items) { startJob(items, wanted, size, share); });
    }
}

void ThumbStore::withItems(const QList<QUrl> &urls, QObject *context, std::function<void(const KFileItemList &)> then)
{
    static QMimeDatabase db;
    KFileItemList items;
    QList<std::pair<QUrl, QString>> far;
    for (const QUrl &url : urls) {
        const QString mime = url.isLocalFile() ? db.mimeTypeForFile(url.toLocalFile(), QMimeDatabase::MatchExtension).name() : QString();
        if (url.isLocalFile() && onShare(url.toLocalFile()))
            far.append({url, mime});
        else
            items.append(KFileItem(url, mime));
    }
    if (far.isEmpty()) {
        then(items);
        return;
    }
    aside([far] {
        KFileItemList found;
        for (const auto &[url, mime] : far)
            found.append(shareItem(url, mime));
        return found;
    }).then(context, [items, then = std::move(then)](const KFileItemList &found) { then(items + found); });
}

void ThumbStore::startJob(const KFileItemList &items, const QMultiHash<QUrl, Key> &wanted, int size, bool share)
{
    const QStringList plugins = KIO::PreviewJob::defaultPlugins();
    auto *job = new KIO::PreviewJob(items, QSize(size, size), &plugins);
    job->setScaleType(KIO::PreviewJob::ScaledAndCached);
    connect(job, &KIO::PreviewJob::gotPreview, this, [this, wanted, size](const KFileItem &item, const QPixmap &pm) {
        const QImage full = pm.toImage();
        const auto keys = wanted.values(item.url());
        if (undersized(full, size) && !m_redone.contains(item.url())) {
            // most likely a stale tiny one from the shared cache: delete it and ask once more
            if (m_redone.size() > 4000)
                m_redone.clear();
            m_redone.insert(item.url());
            for (const Key &key : keys)
                if (m_fetching.remove(key))
                    m_redoing.insert(key);
            auto *watch = new QFutureWatcher<bool>(this);
            connect(watch, &QFutureWatcher<bool>::finished, this, [this, watch, keys, full] {
                watch->deleteLater();
                if (!watch->result()) {
                    // nothing better can be had (the picture itself is that small): the small one is it
                    store(keys, full, m_redoing);
                    Q_EMIT ready();
                    return;
                }
                for (const Key &key : keys) {
                    if (m_redoing.remove(key)) {
                        m_queued.insert(key);
                        m_queue.append(key);
                    }
                }
                pump();
            });
            watch->setFuture(dropCached(item.url(), size));
            return;
        }
        store(keys, full, m_fetching);
        Q_EMIT ready();
    });
    connect(job, &KJob::result, this, [this, wanted, share] {
        // whatever got no picture has none: it is not asked for again
        if (m_failed.size() > 4000)
            m_failed.clear();
        for (const Key &key : wanted)
            if (m_fetching.remove(key))
                m_failed.insert(key);
        Q_EMIT ready(); // also for those: a view shows them differently from the ones on the way
        --m_jobs[share];
        pump();
    });
}
