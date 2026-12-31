#include "trashbin.h"
#include "dirmodel.h"
#include "nameindex.h"
#include <atomic>
#include <QSettings>
#include "durations.h"
#include "tags.h"
#include "foldersizes.h"

#include <KDirNotify>
#include <KFileItem>
#include <QSocketNotifier>
#include <sys/inotify.h>
#include <KIO/Job>
#include <KIO/ListJob>
#include <KIO/UDSEntry>
#include <QCache>
#include <QCoreApplication>
#include <QDBusConnection>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QLocale>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QMimeDatabase>
#include <QSet>
#include <QStandardPaths>
#include <QtConcurrent/QtConcurrentMap>
#include <algorithm>
#include <cerrno>
#include <cstring>
#include <condition_variable>
#include <dirent.h>
#include <malloc.h>
#include <mutex>
#include <sys/resource.h>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>
#include <vector>
#include <utility>

namespace {
// date groups: the newest day first, unless sorted by date with the oldest first; no date goes last
bool dayBefore(qint64 a, qint64 b, bool oldestFirst)
{
    if (!a || !b)
        return b == 0 && a != 0;
    return oldestFirst ? a < b : a > b;
}

// the order of the list, for an Entry or a RowKey (the same fields): one rule for sorting here, on the thread and
// when a row is patched in
template<typename T>
bool sortsBefore(const T &x, const T &y, int key, bool desc, bool grouped, bool oldestFirst)
{
    if (grouped && x.day != y.day)
        return dayBefore(x.day, y.day, oldestFirst);
    if (x.isDir != y.isDir)
        return x.isDir; // folders stay on top whatever the order
    int c = 0;
    switch (key) {
    case DirModel::SortDate:
        c = x.mtime < y.mtime ? -1 : (x.mtime > y.mtime ? 1 : 0);
        break;
    case DirModel::SortSize:
        c = x.size < y.size ? -1 : (x.size > y.size ? 1 : 0);
        break;
    case DirModel::SortType:
        c = x.typeKey->compare(*y.typeKey);
        break;
    case DirModel::SortLength:
        if ((x.length < 0) != (y.length < 0))
            return x.length >= 0; // exactly one is unknown: it goes last, whichever way the list is sorted
        c = x.length < y.length ? -1 : (x.length > y.length ? 1 : 0);
        break;
    default:
        break;
    }
    if (c == 0)
        c = x.nameKey->compare(*y.nameKey);
    return desc ? c > 0 : c < 0;
}

// what sorting a row looks at, copied for the thread
struct RowKey {
    int row = 0;
    bool isDir = false;
    qint64 day = 0, mtime = 0, size = 0;
    double length = -1;
    std::optional<QCollatorSortKey> nameKey, typeKey;
    QString id;
};
}

// rebuild()'s rows in their new order, and how the list gets from what it shows to them
struct DirModel::Sorted {
    quint64 gen = 0;
    bool grouped = false, oldestFirst = false;
    QHash<qint64, int> totals;
    QElapsedTimer timing;
    QList<Entry *> rows;
    QList<QString> nv;
    bool inPlace = false, sameRows = false;
    QList<int> removed; // rows of `old` that go, from the bottom up

    void diff(const QList<QString> &old, bool replace)
    {
        inPlace = !replace;
        // a big change (a filter cleared, a folder filled) is cheaper as one reset than as thousands of single-row inserts
        if (inPlace && qAbs(nv.size() - old.size()) > 500)
            inPlace = false;
        // the same rows in the same order (a live refresh that only changed sizes or times): nothing to move
        sameRows = inPlace && old == nv;
        if (!inPlace || sameRows)
            return;
        // the rows that stay must keep their relative order, otherwise a reset is simpler than moving rows around
        const QSet<QString> newSet(nv.cbegin(), nv.cend());
        const QSet<QString> oldSet(old.cbegin(), old.cend());
        QList<QString> kept, newKept;
        for (const QString &u : old)
            if (newSet.contains(u))
                kept.append(u);
        for (const QString &u : nv)
            if (oldSet.contains(u))
                newKept.append(u);
        inPlace = kept == newKept;
        if (inPlace)
            for (int i = int(old.size()) - 1; i >= 0; --i)
                if (!newSet.contains(old.at(i)))
                    removed.append(i);
    }
};

namespace {
// natural order ("2" before "10"), case ignored; the model's own collator and the key-making threads' copies agree
QCollator makeCollator()
{
    QCollator c;
    c.setNumericMode(true);
    c.setCaseSensitivity(Qt::CaseInsensitive);
    c.setIgnorePunctuation(false);
    return c;
}

bool isThumbable(const QString &m)
{
    return m.startsWith(QLatin1String("image/")) || m.startsWith(QLatin1String("video/")) || m.startsWith(QLatin1String("audio/"))
        || m == QLatin1String("application/pdf") || m == QLatin1String("application/epub+zip");
}
}

QString DirModel::keyForPath(const QString &path) const
{
    if (!m_dir.isNull() && path.size() > m_dir.size() + 1 && path.at(m_dir.size()) == QLatin1Char('/') && path.startsWith(m_dir)
        && path.indexOf(QLatin1Char('/'), m_dir.size() + 1) < 0)
        return path.mid(m_dir.size() + 1);
    return path;
}

QString DirModel::keyFor(const QUrl &url) const
{
    return url.isLocalFile() ? keyForPath(url.toLocalFile()) : url.toString(QUrl::FullyEncoded);
}

QString DirModel::keyOf(const FileItem &i) const
{
    if (i.remote)
        return keyFor(i.remote->url);
    return i.dir == m_dir && !m_dir.isNull() ? i.name : i.localPath();
}

QUrl DirModel::urlOf(const QString &key) const
{
    if (!key.contains(QLatin1Char('/')))
        return QUrl::fromLocalFile(m_dir + QLatin1Char('/') + key);
    return key.startsWith(QLatin1Char('/')) ? QUrl::fromLocalFile(key) : QUrl(key);
}

const DirModel::MimeInfo &DirModel::withMime(const Entry &e) const
{
    if (e.type)
        return *e.type;
    if (e.isDir) {
        static const MimeInfo folder{QStringLiteral("inode/directory"), QStringLiteral("folder"), tr("Folder")};
        e.type = &folder;
        return folder;
    }
    static QMimeDatabase db;
    const QMimeType mt = db.mimeTypeForFile(e.name, QMimeDatabase::MatchExtension);
    // the icon name and the description are looked up once per type: asking QMimeType for them again for every file
    // would dominate a sort by type in a big folder
    auto it = m_mimeInfo.find(mt.name());
    if (it == m_mimeInfo.end())
        it = m_mimeInfo.emplace(mt.name(), MimeInfo{mt.name(), mt.iconName().isEmpty() ? QStringLiteral("application-x-generic") : mt.iconName(), mt.comment()}).first;
    e.type = &it->second;
    return it->second;
}

DirModel::DirModel(QObject *parent)
    : QAbstractListModel(parent)
    , m_collator(makeCollator())
{
    m_rebuildTimer.setSingleShot(true);
    m_rebuildTimer.setInterval(40);
    connect(&m_rebuildTimer, &QTimer::timeout, this, &DirModel::rebuild);
    m_sortPool.setMaxThreadCount(1);
    m_patchFollowup.setSingleShot(true);
    m_patchFollowup.setInterval(2000);
    connect(&m_patchFollowup, &QTimer::timeout, this, [this] {
        requestLengths();
        requestFolderSizes();
    });
    connect(&m_watch, &DirWatch::part, this, &DirModel::takeIn);
    connect(&m_watch, &DirWatch::listed, this, &DirModel::listed);
    connect(&m_watch, &DirWatch::changed, this, &DirModel::onWatchChanged);
    connect(&m_watch, &DirWatch::failed, this, [this](int e) {
        const QString path = m_dir.isEmpty() ? QStringLiteral("/") : m_dir;
        const bool gone = e == ENOENT || e == ENOTDIR || e == EACCES;
        const Before before = m_loading && gone ? std::exchange(m_before, {}) : Before();
        listFailed(e == ENOENT    ? KIO::buildErrorString(KIO::ERR_DOES_NOT_EXIST, path)
                   : e == ENOTDIR ? KIO::buildErrorString(KIO::ERR_IS_FILE, path)
                   : e == EACCES  ? KIO::buildErrorString(KIO::ERR_CANNOT_ENTER_DIRECTORY, path)
                                  : KIO::buildErrorString(KIO::ERR_CANNOT_ENTER_DIRECTORY, path) + QLatin1Char('\n') + QString::fromLocal8Bit(strerror(e)),
                   gone, before);
    });
    m_remoteTimer.setSingleShot(true);
    m_remoteTimer.setInterval(200);
    connect(&m_remoteTimer, &QTimer::timeout, this, &DirModel::reload);

    // typing a search restarts the walk through the subfolders: not at every letter
    m_searchTimer.setSingleShot(true);
    m_searchTimer.setInterval(250);
    connect(&m_searchTimer, &QTimer::timeout, this, &DirModel::startSearch);

    // lengths arrive one by one: the row's number is updated at once, the list is re-sorted at most every 1.5 s
    m_resortTimer.setSingleShot(true);
    m_resortTimer.setInterval(1500);
    connect(&m_resortTimer, &QTimer::timeout, this, [this] {
        if (m_sortKey == SortLength || (m_sortKey == SortSize && m_countSizes)) {
            Q_EMIT listAboutToReplace();
            m_replaceOnRebuild = true;
            rebuild();
        }
    });
    connect(FolderSizes::instance(), &FolderSizes::ready, this, [this](const QString &path) {
        if (!m_countSizes)
            return;
        const int row = rowOfKey(keyForPath(path));
        if (row >= 0)
            Q_EMIT dataChanged(index(row), index(row), {SizeRole});
        if (m_sortKey == SortSize && !m_resortTimer.isActive())
            m_resortTimer.start();
    });
    connect(FolderSizes::instance(), &FolderSizes::idle, this, [this] {
        if (m_countSizes && m_sortKey == SortSize && m_resortTimer.isActive()) {
            m_resortTimer.stop();
            Q_EMIT listAboutToReplace();
            m_replaceOnRebuild = true;
            rebuild();
        }
    });
    connect(Tags::instance(), &Tags::ready, this, [this](const QStringList &paths) {
        if (!m_tagFilter.isEmpty()) {
            if (!Tags::instance()->busy()) {
                m_tagTimer.stop();
                scheduleRebuild();
            } else if (!m_tagTimer.isActive()) {
                m_tagTimer.start();
            }
            return;
        }
        QList<int> rows;
        for (const QString &p : paths) {
            const int row = rowOfKey(keyForPath(p));
            if (row >= 0)
                rows.append(row);
        }
        emitRowsChanged(rows, {TagsRole});
    });
    m_tagTimer.setSingleShot(true);
    m_tagTimer.setInterval(1000);
    connect(&m_tagTimer, &QTimer::timeout, this, &DirModel::scheduleRebuild);
    m_selLengthTimer.setSingleShot(true);
    m_selLengthTimer.setInterval(80);
    connect(&m_selLengthTimer, &QTimer::timeout, this, &DirModel::updateSelectedLength);
    connect(Durations::instance(), &Durations::ready, this, [this](const QString &path) {
        addSelectedLength(path);
        const int row = rowOfKey(keyForPath(path));
        if (row >= 0)
            Q_EMIT dataChanged(index(row), index(row), {LengthRole});
        if (m_sortKey == SortLength && !m_resortTimer.isActive())
            m_resortTimer.start();
    });
    connect(Durations::instance(), &Durations::idle, this, [this] {
        // files whose probing failed never report: the total is worked out again without them
        if (!m_selLengthWaiting.isEmpty())
            m_selLengthTimer.start();
        if (m_sortKey == SortLength) {
            m_resortTimer.stop();
            Q_EMIT listAboutToReplace();
            m_replaceOnRebuild = true;
            rebuild();
        }
    });
    // "Today" becomes "Yesterday" at midnight
    m_midnightTimer.setSingleShot(true);
    connect(&m_midnightTimer, &QTimer::timeout, this, [this] {
        if (m_groupByDate)
            rebuild();
        armMidnight();
    });
    armMidnight();
}

