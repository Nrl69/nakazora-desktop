#include "thumbs.h"
#include "art.h"
#include "thumbstore.h"
#include "dirwatch.h"
#include <algorithm>

#include <KIO/PreviewJob>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFutureWatcher>
#include <QFileInfo>
#include <QMimeDatabase>
#include <QQuickTextureFactory>
#include <QThreadPool>
#include <QtConcurrent>

ThumbProvider::ThumbProvider()
{
    m_timer.setSingleShot(true);
    m_timer.setInterval(30);
    QObject::connect(&m_timer, &QTimer::timeout, [this] { pump(); });
}

QString ThumbProvider::makeSource(const QUrl &url, int size, qint64 mtimeMs)
{
    const QByteArray b64 = url.toEncoded().toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals);
    return QStringLiteral("image://thumb/%1/%2/%3").arg(size).arg(mtimeMs).arg(QString::fromLatin1(b64));
}

QQuickImageResponse *ThumbProvider::requestImageResponse(const QString &id, const QSize &)
{
    const QStringList parts = id.split(QLatin1Char('/'));
    int size = 128;
    QUrl url;
    if (parts.size() >= 3) {
        size = parts.at(0).toInt();
        url = QUrl::fromEncoded(QByteArray::fromBase64(parts.at(2).toLatin1(), QByteArray::Base64UrlEncoding));
    }
    auto *r = new ThumbResponse(url, qBound(64, size, 512));
    if (!url.isValid()) {
        QMetaObject::invokeMethod(r, [r] { r->fail(QStringLiteral("bad url")); }, Qt::QueuedConnection);
        return r;
    }
    enqueue(r);
    return r;
}

void ThumbProvider::enqueue(ThumbResponse *r)
{
    QMetaObject::invokeMethod(&m_hub, [this, p = QPointer<ThumbResponse>(r)] {
        if (!p)
            return;
        m_queue.append(p);
        if (!m_timer.isActive())
            m_timer.start();
    }, Qt::QueuedConnection);
}

void ThumbProvider::pump()
{
    // at most two preview jobs at a time (and two more for network shares, see ThumbStore::pump); the rest waits so
    // scrolling stays smooth
    for (;;) {
        // responses the view has dropped (item scrolled away) are gone or cancelled: don't make thumbnails for them.
        // A cancelled one must still say it is finished: only then does Qt delete it (without this every tile that
        // scrolls away before its thumbnail is asked for stays in memory for good).
        m_queue.removeIf([](const QPointer<ThumbResponse> &p) {
            if (p && p->cancelled)
                p->fail(QStringLiteral("cancelled"));
            return p.isNull() || p->cancelled;
        });
        const auto first = std::find_if(m_queue.cbegin(), m_queue.cend(), [this](const QPointer<ThumbResponse> &p) { return m_running[p->share] < 2; });
        if (first == m_queue.cend())
            return;
        // the size of the first waiting item decides the batch; the batch is the others of the same size
        const int size = (*first)->size;
        const bool share = (*first)->share;
        QList<ThumbResponse *> batch;
        for (auto it = m_queue.begin(); it != m_queue.end() && batch.size() < 24;) {
            if ((*it)->size == size && (*it)->share == share) {
                batch.append(it->data());
                it = m_queue.erase(it);
            } else {
                ++it;
            }
        }
        startBatch(size, batch);
    }
}

void ThumbProvider::startBatch(int size, const QList<ThumbResponse *> &batch)
{
    QList<QUrl> urls;
    QHash<QUrl, QPointer<ThumbResponse>> byUrl;
    for (ThumbResponse *r : batch) {
        r->started = true;
        urls.append(r->url);
        byUrl.insert(r->url, r);
    }
    const bool share = !batch.isEmpty() && batch.first()->share;
    ++m_running[share];
    ThumbStore::withItems(urls, &m_hub, [this, byUrl, size, share](const KFileItemList &items) { startJob(size, items, byUrl, share); });
}

