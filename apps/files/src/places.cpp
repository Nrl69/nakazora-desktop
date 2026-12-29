#include "places.h"
#include "dirwatch.h"
#include "opener.h"
#include "trashbin.h"

#include <QCoreApplication>
#include <QThreadPool>

#include <algorithm>
#include <utility>

#include <QDBusConnection>
#include <QDir>
#include <QFileInfo>
#include <QMimeDatabase>
#include <QSettings>
#include <QLocale>
#include <QStandardPaths>
#include <QStorageInfo>
#include <kdirnotify.h>
#include <Solid/Device>
#include <Solid/DeviceNotifier>
#include <Solid/NetworkShare>
#include <Solid/StorageAccess>
#include <Solid/StorageDrive>
#include <Solid/StorageVolume>

namespace {
QString pinsFile()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + QStringLiteral("/starfiles/pins.conf");
}

QString trashFilesDir()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/Trash/files");
}
}

Places::Places(QObject *parent)
    : QAbstractListModel(parent)
{
    m_pins = QSettings(pinsFile(), QSettings::IniFormat).value(QStringLiteral("pins")).toStringList();
    connect(&m_trashWatcher, &QFileSystemWatcher::directoryChanged, this, [this] { updateTrash(); });
    // every change to a bin is told to all: ours too, also the ones a watched folder doesn't show (network drives, a
    // drive's first item)
    auto *told = new OrgKdeKDirNotifyInterface(QString(), QString(), QDBusConnection::sessionBus(), this);
    connect(told, &OrgKdeKDirNotifyInterface::FilesAdded, this, [this](const QString &in) {
        if (in.startsWith(QLatin1String("trash:")))
            updateTrash();
    });
    connect(told, &OrgKdeKDirNotifyInterface::FilesRemoved, this, [this](const QStringList &files) {
        if (!files.isEmpty() && files.first().startsWith(QLatin1String("trash:")))
            updateTrash();
    });
    auto *notifier = Solid::DeviceNotifier::instance();
    connect(notifier, &Solid::DeviceNotifier::deviceAdded, this, [this] { refresh(); });
    connect(notifier, &Solid::DeviceNotifier::deviceRemoved, this, [this] { refresh(); });
    refresh();
}

void Places::updateTrash()
{
    const QDir d(trashFilesDir());
    m_homeFull = d.exists() && !d.isEmpty(QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System);
    if (!m_trashWatcher.directories().contains(trashFilesDir()) && d.exists())
        m_trashWatcher.addPath(trashFilesDir());
    showTrash();

    if (m_askingBins) {
        m_askAgain = true;
        return;
    }
    m_askingBins = true;
    struct Bins {
        QHash<QString, bool> full;
        QStringList toWatch;
        QList<TrashBin::Bin> far;
    };
    aside([] {
        Bins found;
        const QList<TrashBin::Bin> all = TrashBin::bins();
        for (const TrashBin::Bin &b : all) {
            if (b.top.isEmpty())
                continue; // the home bin
            if (b.network) {
                found.far.append(b);
                continue;
            }
            found.full.insert(b.dir, TrashBin::hasItems(b));
            if (const QString notes = b.dir + QStringLiteral("/info"); QFileInfo(notes).isDir())
                found.toWatch.append(notes);
        }
        return found;
    }).then(this, [this](const Bins &found) {
        QHash<QString, bool> full = found.full;
        for (const TrashBin::Bin &b : found.far)
            full.insert(b.dir, m_binsFull.value(b.dir)); // as it was, until it answers
        m_binsFull = full;
        const QStringList watched = m_trashWatcher.directories();
        for (const QString &dir : found.toWatch)
            if (!watched.contains(dir))
                m_trashWatcher.addPath(dir);
        for (const TrashBin::Bin &b : found.far)
            aside([b] { return TrashBin::hasItems(b); }).then(this, [this, dir = b.dir](bool has) {
                if (m_binsFull.contains(dir))
                    m_binsFull[dir] = has;
                showTrash();
            });
        showTrash();
        m_askingBins = false;
        if (std::exchange(m_askAgain, false))
            updateTrash();
    });
}