DirModel::~DirModel()
{
    leaveRemote();
    m_sortPool.waitForDone(); // its result is handed to this object
    stopSearch();
    for (const Worker &w : m_workers)
        if (w.thread)
            w.thread->wait();
}

int DirModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : m_view.size();
}

const DirModel::Entry *DirModel::entryAt(int row) const
{
    if (row < 0 || row >= m_view.size())
        return nullptr;
    if (m_rowsValid)
        return m_rows.at(row);
    auto it = m_all.find(m_view.at(row));
    return it == m_all.end() ? nullptr : &it->second;
}

DirModel::Entry *DirModel::entryAt(int row)
{
    return const_cast<Entry *>(std::as_const(*this).entryAt(row));
}

QHash<int, QByteArray> DirModel::roleNames() const
{
    return {
        {NameRole, "name"},
        {UrlRole, "url"},
        {PathRole, "path"},
        {IsDirRole, "isDir"},
        {SizeRole, "size"},
        {ModifiedRole, "modified"},
        {TypeRole, "type"},
        {IconNameRole, "iconName"},
        {SelectedRole, "selected"},
        {HiddenRole, "hidden"},
        {IsLinkRole, "isLink"},
        {ThumbableRole, "thumbable"},
        {OriginRole, "origin"},
        {DeletedRole, "deleted"},
        {LengthRole, "length"},
        {TagsRole, "tags"},
    };
}

QVariant DirModel::data(const QModelIndex &index, int role) const
{
    const Entry *e = entryAt(index.row());
    if (!e)
        return {};
    const FileItem &it = *e;
    switch (role) {
    case NameRole:
    case Qt::DisplayRole:
        return it.name;
    case UrlRole:
        return it.url();
    case PathRole:
        return it.localPath().isEmpty() ? it.url().toString() : it.localPath();
    case IsDirRole:
        return it.isDir;
    case SizeRole:
        return it.isDir ? QVariant(qlonglong(folderSize(*e))) : QVariant(qlonglong(it.size));
    case ModifiedRole:
        return it.hasTime ? QDateTime::fromMSecsSinceEpoch(it.mtime) : QDateTime();
    case TypeRole:
        return withMime(*e).comment;
    case IconNameRole:
        return withMime(*e).iconName;
    case SelectedRole:
        return e->selected;
    case HiddenRole:
        return it.isHidden;
    case IsLinkRole:
        return it.isLink;
    case ThumbableRole:
        return !it.isDir && isThumbable(withMime(*e).mime);
    case OriginRole:
        if (deepSearch()) {
            // where a search hit lives, below the searched folder ("" for the folder's own items); from a search
            // everywhere the whole path, with the home folder as "~"
            const QString dir = it.remote ? QFileInfo(it.localPath()).absolutePath() : it.dir.isEmpty() ? QStringLiteral("/") : it.dir;
            if (m_everywhere) {
                const QString home = QDir::homePath();
                return dir == home ? QStringLiteral("~") : dir.startsWith(home + QLatin1Char('/')) ? QLatin1Char('~') + dir.mid(home.size()) : dir;
            }
            const QString rel = QDir(m_url.toLocalFile()).relativeFilePath(dir);
            return rel == QLatin1String(".") ? QString() : rel;
        }
        return isTrash() && it.remote ? it.remote->origin : QString();
    case DeletedRole:
        return isTrash() && it.remote ? it.remote->deleted : QString();
    case LengthRole:
        return lengthOf(*e);
    case TagsRole:
        // from memory only (this runs while a frame is built); an unknown file is read on a worker and comes back via ready
        if (!it.isLocal() || isTrash())
            return QStringList();
        return Tags::instance()->peek(it.localPath());
    }
    return {};
}

QString DirModel::path() const
{
    if (m_url.isLocalFile())
        return m_url.toLocalFile();
    return m_url.toString(QUrl::PreferLocalFile);
}

QString DirModel::title() const
{
    if (isTrash())
        return tr("Recycle bin");
    if (m_url.isLocalFile()) {
        const QString p = m_url.toLocalFile();
        if (p == QLatin1String("/"))
            return tr("Root");
        if (p == QDir::homePath())
            return tr("Home");
        return QFileInfo(p).fileName();
    }
    return m_url.fileName().isEmpty() ? m_url.host() : m_url.fileName();
}

QUrl DirModel::fromUserInput(const QString &textIn) const
{
    QString text = textIn.trimmed();
    if (text.isEmpty())
        return m_url;
    if (text == QLatin1String("~") || text.startsWith(QLatin1String("~/")))
        text = QDir::homePath() + text.mid(1);
    if (text.startsWith(QLatin1Char('/')))
        return QUrl::fromLocalFile(QDir::cleanPath(text));
    if (text.contains(QLatin1String("://")) || text == QLatin1String("trash:") || text == QLatin1String("trash:/"))
        return QUrl::fromUserInput(text);
    if (m_url.isLocalFile())
        return QUrl::fromLocalFile(QDir::cleanPath(QDir(m_url.toLocalFile()).absoluteFilePath(text)));
    return QUrl::fromUserInput(text);
}

QUrl DirModel::parentUrl(const QUrl &url) const
{
    if (url.scheme() == QLatin1String("trash"))
        return QUrl::fromLocalFile(QDir::homePath());
    QUrl u = url.adjusted(QUrl::StripTrailingSlash);
    if (u.isLocalFile() && u.toLocalFile() == QLatin1String("/"))
        return u;
    return u.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash);
}

void DirModel::open(const QUrl &urlIn, bool keepHistory)
{
    QUrl url = urlIn;
    if (url.scheme() == QLatin1String("trash") && url.path().isEmpty())
        url.setPath(QStringLiteral("/"));
    // looked at before leaving the folder shown. Not on a share, which could hold the window up for many seconds: that
    // folder is gone to at once, and left again if it turns out not to be there (see listFailed)
    if (url.isLocalFile() && onShare(url.toLocalFile())) {
        // (a window that starts there has no folder to go back to: home, then)
        Before before{m_url.isValid() ? m_url : QUrl::fromLocalFile(QDir::homePath()), m_back, m_forward};
        navigate(url, !keepHistory);
        if (before.url.isValid() && before.url != m_url)
            m_before = std::move(before);
        return;
    }
    if (url.isLocalFile()) {
        const QFileInfo fi(url.toLocalFile());
        if (!fi.exists()) {
            Q_EMIT error(tr("“%1” doesn't exist.").arg(url.toLocalFile()));
            return;
        }
        if (!fi.isDir()) {
            Q_EMIT error(tr("“%1” isn't a folder.").arg(url.toLocalFile()));
            return;
        }
        if (!fi.isReadable() || !fi.isExecutable()) {
            Q_EMIT error(tr("You don't have permission to open “%1”.").arg(url.toLocalFile()));
            return;
        }
    }
    navigate(url, !keepHistory);
}

void DirModel::navigate(const QUrl &url, bool pushHistory)
{
    if (pushHistory && m_url.isValid() && m_url != url) {
        m_back.append(m_url);
        m_forward.clear();
        Q_EMIT historyChanged();
    }
    m_before = {};
    Q_EMIT aboutToLeave();
    // a folder that took a while to read (a network share, a disk that was asleep) is shown at once when it is opened
    // again, from what is known of it, while it is being read
    static QCache<QString, QList<FileItem>> recent(50000); // items, all folders together (~5 MB)
    const auto place = [this] { return m_dir.isNull() ? m_url.toString(QUrl::FullyEncoded) : m_dir + QLatin1Char('/'); };
    if (m_slow && !m_loading && m_all.size() <= 20000) {
        auto *known = new QList<FileItem>;
        known->reserve(qsizetype(m_all.size()));
        for (const auto &[key, e] : m_all)
            if (!m_deep.contains(key))
                known->append(e);
        recent.insert(place(), known, qMax<qsizetype>(1, known->size()));
    }
    // the memory of a big folder's items goes back to the system: left alone, the allocator keeps nearly all of it
    if (int(m_all.size()) >= DirWatch::bigFolder())
        QTimer::singleShot(2000, qApp, [] { QThreadPool::globalInstance()->start([] { malloc_trim(0); }); });
    m_watch.stop();
    leaveRemote();
    m_url = url;
    m_dir = url.isLocalFile() ? QDir::cleanPath(url.toLocalFile()) : QString();
    if (m_dir == QLatin1String("/"))
        m_dir = QLatin1String("");
    // tags are read again for a folder being shown anew (another app may have changed them)
    if (url.isLocalFile())
        Tags::instance()->forgetFolder(url.toLocalFile());
    if (!m_tagFilter.isEmpty()) {
        m_tagFilter.clear();
        Q_EMIT tagFilterChanged();
    }
    stopSearch();
    m_searchTimer.stop();
    m_deep.clear();
    if (deepSearch())
        m_searchTimer.start();
    m_held.clear();
    m_changed.clear();
    m_arriving.clear();
    m_merge = m_slow = false;
    m_rebuildTimer.stop();
    m_patchFollowup.stop();
    // clear the list in one step: the old folder's rows must not linger under the new address
    beginResetModel();
    allChanged();
    m_all.clear();
    m_view.clear();
    m_groups.clear();
    m_folded.clear();
    m_selectedCount = 0;
    m_selectedSize = 0;
    m_selLengthTimer.stop();
    m_selLengthWaiting.clear();
    m_selectedLength = -1;
    m_selectedLengthPending = false;
    Q_EMIT selectedLengthChanged();
    endResetModel();
    Q_EMIT groupsChanged();
    m_replaceOnRebuild = true;
    m_loading = true;
    Q_EMIT loadingChanged();
    Q_EMIT urlChanged();
    Q_EMIT countChanged();
    Q_EMIT selectionChanged();
    Q_EMIT listReplaced();
    if (const QList<FileItem> *known = recent.object(place()); known && !known->isEmpty()) {
        m_merge = m_slow = true;
        addItems(*known);
        rebuild();
        // its rows are here to look at, but the reading goes on: it still counts as loading
    }
    m_listTime.start();
    if (!m_dir.isNull()) {
        m_watch.open(m_dir);
    } else {
        followRemote();
        listRemote();
    }
}

