#pragma once

#include <KFileItem>
#include <QHash>
#include <QImage>
#include <QObject>
#include <QPointer>
#include <QQuickAsyncImageProvider>
#include <QTimer>
#include <QUrl>
#include <QVariant>
#include <QVariantList>
#include <atomic>

class ThumbResponse;

// image://thumb/<size>/<mtime>/<base64 url>: thumbnails made by KIO's preview plugins (the same freedesktop
// thumbnail cache Dolphin and the file dialogs use). Requests are batched into a few PreviewJobs; a request the
// view drops (the item scrolled away) is cancelled before it is started.
class ThumbProvider : public QQuickAsyncImageProvider
{
public:
    ThumbProvider();
    QQuickImageResponse *requestImageResponse(const QString &id, const QSize &requestedSize) override;

    static QString makeSource(const QUrl &url, int size, qint64 mtimeMs);
    void enqueue(ThumbResponse *r);

private:
    void pump();
    void startBatch(int size, const QList<ThumbResponse *> &batch);
    void startJob(int size, const KFileItemList &items, const QHash<QUrl, QPointer<ThumbResponse>> &byUrl, bool share);

    // the provider is asked for images on the image-loading thread; everything below runs on the main thread
    QObject m_hub;
    QList<QPointer<ThumbResponse>> m_queue;
    QTimer m_timer;
    int m_running[2] = {0, 0}; // for disks of this computer, for network shares
};

class ThumbResponse : public QQuickImageResponse
{
    Q_OBJECT
public:
    ThumbResponse(const QUrl &url, int size);
    QQuickTextureFactory *textureFactory() const override;
    QString errorString() const override { return m_error; }
    void cancel() override { cancelled = true; }
    void succeed(const QImage &img);
    void fail(const QString &why);

    QUrl url;
    int size;
    bool share; // on a network share
    bool started = false;
    bool redone = false;   // its stale tiny cached picture was deleted once already (ThumbStore::dropCached)
    std::atomic<bool> cancelled{false};

private:
    QImage m_image;
    QString m_error;
};

// What a folder holds, for the pictures that peek out of its icon: up to three image URLs per local folder.
class FolderPreviews : public QObject
{
    Q_OBJECT
public:
    explicit FolderPreviews(QObject *parent = nullptr);
    // null when not scanned yet (call request), otherwise a list of file URLs (may be empty)
    // (never touches the disk: on a network drive one stat per folder tile would freeze the window)
    Q_INVOKABLE QVariant cached(const QUrl &dir);
    // as cached(), but only looks: never starts a scan (safe while a frame is being built)
    QVariant peek(const QUrl &dir) const;
    Q_INVOKABLE void request(const QUrl &dir);

Q_SIGNALS:
    // local path of the folder whose pictures are now known
    void ready(const QString &path);

private:
    struct Result {
        QVariantList urls;
        qint64 dirMtime = 0;
        qint64 checkedAt = 0; // when the folder's mtime was last compared (ms since epoch)
    };
    void scan(const QString &key, const Result &previous);
    QHash<QString, Result> m_cache;
    QHash<QString, bool> m_pending;
};

// QML-facing helpers for building image sources
class ThumbSources : public QObject
{
    Q_OBJECT
public:
    using QObject::QObject;
    Q_INVOKABLE QString source(const QUrl &url, int size, const QVariant &modified) const;
    Q_INVOKABLE QString icon(const QString &name, int size) const;
    // the ending an icon is asked for with, "" when none is written on it (Art::label)
    Q_INVOKABLE QString ending(const QString &fileName) const;
};
