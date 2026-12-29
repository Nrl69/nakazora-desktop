#pragma once

#include <KJob>
#include <QByteArray>
#include <QElapsedTimer>
#include <QList>
#include <QStringList>
#include <QTimer>
#include <atomic>
#include <functional>
#include <memory>
#include <utility>
#include <vector>

#include <unistd.h>

// The single steps on a drive, shared with the recycle bin. They go by the open folder something is in and its name there,
// so that a link put in the way meanwhile can't lead them elsewhere. All of them ask the drives: not for the main thread.
namespace Disk
{
// a file descriptor that closes itself
struct Fd {
    int fd = -1;
    Fd(int f = -1) : fd(f) {}
    Fd(Fd &&o) noexcept : fd(std::exchange(o.fd, -1)) {}
    Fd &operator=(Fd &&o) noexcept { std::swap(fd, o.fd); return *this; }
    ~Fd() { if (fd >= 0) ::close(fd); }
    explicit operator bool() const { return fd >= 0; }
};

// the mount something is on (unlike st_dev it is the same for all subvolumes of a btrfs drive seen through one mount)
quint64 mountId(int fd, const char *path, int flags);
bool plainName(const QByteArray &name);
// what is in a folder; `error` says why it couldn't be read to the end
std::vector<QByteArray> namesIn(int fd, int *error = nullptr);
// Two names that a drive can take for one have the same key: some ignore case, some leave out dots and spaces at the end
QString foldedName(const QByteArray &name);
QString foldedPath(const QString &path);
// Moves without ever replacing something (EEXIST). 0 or the error
int moveTo(int fromFd, const QByteArray &from, int toFd, const QByteArray &to);

// Deletes for good. Links are deleted, never followed, and another drive mounted in there isn't gone into. 0, ECANCELED
// or what the last thing that couldn't be deleted failed with.
struct Erasing {
    const std::atomic_bool &cancel;
    std::function<void()> gone = {};                                // one more file or folder
    std::function<void(const QByteArray &inside, int e)> kept = {}; // the way to it from where the first one is
};
int eraseTree(int at, const QByteArray &name, const Erasing &how, const QByteArray &inside = {});
}

// Copies, moves, deletes and makes files and folders of this computer (those of a mounted network drive too), on a thread
// of its own. What it can be relied on for:
// - Nothing is written over unless the item says Replace. Then the new file is written beside the old one, under a hidden
//   name, and takes its place in one step when it is whole.
// - Stopped or failed, it removes only the file it was writing. A big one has a hidden name until it is whole, so that
//   not even a crash leaves half a file that looks like a whole one (see unfinished.h).
// - A move to another drive deletes an original only when its copy has reached that drive and the original is still what
//   was copied. The folders they were in are only ever removed when empty, and a drive mounted in one stays as it is.
// - A folder that takes the place of a file: that file is only deleted when all of the folder is there.
// - One file that can't be copied doesn't stop the others: they are listed at the end. A drive that is full or gone does.
// Permissions, times, tags (extended attributes) and access lists come along; links are copied as links.
class FileJob : public KJob
{
    Q_OBJECT

public:
    enum Clash {
        Fail,    // the name has to be free
        Merge,   // a folder goes into the one that is there; a file's name has to be free
        Replace, // a folder goes into the one that is there; a file takes the place of a file
    };
    struct Item {
        QString from;
        QString to; // with its name
        Clash clash = Fail;
        bool move = false;
    };
    // one after the other, in this order
    static FileJob *transfer(const QList<Item> &items);
    static FileJob *erase(const QStringList &paths);
    static FileJob *makeFolder(const QString &path);
    static FileJob *makeFile(const QString &path, const QByteArray &data);
    static FileJob *makeLinks(const QList<Item> &items); // `to` becomes a link to `from`
    // Permissions, rwxrwxrwx. With `inside` everything in the folder gets them too, but only a file that could be run
    // before can be run after
    static FileJob *setMode(const QString &path, uint mode, bool inside);
    // Undoing. Copies nobody has changed whose originals are still there are deleted; of the others, rest() says what is
    // left. They were made between `begun` and `ended` (seconds since 1970; 0: not known)
    static FileJob *takeBackCopies(const QList<Item> &items, qint64 begun, qint64 ended = 0);
    static FileJob *takeBackFolder(const QString &path); // when it is empty
    static FileJob *takeBackLinks(const QList<Item> &items);
    static FileJob *takeBackEmptyFile(const QString &path); // when nothing was written into it

    void start() override;

    // Known when the job has ended, cancelled or not:
    // The items of which anything has arrived (or was taken back), without those that replaced something: that is gone. A
    // move that left something behind has Merge here, which is what moving it back takes.
    QList<Item> done() const;
    QStringList rest() const;
    // Of done(), what was moved but is also still where it was, in part or whole: both its places
    QSet<QString> partly() const;
    QStringList replaced() const; // where something was replaced, or a folder put into the one that was there
    bool cancelled() const;
    QStringList gone() const; // what was moved or deleted and has nothing left where it was

protected:
    bool doKill() override;

private:
    enum Kind { Transfer, Erase, MakeFolder, MakeFile, MakeLinks, SetMode, TakeBackCopies, TakeBackFolder, TakeBackLinks, TakeBackEmptyFile };
    struct State;
    struct Worker;
    FileJob(Kind kind, const QList<Item> &items);
    void report();
    void tellOthers() const;
    std::shared_ptr<State> m_state;
    QTimer m_timer;
    QElapsedTimer m_clock; // since the speed was last worked out
    qulonglong m_lastBytes = 0;
};