void DirModel::back()
{
    if (m_back.isEmpty())
        return;
    const QUrl target = m_back.takeLast();
    m_forward.append(m_url);
    Q_EMIT historyChanged();
    navigate(target, false);
}

void DirModel::forward()
{
    if (m_forward.isEmpty())
        return;
    const QUrl target = m_forward.takeLast();
    m_back.append(m_url);
    Q_EMIT historyChanged();
    navigate(target, false);
}

void DirModel::up()
{
    const QUrl parent = parentUrl(m_url);
    if (parent != m_url)
        open(parent);
}

QVariantMap DirModel::saveState() const
{
    QVariantList back, forward;
    for (const QUrl &u : m_back)
        back.append(u);
    for (const QUrl &u : m_forward)
        forward.append(u);
    QVariantList folded;
    for (const qint64 day : m_folded)
        folded.append(day);
    return {{QStringLiteral("url"), m_url}, {QStringLiteral("back"), back}, {QStringLiteral("forward"), forward}, {QStringLiteral("folded"), folded}};
}

void DirModel::restoreState(const QVariantMap &state)
{
    m_back.clear();
    m_forward.clear();
    for (const QVariant &v : state.value(QStringLiteral("back")).toList())
        m_back.append(v.toUrl());
    for (const QVariant &v : state.value(QStringLiteral("forward")).toList())
        m_forward.append(v.toUrl());
    Q_EMIT historyChanged();
    const QUrl url = state.value(QStringLiteral("url")).toUrl();
    navigate(url.isValid() ? url : QUrl::fromLocalFile(QDir::homePath()), false);
    // a tab comes back with the days it had folded (navigate() starts every folder with all of them open)
    for (const QVariant &v : state.value(QStringLiteral("folded")).toList())
        m_folded.insert(v.toLongLong());
}

void DirModel::hideTemporarily(const QList<QUrl> &urls)
{
    QStringList ids;
    for (const QUrl &u : urls)
        ids.append(u.isLocalFile() ? u.toLocalFile() : u.toString(QUrl::FullyEncoded));
    for (const QString &id : std::as_const(ids))
        m_hidden.insert(id);
    scheduleRebuild();
    // if the job that was to remove them fails, they come back
    QTimer::singleShot(5000, this, [this, ids] {
        for (const QString &id : ids)
            m_hidden.remove(id);
        scheduleRebuild();
    });
}

void DirModel::reload()
{
    if (m_countSizes)
        m_forceSizes = true;
    if (m_url.isLocalFile()) {
        Tags::instance()->forgetFolder(m_url.toLocalFile());
        if (!m_view.isEmpty())
            Q_EMIT dataChanged(index(0), index(int(m_view.size()) - 1), {TagsRole});
    }
    if (!m_dir.isNull()) {
        if (!m_loading)
            m_merge = true;
        m_watch.relist();
    } else if (!m_loading) {
        m_merge = true;
        listRemote();
    } else {
        m_remoteTimer.start(); // the listing under way may have missed what this is about
    }
}

void DirModel::setSortKey(int key)
{
    if (m_sortKey == key)
        return;
    m_sortKey = key;
    Q_EMIT sortChanged();
    m_replaceOnRebuild = true;
    rebuild();
    if (key == SortLength)
    {
        setWantLengths(true);
        requestLengths();
    }
}

void DirModel::setGroupByDate(bool on)
{
    if (m_groupByDate == on)
        return;
    m_groupByDate = on;
    Q_EMIT groupByDateChanged();
    m_replaceOnRebuild = true;
    rebuild();
}

void DirModel::toggleGroup(int group)
{
    if (!m_groupByDate || group < 0 || group >= m_groups.size())
        return;
    const qint64 day = m_groups.at(group).day;
    if (!m_folded.remove(day))
        m_folded.insert(day);
    Q_EMIT listAboutToReplace(); // the view stays where it is scrolled to
    m_replaceOnRebuild = true;
    rebuild();
    Q_EMIT groupToggled();
}

QVariantList DirModel::groupList() const
{
    QVariantList out;
    for (const Group &g : m_groups)
        out.append(QVariantMap{{QStringLiteral("title"), g.title}, {QStringLiteral("first"), g.first}, {QStringLiteral("count"), g.count},
                               {QStringLiteral("total"), g.total}, {QStringLiteral("folded"), g.folded}});
    return out;
}

void DirModel::armMidnight()
{
    const QDateTime now = QDateTime::currentDateTime();
    // a little past midnight, so the new day has certainly begun when the titles are worked out
    m_midnightTimer.start(int(qBound(qint64(1000), now.msecsTo(QDateTime(now.date().addDays(1), QTime(0, 0, 2))), qint64(25 * 3600 * 1000))));
}

void DirModel::setSortDescending(bool desc)
{
    if (m_desc == desc)
        return;
    m_desc = desc;
    Q_EMIT sortChanged();
    m_replaceOnRebuild = true;
    rebuild();
}

void DirModel::setShowHidden(bool show)
{
    if (m_showHidden == show)
        return;
    m_showHidden = show;
    Q_EMIT showHiddenChanged();
    if (deepSearch())
        m_searchTimer.start();
    rebuild();
}

void DirModel::setTagFilter(const QString &tag)
{
    if (m_tagFilter == tag)
        return;
    m_tagFilter = tag;
    Q_EMIT tagFilterChanged();
    if (!tag.isEmpty()) {
        QStringList paths;
        paths.reserve(m_all.size());
        for (auto it = m_all.cbegin(); it != m_all.cend(); ++it)
            if (it->second.isLocal())
                paths.append(it->second.localPath());
        Tags::instance()->want(paths);
    }
    Q_EMIT listAboutToReplace();
    m_replaceOnRebuild = true;
    rebuild();
}

void DirModel::setFilter(const QString &text)
{
    if (m_filter == text)
        return;
    m_filter = text;
    Q_EMIT filterChanged();
    stopSearch();
    if (m_filter.isEmpty()) {
        m_searchTimer.stop();
        dropDeepResults();
    } else if (deepSearch()) {
        // a walk waits for the typing to pause; the name index answers so fast that it can follow every letter
        m_searchTimer.start(m_everywhere ? 40 : 250);
    }
    rebuild();
}

void DirModel::dropDeepResults()
{
    allChanged();
    for (const QString &key : std::as_const(m_deep))
        m_all.erase(key);
    m_deep.clear();
}

void DirModel::setEverywhere(bool on)
{
    if (m_everywhere == on)
        return;
    m_everywhere = on;
    Q_EMIT filterChanged();
    stopSearch();
    dropDeepResults();
    if (deepSearch())
        m_searchTimer.start(m_everywhere ? 40 : 250);
}

void DirModel::warmIndex()
{
    static std::atomic_bool running{false};
    if (running.exchange(true))
        return;
    std::thread([] {
        static const std::atomic_bool never{false};
        NameIndex::refresh(300, false, never);
        running.store(false);
    }).detach();
    // The slow drives (NTFS) take up to minutes, once a day: beside the others, which are refreshed far more often
    static std::atomic_bool slowRunning{false};
    if (!QSettings().value(QStringLiteral("index/ntfsDrives"), true).toBool() || slowRunning.exchange(true))
        return;
    std::thread([] {
        static const std::atomic_bool never{false};
        NameIndex::refresh(300, true, never);
        slowRunning.store(false);
    }).detach();
}

// what a search found, from its thread: into the list, marked as found below (m_deep) so it can be dropped again
void DirModel::addDeepBatch(int gen, const QList<FileItem> &batch)
{
    if (gen != m_searchGen)
        return;
    allChanged();
    for (const FileItem &item : batch) {
        const QString key = keyOf(item);
        const auto [it, added] = m_all.try_emplace(key);
        if (!added)
            continue;
        it->second.set(item);
        m_deep.insert(key);
    }
    scheduleRebuild();
}

void DirModel::stopSearch()
{
    ++m_searchGen;
    if (m_searchCapped) {
        m_searchCapped = false;
        Q_EMIT searchingChanged();
    }
    for (Worker &w : m_workers)
        w.cancel->store(true);
    if (m_searching) {
        m_searching = false;
        Q_EMIT searchingChanged();
    }
}