void Places::showTrash()
{
    const bool full = m_homeFull || std::any_of(m_binsFull.cbegin(), m_binsFull.cend(), [](bool f) { return f; });
    if (full == m_trashFull)
        return;
    m_trashFull = full;
    Q_EMIT trashChanged();
    for (int i = 0; i < m_places.size(); ++i) {
        if (m_places.at(i).kind == QLatin1String("trash")) {
            m_places[i].icon = full ? QStringLiteral("user-trash-full") : QStringLiteral("user-trash");
            Q_EMIT dataChanged(index(i), index(i), {IconRole});
        }
    }
}

Places::PinFacts Places::lookAtPin(const QString &path)
{
    const QFileInfo fi(path);
    return {fi.exists(), fi.isDir(), fi.isDir() || !fi.exists() ? QStringLiteral("folder") : QMimeDatabase().mimeTypeForFile(fi).iconName()};
}

void Places::askPins(const QStringList &paths)
{
    QStringList ask;
    for (const QString &path : paths)
        if (!m_pinsAsked.contains(path))
            ask << path;
    if (ask.isEmpty())
        return;
    m_pinsAsked.unite(QSet<QString>(ask.cbegin(), ask.cend()));
    aside([ask] {
        QHash<QString, PinFacts> found;
        for (const QString &path : ask)
            found.insert(path, lookAtPin(path));
        return found;
    }).then(this, [this](const QHash<QString, PinFacts> &found) {
        for (auto it = found.cbegin(); it != found.cend(); ++it) {
            m_pinsAsked.remove(it.key());
            m_pinFacts.insert(it.key(), it.value());
            for (int i = 0; i < m_places.size(); ++i) {
                Place &p = m_places[i];
                if (p.kind != QLatin1String("pin") || p.url.toLocalFile() != it.key())
                    continue;
                p.mounted = it->exists;
                p.isDir = it->isDir;
                p.icon = it->icon;
                Q_EMIT dataChanged(index(i), index(i), {MountedRole, IsDirRole, IconRole});
            }
        }
    });
}

