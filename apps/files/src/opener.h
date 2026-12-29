#pragma once

#include <KJob>
#include <QJSValue>
#include <QObject>
#include <QDateTime>
#include <QDeadlineTimer>
#include <QHash>
#include <QImage>
#include <QPoint>
#include <QSet>
#include <QPointer>
#include <QQuickWindow>
#include <QTimer>
#include <atomic>
#include <functional>
#include <memory>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>

// Opening files with applications, the "Open with" list, and the details shown in Properties.
class Opener : public QObject
{
    Q_OBJECT
    // The window of ours the user used last. Questions and messages about a file job belong in that one only
    // (every window hears the same signals).
    Q_PROPERTY(QQuickWindow *frontWindow READ frontWindow NOTIFY frontWindowChanged)
public:
    explicit Opener(QObject *parent = nullptr);
    Q_INVOKABLE void open(const QList<QUrl> &urls);
    Q_INVOKABLE bool isFile(const QString &path) const;
    Q_INVOKABLE bool pathExists(const QString &path) const;
    Q_INVOKABLE bool urlExists(const QUrl &url) const;
    Q_INVOKABLE bool isFileUrl(const QUrl &url) const;
    // a place on a network share, which can take many seconds to answer (known without asking it)
    Q_INVOKABLE bool onShare(const QUrl &url) const;
    Q_INVOKABLE QString pathOf(const QUrl &url) const { return url.isLocalFile() ? url.toLocalFile() : url.toString(); }
    // Questions that must not hold the window up: `then` is called with the answer. For a disk of this computer that
    // happens before the call returns; a share is asked on a thread and `then` called when it answers, unless `asker`
    // (an item of the window) is gone by then.
    // {exists, isFile, folderExists}: the last one is about the folder it is in
    Q_INVOKABLE void look(const QUrl &url, QObject *asker, const QJSValue &then);
    // info() and, as `permBits`, permissionsOf()
    Q_INVOKABLE void details(const QUrl &url, QObject *asker, const QJSValue &then);
    Q_INVOKABLE void startOfText(const QUrl &url, int maxBytes, QObject *asker, const QJSValue &then);
    Q_INVOKABLE void suggestArchiveName(const QList<QUrl> &urls, const QString &suffix, QObject *asker, const QJSValue &then);
    // puts the paths of these items (one per line; a URL for places that have no path) on the clipboard as text
    Q_INVOKABLE void copyPaths(const QList<QUrl> &urls);
    Q_INVOKABLE QVariantList appsFor(const QString &mimeType) const;
    Q_INVOKABLE void openWith(const QString &serviceId, const QList<QUrl> &urls);
    // "Choose another app…": every app with a launcher entry, by name: {id, name, icon}
    Q_INVOKABLE QVariantList allApps() const;
    // from now on files of this type open with this app
    Q_INVOKABLE void setDefaultApp(const QString &mimeType, const QString &serviceId);
    // Address bar: the folders that what was typed so far could become ("/ho" -> "/home/"). Looked up off the main
    // thread (a sleeping drive must not freeze the window); the answer comes as completionsReady with the same text.
    Q_INVOKABLE void requestCompletions(const QString &typed, bool hidden);
    // Quick look: the start of a text file ("" when it is not text or can't be read)
    Q_INVOKABLE static QString readText(const QUrl &url, int maxBytes);
    // Ctrl+N: another file manager window showing this folder (made by the application)
    Q_INVOKABLE void newWindow(const QUrl &folder) { Q_EMIT newWindowRequested(folder); }
    QQuickWindow *frontWindow() const { return m_front; }
    void setFrontWindow(QQuickWindow *w);
    Q_INVOKABLE void openTerminal(const QUrl &dir);
    Q_INVOKABLE static QVariantMap info(const QUrl &url);
    // total size of a folder, counted in the background: running totals and the end come as dirSizeReady.
    // A local folder is walked on a thread and only on its own drive (other drives and network mounts inside it are
    // not entered); anything else goes through KIO. A new count, or stopMeasuring, ends the one before.
    Q_INVOKABLE void measureFolder(const QUrl &url);
    Q_INVOKABLE void stopMeasuring();
    ~Opener() override;
    Q_INVOKABLE QString formatSize(qlonglong bytes) const;
    // how much room is left on the drive this folder is on (asked in the background: a network drive can be slow)
    Q_INVOKABLE void requestFreeSpace(const QUrl &url);

