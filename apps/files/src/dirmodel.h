#pragma once

#include <QFile>
#include <QAbstractListModel>
#include <QPointer>
#include <QThread>
#include <atomic>
#include <memory>
#include <vector>
#include <QCollator>
#include <QElapsedTimer>
#include <QHash>
#include <QSet>
#include <optional>
#include <QRegularExpression>
#include <QTimer>
#include <QUrl>
#include <QThreadPool>
#include <unordered_map>

#include "dirwatch.h"
#include "fileitem.h"

namespace KIO
{
class ListJob;
}
class OrgKdeKDirNotifyInterface;

// The folder being shown: a live, sorted, filtered list of its items plus the selection and the back/forward history.
// A folder of this computer (mounted network shares too) is read and followed by DirWatch. What is no folder of the file
// system (the recycle bin, sftp:/, smb:/ ...) is asked of KIO's workers, and read again when KIO tells of a change there.
class DirModel : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(QUrl url READ url NOTIFY urlChanged)
    Q_PROPERTY(QString path READ path NOTIFY urlChanged)
    Q_PROPERTY(QString title READ title NOTIFY urlChanged)
    Q_PROPERTY(bool isTrash READ isTrash NOTIFY urlChanged)
    Q_PROPERTY(bool isLocal READ isLocal NOTIFY urlChanged)
    Q_PROPERTY(bool loading READ loading NOTIFY loadingChanged)
    Q_PROPERTY(bool canBack READ canBack NOTIFY historyChanged)
    Q_PROPERTY(bool canForward READ canForward NOTIFY historyChanged)
    Q_PROPERTY(int sortKey READ sortKey WRITE setSortKey NOTIFY sortChanged)
    Q_PROPERTY(bool sortDescending READ sortDescending WRITE setSortDescending NOTIFY sortChanged)
    Q_PROPERTY(bool showHidden READ showHidden WRITE setShowHidden NOTIFY showHiddenChanged)
    Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY filterChanged)
    // folders get their size counted (Size column, sort by size); see FolderSizes
    Q_PROPERTY(bool countFolderSizes READ countFolderSizes WRITE setCountFolderSizes NOTIFY countFolderSizesChanged)
    // only items carrying this tag are listed ("" = all)
    Q_PROPERTY(QString tagFilter READ tagFilter WRITE setTagFilter NOTIFY tagFilterChanged)
    // a search also looks inside the subfolders of a local folder: true while it is still walking them
    Q_PROPERTY(bool searching READ searching NOTIFY searchingChanged)
    Q_PROPERTY(bool deepSearch READ deepSearch NOTIFY filterChanged)
    Q_PROPERTY(bool everywhere READ everywhere WRITE setEverywhere NOTIFY filterChanged)
    Q_PROPERTY(bool searchCapped READ searchCapped NOTIFY searchingChanged)
    // true while the length of videos and songs is wanted (sorting by it, or showing the column)
    Q_PROPERTY(bool wantLengths READ wantLengths WRITE setWantLengths NOTIFY wantLengthsChanged)
    Q_PROPERTY(bool foldersOnly READ foldersOnly WRITE setFoldersOnly NOTIFY filterChanged)
    // Windows' "group by date": the items of each day sit under a header line (Today, Yesterday, 16 March 2026)
    Q_PROPERTY(bool groupByDate READ groupByDate WRITE setGroupByDate NOTIFY groupByDateChanged)
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)
    Q_PROPERTY(int selectedCount READ selectedCount NOTIFY selectionChanged)
    Q_PROPERTY(qlonglong selectedSize READ selectedSize NOTIFY selectionChanged)
    // total length in seconds of the selected videos and songs (-1: none selected); lengthPending while some are still probed
    Q_PROPERTY(double selectedLength READ selectedLength NOTIFY selectedLengthChanged)
    Q_PROPERTY(bool selectedLengthPending READ selectedLengthPending NOTIFY selectedLengthChanged)