void Places::refresh()
{
    beginResetModel();
    m_places.clear();
    QStringList far; // pins on a share
    for (const QString &path : std::as_const(m_pins)) {
        const QFileInfo fi(path);
        PinFacts facts;
        if (onShare(path)) {
            far << path;
            // until it answers: what it said last, or what the name says
            const QMimeType byName = QMimeDatabase().mimeTypeForFile(path, QMimeDatabase::MatchExtension);
            facts = m_pinFacts.value(path, PinFacts{true, byName.isDefault(), byName.isDefault() ? QStringLiteral("folder") : byName.iconName()});
        } else {
            facts = lookAtPin(path);
        }
        Place p;
        p.name = fi.fileName().isEmpty() ? path : fi.fileName();
        p.url = QUrl::fromLocalFile(path);
        p.kind = QStringLiteral("pin");
        p.group = QStringLiteral("Pinned");
        p.mounted = facts.exists; // a pin whose file is gone stays, dimmed, until it is unpinned
        p.isDir = facts.isDir;
        p.icon = facts.icon;
        m_places.append(p);
    }
    askPins(far);
    // "usual" = the folder's plain name inside the home folder
    auto folder = [this](const QString &name, const QString &icon, QStandardPaths::StandardLocation loc, const QString &usual) {
        QString p = QStandardPaths::writableLocation(loc);
        // xdg-user-dirs-update points a setting at the home folder itself when its folder was missing at login (a drive not
        // mounted yet). The entry would then be a second "Home", lit up together with it: use the usual folder, or leave it out.
        if (QDir::cleanPath(p) == QDir::cleanPath(QDir::homePath()))
            p = QDir::home().filePath(usual);
        if (!p.isEmpty() && (onShare(p) || QDir(p).exists()))
            m_places.append({name, icon, QUrl::fromLocalFile(p), QStringLiteral("place"), QStringLiteral("Quick access"), {}, true, false, -1, {}});
    };
    m_places.append({tr("Home"), QStringLiteral("user-home"), QUrl::fromLocalFile(QDir::homePath()), QStringLiteral("place"), QStringLiteral("Quick access"), {}, true, false, -1, {}});
    folder(tr("Desktop"), QStringLiteral("user-desktop"), QStandardPaths::DesktopLocation, QStringLiteral("Desktop"));
    folder(tr("Documents"), QStringLiteral("folder-documents"), QStandardPaths::DocumentsLocation, QStringLiteral("Documents"));
    folder(tr("Downloads"), QStringLiteral("folder-download"), QStandardPaths::DownloadLocation, QStringLiteral("Downloads"));
    folder(tr("Music"), QStringLiteral("folder-music"), QStandardPaths::MusicLocation, QStringLiteral("Music"));
    folder(tr("Pictures"), QStringLiteral("folder-pictures"), QStandardPaths::PicturesLocation, QStringLiteral("Pictures"));
    folder(tr("Videos"), QStringLiteral("folder-videos"), QStandardPaths::MoviesLocation, QStringLiteral("Videos"));
    m_places.append({tr("Recycle bin"), m_trashFull ? QStringLiteral("user-trash-full") : QStringLiteral("user-trash"), QUrl(QStringLiteral("trash:/")),
                     QStringLiteral("trash"), QStringLiteral("Quick access"), {}, true, false, -1, {}});

    // the page with every drive and how full it is (Browser shows it instead of a folder)
    m_places.append({tr("This PC"), QStringLiteral("computer"), QUrl(QStringLiteral("thispc:/")), QStringLiteral("pc"), QStringLiteral("This PC"), {}, true, false, -1, {}});
    {
        Place root{tr("Root"), QStringLiteral("drive-harddisk"), QUrl::fromLocalFile(QStringLiteral("/")), QStringLiteral("place"), QStringLiteral("This PC"), {}, true, false, -1, {}};
        const QStorageInfo si(QStringLiteral("/"));
        if (si.isValid() && si.bytesTotal() > 0) {
            root.used = 1.0 - double(si.bytesAvailable()) / double(si.bytesTotal());
            root.freeText = tr("%1 free of %2").arg(QLocale().formattedDataSize(si.bytesAvailable(), 1, QLocale::DataSizeTraditionalFormat), QLocale().formattedDataSize(si.bytesTotal(), 1, QLocale::DataSizeTraditionalFormat));
        }
        m_places.append(root);
    }
    const auto devices = Solid::Device::listFromType(Solid::DeviceInterface::StorageAccess);
    QList<Place> remotes; // mounted network drives (sshfs, nfs, smb ...) go under "Remote", after "Network", like in Dolphin
    for (const Solid::Device &dev : devices) {
        const auto *acc0 = dev.as<Solid::StorageAccess>();
        if (acc0 && dev.is<Solid::NetworkShare>()) {
            if (acc0->isIgnored())
                continue;
            Place p;
            p.kind = QStringLiteral("device");
            p.group = QStringLiteral("Remote");
            p.udi = dev.udi();
            p.mounted = acc0->isAccessible();
            p.icon = dev.icon().isEmpty() ? QStringLiteral("network-server") : dev.icon();
            // the mount folder's own name, not Solid's long "<folder> on <file system type>"
            const QString mount = p.mounted ? acc0->filePath() : QString();
            p.name = mount.isEmpty() ? dev.product().section(QLatin1Char('/'), -1) : QFileInfo(mount).fileName();
            if (p.name.isEmpty())
                p.name = dev.description();
            if (p.mounted)
                p.url = QUrl::fromLocalFile(mount);
            remotes.append(p);
            if (!m_watched.contains(p.udi)) {
                m_watched.insert(p.udi);
                QObject::connect(acc0, &Solid::StorageAccess::accessibilityChanged, this, [this] { refresh(); });
            }
            continue;
        }
        const auto *vol = dev.as<Solid::StorageVolume>();
        const auto *acc = dev.as<Solid::StorageAccess>();
        if (!vol || !acc || vol->isIgnored() || vol->usage() != Solid::StorageVolume::FileSystem)
            continue;
        const QString mount = acc->filePath();
        if (acc->isAccessible() && (mount == QLatin1String("/") || mount.startsWith(QLatin1String("/boot")) || mount.startsWith(QLatin1String("/efi"))))
            continue;
        Place p;
        p.name = dev.description();
        p.icon = dev.icon().isEmpty() ? QStringLiteral("drive-harddisk") : dev.icon();
        p.kind = QStringLiteral("device");
        p.group = QStringLiteral("This PC");
        p.udi = dev.udi();
        p.mounted = acc->isAccessible();
        const Solid::Device drive = dev.parent();
        if (const auto *sd = drive.as<Solid::StorageDrive>())
            p.removable = sd->isRemovable() || sd->isHotpluggable();
        if (p.mounted) {
            p.url = QUrl::fromLocalFile(mount);
            const QStorageInfo si(mount);
            if (si.isValid() && si.bytesTotal() > 0) {
                p.used = 1.0 - double(si.bytesAvailable()) / double(si.bytesTotal());
                p.freeText = tr("%1 free of %2").arg(QLocale().formattedDataSize(si.bytesAvailable(), 1, QLocale::DataSizeTraditionalFormat), QLocale().formattedDataSize(si.bytesTotal(), 1, QLocale::DataSizeTraditionalFormat));
            }
        }
        m_places.append(p);
        // a drive mounting or unmounting changes this list
        if (!m_watched.contains(p.udi)) {
            m_watched.insert(p.udi);
            QObject::connect(acc, &Solid::StorageAccess::accessibilityChanged, this, [this] { refresh(); });
        }
    }
    m_places.append({tr("Network"), QStringLiteral("network-workgroup"), QUrl(QStringLiteral("remote:/")), QStringLiteral("place"), QStringLiteral("Remote"), {}, true, false, -1, {}});
    std::sort(remotes.begin(), remotes.end(), [](const Place &a, const Place &b) { return a.name.localeAwareCompare(b.name) < 0; });
    m_places.append(remotes);
    endResetModel();
    updateTrash();
}