    // Extra menu entries for these items: our own extract and compress entries, and the "service menus" other apps
    // install in kio/servicemenus. Each entry: {id, text, icon}.
    Q_INVOKABLE QVariantList extraActions(const QList<QUrl> &urls, const QString &mimeType) const;
    Q_INVOKABLE void runExtraAction(const QString &id, const QList<QUrl> &urls);

    // Properties: the mode bits (0755 style) and the owner of a local file, and changing the mode (a folder's too, with its contents).
    // Extracting an archive into a chosen folder (bsdtar with a progress card; 7z when that can't do it);
    // `extractFinished` says how it went.
    // `password`: for a locked archive (asked for with `passwordNeeded` when the first try finds it locked)
    Q_INVOKABLE void extractArchive(const QString &archivePath, const QString &destDir, bool openAfter, const QString &password = QString());
    // True for an archive with no other app chosen for its type (Nakazora Files itself counts as none): opening it brings our own extract dialog
    // instead. An archive type the user gave to another app (a .jar to a launcher) still opens in that app.
    Q_INVOKABLE bool extractsOnOpen(const QUrl &url) const;
    // What an archive holds, for the extract dialog: `archiveListed` brings the files (name, size as text), how many
    // there are in all (the list stops at 3000), a line like "166 files · 1.4 GB", or why it couldn't be read.
    Q_INVOKABLE void listArchive(const QString &archivePath);
    // The archive window (like 7-Zip): readArchive reads what the archive holds (`archiveRead` when done),
    // archiveFolder gives one of its folders ("" = the top): folders first, each {name, path, dir, size, icon}.
    // pullOut unpacks chosen items into a hidden folder beside the archive, so they can be opened or dragged
    // somewhere (`pulledOut` brings where they are). That folder is removed when the last window of the archive closes,
    // or later, as soon as nothing reads from it any more: a copy that is running, Nakazora View. Nobody can tell when
    // another program is done with a file (opened with it, or dragged to it), so then it stays until Nakazora Files quits.
    // Making archives. compressFormats: the kinds whose tool is installed, each
    // {format, text, suffix, lockable}. freeArchiveName: a name (without the ending) nothing beside the items has.
    // compress packs the items into <their folder>/<name><suffix>: a progress card, then `compressFinished`.
    // level 0 none, 1 fast, 2 normal, 3 smallest; password and splitMb (0 = one file) for zip and 7z only.
    Q_INVOKABLE QVariantList compressFormats() const;
    Q_INVOKABLE static QString freeArchiveName(const QList<QUrl> &urls, const QString &suffix);
    Q_INVOKABLE void compress(const QList<QUrl> &urls, const QString &name, int format, int level, const QString &password, int splitMb);
    Q_INVOKABLE void readArchive(const QString &archivePath);
    struct ArcFile {
        QString path; // as shown: no "./" in front
        qint64 size = 0; // -1: the archive doesn't say
    };
    // the files of an archive that was read (null: not read, or not yet), for ArchiveModel
    const QList<ArcFile> *arcFiles(const QString &archivePath) const;
    Q_INVOKABLE void unlockArchive(const QString &archivePath, const QString &password);
    Q_INVOKABLE QVariantList archiveFolder(const QString &archivePath, const QString &inner) const;
    Q_INVOKABLE void pullOut(const QString &archivePath, const QStringList &innerPaths, const QString &ticket);
    Q_INVOKABLE void forgetArchive(const QString &archivePath);
    // Drags what was pulled out of an archive (`uriList`: the addresses, one a line); `dragEnded` comes when it is over
    Q_INVOKABLE void dragOut(const QString &archivePath, const QString &uriList, const QImage &badge, const QPoint &hotSpot);
    class QMimeData *filesToDrag(const QString &archivePath, const QString &uriList);
    // running: true while a copy or the like runs, which could be reading from such a folder
    // droppedHere: true once after something was dropped on a window of ours
    void setFileOps(std::function<bool()> running, std::function<bool()> droppedHere)
    {
        m_jobsRunning = std::move(running);
        m_droppedHere = std::move(droppedHere);
    }
    // Changing an archive from its window: zip, 7z and plain tar, with 7z (a locked, split or other kind of
    // archive is read-only). Each change shows a progress card and ends with `archiveEdited`; when it worked the
    // contents are read again (`archiveRead`). Nothing can be taken out while a change runs.
    Q_INVOKABLE bool archiveEditable(const QString &archivePath) const;
    // a file or a folder of that path is in the archive
    Q_INVOKABLE bool archiveHas(const QString &archivePath, const QString &innerPath) const;
    Q_INVOKABLE void archiveDelete(const QString &archivePath, const QStringList &innerPaths);
    // a new name in the same folder
    Q_INVOKABLE void archiveRename(const QString &archivePath, const QString &innerPath, const QString &newName);
    // Adds files and folders into the folder `inner` ("" = the top). Files that are already there under the same
    // name are only written over with `replace`: without it `archiveAddAsks` says how many there are and nothing
    // is changed. A folder goes into a folder of the same name (what is in both is replaced, the rest stays).
    Q_INVOKABLE void archiveAdd(const QString &archivePath, const QString &inner, const QList<QUrl> &urls, bool replace);
    // reads every file of the archive to see that it is whole (`archiveTested`)
    Q_INVOKABLE void testArchive(const QString &archivePath);
    // {kind, files, folders, size, packed, ratio, modified, where, editable}: texts ready to show
    Q_INVOKABLE QVariantMap archiveInfo(const QString &archivePath) const;
    // The folder picker for the extract dialog is one of our own dialog windows (made by the application).
    using ChooserFactory = std::function<QQuickWindow *(const QVariantMap &params)>;
    void setChooserFactory(ChooserFactory f) { m_chooserFactory = std::move(f); }
    Q_INVOKABLE void pickFolder(const QUrl &start);
    // "photos.tar.gz" -> "photos": the name of the folder an archive is extracted into
    Q_INVOKABLE QString archiveFolderName(const QString &archivePath) const;