// Looks for the typed name in every subfolder (the folder's own items come from the lister). It stays on the folder's
// own drive: a mounted network share or another disk below it would take forever, and /proc and /sys are no files.
void DirModel::startSearch()
{
    stopSearch();
    if (!deepSearch())
        return;
    m_workers.erase(std::remove_if(m_workers.begin(), m_workers.end(), [](const Worker &w) { return w.thread.isNull(); }), m_workers.end());

    const int gen = m_searchGen;
    const QString root = m_dir.isEmpty() ? QStringLiteral("/") : m_dir;
    const QString needle = m_filter;
    const bool hidden = m_showHidden;
    auto cancel = std::make_shared<std::atomic_bool>(false);
    const bool everywhere = m_everywhere;
    const QByteArray own = m_dir.isNull() ? QByteArray() : QFile::encodeName(root);

    QThread *thread = QThread::create([this, gen, root, needle, hidden, cancel, everywhere, own] {
        auto finished = [this, gen] {
            QMetaObject::invokeMethod(this, [this, gen] {
                if (gen == m_searchGen && m_searching) {
                    m_searching = false;
                    Q_EMIT searchingChanged();
                    if (m_rebuildTimer.isActive()) // the last results don't wait out the long pause of a running search
                        m_rebuildTimer.start(40);
                }
            }, Qt::QueuedConnection);
        };
        if (everywhere) {
            // From the name index: no drive is walked. A missing or old index is built first (quick for the system drive);
            // a slow drive's is never waited for.
            setpriority(PRIO_PROCESS, gettid(), 10);
            // an index that is there answers at once (and is brought up to date behind the search, for the next
            // one); only a drive that has none yet is waited for
            if (!NameIndex::ready(false))
                NameIndex::refresh(300, false, *cancel);
            QMetaObject::invokeMethod(this, [this] { warmIndex(); }, Qt::QueuedConnection);
            QList<FileItem> batch;
            QElapsedTimer sent;
            sent.start();
            auto flush = [&] {
                if (batch.isEmpty())
                    return;
                QMetaObject::invokeMethod(this, [this, gen, b = std::move(batch)] { addDeepBatch(gen, b); }, Qt::QueuedConnection);
                batch.clear();
                sent.restart();
            };
            // a slow drive may be asleep, and looking its hits up waits for it: what the others have is shown before
            QList<QByteArray> slow;
            for (const NameIndex::Root &r : NameIndex::roots())
                if (r.slow)
                    slow.append(QFile::encodeName(r.path) + '/');
            bool onSlow = false;
            bool more = false;
            NameIndex::search(needle, hidden, 5000, *cancel, [&](const QByteArray &path) {
                if (!onSlow && std::any_of(slow.cbegin(), slow.cend(), [&](const QByteArray &s) { return path.startsWith(s); })) {
                    onSlow = true;
                    flush();
                }
                const qsizetype cut = path.lastIndexOf('/');
                const QByteArray dir = cut > 0 ? path.left(cut) : QByteArrayLiteral("/");
                struct stat lst;
                // the folder's own items come from its lister; a file that is gone since the index was built is no result
                if (dir == own || ::lstat(path.constData(), &lst) != 0)
                    return;
                batch.append(FileItem::fromStat(cut > 0 ? QFile::decodeName(dir) : QStringLiteral(""), QFile::decodeName(path.mid(cut + 1)), path.constData(), lst));
                if (batch.size() >= 200 || sent.elapsed() > 150)
                    flush();
            }, &more);
            flush();
            if (more) // there is more than is shown: the status line says so
                QMetaObject::invokeMethod(this, [this, gen] {
                    if (gen == m_searchGen) {
                        m_searchCapped = true;
                        Q_EMIT searchingChanged();
                    }
                }, Qt::QueuedConnection);
            finished();
            return;
        }
        const QByteArray rootPath = QFile::encodeName(root);
        struct stat rootSt;
        if (::stat(rootPath.constData(), &rootSt) != 0)
            return;
        const bool onRoot = root == QLatin1String("/");
        // Every mount point is another drive: known from the mount table, so a network share inside the folder isn't
        // asked (a stat there can take a second and would hold up the whole search)
        QSet<QByteArray> mounts;
        if (QFile table(QStringLiteral("/proc/self/mountinfo")); table.open(QIODevice::ReadOnly)) {
            for (const QByteArray &line : table.readAll().split('\n')) {
                const QList<QByteArray> f = line.split(' ');
                if (f.size() < 5)
                    continue;
                const QByteArray at = unescapedMount(f.at(4));
                if (at != rootPath)
                    mounts.insert(at);
            }
        }
        // Several walkers read folders side by side, which makes a walk much faster. They read the folder entries' types
        // from readdir and look at the disk only for what matches or is a folder, where QFileInfo would ask for every
        // entry. `todo` is shared; `busy` counts the folders being read (their subfolders aren't in `todo` yet), so the
        // walk is over when both are empty.
        std::mutex lock;
        std::condition_variable wake;
        std::vector<QByteArray> todo{rootPath};
        int busy = 0;
        auto walker = [&] {
            // a search must not make the rest of the desktop stutter (Linux sets this per thread)
            setpriority(PRIO_PROCESS, gettid(), 10);
            QList<FileItem> batch;
            QElapsedTimer sent;
            sent.start();
            auto flush = [&] {
                if (batch.isEmpty())
                    return;
                QMetaObject::invokeMethod(this, [this, gen, b = std::move(batch)] { addDeepBatch(gen, b); }, Qt::QueuedConnection);
                batch.clear();
                sent.restart();
            };
            std::vector<QByteArray> found;
            for (;;) {
                QByteArray dir;
                {
                    std::unique_lock l(lock);
                    wake.wait(l, [&] { return !todo.empty() || busy == 0 || cancel->load(); });
                    if (todo.empty() || cancel->load())
                        break;
                    dir = std::move(todo.back());
                    todo.pop_back();
                    ++busy;
                }
                found.clear();
                if (DIR *d = opendir(dir.constData())) {
                    const bool top = dir == rootPath;
                    const QString dirName = QFile::decodeName(dir);
                    QByteArray path = dir;
                    if (!path.endsWith('/'))
                        path += '/';
                    const qsizetype stem = path.size();
                    while (const dirent *de = readdir(d)) {
                        if (cancel->load())
                            break;
                        const char *nm = de->d_name;
                        if (nm[0] == '.' && (!nm[1] || (nm[1] == '.' && !nm[2])))
                            continue;
                        if (!hidden && nm[0] == '.')
                            continue;
                        path.truncate(stem);
                        path += nm;
                        unsigned char type = de->d_type;
                        struct stat lst;
                        bool haveLst = false;
                        if (type == DT_UNKNOWN) { // file systems that don't say (rare): ask
                            if (::lstat(path.constData(), &lst) != 0)
                                continue;
                            haveLst = true;
                            type = S_ISDIR(lst.st_mode) ? DT_DIR : S_ISLNK(lst.st_mode) ? DT_LNK : DT_REG;
                        }
                        const QString name = QFile::decodeName(nm);
                        if (type == DT_DIR) {
                            // from / the kernel's own folders are left out, and the walk never goes onto another drive
                            const bool special = onRoot && (name == QLatin1String("proc") || name == QLatin1String("sys") || name == QLatin1String("dev") || name == QLatin1String("run"));
                            struct stat st;
                            if (!special && !mounts.contains(path) && ::stat(path.constData(), &st) == 0 && st.st_dev == rootSt.st_dev)
                                found.push_back(path);
                        }
                        if (top || !name.contains(needle, Qt::CaseInsensitive))
                            continue;
                        if (!haveLst && ::lstat(path.constData(), &lst) != 0)
                            continue;
                        batch.append(FileItem::fromStat(dirName, name, path.constData(), lst));
                        if (batch.size() >= 200 || sent.elapsed() > 150)
                            flush();
                    }
                    closedir(d);
                }
                {
                    std::lock_guard l(lock);
                    for (QByteArray &f : found)
                        todo.push_back(std::move(f));
                    --busy;
                }
                wake.notify_all();
                if (sent.elapsed() > 150)
                    flush();
            }
            flush();
            wake.notify_all();
        };
        const int walkers = qBound(1, int(std::thread::hardware_concurrency()), 6);
        std::vector<std::thread> threads;
        for (int i = 0; i < walkers; ++i)
            threads.emplace_back(walker);
        for (std::thread &t : threads)
            t.join();
        finished();
    });
    connect(thread, &QThread::finished, thread, &QObject::deleteLater);
    m_workers.push_back({cancel, thread});
    thread->setPriority(QThread::LowPriority);
    m_searching = true;
    Q_EMIT searchingChanged();
    thread->start();
}

// ------------------------------------------------------------------ reading the folder

void DirModel::addItems(const QList<FileItem> &items)
{
    allChanged();
    m_all.reserve(m_all.size() + size_t(items.size()));
    for (const FileItem &i : items)
        m_all[keyOf(i)].set(i);
}

bool DirModel::merge(const QList<FileItem> &items)
{
    m_held.clear(); // older than this listing
    bool different = false;
    const auto touch = [&] {
        if (!different)
            allChanged();
        different = true;
    };
    for (const FileItem &i : items) {
        const QString key = keyOf(i);
        auto it = m_all.find(key);
        if (it == m_all.end()) {
            touch();
            it = m_all.try_emplace(key).first;
            it->second.set(i);
        } else if (!it->second.sameAs(i)) {
            touch();
            it->second.set(i); // the selection stays
            m_changed.insert(key);
        }
        it->second.seen = true;
    }
    for (auto it = m_all.begin(); it != m_all.end();) {
        if (!it->second.seen && !m_deep.contains(it->first)) {
            touch();
            it = m_all.erase(it);
        } else {
            it->second.seen = false;
            ++it;
        }
    }
    return different;
}

void DirModel::takeIn(const QList<FileItem> &items)
{
    if (m_merge) {
        m_arriving += items;
        return;
    }
    addItems(items);
    scheduleRebuild();
}

void DirModel::listed(const QList<FileItem> &items, bool all)
{
    bool different = true;
    if (all || m_merge) {
        different = merge(std::exchange(m_arriving, {}) + items);
        m_merge = false;
    } else {
        addItems(items);
    }
    const bool first = m_loading;
    if (first) {
        // (STARFILES_SLOW_FOLDER: test aid)
        const int slowFolder = qEnvironmentVariableIsSet("STARFILES_SLOW_FOLDER") ? qEnvironmentVariableIntValue("STARFILES_SLOW_FOLDER") - 1 : 100;
        m_slow = m_listTime.elapsed() > slowFolder;
        m_loading = false;
        Q_EMIT loadingChanged();
    }
    if (first || different)
        rebuild();
    requestLengths();
    requestFolderSizes();
}

void DirModel::listFailed(const QString &message, bool gone, const Before &before)
{
    if (before.url.isValid()) {
        navigate(before.url, false);
        m_back = before.back;
        m_forward = before.forward;
        Q_EMIT historyChanged();
        Q_EMIT error(message);
        return;
    }
    // what is remembered of a folder doesn't stay up as what is there now
    if (m_loading && m_merge)
        gone = true;
    m_merge = false;
    m_arriving.clear();
    const bool first = m_loading;
    if (first) {
        m_loading = false;
        Q_EMIT loadingChanged();
    }
    if (gone && !m_all.empty()) {
        allChanged();
        m_all.clear();
        m_deep.clear();
        m_held.clear();
    }
    if (first || gone)
        rebuild();
    if (!message.isEmpty())
        Q_EMIT error(message);
}

static bool sameFolder(const QUrl &a, const QUrl &b)
{
    return a.adjusted(QUrl::StripTrailingSlash | QUrl::NormalizePathSegments) == b.adjusted(QUrl::StripTrailingSlash | QUrl::NormalizePathSegments);
}