void ThumbProvider::startJob(int size, const KFileItemList &items, const QHash<QUrl, QPointer<ThumbResponse>> &byUrl, bool share)
{
    const QStringList plugins = KIO::PreviewJob::defaultPlugins();
    auto *job = new KIO::PreviewJob(items, QSize(size, size), &plugins);
    job->setScaleType(KIO::PreviewJob::ScaledAndCached);
    QObject::connect(job, &KIO::PreviewJob::gotPreview, [this, byUrl, size](const KFileItem &item, const QPixmap &pm) {
        auto r = byUrl.value(item.url());
        if (!r)
            return;
        const QImage img = pm.toImage();
        if (!r->redone && ThumbStore::undersized(img, size)) {
            // a stale tiny one from the shared cache, most likely: delete it and make a new one (see ThumbStore)
            r->redone = true;
            r->started = false; // the job's end must not fail it meanwhile
            auto *watch = new QFutureWatcher<bool>(&m_hub);
            QObject::connect(watch, &QFutureWatcher<bool>::finished, [this, watch, r, img, size] {
                watch->deleteLater();
                if (!r)
                    return;
                if (watch->result() && !r->cancelled)
                    startBatch(size, {r.data()});
                else
                    r->succeed(img);
            });
            watch->setFuture(ThumbStore::dropCached(item.url(), size));
            return;
        }
        r->succeed(img);
    });
    QObject::connect(job, &KIO::PreviewJob::failed, [byUrl](const KFileItem &item) {
        if (auto r = byUrl.value(item.url()))
            r->fail(QStringLiteral("no preview"));
    });
    QObject::connect(job, &KJob::result, [this, byUrl, share](KJob *j) {
        if (qEnvironmentVariableIsSet("STARFILES_DEBUG"))
            qWarning() << "preview job finished:" << j->error() << j->errorString() << byUrl.size() << "items";
        --m_running[share];
        for (auto r : byUrl)
            if (r && r->started)
                r->fail(QStringLiteral("no preview")); // no-op for the ones that already got an image
        pump();
    });
}

ThumbResponse::ThumbResponse(const QUrl &u, int s)
    : url(u)
    , size(s)
    , share(u.isLocalFile() && onShare(u.toLocalFile()))
{
}

QQuickTextureFactory *ThumbResponse::textureFactory() const
{
    return m_image.isNull() ? nullptr : QQuickTextureFactory::textureFactoryForImage(m_image);
}

void ThumbResponse::succeed(const QImage &img)
{
    if (m_image.isNull() && m_error.isEmpty()) {
        m_image = img;
        Q_EMIT finished();
    }
}

void ThumbResponse::fail(const QString &why)
{
    if (m_image.isNull() && m_error.isEmpty()) {
        m_error = why;
        Q_EMIT finished();
    }
}

// ---------------------------------------------------------------- folder previews

namespace {
const QStringList kImageSuffixes = {QStringLiteral("jpg"), QStringLiteral("jpeg"), QStringLiteral("png"), QStringLiteral("webp"), QStringLiteral("gif"),
                                    QStringLiteral("bmp"), QStringLiteral("avif"), QStringLiteral("jxl"), QStringLiteral("tif"), QStringLiteral("tiff")};
const QStringList kVideoSuffixes = {QStringLiteral("mp4"), QStringLiteral("mkv"), QStringLiteral("webm"), QStringLiteral("mov"), QStringLiteral("avi")};

QVariantList scanFolder(const QString &path)
{
    QStringList covers, images, videos;
    QDirIterator it(path, QDir::Files | QDir::NoDotAndDotDot | QDir::Readable);
    int seen = 0;
    while (it.hasNext() && seen < 400) {
        it.next();
        ++seen;
        const QString name = it.fileName();
        const QString suffix = it.fileInfo().suffix().toLower();
        if (name.startsWith(QLatin1Char('.')))
            continue;
        if (kImageSuffixes.contains(suffix)) {
            const QString base = it.fileInfo().completeBaseName().toLower();
            if (base == QLatin1String("cover") || base == QLatin1String("folder") || base == QLatin1String("front") || base == QLatin1String("albumart"))
                covers.append(it.filePath());
            else
                images.append(it.filePath());
        } else if (kVideoSuffixes.contains(suffix)) {
            videos.append(it.filePath());
        }
    }
    QStringList all = covers;
    images.sort(Qt::CaseInsensitive);
    all += images;
    if (all.isEmpty()) {
        videos.sort(Qt::CaseInsensitive);
        all = videos;
    }
    QVariantList out;
    for (int i = 0; i < all.size() && i < 3; ++i)
        out.append(QUrl::fromLocalFile(all.at(i)));
    return out;
}
}

