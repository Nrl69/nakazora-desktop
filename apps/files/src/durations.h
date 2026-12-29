#pragma once

#include <QHash>
#include <QObject>
#include <QProcess>
#include <QQueue>
#include <QTimer>

// How long videos and songs are, for "sort by length" and the length column. Reading a media file's duration can be slow
// or even crash on a broken file, so it is never done inside this process: each file goes to a separate, low-priority,
// memory- and time-limited ffprobe, at most three at once. Answers are cached on disk by path + size + modified time,
// so a folder is only probed once.
class Durations : public QObject
{
    Q_OBJECT
public:
    static Durations *instance();

    // seconds, or -1 when not known (yet)
    double lookup(const QString &path, qint64 size, qint64 mtimeMs) const;
    // seconds, -1 not known yet, -2 probing failed (not asked again): one lookup for both questions
    double raw(const QString &path, qint64 size, qint64 mtimeMs) const { return m_cache.value(keyFor(path, size, mtimeMs), -1); }
    // asks for files to be probed (those already known are skipped); replaces what was still waiting from earlier requests
    struct Item {
        QString path;
        qint64 size;
        qint64 mtimeMs;
    };
    void request(const QList<Item> &items);
    // asks for files to be probed first, keeping what is already waiting (the selection's total length)
    void prioritise(const QList<Item> &items);
    bool busy() const { return !m_queue.isEmpty() || m_running > 0; }

Q_SIGNALS:
    void ready(const QString &path);
    void idle(); // everything asked for is answered

private:
    Durations();
    static QString keyFor(const QString &path, qint64 size, qint64 mtimeMs);
    void pump();
    void start(const Item &item);
    void load();
    void save();

    QHash<QString, double> m_cache; // key -> seconds (-2: probing failed, don't try again)
    QQueue<Item> m_queue;
    int m_running = 0;
    bool m_dirty = false;
    QTimer m_saveTimer;
    QString m_file;
};