void DirModel::listRemote()
{
    if (m_job) {
        disconnect(m_job, nullptr, this, nullptr);
        m_job->kill();
    }
    m_arriving.clear();
    if (isTrash()) {
        listBin();
        return;
    }
    KIO::ListJob *job = KIO::listDir(m_url, KIO::HideProgressInfo, KIO::ListJob::ListFlag::IncludeHidden);
    m_job = job;
    auto base = std::make_shared<QUrl>(m_url); // where the items are: a server may send us on to another folder
    connect(job, &KIO::ListJob::redirection, this, [base](KIO::Job *, const QUrl &to) { *base = to; });
    connect(job, &KIO::ListJob::entries, this, [this, base](KIO::Job *, const KIO::UDSEntryList &list) {
        QList<FileItem> items;
        items.reserve(list.size());
        for (const KIO::UDSEntry &ue : list) {
            const QString name = ue.stringValue(KIO::UDSEntry::UDS_NAME);
            if (name.isEmpty() || name == QLatin1String(".") || name == QLatin1String(".."))
                continue;
            const KFileItem k(ue, *base, true, true); // knows the workers' ways of saying things
            auto *more = new FileItem::Remote;
            more->url = k.url();
            more->localPath = k.localPath();
            more->origin = ue.stringValue(KIO::UDSEntry::UDS_EXTRA);
            more->deleted = ue.stringValue(KIO::UDSEntry::UDS_EXTRA + 1);
            FileItem i;
            i.remote = more;
            i.name = k.text();
            i.isDir = k.isDir();
            i.isLink = k.isLink();
            i.isHidden = k.isHidden();
            i.size = qint64(k.size());
            const long long secs = ue.numberValue(KIO::UDSEntry::UDS_MODIFICATION_TIME, -1);
            i.hasTime = secs != -1;
            i.mtime = i.hasTime ? secs * 1000 : 0;
            items.append(i);
        }
        takeIn(items);
    });
    connect(job, &KJob::result, this, [this](KJob *j) {
        // a look at what is shown already that fails (the server is busy) leaves the list as it is and says nothing
        if (j->error())
            listFailed(m_loading ? j->errorString() : QString(), false);
        else
            listed({}, false);
    });
}

// This computer's drives are read at once and shown; every network drive has a thread of its own, and what it has comes
// in when it answers. Until then the list shows what it had the last time.
void DirModel::listBin()
{
    const int gen = ++m_binGen;
    const QUrl folder = m_url;
    if (folder.path().size() > 1) { // a folder that was binned
        using Answer = QPair<QList<FileItem>, QString>;
        aside([folder] {
            Answer a;
            a.first = TrashBin::listFolder(folder, &a.second);
            return a;
        }).then(this, [this, gen](const Answer &a) {
            if (gen != m_binGen || !isTrash())
                return;
            if (a.second.isEmpty())
                listed(a.first, true);
            else
                listFailed(a.second, true);
        });
        return;
    }
    if (!m_binWatch) {
        m_binWatch = std::make_shared<QFile>();
        if (!m_binWatch->open(inotify_init1(IN_NONBLOCK | IN_CLOEXEC), QIODevice::ReadOnly | QIODevice::Unbuffered, QFileDevice::AutoCloseHandle)) {
            m_binWatch.reset();
        } else {
            auto *seen = new QSocketNotifier(m_binWatch->handle(), QSocketNotifier::Read, this);
            connect(seen, &QSocketNotifier::activated, this, [this, fd = m_binWatch->handle()] {
                char buf[4096];
                while (::read(fd, buf, sizeof buf) > 0) { }
                if (isTrash() && !m_remoteTimer.isActive())
                    m_remoteTimer.start();
            });
        }
    }
    struct Near {
        QList<FileItem> items;
        QList<TrashBin::Bin> far;
    };
    aside([watch = m_binWatch] {
        Near near;
        for (const TrashBin::Bin &b : TrashBin::bins()) {
            if (b.network) {
                near.far.append(b);
                continue;
            }
            if (watch) // before it is read, so nothing is missed in between (the same folder twice is one watch)
                inotify_add_watch(watch->handle(), QFile::encodeName(b.dir + QStringLiteral("/info")).constData(), IN_CREATE | IN_DELETE | IN_MOVE | IN_ONLYDIR);
            near.items += TrashBin::list(b);
        }
        return near;
    }).then(this, [this, gen](const Near &near) {
        if (gen != m_binGen || !isTrash())
            return;
        m_binNear = near.items;
        QSet<QString> there;
        for (const TrashBin::Bin &b : near.far)
            there.insert(b.dir);
        m_binFar.removeIf([&](const auto &e) { return !there.contains(e.key()); }); // unmounted since
        binListed();
        for (const TrashBin::Bin &b : near.far) {
            if (m_binAsked.contains(b.dir)) // still thinking: it isn't asked twice
                continue;
            m_binAsked.insert(b.dir);
            aside([b] { return TrashBin::list(b); }).then(this, [this, dir = b.dir](const QList<FileItem> &items) {
                m_binAsked.remove(dir);
                m_binFar.insert(dir, items);
                if (!isTrash() || m_url.path().size() > 1)
                    return;
                m_merge = true;
                binListed();
            });
        }
    });
}

void DirModel::binListed()
{
    QList<FileItem> all = m_binNear;
    for (const QList<FileItem> &far : std::as_const(m_binFar))
        all += far;
    listed(all, true);
}

void DirModel::followRemote()
{
    if (!m_notify) {
        m_notify = new OrgKdeKDirNotifyInterface(QString(), QString(), QDBusConnection::sessionBus(), this);
        const auto within = [this](const QString &url) {
            return m_dir.isNull() && sameFolder(QUrl(url).adjusted(QUrl::RemoveFilename), m_url);
        };
        const auto again = [this] {
            if (!m_remoteTimer.isActive())
                m_remoteTimer.start();
        };
        connect(m_notify, &OrgKdeKDirNotifyInterface::FilesAdded, this, [this, again](const QString &folder) {
            if (m_dir.isNull() && sameFolder(QUrl(folder), m_url))
                again();
        });
        connect(m_notify, &OrgKdeKDirNotifyInterface::FilesChanged, this, [within, again](const QStringList &urls) {
            if (std::any_of(urls.cbegin(), urls.cend(), within))
                again();
        });
        connect(m_notify, &OrgKdeKDirNotifyInterface::FilesRemoved, this, [this, within](const QStringList &urls) {
            for (const QString &u : urls) {
                if (!within(u))
                    continue;
                for (QList<FileItem> &far : m_binFar)
                    far.removeIf([url = QUrl(u)](const FileItem &i) { return i.url() == url; });
                if (const auto it = m_all.find(keyFor(QUrl(u))); it != m_all.end()) {
                    allChanged();
                    m_all.erase(it);
                    scheduleRebuild();
                }
            }
        });
        const auto moved = [within, again](const QString &from, const QString &to) {
            if (within(from) || within(to))
                again();
        };
        connect(m_notify, &OrgKdeKDirNotifyInterface::FileRenamed, this, moved);
        connect(m_notify, &OrgKdeKDirNotifyInterface::FileRenamedWithLocalPath, this, moved);
        connect(m_notify, &OrgKdeKDirNotifyInterface::FileMoved, this, moved);
    }
    // some workers only tell of changes in folders that somebody looks at
    OrgKdeKDirNotifyInterface::emitEnteredDirectory(m_url);
}

void DirModel::leaveRemote()
{
    m_remoteTimer.stop();
    if (m_job) {
        disconnect(m_job, nullptr, this, nullptr);
        m_job->kill();
    }
    if (m_dir.isNull() && m_url.isValid())
        OrgKdeKDirNotifyInterface::emitLeftDirectory(m_url);
}

void DirModel::scheduleRebuild()
{
    if (!m_rebuildTimer.isActive()) {
        // while a big folder is still arriving (a network drive hands it over in many batches) every rebuild tears the
        // visible tiles down and builds them again: fewer, larger rebuilds keep the window responsive
        // a search that keeps finding things does the same, and each rebuild re-sorts everything found so far: past
        // ~30 000 rows the pause grows with the list, so the window keeps most of its time for drawing and input
        const int pace = qBound(300, int(m_all.size() / 100), 1500);
        m_rebuildTimer.setInterval(m_loading ? pace : m_searching && m_all.size() > 5000 ? pace : 40);
        m_rebuildTimer.start();
    }
}

double DirModel::lengthOf(const Entry &e) const
{
    if (!m_wantLengths || e.isDir || !e.isLocal())
        return -1;
    const QString mime = withMime(e).mime;
    if (!mime.startsWith(QLatin1String("video/")) && !mime.startsWith(QLatin1String("audio/")))
        return -1;
    return Durations::instance()->lookup(e.localPath(), qint64(e.size), e.mtime);
}

qint64 DirModel::folderSize(const Entry &e) const
{
    if (!m_countSizes || !e.isDir || !e.isLocal() || isTrash())
        return -1;
    return FolderSizes::instance()->lookup(e.localPath());
}

void DirModel::requestFolderSizes()
{
    if (!m_countSizes || m_loading || !m_url.isLocalFile())
        return;
    QList<FolderSizes::Item> items;
    for (int i = 0; i < m_view.size(); ++i) {
        const Entry *e = entryAt(i);
        if (e && e->isDir && e->isLocal())
            items.append({e->localPath(), e->mtime});
    }
    FolderSizes::instance()->request(items, m_forceSizes);
    m_forceSizes = false;
}

void DirModel::setCountFolderSizes(bool on)
{
    if (m_countSizes == on)
        return;
    m_countSizes = on;
    Q_EMIT countFolderSizesChanged();
    if (on)
        requestFolderSizes();
    else
        FolderSizes::instance()->cancel();
    if (!m_view.isEmpty())
        Q_EMIT dataChanged(index(0), index(int(m_view.size()) - 1), {SizeRole});
    if (m_sortKey == SortSize) {
        Q_EMIT listAboutToReplace();
        m_replaceOnRebuild = true;
        rebuild();
    }
}

void DirModel::requestLengths()
{
    if (!m_wantLengths)
        return;
    QList<Durations::Item> items;
    for (int i = 0; i < m_view.size(); ++i) {
        const Entry *ep = entryAt(i);
        if (!ep)
            continue;
        const Entry &e = *ep;
        if (e.isDir || !e.isLocal())
            continue;
        const QString mime = withMime(e).mime;
        if (mime.startsWith(QLatin1String("video/")) || mime.startsWith(QLatin1String("audio/")))
            items.append({e.localPath(), qint64(e.size), e.mtime});
    }
    Durations::instance()->request(items);
}

void DirModel::setWantLengths(bool on)
{
    if (m_wantLengths == on)
        return;
    m_wantLengths = on;
    Q_EMIT wantLengthsChanged();
    if (!m_view.isEmpty())
        Q_EMIT dataChanged(index(0), index(m_view.size() - 1), {LengthRole});
    requestLengths();
}

void DirModel::setFoldersOnly(bool on)
{
    if (m_foldersOnly == on)
        return;
    m_foldersOnly = on;
    Q_EMIT filterChanged();
    rebuild();
}