int Places::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : m_places.size();
}

QHash<int, QByteArray> Places::roleNames() const
{
    return {{NameRole, "name"}, {IconRole, "icon"}, {UrlRole, "url"}, {KindRole, "kind"}, {MountedRole, "mounted"},
            {UsedRole, "used"}, {FreeTextRole, "freeText"}, {RemovableRole, "removable"}, {GroupRole, "group"}, {IsDirRole, "isDir"}};
}

QVariant Places::data(const QModelIndex &index, int role) const
{
    if (index.row() < 0 || index.row() >= m_places.size())
        return {};
    const Place &p = m_places.at(index.row());
    switch (role) {
    case NameRole: return p.name;
    case IconRole: return p.icon;
    case UrlRole: return p.url;
    case KindRole: return p.kind;
    case MountedRole: return p.mounted;
    case UsedRole: return p.used;
    case FreeTextRole: return p.freeText;
    case RemovableRole: return p.removable;
    case GroupRole: return p.group;
    case IsDirRole: return p.isDir;
    }
    return {};
}

QUrl Places::urlAt(int row) const
{
    return (row >= 0 && row < m_places.size()) ? m_places.at(row).url : QUrl();
}

void Places::activate(int row, QObject *askerIn)
{
    if (row < 0 || row >= m_places.size())
        return;
    const Place &p = m_places.at(row);
    // mounting takes a while and the asking window may be closed meanwhile
    const QPointer<QObject> asker(askerIn);
    if (p.kind == QLatin1String("device") && !p.mounted) {
        Solid::Device dev(p.udi);
        auto *acc = dev.as<Solid::StorageAccess>();
        if (!acc)
            return;
        connect(acc, &Solid::StorageAccess::setupDone, this, [this, acc, asker](Solid::ErrorType err, QVariant data, const QString &) {
            if (err != Solid::NoError) {
                Q_EMIT failed(data.toString().isEmpty() ? tr("Couldn't mount the drive.") : data.toString(), asker);
                return;
            }
            refresh();
            Q_EMIT openRequested(QUrl::fromLocalFile(acc->filePath()), asker);
        }, Qt::SingleShotConnection);
        acc->setup();
        return;
    }
    if (p.kind == QLatin1String("pin")) {
        if (!p.mounted)
            Q_EMIT failed(tr("“%1” isn't there any more.").arg(p.name), asker);
        else if (p.isDir)
            Q_EMIT openRequested(p.url, asker);
        else
            Q_EMIT openFileRequested(p.url, asker);
        return;
    }
    Q_EMIT openRequested(p.url, asker);
}