FolderPreviews::FolderPreviews(QObject *parent)
    : QObject(parent)
{
}

QVariant FolderPreviews::cached(const QUrl &dir)
{
    if (!dir.isLocalFile())
        return QVariantList();
    const QString key = dir.toLocalFile();
    auto it = m_cache.constFind(key);
    if (it == m_cache.constEnd())
        return {};
    // a folder that changed since is looked at again, but in the background and not at every call
    if (QDateTime::currentMSecsSinceEpoch() - it->checkedAt > 5000 && !m_pending.contains(key))
        scan(key, *it);
    return it->urls;
}

QVariant FolderPreviews::peek(const QUrl &dir) const
{
    if (!dir.isLocalFile())
        return QVariantList();
    const auto it = m_cache.constFind(dir.toLocalFile());
    return it == m_cache.constEnd() ? QVariant() : QVariant(it->urls);
}

void FolderPreviews::request(const QUrl &dir)
{
    if (!dir.isLocalFile())
        return;
    const QString key = dir.toLocalFile();
    if (m_pending.contains(key))
        return;
    scan(key, Result());
}

// the folder's own mtime is read in the worker as well, before the listing: every stat is a round trip on a network drive
void FolderPreviews::scan(const QString &key, const Result &previous)
{
    m_pending.insert(key, true);
    auto *watcher = new QFutureWatcher<Result>(this);
    connect(watcher, &QFutureWatcher<Result>::finished, this, [this, watcher, key, previous] {
        const Result r = watcher->result();
        const bool changed = r.dirMtime != previous.dirMtime || previous.checkedAt == 0;
        if (m_cache.size() > 2000)
            m_cache.clear();
        m_cache.insert(key, r);
        m_pending.remove(key);
        watcher->deleteLater();
        if (qEnvironmentVariableIsSet("STARFILES_DEBUG"))
            qWarning() << "folder preview" << key << r.urls;
        if (changed)
            Q_EMIT ready(key);
    });
    // its own small pool: scanning folders on a slow or network drive must not use up every core
    static QThreadPool *pool = [] { auto *p = new QThreadPool; p->setMaxThreadCount(3); return p; }();
    watcher->setFuture(QtConcurrent::run(pool, [key, previous] {
        Result r;
        r.dirMtime = QFileInfo(key).lastModified().toMSecsSinceEpoch();
        r.checkedAt = QDateTime::currentMSecsSinceEpoch();
        if (previous.checkedAt != 0 && r.dirMtime == previous.dirMtime)
            r.urls = previous.urls; // nothing changed: no need to list the folder again
        else
            r.urls = scanFolder(key);
        return r;
    }));
}

QString ThumbSources::source(const QUrl &url, int size, const QVariant &modified) const
{
    const QDateTime t = modified.toDateTime();
    return ThumbProvider::makeSource(url, size, t.isValid() ? t.toMSecsSinceEpoch() : 0);
}

QString ThumbSources::icon(const QString &name, int size) const
{
    return QStringLiteral("image://icon/%1?%2").arg(name).arg(size);
}

QString ThumbSources::ending(const QString &fileName) const
{
    return Art::label(fileName);
}
