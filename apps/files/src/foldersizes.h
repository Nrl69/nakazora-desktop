#pragma once

#include <QHash>
#include <QMutex>
#include <QObject>
#include <QStringList>
#include <QTimer>
#include <atomic>
#include <memory>

// Sizes of folders for the Size column, counted on request on a worker thread (one folder at a time, so a USB drive
// isn't asked for two places at once; same drive only) and remembered on disk across restarts. A folder whose own
// modified time changed since it was counted, or that was counted over a day ago, is counted again; until then the
// old number shows. A change deep inside doesn't touch the folder's own time: Refresh (F5) counts everything again.
class FolderSizes : public QObject
{
    Q_OBJECT
public:
    static FolderSizes *instance();

    struct Item {
        QString path;
        qint64 mtime; // the folder's own modified time (ms), as the listing gave it
    };
    // bytes, or -1 when never counted (any thread: asked while a frame is built)
    qint64 lookup(const QString &path) const;
    // counts these (those known and current are skipped unless `force`); replaces what was still waiting
    void request(const QList<Item> &items, bool force);
    // stops counting (the folder on show changed and nothing was asked for there)
    void cancel();

    // blocking, for the worker and the tests: apparent size of everything under `path` on its drive, hard links once
    static qint64 count(const QString &path, const std::atomic_bool &stop);

Q_SIGNALS:
    void ready(const QString &path, qint64 bytes);
    void idle();

private:
    FolderSizes();
    void pump();
    void load();
    void save();

    struct Known {
        qint64 mtime = 0;
        qint64 bytes = -1;
        qint64 counted = 0; // when, seconds since the epoch
    };
    mutable QMutex m_lock;
    QHash<QString, Known> m_cache;
    QList<Item> m_queue;
    QString m_running; // the folder being counted now ("" none)
    std::shared_ptr<std::atomic_bool> m_stop;
    bool m_dirty = false;
    QTimer m_saveTimer;
    QString m_file;
};
