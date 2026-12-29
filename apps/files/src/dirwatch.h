#pragma once

#include <QFuture>
#include <QList>
#include <QObject>
#include <QPromise>
#include <QString>
#include <functional>
#include <memory>
#include <thread>

#include "fileitem.h"

// a mount point as the mount table writes it, with its \ooo turned back into the characters they stand for
QByteArray unescapedMount(QByteArray at);
// the kind of file system `path` is on ("btrfs", "cifs" ...), from the mount table: the drive is not asked
QByteArray mountType(const QString &path);
// `path` is on a network share (sshfs, SMB, NFS ...). Known from the mount table: asking the share can take many seconds.
bool onShare(const QString &path);
// `look` runs on a thread of its own, which is never waited for (a share that is busy or gone can hold it for long)
template<typename Look>
auto aside(Look look) -> QFuture<decltype(look())>
{
    QPromise<decltype(look())> promise;
    auto future = promise.future();
    std::thread([promise = std::move(promise), look = std::move(look)]() mutable {
        promise.start();
        promise.addResult(look());
        promise.finish();
    }).detach();
    return future;
}

// Reads a local folder and then follows it, all on one thread of its own: inotify is told about the folder before the
// first name is read, so no change falls between the listing and the following, and because one thread does both, what
// it reports is always in order. Changes are gathered for a moment (at most 100 ms), the changed names are looked at
// (lstat) on the thread, and what was found is handed over in one batch. More names than fit in a batch, or a queue
// that overflowed, lists the folder anew instead.
// On a network mount inotify only sees what this computer does: there the folder's own time is looked at as well.
// The thread is never waited for: a disk that is asleep or a share that went away can hold it for many seconds.
class DirWatch : public QObject
{
    Q_OBJECT
public:
    struct Change {
        QString name;     // the name now (for a rename: the new one)
        QString oldName;  // set for a rename seen whole (both halves in one batch)
        bool exists = false;
        FileItem item;
    };
    static constexpr int kMaxBatch = 256;

    explicit DirWatch(QObject *parent = nullptr);
    ~DirWatch() override;

    // reads `dir` and follows it until stop() or the next open()
    void open(const QString &dir);
    // reads it again (or, after it failed, tries again)
    void relist();
    void stop();
    bool following() const { return m_link != nullptr; }
    // true for a folder on a disk of this computer, where inotify sees every change (not a network share or FUSE)
    static bool isLocalDisk(const QString &path);
    // the folder size from which a list is sorted on a thread (STARFILES_BIG_FOLDER: test aid)
    static int bigFolder();

Q_SIGNALS:
    // a slow or big folder being read for the first time: what there is so far
    void part(const QList<FileItem> &items);
    // read to the end. `all`: these are all its items (it was read again); otherwise the rest after the parts
    void listed(const QList<FileItem> &items, bool all);
    void changed(const QList<DirWatch::Change> &changes);
    // it can't be read: errno. Not followed any more if it is gone or closed to us; otherwise it is tried again every
    // few seconds, and listed() comes when that works
    void failed(int error);

private:
    struct Link;
    static void run(std::shared_ptr<Link> link, const QString &dir);
    std::shared_ptr<Link> m_link;
    QString m_dir;
};
