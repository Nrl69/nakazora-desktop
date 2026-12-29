#pragma once

#include <QMutex>
#include <QObject>
#include <QVariantList>
#include <atomic>
#include <memory>
#include <thread>
#include <vector>

// "Disk usage" for one folder and everything under it on the same drive: what takes the space, biggest first, and a
// treemap of it; also a duplicate finder. All reading happens on a thread of its own; one scan at a time per window.
//  - Sizes are the space files take on the drive (blocks), a file with several names counted once.
//  - Folders keep every subfolder and their 200 biggest files; the smaller files of a folder are one "other files" item.
//  - Duplicates: files of the same size, then the same first 64 KB, then the same whole content (SHA-256).
class DiskUsage : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
public:
    explicit DiskUsage(QObject *parent = nullptr);
    ~DiskUsage() override;

    bool busy() const { return m_busy; }

    Q_INVOKABLE void scan(const QString &path);
    Q_INVOKABLE void cancel();
    // a scanned folder: {path, parent ("" at the top of the scan), size, files, items: [{name, path, size, dir, count}]}
    // biggest first; {} when the path is not part of the last scan
    Q_INVOKABLE QVariantMap folder(const QString &path) const;
    // treemap rectangles [{x, y, w, h}] for sizes sorted biggest first
    Q_INVOKABLE QVariantList layout(const QVariantList &sizes, double width, double height) const;

    Q_INVOKABLE void findDuplicates(const QString &path);
    // Checks each chosen extra copy again right before it goes: unchanged since the search (size and time), and the
    // copy kept in its group still there and unchanged. items: [{path, size, mtime, keep, keepMtime}].
    // trashChecked(ticket, urls that passed, how many were left out)
    Q_INVOKABLE void checkBeforeTrash(const QVariantList &items, const QString &ticket);

    struct Node {
        QString name;
        Node *parent = nullptr;
        qint64 size = 0;
        qint64 files = 0;
        std::vector<std::unique_ptr<Node>> dirs;
        std::vector<std::pair<QString, qint64>> big; // the biggest files right in this folder
        qint64 otherSize = 0;
        qint64 otherCount = 0;
    };
    // test aids: the scan and the duplicate search, blocking
    static std::unique_ptr<Node> scanTree(const QString &path, const std::atomic_bool &stop, const std::function<void(qint64, qint64)> &progress = {});
    static QVariantList duplicates(const QString &path, const std::atomic_bool &stop, qint64 *wasted,
                                   const std::function<void(const QString &, qint64, qint64)> &progress = {});

Q_SIGNALS:
    void busyChanged();
    void scanProgress(qint64 files, qint64 bytes);
    void scanDone(const QString &path, const QString &error);
    void duplicateProgress(const QString &stage, qint64 done, qint64 total);
    // groups: [{size, files: [{path, mtime}]}] newest copy first in each, biggest waste first
    void duplicatesDone(const QString &path, const QVariantList &groups, qint64 wasted, const QString &error);
    void trashChecked(const QString &ticket, const QList<QUrl> &urls, int leftOut);

private:
    void startWork(std::function<void()> work);
    void setBusy(bool on);
    const Node *find(const QString &path) const;

    std::thread m_worker;
    std::atomic_bool m_stop{false};
    bool m_busy = false;
    mutable QMutex m_lock;
    std::unique_ptr<Node> m_root;
    QString m_rootPath;
};