public:
    enum Roles {
        NameRole = Qt::UserRole + 1,
        UrlRole,
        PathRole,
        IsDirRole,
        SizeRole,
        ModifiedRole,
        TypeRole,
        IconNameRole,
        SelectedRole,
        HiddenRole,
        IsLinkRole,
        ThumbableRole,
        OriginRole,
        DeletedRole,
        LengthRole,
        TagsRole,
    };
    enum SortKey { SortName, SortDate, SortSize, SortType, SortLength };
    Q_ENUM(SortKey)

    // One day's items under their header. A folded group keeps its header while its items leave the list: what
    // can't be seen can't be selected, deleted or dragged either.
    struct Group {
        qint64 day = 0;      // the day the items were last changed (QDate::toJulianDay()); 0: no date known
        QString title;
        int first = 0;       // the row of its first item
        int count = 0;       // the rows it has in the list (none while folded)
        int total = 0;       // the items it holds
        bool folded = false;
    };

    explicit DirModel(QObject *parent = nullptr);
    ~DirModel() override;

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    QUrl url() const { return m_url; }
    QString path() const;
    QString title() const;
    bool isTrash() const { return m_url.scheme() == QLatin1String("trash"); }
    bool isLocal() const { return m_url.isLocalFile(); }
    bool loading() const { return m_loading; }
    bool canBack() const { return !m_back.isEmpty(); }
    bool canForward() const { return !m_forward.isEmpty(); }
    int sortKey() const { return m_sortKey; }
    void setSortKey(int key);
    bool sortDescending() const { return m_desc; }
    void setSortDescending(bool desc);
    bool showHidden() const { return m_showHidden; }
    void setShowHidden(bool show);
    QString filter() const { return m_filter; }
    void setFilter(const QString &text);
    bool searching() const { return m_searching; }
    bool deepSearch() const { return !m_filter.isEmpty() && (m_everywhere || m_url.isLocalFile()); }
    // "Search everywhere": the typed name is looked up on every indexed drive (NameIndex) instead of below this
    // folder. The folder shown stays what it is; its own items that fit are among the results like any other.
    bool everywhere() const { return m_everywhere; }
    bool searchCapped() const { return m_searchCapped; }
    void setEverywhere(bool on);
    // builds the name index if it is missing or old, on a thread: called when a search everywhere is likely
    Q_INVOKABLE void warmIndex();
    bool wantLengths() const { return m_wantLengths; }
    void setWantLengths(bool on);
    bool foldersOnly() const { return m_foldersOnly; }
    void setFoldersOnly(bool on);
    // Limits which files are shown (folders always stay): glob patterns like "*.png" and/or MIME types like "image/png".
    // Empty lists show everything. Used by the file chooser's "Images", "Documents"... drop-down.
    Q_INVOKABLE void setTypeFilter(const QStringList &globs, const QStringList &mimeTypes);
    bool groupByDate() const { return m_groupByDate; }
    void setGroupByDate(bool on);
    // in the order they are shown; empty while the list isn't grouped
    const QList<Group> &groups() const { return m_groups; }
    // folds a group away or opens it again
    Q_INVOKABLE void toggleGroup(int group);
    // the groups as QML (and the tests) can read them: title, count, total, folded
    Q_INVOKABLE QVariantList groupList() const;
    int selectedCount() const { return m_selectedCount; }
    qlonglong selectedSize() const { return m_selectedSize; }
    double selectedLength() const { return m_selectedLength; }
    QString tagFilter() const { return m_tagFilter; }
    bool countFolderSizes() const { return m_countSizes; }
    void setCountFolderSizes(bool on);
    void setTagFilter(const QString &tag);
    bool selectedLengthPending() const { return m_selectedLengthPending; }

    // Turns what the user typed in the address bar into a URL ("~", relative paths, "trash:/", "sftp://...").
    Q_INVOKABLE QUrl fromUserInput(const QString &text) const;
    // Opens a folder. Returns false (and says why through `error`) when the text isn't a folder.
    Q_INVOKABLE void open(const QUrl &url, bool keepHistory = false);
    Q_INVOKABLE void back();
    Q_INVOKABLE void forward();
    Q_INVOKABLE void up();
    Q_INVOKABLE void reload();
    Q_INVOKABLE QUrl parentUrl(const QUrl &url) const;
    // A tab's place in the world: where it is plus its back/forward lists. restoreState goes there without adding history.
    Q_INVOKABLE QVariantMap saveState() const;
    Q_INVOKABLE void restoreState(const QVariantMap &state);

    Q_INVOKABLE void selectOnly(int row);
    Q_INVOKABLE void toggle(int row);
    Q_INVOKABLE void selectRange(int from, int to, bool additive);
    Q_INVOKABLE void setSelection(const QList<int> &rows, bool additive);
    Q_INVOKABLE void selectAll();
    Q_INVOKABLE void invertSelection();
    Q_INVOKABLE void clearSelection();
    Q_INVOKABLE bool isSelected(int row) const;
    Q_INVOKABLE QList<QUrl> selectedUrls() const;
    Q_INVOKABLE QList<int> selectedRows() const;
    Q_INVOKABLE QUrl urlAt(int row) const;
    Q_INVOKABLE bool isDirAt(int row) const;
    Q_INVOKABLE QString mimeAt(int row) const;
    // for the photos view, which asks for every row at each layout: far cheaper than data()
    enum Kind { KindOther, KindPicture, KindVideo, KindFolder };
    int kindAt(int row) const;
    qint64 mtimeAt(int row) const; // ms since the epoch, as ModifiedRole (0: none)
    // the pictures, videos and songs of the view in its order, at most `max` around `row` (which must be one of them):
    // {paths, index}, or empty when `row` is not one. Nakazora View steps through these. `kinds` leaves the others out.
    Q_INVOKABLE QVariantMap lookList(int row, int max, const QStringList &kinds = {QStringLiteral("image"), QStringLiteral("video"), QStringLiteral("audio")}) const;
    // a big local folder, read and being followed
    Q_INVOKABLE bool watching() const { return isLocal() && !m_loading && m_watch.following() && int(m_all.size()) >= DirWatch::bigFolder(); }
    // What the list knows about an item, in the words of Opener.info, without asking its drive. An item that isn't in
    // the list gets what its address tells.
    Q_INVOKABLE QVariantMap known(const QUrl &url) const;
    Q_INVOKABLE int rowOf(const QUrl &url) const;
    // Row of the next name starting with `prefix` after `from` (wraps); -1 if none. For type-to-jump.
    Q_INVOKABLE int findPrefix(const QString &prefix, int from) const;
    // Takes items out of the list at once (for a few seconds) while a job that removes them is still starting up.
    Q_INVOKABLE void hideTemporarily(const QList<QUrl> &urls);
    // Selects the item with this URL as soon as it is in the list (a new folder, a renamed file).
    Q_INVOKABLE void selectWhenAppears(const QUrl &url);