void DirModel::setTypeFilter(const QStringList &globs, const QStringList &mimeTypes)
{
    m_globs.clear();
    for (const QString &g : globs)
        m_globs.append(QRegularExpression(QRegularExpression::wildcardToRegularExpression(g), QRegularExpression::CaseInsensitiveOption));
    m_mimes = mimeTypes;
    Q_EMIT filterChanged();
    rebuild();
}

bool DirModel::passes(const Entry &e) const
{
    if (!m_hidden.isEmpty() && m_hidden.contains(e.isLocal() ? e.localPath() : e.remote->url.toString(QUrl::FullyEncoded)))
        return false;
    if (!m_showHidden && e.isHidden)
        return false;
    if (m_foldersOnly && !e.isDir)
        return false;
    if (!e.isDir && (!m_globs.isEmpty() || !m_mimes.isEmpty())) {
        bool ok = false;
        const QString name = e.name;
        for (const QRegularExpression &re : m_globs)
            if (re.match(name).hasMatch()) { ok = true; break; }
        if (!ok && !m_mimes.isEmpty()) {
            static QMimeDatabase db;
            const QString own = withMime(e).mime;
            const QMimeType mt = db.mimeTypeForName(own);
            for (const QString &m : m_mimes)
                if (own == m || (mt.isValid() && mt.inherits(m))) { ok = true; break; }
        }
        if (!ok)
            return false;
    }
    if (!m_filter.isEmpty() && !e.name.contains(m_filter, Qt::CaseInsensitive))
        return false;
    if (!m_tagFilter.isEmpty()) {
        // not read yet = not shown yet: Tags::ready rebuilds once it is known
        if (!e.isLocal() || !Tags::instance()->peek(e.localPath()).contains(m_tagFilter))
            return false;
    }
    return true;
}

// Comparing through KFileItem and the collator each time is far too slow for 30 000 files. The values are worked
// out once, here; the comparison itself then only compares numbers and ready-made collation keys.
void DirModel::prepareKeys(Entry &e)
{
    if (!e.keysValid) {
        e.keysValid = true;
        e.dayValid = false;
        if (!e.nameKey) // usually made already, on all cores, by rebuild()
            e.nameKey = m_collator.sortKey(e.name);
        e.typeKey.reset();
    }
    // only date groups need the local day, and the time zone conversion is the slowest step here
    if (m_groupByDate && !e.dayValid) {
        e.dayValid = true;
        e.day = e.hasTime ? QDateTime::fromMSecsSinceEpoch(e.mtime).toLocalTime().date().toJulianDay() : 0;
    }
    if (m_sortKey == SortType && !e.typeKey) {
        // one collation key per type name, not per file: keys are costly to make, and there are few types
        const QString &comment = withMime(e).comment;
        auto it = m_typeKeys.constFind(comment);
        if (it == m_typeKeys.constEnd())
            it = m_typeKeys.insert(comment, m_collator.sortKey(comment));
        e.typeKey = it.value();
    }
    if (m_sortKey == SortLength)
        e.length = lengthOf(e);
    if (e.isDir)
        e.size = m_sortKey == SortSize ? qMax<qint64>(0, folderSize(e)) : 0; // what the size column shows
}

void DirModel::rebuild()
{
    m_rebuildTimer.stop();
    QElapsedTimer timing;
    timing.start();
    const quint64 gen = m_allGen;

    // a big folder arriving: its names' collation keys (the bulk of the listing work) are made on every core instead
    // of one after the other on this thread
    {
        std::vector<std::pair<Entry *, QString>> need;
        for (auto it = m_all.begin(); it != m_all.end(); ++it)
            if (!it->second.nameKey)
                need.emplace_back(&it->second, it->second.name);
        if (need.size() >= 2000) {
            QtConcurrent::blockingMap(need, [](std::pair<Entry *, QString> &p) {
                thread_local const QCollator collator = makeCollator();
                p.first->nameKey = collator.sortKey(p.second);
            });
        }
    }

    const bool grouped = m_groupByDate;
    // the item about to be selected (a new folder waiting for its name) must be in the list: its day opens
    if (grouped && m_pendingSelect.isValid() && !m_folded.isEmpty()) {
        if (auto it = m_all.find(keyFor(m_pendingSelect)); it != m_all.end() && passes(it->second)) {
            prepareKeys(it->second);
            m_folded.remove(it->second.day);
        }
    }
    QList<Entry *> rows;
    rows.reserve(m_all.size());
    QHash<qint64, int> totals; // per day, folded or not
    for (auto it = m_all.begin(); it != m_all.end(); ++it) {
        if (passes(it->second)) {
            prepareKeys(it->second);
            if (grouped) {
                ++totals[it->second.day];
                if (m_folded.contains(it->second.day))
                    continue;
            }
            rows.append(&it->second);
        }
    }
    const int key = m_sortKey;
    const bool desc = m_desc;
    // the newest day comes first, unless the list is sorted by date with the oldest first; no date goes last
    const bool oldestFirst = key == SortDate && !desc;
    auto sorted = std::make_shared<Sorted>();
    sorted->gen = gen;
    sorted->grouped = grouped;
    sorted->oldestFirst = oldestFirst;
    sorted->totals = std::move(totals);
    sorted->timing = timing;
    const bool replace = m_replaceOnRebuild;

    if (rows.size() >= DirWatch::bigFolder()) {
        // a big list is sorted on a thread, from a copy of what sorting looks at: the window stays free. Entries that
        // change meanwhile make the result useless (it is dropped and the list sorted again); the folder's own
        // changes wait for it
        if (m_sorting) {
            m_sortAgain = true;
            return;
        }
        m_sorting = true;
        auto keys = std::make_shared<std::vector<RowKey>>();
        keys->reserve(rows.size());
        for (int n = 0; n < rows.size(); ++n) {
            const Entry *e = rows.at(n);
            keys->push_back({n, e->isDir, e->day, e->mtime, e->size, e->length, e->nameKey, e->typeKey, keyOf(*e)});
        }
        sorted->rows = std::move(rows);
        const QList<QString> old = m_view;
        m_sortPool.start([this, keys, old, replace, key, desc, grouped, oldestFirst, sorted] {
            std::sort(keys->begin(), keys->end(), [&](const RowKey &x, const RowKey &y) { return sortsBefore(x, y, key, desc, grouped, oldestFirst); });
            QList<Entry *> ordered; // the pointers are only copied here, never followed
            ordered.reserve(qsizetype(keys->size()));
            sorted->nv.reserve(qsizetype(keys->size()));
            for (const RowKey &k : std::as_const(*keys)) {
                ordered.append(sorted->rows.at(k.row));
                sorted->nv.append(k.id);
            }
            sorted->rows = std::move(ordered);
            sorted->diff(old, replace);
            QMetaObject::invokeMethod(this, [this, sorted] {
                m_sorting = false;
                if (sorted->gen != m_allGen) {
                    m_sortAgain = false;
                    rebuild();
                } else {
                    applyRebuild(*sorted);
                    if (m_sortAgain) {
                        m_sortAgain = false;
                        rebuild();
                    }
                }
                if (!m_sorting && !m_held.isEmpty()) {
                    const QList<DirWatch::Change> held = std::exchange(m_held, {});
                    onWatchChanged(held);
                }
            }, Qt::QueuedConnection);
        });
        return;
    }
    if (m_sorting) { // of a bigger list that isn't wanted any more: what comes of it is dropped
        allChanged();
        sorted->gen = m_allGen;
    }
    std::sort(rows.begin(), rows.end(), [key, desc, grouped, oldestFirst](const Entry *x, const Entry *y) {
        return sortsBefore(*x, *y, key, desc, grouped, oldestFirst);
    });
    sorted->nv.reserve(rows.size());
    for (const Entry *e : std::as_const(rows))
        sorted->nv.append(keyOf(*e));
    sorted->rows = std::move(rows);
    sorted->diff(m_view, replace);
    applyRebuild(*sorted);
}

void DirModel::applyRebuild(Sorted &sorted)
{
    const QElapsedTimer timing = sorted.timing;
    const quint64 gen = sorted.gen;
    const bool grouped = sorted.grouped;
    const bool oldestFirst = sorted.oldestFirst;
    const QHash<qint64, int> &totals = sorted.totals;
    const QList<Entry *> &rows = sorted.rows;
    const QList<QString> &nv = sorted.nv;
    const auto dayBefore = [oldestFirst](qint64 a, qint64 b) { return ::dayBefore(a, b, oldestFirst); };

    QList<Group> groups;
    if (grouped) {
        QList<qint64> days = totals.keys();
        std::sort(days.begin(), days.end(), dayBefore);
        const QDate today = QDate::currentDate();
        int row = 0;
        for (const qint64 day : std::as_const(days)) {
            Group g;
            g.day = day;
            const QDate date = QDate::fromJulianDay(day);
            g.title = !day ? tr("No date") : date == today ? tr("Today") : date == today.addDays(-1) ? tr("Yesterday")
                                                                             : QLocale().toString(date, QStringLiteral("d MMMM yyyy"));
            g.total = totals.value(day);
            g.folded = m_folded.contains(day);
            g.first = row;
            while (row < rows.size() && rows.at(row)->day == day)
                ++row;
            g.count = row - g.first;
            groups.append(g);
        }
    }
    const bool groupsMatter = grouped || !m_groups.isEmpty();

    const int oldCount = m_view.size();
    const bool inPlace = sorted.inPlace;
    const bool sameRows = sorted.sameRows;

    if (!inPlace) {
        beginResetModel();
        m_view = nv;
        m_rows = rows;
        m_rowsValid = gen == m_allGen;
        m_groups = groups;
        endResetModel();
        m_replaceOnRebuild = false;
        Q_EMIT listReplaced();
    } else {
        // set before the rows move: a view that lays itself out in between clamps to the rows that are there
        m_groups = groups;
        m_rowsValid = false; // m_view changes row by row below: rows are looked up by key until it matches nv again
        for (const int i : std::as_const(sorted.removed)) { // from the bottom up
            beginRemoveRows({}, i, i);
            m_view.removeAt(i);
            endRemoveRows();
        }
        for (int i = 0; !sameRows && i < nv.size(); ++i) {
            if (i < m_view.size() && m_view.at(i) == nv.at(i))
                continue;
            beginInsertRows({}, i, i);
            m_view.insert(i, nv.at(i));
            endInsertRows();
        }
        if (gen == m_allGen && (sameRows || m_view == nv)) {
            m_rows = rows;
            m_rowsValid = true;
        }
        // only the rows the folder reported as changed are announced (a busy folder refreshes constantly)
        if (m_changed.size() <= 4) {
            for (const QString &u : std::as_const(m_changed)) {
                const int r = m_view.indexOf(u);
                if (r >= 0)
                    Q_EMIT dataChanged(index(r), index(r));
            }
        } else { // many: one pass over the rows instead of one search per changed item
            QList<int> changedRows;
            for (int r = 0; r < m_view.size(); ++r)
                if (m_changed.contains(m_view.at(r)))
                    changedRows.append(r);
            emitRowsChanged(changedRows, {});
        }
    }

    m_changed.clear();
    if (groupsMatter)
        Q_EMIT groupsChanged();
    // drop selection of items that left the list (a folded day's items too: they must not be deleted unseen)
    for (auto it = m_all.begin(); it != m_all.end(); ++it) {
        if (it->second.selected && (!passes(it->second) || (grouped && m_folded.contains(it->second.day))))
            it->second.selected = false;
    }
    updateSelectionStats();
    if (oldCount != m_view.size())
        Q_EMIT countChanged();

    if (qEnvironmentVariableIsSet("STARFILES_DEBUG"))
        qWarning() << "rebuild" << m_view.size() << "items in" << timing.elapsed() << "ms";
    if (m_pendingSelect.isValid()) {
        const int row = rowOf(m_pendingSelect);
        if (row >= 0) {
            m_pendingSelect = QUrl();
            selectOnly(row);
            Q_EMIT scrollRequested(row);
        }
    }
}