void Places::savePins() const
{
    QDir().mkpath(QFileInfo(pinsFile()).absolutePath());
    QSettings s(pinsFile(), QSettings::IniFormat);
    s.setValue(QStringLiteral("pins"), m_pins);
    s.sync();
}

void Places::pin(const QList<QUrl> &urls)
{
    bool changed = false;
    for (const QUrl &u : urls) {
        if (!u.isLocalFile())
            continue;
        const QString path = QDir::cleanPath(u.toLocalFile());
        if (!m_pins.contains(path)) {
            m_pins.append(path);
            changed = true;
        }
    }
    if (changed) {
        savePins();
        refresh();
    }
}

void Places::unpin(const QList<QUrl> &urls)
{
    bool changed = false;
    for (const QUrl &u : urls)
        changed |= m_pins.removeAll(QDir::cleanPath(u.toLocalFile())) > 0;
    if (changed) {
        savePins();
        refresh();
    }
}

bool Places::isPinned(const QUrl &url) const
{
    return url.isLocalFile() && m_pins.contains(QDir::cleanPath(url.toLocalFile()));
}

QString Places::kindAt(int row) const
{
    return (row >= 0 && row < m_places.size()) ? m_places.at(row).kind : QString();
}

void Places::eject(int row, QObject *askerIn)
{
    if (row < 0 || row >= m_places.size())
        return;
    Solid::Device dev(m_places.at(row).udi);
    if (auto *acc = dev.as<Solid::StorageAccess>()) {
        const QPointer<QObject> asker(askerIn);
        const QString mountPath = acc->filePath();
        connect(acc, &Solid::StorageAccess::teardownDone, this, [this, asker, mountPath](Solid::ErrorType err, QVariant data, const QString &) {
            refresh();
            if (err == Solid::NoError)
                return;
            const QString text = data.toString().isEmpty() ? tr("Couldn't safely remove the drive.") : data.toString();
            if (mountPath.isEmpty()) {
                Q_EMIT failed(text, asker);
                return;
            }
            // name the programs still using the drive (reading /proc takes a moment: off the main thread)
            QPointer<Places> self(this);
            QThreadPool::globalInstance()->start([self, asker, text, mountPath] {
                const QString names = Opener::holderNames(Opener::holdersOf({mountPath}));
                QMetaObject::invokeMethod(qApp, [self, asker, text, names] {
                    if (self)
                        Q_EMIT self->failed(names.isEmpty() ? text : text + QStringLiteral("\n\n") + tr("Still in use by: %1").arg(names), asker);
                }, Qt::QueuedConnection);
            });
        }, Qt::SingleShotConnection);
        acc->teardown();
    }
}

bool Places::isDirAt(int row) const
{
    return row >= 0 && row < m_places.size() && m_places.at(row).isDir;
}
