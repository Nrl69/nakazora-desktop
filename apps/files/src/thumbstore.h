#pragma once

#include <KFileItem>
#include <QCache>
#include <QFuture>
#include <QImage>
#include <QMultiHash>
#include <QObject>
#include <QSet>
#include <QSize>
#include <QUrl>
#include <functional>

// Thumbnails for the painted file views, kept at exactly the size they are drawn at (so drawing one is a plain copy)
// and made by KIO's preview plugins (the freedesktop thumbnail cache every other app shares).
// Only what the view asked for since its last newFrame() is fetched: an item that scrolled away is never started.
class ThumbStore : public QObject
{
    Q_OBJECT
public:
    struct Key {
        QUrl url;
        qint64 mtime = 0;   // a file that changed gets a new picture
        QSize box;          // the room it is drawn in
        bool crop = false;  // fill the box and cut off what sticks out, instead of fitting inside it
        bool operator==(const Key &) const = default;
    };
    explicit ThumbStore(QObject *parent = nullptr);

    // the picture, or null while there is none yet (it is fetched; `ready` says when to draw again)
    const QImage *get(const Key &key);
    // it was fetched and there is none: nothing more will come
    bool hasNone(const Key &key) const { return m_failed.contains(key); }
    void newFrame();

    // KIO (6.33) hands out a cached thumbnail however small it is and then makes no better one: a stale tiny
    // picture in the shared cache is stretched to the tile and stays blurry for good.
    // undersized() says a preview is that kind; dropCached() deletes its file from the cache tier (on a worker
    // thread, only when the file really is that small picture of this URL and the source is not itself that
    // small), so asking again makes a new one. The future's result: whether a file was deleted.
    static bool undersized(const QImage &got, int tier);
    static QFuture<bool> dropCached(const QUrl &url, int tier);
    // The files as KIO wants them for a preview job. Those on a network share are looked at on a thread first, because
    // KIO would do that on this one: then() is called later for them, and before this returns for any others.
    static void withItems(const QList<QUrl> &urls, QObject *context, std::function<void(const KFileItemList &)> then);

Q_SIGNALS:
    void ready();

private:
    void pump();
    void startJob(const KFileItemList &items, const QMultiHash<QUrl, Key> &wanted, int size, bool share);
    void store(const QList<Key> &keys, const QImage &full, QSet<Key> &waiting);
    static int requestSize(const Key &key);

    QCache<Key, QImage> m_cache;
    QSet<Key> m_failed, m_fetching, m_queued;
    QSet<Key> m_redoing;   // waiting while their stale cached picture is deleted
    QSet<QUrl> m_redone;   // asked again once already: what comes now is kept
    QList<Key> m_queue;
    int m_jobs[2] = {0, 0}; // running: for disks of this computer, for network shares
};

size_t qHash(const ThumbStore::Key &k, size_t seed = 0);
