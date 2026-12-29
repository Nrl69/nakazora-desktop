#pragma once

#include "filejob.h"
#include "trashbin.h"

#include <KIO/FileUndoManager>
#include <KJob>
#include <QFileInfo>
#include <QFuture>
#include <QHash>
#include <QObject>
#include <QPointer>
#include <QSet>
#include <QTimer>
#include <QUrl>
#include <QVariantList>
#include <functional>
#include <optional>
#include <utility>

// Everything that changes files: copy, move, trash, delete, rename, new folder, undo, clipboard. Files of this computer
// are done by FileJob and BinJob, addresses like sftp:/ by KIO.
// Name clashes are settled here before a job starts (the user is asked through the `conflict` signal), so no KIO
// dialog is ever needed and nothing is overwritten without an answer.
class FileOps : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList jobs READ jobs NOTIFY jobsChanged)
    Q_PROPERTY(bool canUndo READ canUndo NOTIFY undoChanged)
    Q_PROPERTY(bool canRedo READ canRedo NOTIFY undoChanged)
    Q_PROPERTY(QString undoText READ undoText NOTIFY undoChanged)
    Q_PROPERTY(bool clipboardHasFiles READ clipboardHasFiles NOTIFY clipboardChanged)
    Q_PROPERTY(bool clipboardIsCut READ clipboardIsCut NOTIFY clipboardChanged)
    // a copied picture (a screenshot, "Copy image" in a browser): Paste saves it as a file
    Q_PROPERTY(bool clipboardHasImage READ clipboardHasImage NOTIFY clipboardChanged)
    // the items waiting to be moved by a paste (cut): the views show them dimmed, like Explorer
    Q_PROPERTY(QStringList cutUrls READ cutUrls NOTIFY clipboardChanged)

public:
    enum ConflictAction { Replace = 0, Skip = 1, KeepBoth = 2 };
    Q_ENUM(ConflictAction)

    explicit FileOps(QObject *parent = nullptr);

    QVariantList jobs() const;
    bool canUndo() const;
    bool canRedo() const;
    QString undoText() const;
    bool clipboardHasFiles() const;
    bool clipboardIsCut() const;
    bool clipboardHasImage() const;
    QStringList cutUrls() const;
    // nothing running, no name clash waiting for an answer, and no share to answer before something can start
    bool idle() const { return m_tracked.isEmpty() && !m_transfer.active && m_asking == 0; }

    Q_INVOKABLE void copyToClipboard(const QList<QUrl> &urls);
    Q_INVOKABLE void cutToClipboard(const QList<QUrl> &urls);
    // Esc after a cut: the files are no longer waiting to be moved
    Q_INVOKABLE void cancelCut();
    Q_INVOKABLE void paste(const QUrl &destDir);
    Q_INVOKABLE void copyTo(const QList<QUrl> &urls, const QUrl &destDir);
    Q_INVOKABLE void moveTo(const QList<QUrl> &urls, const QUrl &destDir);
    // modifiers: Qt::KeyboardModifiers as int. Ctrl copies, Shift moves, otherwise the same drive moves and another copies.
    Q_INVOKABLE void drop(const QList<QUrl> &urls, const QUrl &destDir, int modifiers);
    // true once after a drop on a window of ours
    bool droppedHere() { return std::exchange(m_droppedHere, false); }
    // An item in the recycle bin dropped elsewhere is taken out of it (Ctrl: copied out), wherever it lay before; anything
    // dropped onto the bin is thrown away.
    Q_INVOKABLE void trash(const QList<QUrl> &urls);
    // the same items as other programs can use them: one in the recycle bin as the file it is
    Q_INVOKABLE QList<QUrl> realUrls(const QList<QUrl> &urls) const;
    Q_INVOKABLE void remove(const QList<QUrl> &urls);
    Q_INVOKABLE void restore(const QList<QUrl> &urls);
    Q_INVOKABLE void emptyTrash();
    Q_INVOKABLE void newFolder(const QUrl &parent, const QString &name);
    Q_INVOKABLE void newFile(const QUrl &parent, const QString &name);
    // Takes everything inside the given folders out into `dest` (their parent); a folder that is left empty goes to the bin.
    Q_INVOKABLE void moveOutOfFolders(const QList<QUrl> &folders, const QUrl &dest);
    Q_INVOKABLE void rename(const QUrl &url, const QString &newName);
    // `name` as it can be stored in `dir`: on a Windows-format drive every ":" becomes the look-alike "꞉" (see fileops.cpp)
    Q_INVOKABLE QString nameForDrive(const QUrl &dir, const QString &name) const;
    // Several items get one name and a number, like Explorer: "Trip (1).jpg", "Trip (2).png", ... in the order given,
    // each keeping its own extension. `typed` is the name typed on `edited` (one of them). One undo step takes it all back.
    Q_INVOKABLE void renameMany(const QList<QUrl> &urls, const QUrl &edited, const QString &typed);
    // A copy of each item next to it: "name (copy).ext"
    Q_INVOKABLE void duplicate(const QList<QUrl> &urls);
    // Shortcuts (symbolic links) to these items, put in `destDir`; a name that is taken there becomes "name (shortcut).ext"
    Q_INVOKABLE void makeShortcuts(const QList<QUrl> &urls, const QUrl &destDir);
    // "Paste shortcut": shortcuts to the copied items
    Q_INVOKABLE void pasteShortcuts(const QUrl &destDir) { makeShortcuts(clipboardUrls(nullptr), destDir); }
    Q_INVOKABLE void undo();
    Q_INVOKABLE void redo();
    Q_INVOKABLE void cancelJob(int id);
    Q_INVOKABLE void debugFakeJob();
    // shows a job somebody else started (unpacking an archive) in the progress panel; the starter reports its failures itself
    void trackExternal(KJob *job, const QString &title);
    Q_INVOKABLE void resolveConflict(int action, bool applyToAll);
    Q_INVOKABLE void cancelConflict();
    Q_INVOKABLE QString uniqueName(const QUrl &dir, const QString &name, const QString &marker = QStringLiteral("copy")) const;