void DirModel::updateSelectionStats()
{
    int n = 0;
    qlonglong size = 0;
    for (int i = 0; i < m_view.size(); ++i) {
        const Entry *ep = entryAt(i);
        if (ep && ep->selected) {
            const Entry &e = *ep;
            ++n;
            if (!e.isDir)
                size += qlonglong(e.size);
        }
    }
    if (n != m_selectedCount || size != m_selectedSize) {
        m_selectedCount = n;
        m_selectedSize = size;
        Q_EMIT selectionChanged();
    }
    if (n == 0) {
        m_selLengthTimer.stop();
        m_selLengthWaiting.clear();
        if (m_selectedLength >= 0 || m_selectedLengthPending) {
            m_selectedLength = -1;
            m_selectedLengthPending = false;
            Q_EMIT selectedLengthChanged();
        }
    } else {
        m_selLengthTimer.start();
    }
}

void DirModel::updateSelectedLength()
{
    // at most this many unknown lengths are asked for at once (each is a separate ffprobe run)
    constexpr int kAskAtMost = 400;
    QElapsedTimer timing;
    timing.start();
    double total = 0;
    int media = 0;
    QSet<QString> waiting;
    QList<Durations::Item> ask;
    Durations *d = Durations::instance();
    // video or song, decided once per file name ending: working out the type of every file of a big selection
    // (select all in 100 000 files) would hold up the window
    QHash<QString, bool> mediaBySuffix;
    for (int i = 0; i < m_view.size(); ++i) {
        const Entry *ep = entryAt(i);
        if (!ep || !ep->selected || ep->isDir || !ep->isLocal())
            continue;
        const QString name = ep->name;
        const qsizetype dot = name.lastIndexOf(QLatin1Char('.'));
        if (dot <= 0)
            continue; // no ending: not taken for a video or song
        const QString suffix = name.mid(dot + 1).toLower();
        auto known = mediaBySuffix.constFind(suffix);
        if (known == mediaBySuffix.constEnd()) {
            const QString &mime = withMime(*ep).mime;
            known = mediaBySuffix.insert(suffix, mime.startsWith(QLatin1String("video/")) || mime.startsWith(QLatin1String("audio/")));
        }
        if (!*known)
            continue;
        ++media;
        const qint64 mtimeMs = ep->mtime;
        const QString path = ep->localPath();
        const qint64 size = qint64(ep->size);
        const double secs = d->raw(path, size, mtimeMs);
        if (secs >= 0) {
            total += secs;
        } else if (secs > -2) {
            waiting.insert(path);
            if (ask.size() < kAskAtMost)
                ask.append({path, size, mtimeMs});
        }
    }
    if (!ask.isEmpty())
        d->prioritise(ask);
    m_selLengthWaiting = waiting;
    if (qEnvironmentVariableIsSet("STARFILES_DEBUG"))
        qWarning() << "selection length of" << media << "files in" << timing.elapsed() << "ms";
    const double length = media > 0 ? total : -1;
    const bool pending = !waiting.isEmpty();
    if (length != m_selectedLength || pending != m_selectedLengthPending) {
        m_selectedLength = length;
        m_selectedLengthPending = pending;
        Q_EMIT selectedLengthChanged();
    }
}

void DirModel::addSelectedLength(const QString &path)
{
    if (!m_selLengthWaiting.remove(path))
        return;
    const auto it = m_all.find(keyForPath(path));
    if (it != m_all.end()) {
        const Entry &e = it->second;
        const qint64 mtimeMs = e.mtime;
        const double secs = Durations::instance()->raw(path, qint64(e.size), mtimeMs);
        if (secs >= 0)
            m_selectedLength = qMax(0.0, m_selectedLength) + secs;
    }
    // the next batch of a big selection is asked for once this one is through
    if (!m_selLengthWaiting.isEmpty() && !Durations::instance()->busy())
        m_selLengthTimer.start();
    m_selectedLengthPending = !m_selLengthWaiting.isEmpty();
    Q_EMIT selectedLengthChanged();
}

void DirModel::emitRowsChanged(const QList<int> &rows, const QList<int> &roles)
{
    if (rows.isEmpty())
        return;
    const QList<int> sorted = [&] {
        QList<int> r = rows;
        std::sort(r.begin(), r.end());
        return r;
    }();
    int start = sorted.first();
    int prev = start;
    for (int i = 1; i <= sorted.size(); ++i) {
        if (i == sorted.size() || sorted.at(i) != prev + 1) {
            Q_EMIT dataChanged(index(start), index(prev), roles);
            if (i < sorted.size())
                start = sorted.at(i);
        }
        if (i < sorted.size())
            prev = sorted.at(i);
    }
}

void DirModel::selectOnly(int row)
{
    QList<int> changed;
    for (int i = 0; i < m_view.size(); ++i) {
        Entry *ep = entryAt(i);
        if (!ep)
            continue;
        Entry &e = *ep;
        const bool want = i == row;
        if (e.selected != want) {
            e.selected = want;
            changed.append(i);
        }
    }
    emitRowsChanged(changed, {SelectedRole});
    updateSelectionStats();
}

void DirModel::toggle(int row)
{
    const Entry *c = entryAt(row);
    if (!c)
        return;
    Entry &e = *entryAt(row);
    e.selected = !e.selected;
    emitRowsChanged({row}, {SelectedRole});
    updateSelectionStats();
}

void DirModel::selectRange(int from, int to, bool additive)
{
    if (from > to)
        std::swap(from, to);
    QList<int> changed;
    for (int i = 0; i < m_view.size(); ++i) {
        Entry *ep = entryAt(i);
        if (!ep)
            continue;
        Entry &e = *ep;
        const bool in = i >= from && i <= to;
        const bool want = in || (additive && e.selected);
        if (e.selected != want) {
            e.selected = want;
            changed.append(i);
        }
    }
    emitRowsChanged(changed, {SelectedRole});
    updateSelectionStats();
}

void DirModel::setSelection(const QList<int> &rows, bool additive)
{
    const QSet<int> set(rows.cbegin(), rows.cend());
    QList<int> changed;
    for (int i = 0; i < m_view.size(); ++i) {
        Entry *ep = entryAt(i);
        if (!ep)
            continue;
        Entry &e = *ep;
        const bool want = set.contains(i) || (additive && e.selected);
        if (e.selected != want) {
            e.selected = want;
            changed.append(i);
        }
    }
    emitRowsChanged(changed, {SelectedRole});
    updateSelectionStats();
}

void DirModel::selectAll()
{
    QList<int> changed;
    for (int i = 0; i < m_view.size(); ++i) {
        Entry *ep = entryAt(i);
        if (!ep)
            continue;
        Entry &e = *ep;
        if (!e.selected) {
            e.selected = true;
            changed.append(i);
        }
    }
    emitRowsChanged(changed, {SelectedRole});
    updateSelectionStats();
}

void DirModel::invertSelection()
{
    QList<int> changed;
    for (int i = 0; i < m_view.size(); ++i) {
        Entry *ep = entryAt(i);
        if (!ep)
            continue;
        Entry &e = *ep;
        e.selected = !e.selected;
        changed.append(i);
    }
    emitRowsChanged(changed, {SelectedRole});
    updateSelectionStats();
}

void DirModel::clearSelection()
{
    QList<int> changed;
    for (int i = 0; i < m_view.size(); ++i) {
        Entry *ep = entryAt(i);
        if (!ep)
            continue;
        Entry &e = *ep;
        if (e.selected) {
            e.selected = false;
            changed.append(i);
        }
    }
    emitRowsChanged(changed, {SelectedRole});
    updateSelectionStats();
}

bool DirModel::isSelected(int row) const
{
    const Entry *e = entryAt(row);
    return e && e->selected;
}

QList<QUrl> DirModel::selectedUrls() const
{
    QList<QUrl> out;
    for (int i = 0; i < m_view.size(); ++i)
        if (const Entry *e = entryAt(i); e && e->selected)
            out.append(urlOf(m_view.at(i)));
    return out;
}

QList<int> DirModel::selectedRows() const
{
    QList<int> out;
    for (int i = 0; i < m_view.size(); ++i)
        if (const Entry *e = entryAt(i); e && e->selected)
            out.append(i);
    return out;
}

QUrl DirModel::urlAt(int row) const
{
    return (row >= 0 && row < m_view.size()) ? urlOf(m_view.at(row)) : QUrl();
}

bool DirModel::isDirAt(int row) const
{
    const Entry *e = entryAt(row);
    return e && e->isDir;
}

QString DirModel::mimeAt(int row) const
{
    const Entry *e = entryAt(row);
    return e ? withMime(*e).mime : QString();
}

int DirModel::kindAt(int row) const
{
    const Entry *e = entryAt(row);
    if (!e)
        return KindOther;
    if (e->isDir)
        return KindFolder;
    const auto kindOf = [](const QString &mime) {
        return mime.startsWith(QLatin1String("image/")) ? KindPicture : (mime.startsWith(QLatin1String("video/")) ? KindVideo : KindOther);
    };
    if (e->type)
        return kindOf(e->type->mime);
    // decided once per file ending (as lookList does): finding the type of 100 000 names one by one is slow
    const QString name = e->name;
    const qsizetype dot = name.lastIndexOf(QLatin1Char('.'));
    if (dot <= 0)
        return kindOf(withMime(*e).mime);
    const QString suffix = name.mid(dot + 1).toLower();
    if (const auto known = m_kindBySuffix.constFind(suffix); known != m_kindBySuffix.constEnd())
        return *known;
    const int kind = kindOf(withMime(*e).mime);
    m_kindBySuffix.insert(suffix, kind);
    return kind;
}