Q_SIGNALS:
    // another folder is about to be shown; the list still holds the one being left
    void aboutToLeave();
    void urlChanged();
    void loadingChanged();
    void historyChanged();
    void sortChanged();
    void showHiddenChanged();
    void filterChanged();
    void searchingChanged();
    void wantLengthsChanged();
    void groupByDateChanged();
    // the groups were worked out again (the rows they point at are already in place)
    void groupsChanged();
    // a group was folded or opened by hand: row numbers kept from before mean other items now
    void groupToggled();
    // the list is about to be rebuilt in a different order (not a new folder): a view can remember its scroll position
    void listAboutToReplace();
    void countChanged();
    void selectionChanged();
    void selectedLengthChanged();
    void tagFilterChanged();
    void countFolderSizesChanged();
    void error(const QString &message);
    void scrollRequested(int row);
    // The whole list was replaced (new folder, or the order changed): views should keep or reset their scroll position.
    void listReplaced();

private:
    // the type from the file name alone (looking inside the file would make the main thread wait on the disk for every
    // item that scrolls into view, which is very slow on a USB drive); one of these per type, not per file
    struct MimeInfo {
        QString mime, iconName, comment;
    };
    struct Entry : FileItem {
        bool selected = false;
        // what sorting needs, worked out once per change of the item instead of at every comparison
        bool keysValid = false;
        bool dayValid = false;
        bool seen = false;    // merge(): the new listing has it too
        qint64 day = 0;       // the local day of mtime (see Group::day); worked out only while grouped by date
        double length = -1;
        std::optional<QCollatorSortKey> nameKey;
        std::optional<QCollatorSortKey> typeKey;
        mutable const MimeInfo *type = nullptr;

        // takes what a listing or the watch says about the item
        void set(const FileItem &i)
        {
            if (name != i.name)
                nameKey.reset(); // the same name keeps its collation key
            static_cast<FileItem &>(*this) = i;
            keysValid = dayValid = false;
            type = nullptr;
        }
    };
    // Items are known by a short text: the bare name for what is in the folder shown, the whole path for what a search
    // found elsewhere, the address for what isn't on this computer. (A name has no slash in it, the others do.)
    QString keyOf(const FileItem &i) const;
    QString keyFor(const QUrl &url) const;
    QString keyForPath(const QString &path) const;
    QUrl urlOf(const QString &key) const;
    int rowOfKey(const QString &key) const;
    const MimeInfo &withMime(const Entry &e) const;

    void navigate(const QUrl &url, bool pushHistory);
    void scheduleRebuild();
    void armMidnight();
    void rebuild();
    bool passes(const Entry &e) const;
    void prepareKeys(Entry &e);
    void updateSelectionStats();
    void updateSelectedLength();
    void addSelectedLength(const QString &path);
    void requestLengths();
    void requestFolderSizes();
    qint64 folderSize(const Entry &e) const;
    double lengthOf(const Entry &e) const;
    void emitRowsChanged(const QList<int> &rows, const QList<int> &roles);
    const Entry *entryAt(int row) const;
    Entry *entryAt(int row);
    void allChanged() { ++m_allGen; m_rowsValid = false; }

    void startSearch();
    void stopSearch();
    void dropDeepResults();

    // ---- reading the folder
    void takeIn(const QList<FileItem> &items);   // some of its items
    void listed(const QList<FileItem> &items, bool all);
    // where a folder on a share was opened from: gone back to if there turns out to be no such folder
    struct Before {
        QUrl url;
        QList<QUrl> back;
        QList<QUrl> forward;
    };
    void listFailed(const QString &message, bool gone, const Before &before = {});
    void addItems(const QList<FileItem> &items);
    bool merge(const QList<FileItem> &items);    // these are all its items now; false: nothing is different
    void listRemote();
    void listBin();                              // the recycle bin (see trashbin.h)
    void binListed();
    void followRemote();
    void leaveRemote();
    void onWatchChanged(const QList<DirWatch::Change> &changes);
    bool patchable() const;
    void patch(const QList<DirWatch::Change> &changes);
    int rowFor(const Entry *e) const; // its row in the sorted list, found by halving (-1: not there)
    bool before(const Entry &x, const Entry &y) const;
    // the second half of rebuild(), once the rows are in order (sorted here, or on a thread for a big list)
    struct Sorted;
    void applyRebuild(Sorted &s);

    QUrl m_url;
    QString m_dir;                  // m_url as a path without a slash at the end ("" is /); null when it isn't local
    DirWatch m_watch;
    QPointer<KIO::ListJob> m_job;   // lists what isn't local
    OrgKdeKDirNotifyInterface *m_notify = nullptr;
    int m_binGen = 0;               // the listing of the bin under way
    QList<FileItem> m_binNear;      // what this computer's drives have in it; m_binFar: the network drives, by bin
    QHash<QString, QList<FileItem>> m_binFar;
    QSet<QString> m_binAsked;       // network drives that haven't answered yet
    std::shared_ptr<QFile> m_binWatch; // inotify, told about the bins by the thread that reads them
    QTimer m_remoteTimer;           // changes KIO tells of come in bunches: one new listing for them
    bool m_merge = false;           // the listing under way replaces what is shown, once it is complete
    QList<FileItem> m_arriving;     // its items until then
    QElapsedTimer m_listTime;
    bool m_slow = false;            // the folder took a while to read: remembered when it is left (see navigate)
    // a std::unordered_map, not a QHash: an Entry stays where it is while others come and go, so m_rows can be kept
    // up to date row by row when the list is patched
    std::unordered_map<QString, Entry> m_all;
    QList<QString> m_view;
    // m_view's entries as pointers, so a row costs no hashing of its key (a click in a 100 000-file folder looks every
    // row up twice). The pointers die with any insert or removal in m_all: allChanged() marks them stale until the
    // next rebuild, and until then rows are looked up by key again.
    QList<Entry *> m_rows;
    bool m_rowsValid = false;
    quint64 m_allGen = 0;
    mutable std::unordered_map<QString, MimeInfo> m_mimeInfo; // by type name (entries point into it)
    mutable QHash<QString, int> m_kindBySuffix; // file ending -> Kind (kindAt)
    QHash<QString, QCollatorSortKey> m_typeKeys; // per type name: a folder holds few types but many files
    QSet<QString> m_hidden; // paths, or addresses of what isn't local: it outlives a change of folder
    QSet<QString> m_changed; // items the folder reported as changed since the last rebuild (only those rows are announced)
    QList<QUrl> m_back;
    QList<QUrl> m_forward;
    Before m_before;
    QTimer m_rebuildTimer;
    // the recursive search: a thread walks the subfolders and hands over what matches; its results live in m_all beside
    // the folder's own items and are listed in m_deep so they can be dropped again
    QTimer m_searchTimer;
    struct Worker {
        std::shared_ptr<std::atomic_bool> cancel;
        QPointer<QThread> thread;
    };
    std::vector<Worker> m_workers;
    QSet<QString> m_deep;
    bool m_everywhere = false;
    bool m_searchCapped = false; // a search everywhere stopped at its limit: there are more than are shown
    void addDeepBatch(int gen, const QList<FileItem> &batch);
    int m_searchGen = 0;
    bool m_searching = false;
    QCollator m_collator;
    QString m_filter;
    QList<QRegularExpression> m_globs;
    QStringList m_mimes;
    bool m_foldersOnly = false;
    QList<DirWatch::Change> m_held; // changes that came while the list was being sorted on the thread
    QTimer m_patchFollowup;         // lengths and folder sizes of patched-in items, once the changes calm down
    QThreadPool m_sortPool;         // sorts a big list away from this thread
    bool m_sorting = false;
    bool m_sortAgain = false;
    bool m_wantLengths = false;
    QTimer m_resortTimer;
    QUrl m_pendingSelect;
    QList<Group> m_groups;
    QSet<qint64> m_folded; // the days folded away in this folder
    QTimer m_midnightTimer;
    bool m_groupByDate = false;
    int m_sortKey = SortName;
    bool m_desc = false;
    bool m_showHidden = false;
    bool m_loading = false;
    bool m_replaceOnRebuild = true;
    int m_selectedCount = 0;
    qlonglong m_selectedSize = 0;
    // the selection's total length is worked out a moment after the selection settles, never inside a click
    QString m_tagFilter;
    QTimer m_tagTimer; // while a filter's tags are still read, the list is rebuilt at most once a second
    bool m_countSizes = false;
    bool m_forceSizes = false; // Refresh asked for: the next count request counts every folder again
    QTimer m_selLengthTimer;
    double m_selectedLength = -1;
    bool m_selectedLengthPending = false;
    QSet<QString> m_selLengthWaiting; // selected files whose length is still being probed; each adds itself when it comes
};