Q_SIGNALS:
    void jobsChanged();
    // the last running job just ended: what is on disk is final, a folder view can look again at once instead of waiting for the file watch
    void allJobsFinished();
    // these are being moved to the bin right now
    void leaving(const QList<QUrl> &urls);
    void undoChanged();
    void clipboardChanged();
    // something finished that a new item was created by: select it
    void created(const QUrl &url);
    // {name, isDir, srcSize, srcDate, dstSize, dstDate, left}: a name already exists in the destination
    void conflict(const QVariantMap &info);
    void toast(const QString &text);
    void failed(const QString &title, const QString &text);

private:
    // what is known of a source and of what has its name in the destination
    struct Found {
        bool exists = false;
        bool same = false; // the very same file or folder
        QFileInfo src;
        QFileInfo dst;
    };
    static Found findOut(const QUrl &src, const QUrl &dst);
    struct Out { // an item on its way out of the recycle bin
        QUrl inBin;
        QUrl target;
        bool replace = false;
    };
    struct Transfer {
        QList<QUrl> srcs;
        QUrl dest;
        bool move = false;
        int next = 0;
        int forAll = -1;
        bool forOwnToo = false; // it was said of two of its own items for one place, not only of what was there before
        QList<QUrl> plain;
        QList<QUrl> overwrite;
        QList<QPair<QUrl, QUrl>> keepBoth;
        // lower-case name -> the source that takes it in the destination, also in the place of what is there: two sources can have the same name (the files
        // of several folders moved out together), and the disk can't tell until the first one has been moved
        QHash<QString, QUrl> claimed;
        int skipped = 0;
        bool active = false;
        // from or to a share: looked up beforehand, one for each of `srcs`, and the names (lower case) in the destination
        bool looking = false;
        QList<Found> found;
        std::optional<QSet<QString>> there;
        QHash<QUrl, QString> binned; // of `srcs`, those in the recycle bin: the names they had
        QList<QUrl> emptied; // the folders that moveOutOfFolders empties with it
        QString nameOf(const QUrl &src) const { return binned.value(src, src.fileName()); }
    };
    struct Tracked {
        int id = 0;
        QPointer<KJob> job;
        QString title;
        int percent = 0;
        qulonglong speed = 0;
        qulonglong processedBytes = 0;
        qulonglong totalBytes = 0;
        qulonglong processedFiles = 0;
        qulonglong totalFiles = 0;
        QString current; // the file being handled right now
        bool shown = false;
    };
    void trashEmptied();
    // What FileJob and BinJob did isn't in KIO's list of things to undo: both lists number their steps from the same
    // counter, and the newest of the two is the one to undo
    struct OwnStep {
        enum Kind {
            IntoBin, OutOfBin, MadeFile,         // `items` (a new file is undone into the bin)
            Copied, Moved, Renamed, Folder, Links // `files`
        };
        Kind kind = IntoBin;
        quint64 serial = 0;
        QList<BinJob::Step> items = {};
        QList<FileJob::Item> files = {};
        qint64 begun = 0; // when it was done, until `ended`
        qint64 ended = 0;
        quint64 since = 0;  // the last of m_replaced when it was begun
        bool tried = false; // undoing it (or doing it again) failed once
    };
    // How the job of a step ended
    struct End {
        bool ok = false;
        bool cancelled = false;
        QStringList replaced = {};     // where something was put in the place of something else
        QSet<QString> partly = {};     // FileJob::partly
    };
    static End endOf(const FileJob *job);
    bool ownStepIsNext() const;
    // What a job has done by its end can be undone: `step`, with nothing in it when that is nothing. `redone`: the number
    // the step had before it was undone. It keeps it, as KIO's own steps do
    void remember(const OwnStep &step, quint64 redone, const End &end);
    // starts the job; what it has done by its end can be undone
    void run(FileJob *job, OwnStep::Kind kind, const QString &title, std::function<void(bool)> done = {}, quint64 redone = 0);
    // A step that was undone (or done again) in two goes is one again when both of its parts are in the same list
    void keep(OwnStep step); // to be undone, in the order they were done
    void keepForRedo(OwnStep step);
    static void join(OwnStep &step, OwnStep other);
    // takes out what was done; false: that was all of it
    static bool leave(OwnStep &step, const OwnStep &did, const QSet<QString> &partly);
    // `back`: what of it was undone
    void undone(OwnStep step, OwnStep back, const End &end);
    void nothingToRedo();
    void throwAway(const QList<QUrl> &urls, quint64 redone = 0);
    void takeOut(const QList<Out> &items, bool move);
    // `later`: what replaces something, when the others are out (what it replaces may be one of them)
    void moveOut(const QList<BinJob::Step> &steps, const QList<Out> &later = {}, quint64 redone = 0);
    // to where a move can't take them. `then` gets those that arrived and replaced nothing, and where something was replaced
    void bring(const QList<Out> &items, const QString &title, std::function<void(const QList<BinJob::Step> &, const QStringList &)> then = {});
    void copyBack(const QList<BinJob::Step> &steps);
    void transferByKio(const Transfer &t);
    void markChanged(); // jobsChanged, at most every 100 ms while a big copy reports progress constantly

    void startTransfer(const QList<QUrl> &srcs, const QUrl &dest, bool move, const QList<QUrl> &emptied = {});
    void advanceTransfer();
    void finishTransfer();
    // looks something up in `dir` and goes on with what it found: at once, or on a share (which can take many seconds
    // to answer) without holding the window up
    template<typename Look, typename Then>
    void lookUp(const QUrl &dir, Look look, Then then);
    template<typename T>
    void tellIfSlow(const QFuture<T> &answer);
    // a new item being made on a share: asked for again meanwhile, it isn't made twice. false: it is being made
    bool startMaking(const QUrl &wanted);
    void settled(); // something has ended: is that all?
    void track(KJob *job, const QString &title, std::function<void(bool)> done = {}, bool quiet = false);
    QString describe(const char *verb, const QList<QUrl> &urls, const QUrl &dest) const;
    static QList<QUrl> clipboardUrls(bool *cut);
    void putOnClipboard(const QList<QUrl> &urls, bool cut);
    void pasteImage(const QUrl &destDir);

    Transfer m_transfer;
    QList<Tracked> m_tracked;
    QList<QUrl> m_emptyAfterMove; // folders to put in the bin once moveOutOfFolders has emptied them
    QSet<QUrl> m_making; // see startMaking
    bool m_droppedHere = false;
    int m_asking = 0; // how many lookUp()s wait for a share
    QList<OwnStep> m_ownUndo;
    QList<OwnStep> m_ownRedo;
    QList<bool> m_redoOrder; // what was undone, the last one last: ours (true) or KIO's
    bool m_ownUndoing = false; // a step of ours is being undone or done again
    OwnStep m_redoing;         // which one, when it is done again
    bool m_newSince = false;   // something new was done since that began
    // where something was replaced while other jobs were running: what those brought there isn't there any more either
    struct Replaced {
        quint64 at;
        QSet<QString> places; // Disk::foldedPath
    };
    quint64 m_replacements = 0; // counts them
    QList<Replaced> m_replaced;
    static void leaveOut(OwnStep &step, const QSet<QString> &places);
    bool m_kioRedoing = false;
    QTimer m_changeTimer;
    int m_nextId = 1;
    bool m_recording = false;
};