qint64 DirModel::mtimeAt(int row) const
{
    const Entry *e = entryAt(row);
    if (!e)
        return 0;
    return e->mtime;
}

QVariantMap DirModel::known(const QUrl &url) const
{
    const Entry *e = entryAt(rowOf(url));
    const bool here = url.matches(m_url, QUrl::StripTrailingSlash);
    Entry made;
    if (!e) {
        const QString path = QDir::cleanPath(url.path());
        made.name = path == QLatin1String("/") ? path : path.section(QLatin1Char('/'), -1);
        made.isDir = here;
    }
    const Entry &i = e ? *e : made;
    const MimeInfo &type = withMime(i);
    return {{QStringLiteral("name"), i.name},
            {QStringLiteral("path"), url.isLocalFile() ? url.toLocalFile() : url.toString()},
            {QStringLiteral("isDir"), i.isDir},
            {QStringLiteral("type"), type.comment},
            {QStringLiteral("size"), i.isDir || !e ? qlonglong(-1) : qlonglong(i.size)},
            {QStringLiteral("modified"), i.hasTime ? QDateTime::fromMSecsSinceEpoch(i.mtime) : QDateTime()},
            {QStringLiteral("iconName"), type.iconName},
            {QStringLiteral("isLocal"), url.isLocalFile()},
            {QStringLiteral("isTrash"), false}};
}

QVariantMap DirModel::lookList(int row, int max, const QStringList &kinds) const
{
    // decided once per file ending, as for the selection's length, so a folder of 100 000 files is walked quickly
    QHash<QString, bool> lookBySuffix;
    auto isLook = [&](const Entry &e) {
        if (e.isDir || !e.isLocal())
            return false;
        const QString name = e.name;
        const qsizetype dot = name.lastIndexOf(QLatin1Char('.'));
        const QString suffix = dot > 0 ? name.mid(dot + 1).toLower() : QString();
        auto known = suffix.isEmpty() ? lookBySuffix.constEnd() : lookBySuffix.constFind(suffix);
        if (known != lookBySuffix.constEnd())
            return *known;
        const bool look = kinds.contains(withMime(e).mime.section(QLatin1Char('/'), 0, 0));
        if (!suffix.isEmpty())
            lookBySuffix.insert(suffix, look);
        return look;
    };
    const Entry *chosen = entryAt(row);
    if (!chosen || !isLook(*chosen) || max < 1)
        return {};
    QList<int> rows;
    int at = -1;
    for (int i = 0; i < m_view.size(); ++i) {
        const Entry *e = entryAt(i);
        if (!e || !isLook(*e))
            continue;
        if (i == row)
            at = int(rows.size());
        rows.append(i);
    }
    const int first = int(qBound(qsizetype(0), qsizetype(at - max / 2), qMax(qsizetype(0), rows.size() - max)));
    const int last = int(qMin(rows.size(), qsizetype(first + max)));
    QStringList paths;
    paths.reserve(last - first);
    for (int k = first; k < last; ++k)
        paths.append(entryAt(rows.at(k))->localPath());
    return {{QStringLiteral("paths"), paths}, {QStringLiteral("index"), at - first}};
}

int DirModel::rowOf(const QUrl &url) const
{
    return rowOfKey(keyFor(url));
}

int DirModel::rowOfKey(const QString &key) const
{
    // a big list: found by halving through the sorted rows (comparing 100 000 one by one takes long, and a
    // tag read for each file that changes asks this)
    if (m_view.size() >= 2000) {
        const auto it = m_all.find(key);
        if (it != m_all.end() && it->second.keysValid)
            return rowFor(&it->second);
    }
    return int(m_view.indexOf(key));
}

int DirModel::findPrefix(const QString &prefix, int from) const
{
    if (prefix.isEmpty() || m_view.isEmpty())
        return -1;
    const int n = m_view.size();
    for (int k = 0; k < n; ++k) {
        const int i = (from + k + n) % n;
        if (const Entry *e = entryAt(i); e && e->name.startsWith(prefix, Qt::CaseInsensitive))
            return i;
    }
    return -1;
}

void DirModel::selectWhenAppears(const QUrl &url)
{
    const int row = rowOf(url);
    if (row >= 0) {
        selectOnly(row);
        Q_EMIT scrollRequested(row);
        return;
    }
    m_pendingSelect = url;
}

// ------------------------------------------------------------------ changes, patched in row by row

bool DirModel::before(const Entry &x, const Entry &y) const
{
    return sortsBefore(x, y, m_sortKey, m_desc, m_groupByDate, m_sortKey == SortDate && !m_desc);
}

int DirModel::rowFor(const Entry *e) const
{
    // an entry gets its sort keys when it is first shown: one that is hidden or filtered out may have none, or none
    // for the present order, and can't be compared
    const auto comparable = [this](const Entry &x) { return x.nameKey && (m_sortKey != SortType || x.typeKey); };
    int lo = 0, hi = comparable(*e) ? int(m_view.size()) : 0;
    while (lo < hi) {
        const int mid = (lo + hi) / 2;
        const Entry *m = entryAt(mid);
        if (m && comparable(*m) && before(*m, *e))
            lo = mid + 1;
        else
            hi = mid;
    }
    if (lo < m_view.size() && entryAt(lo) == e)
        return lo;
    // not where its keys say: it is not in the list, or the list is being sorted anew (a wrong row would be worse
    // than a slow one)
    if (!passes(*e) || (m_groupByDate && m_folded.contains(e->day)))
        return -1;
    const int row = int(m_view.indexOf(keyOf(*e)));
    return row >= 0 && entryAt(row) == e ? row : -1;
}

// a plain list (no date groups, recursive search or tag filter, nothing waiting to be rebuilt) takes changes row by
// row; anything else is rebuilt, sorted on the thread when big
bool DirModel::patchable() const
{
    return !m_groupByDate && !deepSearch() && m_tagFilter.isEmpty() && !m_loading && !m_replaceOnRebuild && !m_rebuildTimer.isActive()
        && !m_sorting;
}

void DirModel::onWatchChanged(const QList<DirWatch::Change> &changes)
{
    if (changes.isEmpty())
        return;
    if (m_sorting) { // the order being worked out is for the list as it was: these wait for it
        m_held += changes;
        return;
    }
    if (patchable()) {
        patch(changes);
        return;
    }
    // into the items, then one rebuild
    QSet<QString> names;
    for (const DirWatch::Change &c : changes)
        names.insert(c.name);
    allChanged();
    for (const DirWatch::Change &c : changes) {
        Entry moved;
        bool haveMoved = false;
        if (!c.oldName.isEmpty() && !names.contains(c.oldName)) {
            if (const auto old = m_all.find(c.oldName); old != m_all.end()) {
                moved = old->second; // keeps its selection
                haveMoved = true;
                m_all.erase(old);
            }
        }
        if (!c.exists) {
            m_all.erase(c.name);
            continue;
        }
        auto it = m_all.find(c.name);
        if (it == m_all.end())
            it = m_all.insert_or_assign(c.name, haveMoved ? moved : Entry()).first;
        it->second.set(c.item);
        m_changed.insert(c.name);
    }
    scheduleRebuild();
    if (m_wantLengths || m_countSizes)
        m_patchFollowup.start();
}

void DirModel::patch(const QList<DirWatch::Change> &changes)
{
    QSet<QString> names;
    for (const DirWatch::Change &c : changes)
        names.insert(c.name);
    const int oldCount = int(m_view.size());
    bool selection = false;
    const auto removeRow = [this](int row) {
        beginRemoveRows({}, row, row);
        m_view.removeAt(row);
        if (m_rowsValid)
            m_rows.removeAt(row);
        endRemoveRows();
    };
    const auto insertRow = [this](Entry *e) {
        int lo = 0, hi = int(m_view.size());
        while (lo < hi) {
            const int mid = (lo + hi) / 2;
            const Entry *m = entryAt(mid);
            if (m && before(*m, *e))
                lo = mid + 1;
            else
                hi = mid;
        }
        beginInsertRows({}, lo, lo);
        m_view.insert(lo, e->name);
        if (m_rowsValid)
            m_rows.insert(lo, e);
        endInsertRows();
    };
    // an entry leaves the list and the folder
    const auto drop = [&](const QString &name) {
        auto it = m_all.find(name);
        if (it == m_all.end())
            return;
        if (const int row = rowFor(&it->second); row >= 0)
            removeRow(row);
        selection |= it->second.selected;
        m_all.erase(it);
        ++m_allGen;
    };

    for (const DirWatch::Change &c : changes) {
        // a rename seen whole: the entry moves to its new name and keeps its selection
        Entry moved;
        bool haveMoved = false;
        if (!c.oldName.isEmpty() && !names.contains(c.oldName)) {
            if (auto old = m_all.find(c.oldName); old != m_all.end()) {
                moved = old->second;
                haveMoved = !m_all.count(c.name);
                drop(c.oldName);
            }
        }
        if (!c.exists) {
            drop(c.name);
            continue;
        }
        auto it = m_all.find(c.name);
        int row = -1;
        if (it != m_all.end())
            row = rowFor(&it->second); // found by its keys as they were
        else {
            it = m_all.insert_or_assign(c.name, haveMoved ? moved : Entry()).first;
            ++m_allGen;
        }
        Entry &e = it->second;
        const bool wasIn = row >= 0;
        e.set(c.item);
        prepareKeys(e);
        const bool in = passes(e);
        if (!in && e.selected) {
            e.selected = false;
            selection = true;
        }
        selection |= e.selected;
        if (wasIn) {
            // still in its place: only its row changed
            const bool fits = in && (row == 0 || !before(e, *entryAt(row - 1))) && (row + 1 >= m_view.size() || !before(*entryAt(row + 1), e));
            if (fits) {
                Q_EMIT dataChanged(index(row), index(row));
                continue;
            }
            removeRow(row);
        }
        if (in)
            insertRow(&e);
    }
    if (selection)
        updateSelectionStats();
    if (oldCount != m_view.size())
        Q_EMIT countChanged();
    if (m_wantLengths || m_countSizes)
        m_patchFollowup.start();
    if (m_pendingSelect.isValid()) {
        const int row = rowOf(m_pendingSelect);
        if (row >= 0) {
            m_pendingSelect = QUrl();
            selectOnly(row);
            Q_EMIT scrollRequested(row);
        }
    }
}