    Q_INVOKABLE static int permissionsOf(const QUrl &url);
    Q_INVOKABLE QString currentUser() const;
    // `name`: what it is to be called when they are set (they are set by the name it has)
    Q_INVOKABLE void setPermissions(const QUrl &url, int mode, bool recursive, const QString &name = {});
    // the view a folder was last set to (view, icon, sort, desc, group); empty when it was never changed there
    Q_INVOKABLE QVariantMap folderView(const QUrl &url);
    Q_INVOKABLE void setFolderView(const QUrl &url, const QVariantMap &view);
    // every folder goes back to the normal defaults
    Q_INVOKABLE void forgetFolderViews();
    // MD5, SHA-1 and SHA-256 of a file, read once on a thread (hashProgress / hashDone); one at a time
    Q_INVOKABLE void hashFile(const QUrl &url);
    Q_INVOKABLE void cancelHash();
    // the programs that have these files open, or work inside these folders (holdersFound, answered from a thread)
    Q_INVOKABLE void findHolders(const QList<QUrl> &urls, const QString &ticket);
    // shows the files in Nakazora View (the running one, else a new one beside this program), starting at `index`;
    // lookFailed(ticket) when it can't be started, so the built-in quick look shows the item instead.
    // `index` -1: one file, and Nakazora View lists its folder itself. `opened`: so many of the files, from `index` on, were
    // opened, not just looked at, and go into the list of recent files
    Q_INVOKABLE void lookWith(const QStringList &paths, int index, const QString &ticket, int opened = 0);
    // Nakazora View is the default app for this type
    Q_INVOKABLE bool opensInStarView(const QString &mimeType) const;
    // an archive type Nakazora Files can list (quick look shows what it holds)
    Q_INVOKABLE bool isArchive(const QString &mimeType) const;
    // Convert ▸ for files of one kind ("image", "video", "audio"): [{id, text}] of the formats whose tool is installed
    Q_INVOKABLE QVariantList convertFormats(const QString &kind) const;
    // a converted copy beside each file, with a progress card; convertFailed(text) with the tool's own words
    Q_INVOKABLE void convert(const QList<QUrl> &urls, const QString &format);
    // two text files side by side (quick look with two selected): textsCompared brings rows
    // {l, r, ln, rn, kind: "same"/"changed"/"removed"/"added"}, "" texts and 0 numbers where a side has no line
    Q_INVOKABLE void compareTexts(const QUrl &left, const QUrl &right, const QString &ticket);
    // the same, blocking: [{pid, name, what}], this user's programs only (others' /proc entries can't be read)
    static QVariantList holdersOf(const QStringList &paths);
    // "Firefox (1234), bash (99)"
    static QString holderNames(const QVariantList &holders);

Q_SIGNALS:
    void toast(const QString &text);
    void lookFailed(const QString &ticket);
    void convertFailed(const QString &text);
    void textsCompared(const QString &ticket, const QVariantList &rows, int changes, const QString &error);
    void frontWindowChanged();
    void newWindowRequested(const QUrl &folder);
    void completionsReady(const QString &typed, const QStringList &paths);
    void failed(const QString &text);
    void permissionsChanged(bool ok, const QString &error);
    void renameWanted(const QUrl &url, const QString &name);
    // a job to show in the progress panel (unpacking an archive)
    void progressJob(KJob *job, const QString &title);
    void extractFinished(bool ok, const QString &destDir, bool openAfter, const QString &error);
    void compressFinished(bool ok, const QString &archivePath, const QString &error);
    void folderPickCanceled(); // the folder picker was closed without a choice
    void archiveEdited(const QString &archivePath, bool ok, const QString &error);
    void archiveAddAsks(const QString &archivePath, const QString &inner, const QList<QUrl> &urls, int alreadyThere);
    void archiveTested(const QString &archivePath, bool ok, const QString &text);
    void archiveListed(const QString &archivePath, const QVariantList &files, int total, const QString &summary, const QString &error);
    void archiveRead(const QString &archivePath, const QString &summary, const QString &error);
    // the archive window must ask for the password (`wrong`: the one it has didn't fit)
    void archiveLocked(const QString &archivePath, bool wrong);
    void passwordNeeded(const QString &archivePath, const QString &destDir, bool openAfter, bool wrong);
    void filesLeftOut(const QStringList &names);
    void pulledOut(const QString &ticket, const QList<QUrl> &urls, const QString &error);
    void dragEnded(const QString &archivePath);
    void folderPicked(const QString &path);
    // answer to requestFreeSpace: "" when the place can't say
    void freeSpaceReady(const QUrl &url, const QString &text);
    void dirSizeReady(const QUrl &url, qlonglong bytes, int files, int dirs, bool done);
    void hashProgress(const QUrl &url, double fraction);
    // error is "" on success; all three empty when cancelled
    void hashDone(const QUrl &url, const QString &md5, const QString &sha1, const QString &sha256, const QString &error);
    void holdersFound(const QString &ticket, const QVariantList &holders);

private Q_SLOTS:
    void onPickerChosen(const QVariant &urls, const QString &filter);
    void onPickerCanceled();

private:
    static QVariantMap farDetails(const QUrl &url);
    struct Asked {
        QPointer<QObject> asker;
        QJSValue then;
    };
    QHash<quint64, Asked> m_asked; // kept here: a QJSValue may only be let go of on this thread
    quint64 m_asks = 0;
    template<typename Look>
    void ask(const QUrl &place, QObject *asker, const QJSValue &then, Look look);
    void answer(quint64 id, const QVariant &found);
    // look() on a thread for a path on a share, else here and now; then(its answer) on this one
    template<typename Look, typename Then>
    void lookUp(const QString &path, Look look, Then then);
    void launch(const class KService &service, const QList<QUrl> &urls);
    void openOnShare(const QUrl &url);
    void startExtract(const QString &archivePath, const QString &destDir, bool openAfter, const QString &password, bool sevenZ);
    // `files`: every file that comes with the members
    void startPull(const QString &archivePath, const QStringList &members, const QStringList &files, qint64 bytes, const QString &ticket,
                   const QList<QUrl> &urls, const QString &title, bool sevenZ);
    ChooserFactory m_chooserFactory;
    QPointer<QQuickWindow> m_front;
    struct Arc {
        QList<ArcFile> files;
        bool dotSlash = false; // the archive writes its names as "./name" (tar): the tools want them that way
        int users = 0;         // windows showing it
    };
    static QString makeArcTempDir(const QString &archivePath, QString dir, int number);
    static QString arcTempList(); // the file that names the hidden folders in use
    // what the archive's file says of itself. For one on a share it is what was found when its list was read.
    struct ArcFacts {
        bool rar = false;
        bool writable = false;
        QString mime, kind;
        qint64 size = 0;
        QDateTime changed;
    };
    static ArcFacts lookAtArc(const QString &archivePath);
    ArcFacts arcFacts(const QString &archivePath) const;
    QHash<QString, ArcFacts> m_arcFacts;
    void listArc(const QString &archivePath, bool trySeven = false);
    void startListArc(const QString &archivePath, bool trySeven, bool isRar);
    void startListArchive(const QString &archivePath, bool isRar);
    void startTest(const QString &archivePath, bool seven, bool unrar);
    // `groups`: the items by the folder they are in
    void addToArchive(const QString &archivePath, const QString &inner, const QList<QUrl> &urls, const QList<QPair<QString, QStringList>> &groups, bool replace);
    void listWithSevenZ(const QString &archivePath);
    QHash<QString, Arc> m_arcs;
    QHash<QString, QString> m_arcPw; // archive -> its password, for this run only
    QHash<QString, QString> m_arcTemp; // archive -> its hidden folder
    struct TempUse {
        int number = -1;           // part of the folder's name
        int pulls = 0;             // being filled right now
        QHash<QString, QDateTime> unpacked; // file (its path in the archive) -> when it was written there
        QDeadlineTimer toViewer;   // Nakazora View was just given something: it may still be starting
        bool given = false;        // another program has something of it
    };
    QHash<QString, TempUse> m_tempUse; // by archive
    QSet<QString> m_tempGoing;         // hidden folders no archive belongs to any more, until they are gone
    int m_tempCount = 0;
    std::function<bool()> m_jobsRunning, m_droppedHere;
    QTimer m_tidy;
    void tidyTemp();
    bool tempInUse(const QString &archivePath) const;
    void removeTemp(const QString &archivePath);
    QString takenFrom(const QString &path) const; // the archive a file was pulled out of; empty: none
    void pullDone(const QString &archivePath, const QString &ticket, const QList<QUrl> &urls, const QString &error);
    QSet<QString> m_arcEditing;        // archives a change is running on
    // runs the job, then reads the archive again; `stale`: inner paths whose pulled-out copies are no longer true
    void runArchiveEdit(const QString &archivePath, class ArchiveEditJob *job, const QStringList &stale, const QString &title);
    QString whyNotEditable(const QString &archivePath) const;
    // per-folder views (~/.config/starfiles/folderviews.json), loaded on first use, written a moment after a change
    static QString folderKey(const QUrl &url);
    void loadFolderViews();
    void saveFolderViews();
    QHash<QString, QVariantMap> m_views;
    bool m_viewsLoaded = false;
    QTimer *m_viewsSave = nullptr;
    std::shared_ptr<std::atomic_bool> m_hashCancel;
    // the folder size count in progress: answers carrying an older number are dropped
    int m_sizeGen = 0;
    std::shared_ptr<std::atomic_bool> m_sizeCancel;
    QPointer<KJob> m_sizeJob;
};
