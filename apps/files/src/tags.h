#pragma once

#include <QHash>
#include <QMutex>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QUrl>
#include <atomic>

// Colour tags, kept with the file itself in the extended attribute "user.xdg.tags" (a comma-separated list, the
// freedesktop name Dolphin and other KDE apps use), so they move with the file and other apps see them. The colours are
// stored as plain tag names (Red, Orange, …); any other tag a file has is kept untouched.
//
// Reading an attribute touches the disk, which the main thread must never do: the views ask with peek() (answers from
// memory, and asks for a read when the file is unknown), a worker thread reads, and ready() names what came in.
// peek() is called while a frame is built, on the render thread, so the cache is behind a mutex.
class Tags : public QObject
{
    Q_OBJECT
public:
    static Tags *instance();

    // the tag names that are colours, in menu order, and the colour each is drawn in
    static const QStringList &colourNames();
    static QColor colourOf(const QString &tag);

    // the file's tags if known; when not, `known` is false and a read is queued (any thread)
    QStringList peek(const QString &path, bool *known = nullptr);
    // reads every one of these that isn't known yet (a filter needs all of a folder, not just what is on screen)
    void want(const QStringList &paths);
    // reads still waiting or running
    bool busy();
    // forgets what was read for the items of a folder (it is listed again: a tag set by another app shows up)
    void forgetFolder(const QString &dir);

    // whether files in this folder can carry tags (a local drive whose file system keeps extended attributes)
    Q_INVOKABLE bool canTag(const QUrl &folder) const;
    // adds the tag to each file (on = true) or takes it off; other tags stay. Done on the worker thread.
    Q_INVOKABLE void setTag(const QList<QUrl> &urls, const QString &tag, bool on);
    // takes every colour tag off (other tags stay)
    Q_INVOKABLE void clearColours(const QList<QUrl> &urls);
    // whether all of these files are known to carry the tag (for the menu's tick)
    Q_INVOKABLE bool allHave(const QList<QUrl> &urls, const QString &tag);

    // blocking, for the worker and the tests
    static QStringList readFrom(const QString &path, int *err = nullptr);
    static int writeTo(const QString &path, const QStringList &tags); // 0 or errno

Q_SIGNALS:
    void ready(const QStringList &paths);
    void failed(const QString &text);

private:
    Tags();
    void schedule();
    void pump();
    void change(const QList<QUrl> &urls, const QString &tag, int how); // how: 1 add, 0 remove, -1 remove all colours

    QMutex m_lock;
    QHash<QString, QStringList> m_cache;
    QSet<QString> m_pending; // asked for, not read yet
    QStringList m_queue;
    std::atomic_bool m_scheduled{false};
    bool m_running = false;
};
