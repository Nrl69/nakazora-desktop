#include "opener.h"
#include "clockstyle.h"
#include "dirwatch.h"
#include "filejob.h"
#include "trashbin.h"

#include "extractjob.h"
#include "toolrun.h"
#include "compressjob.h"
#include "archiveeditjob.h"
#include <QDirIterator>
#include <QRandomGenerator>
#include <QtConcurrent/QtConcurrentRun>
#include "convertjob.h"

#include <KApplicationTrader>
#include <KIO/ChmodJob>
#include <KIO/CommandLauncherJob>
#include <KServiceAction>
#include <QDir>
#include <QDrag>
#include <QMimeData>
#include <QMimeDatabase>
#include <QPixmap>
#include <QSet>
#include <QSettings>
#include <QStandardPaths>
#include <KDesktopFile>
#include <KConfigGroup>
#include <KFileItem>
#include <KIO/ApplicationLauncherJob>
#include <KIO/DirectorySizeJob>
#include <KIO/DesktopExecParser>
#include <KIO/OpenUrlJob>
#include <KRecentDocument>
#include <KUser>
#include <QJSEngine>
#include <KService>
#include <QDateTime>
#include <QFile>
#include <QClipboard>
#include <QCollator>
#include <QPointer>
#include <QThreadPool>
#include <algorithm>
#include <memory>
#include <thread>
#include <QElapsedTimer>
#include <unordered_set>
#include <vector>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <QFileInfo>
#include <QCryptographicHash>
#include <QThread>
#include <unistd.h>
#include <QJsonDocument>
#include <QJsonObject>
#include <QThread>
#include <QGuiApplication>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QProcess>
#include <QLocale>
#include <QMap>
#include <QRegularExpression>
#include <QProcess>
#include <QStandardPaths>

// how long Nakazora View may take from being asked to show something to answering that it does, in ms
static constexpr int kViewerStarts = 15000;

Opener::Opener(QObject *parent)
    : QObject(parent)
{
    // What was pulled out of archives to be looked at goes when the app does. An app that was killed leaves its
    // folders behind: they are written down as they are made (makeArcTempDir) and removed by the next start.
    const QString listPath = arcTempList();
    QFile list(listPath);
    if (list.open(QIODevice::ReadOnly)) {
        const QList<QByteArray> left = list.readAll().split('\n');
        list.close();
        QFile::remove(listPath);
        // on a thread: one of them can be on a network drive. This run's own have other names (makeArcTempDir).
        aside([left] {
            for (const QByteArray &line : left) {
                const QString dir = QString::fromUtf8(line);
                // only ever a folder of ours: the name says so
                if (QFileInfo(dir).fileName().startsWith(QLatin1String(".starfiles-view-")) && QFileInfo(dir).isDir())
                    QDir(dir).removeRecursively();
            }
            return true;
        });
    }
    connect(qApp, &QCoreApplication::aboutToQuit, this, [this] {
        QHash<QString, QFuture<bool>> far;
        for (const QString &dir : m_arcTemp.values() + m_tempGoing.values()) {
            if (::onShare(dir))
                far.insert(dir, aside([dir] { return QDir(dir).removeRecursively(); }));
            else
                QDir(dir).removeRecursively();
        }
        QFile::remove(arcTempList());
        // a network drive gets a moment; what it hasn't removed by then is left to the next start
        const QDeadlineTimer until(2000);
        QByteArray left;
        for (auto it = far.cbegin(); it != far.cend(); ++it) {
            while (!it->isFinished() && !until.hasExpired())
                QThread::msleep(10);
            if (!it->isFinished())
                left += it.key().toUtf8() + '\n';
        }
        if (QFile list(arcTempList()); !left.isEmpty() && list.open(QIODevice::WriteOnly))
            list.write(left);
    });
    m_tidy.setSingleShot(true);
    m_tidy.setInterval(3000);
    connect(&m_tidy, &QTimer::timeout, this, &Opener::tidyTemp);
}

bool Opener::onShare(const QUrl &url) const
{
    return url.isLocalFile() && ::onShare(url.toLocalFile());
}

template<typename Look, typename Then>
void Opener::lookUp(const QString &path, Look look, Then then)
{
    if (!::onShare(path)) {
        then(look());
        return;
    }
    auto found = aside(std::move(look));
    found.then(this, std::move(then));
    QTimer::singleShot(1000, this, [this, found] {
        if (!found.isFinished())
            Q_EMIT toast(tr("Waiting for the network drive to answer."));
    });
}

template<typename Look>
void Opener::ask(const QUrl &place, QObject *asker, const QJSValue &then, Look look)
{
    const quint64 id = ++m_asks;
    m_asked.insert(id, {asker, then});
    lookUp(place.isLocalFile() ? place.toLocalFile() : QString(), [look = std::move(look)] { return QVariant(look()); },
           [this, id](const QVariant &found) { answer(id, found); });
}

void Opener::answer(quint64 id, const QVariant &found)
{
    const Asked asked = m_asked.take(id);
    QJSEngine *engine = asked.asker ? qjsEngine(asked.asker) : nullptr;
    if (!engine)
        return;
    const QJSValue said = asked.then.call({engine->toScriptValue(found)});
    if (said.isError())
        qWarning().noquote() << said.property(QStringLiteral("fileName")).toString() + QLatin1Char(':') + said.property(QStringLiteral("lineNumber")).toString() << said.toString();
}

void Opener::look(const QUrl &url, QObject *asker, const QJSValue &then)
{
    ask(url, asker, then, [url] {
        const auto there = [](const QFileInfo &fi) { return fi.exists() || fi.isSymLink(); };
        const QFileInfo fi(url.toLocalFile());
        const bool exists = url.isLocalFile() && there(fi);
        return QVariantMap{{QStringLiteral("exists"), exists},
                           {QStringLiteral("isFile"), exists && fi.isFile()},
                           {QStringLiteral("folderExists"), exists || (url.isLocalFile() && there(QFileInfo(fi.absolutePath())))}};
    });
}

void Opener::details(const QUrl &url, QObject *asker, const QJSValue &then)
{
    ask(url, asker, then, [url, share = onShare(url)] {
        if (share)
            return farDetails(url);
        QVariantMap m = info(url);
        m.insert(QStringLiteral("permBits"), permissionsOf(url));
        return m;
    });
}

// The same as info() and permissionsOf(), which ask a dozen times one after another: a share that takes half a second
// for each answer would need many seconds. Here it is asked once (and again for a link).
QVariantMap Opener::farDetails(const QUrl &url)
{
    const QString path = url.toLocalFile();
    const QByteArray raw = QFile::encodeName(path);
    struct stat own = {};
    if (lstat(raw.constData(), &own) != 0)
        return {{QStringLiteral("permBits"), -1}};
    struct stat st = own;
    const bool link = S_ISLNK(own.st_mode);
    if (link && stat(raw.constData(), &st) != 0)
        st = own; // it points nowhere
    const bool dir = S_ISDIR(st.st_mode);
    const QMimeDatabase db;
    const QMimeType mime = dir ? db.mimeTypeForName(QStringLiteral("inode/directory")) : db.mimeTypeForFile(path, QMimeDatabase::MatchExtension);
    const int bits = st.st_mode & 0777;
    QString perm;
    for (int i = 8; i >= 0; --i)
        perm += bits & (1 << i) ? QLatin1Char("xwr"[i % 3]) : QLatin1Char('-');
    const auto time = [](const timespec &t) { return QDateTime::fromMSecsSinceEpoch(qint64(t.tv_sec) * 1000 + t.tv_nsec / 1000000); };
    // the names of users and groups are in this computer's own lists (KUser and KUserGroup may be used on any thread)
    const QString user = KUser(K_UID(st.st_uid)).loginName(), group = KUserGroup(K_GID(st.st_gid)).name();
    QVariantMap m{{QStringLiteral("name"), QFileInfo(path).fileName()},
                  {QStringLiteral("path"), path},
                  {QStringLiteral("isDir"), dir},
                  {QStringLiteral("type"), dir ? tr("Folder") : mime.comment()},
                  {QStringLiteral("size"), dir ? qlonglong(-1) : qlonglong(st.st_size)},
                  {QStringLiteral("modified"), time(st.st_mtim)},
                  {QStringLiteral("accessed"), time(st.st_atim)},
                  {QStringLiteral("iconName"), mime.iconName()},
                  {QStringLiteral("isLocal"), true},
                  {QStringLiteral("isTrash"), false},
                  {QStringLiteral("owner"), user.isEmpty() ? QString::number(st.st_uid) : user},
                  {QStringLiteral("group"), group.isEmpty() ? QString::number(st.st_gid) : group},
                  {QStringLiteral("permissions"), perm},
                  {QStringLiteral("permBits"), bits}};
    if (link)
        m.insert(QStringLiteral("linkTarget"), QFile::symLinkTarget(path));
    return m;
}

void Opener::startOfText(const QUrl &url, int maxBytes, QObject *asker, const QJSValue &then)
{
    ask(url, asker, then, [url, maxBytes] { return readText(url, maxBytes); });
}

void Opener::suggestArchiveName(const QList<QUrl> &urls, const QString &suffix, QObject *asker, const QJSValue &then)
{
    ask(urls.value(0), asker, then, [urls, suffix] { return freeArchiveName(urls, suffix); });
}

bool Opener::isFile(const QString &path) const
{
    return QFileInfo(path).isFile();
}

void Opener::copyPaths(const QList<QUrl> &urls)
{
    QStringList lines;
    for (const QUrl &u : urls)
        lines << (u.isLocalFile() ? u.toLocalFile() : u.toString(QUrl::PreferLocalFile));
    if (!lines.isEmpty())
        QGuiApplication::clipboard()->setText(lines.join(QLatin1Char('\n')));
}

bool Opener::pathExists(const QString &path) const
{
    return QFileInfo::exists(path) || QFileInfo(path).isSymLink();
}

bool Opener::urlExists(const QUrl &url) const
{
    return url.isLocalFile() && pathExists(url.toLocalFile());
}

bool Opener::isFileUrl(const QUrl &url) const
{
    return url.isLocalFile() && QFileInfo(url.toLocalFile()).isFile();
}

void Opener::open(const QList<QUrl> &urls)
{
    for (const QUrl &u : urls) {
        if (const QString archive = takenFrom(u.toLocalFile()); !archive.isEmpty()) {
            // (by the name alone on a share, which isn't waited for)
            const QMimeType type = QMimeDatabase().mimeTypeForFile(u.toLocalFile(), onShare(u) ? QMimeDatabase::MatchExtension : QMimeDatabase::MatchDefault);
            if (opensInStarView(type.name()))
                m_tempUse[archive].toViewer.setRemainingTime(kViewerStarts);
            else
                m_tempUse[archive].given = true;
        }
        if (onShare(u)) {
            openOnShare(u);
            continue;
        }
        auto *job = new KIO::OpenUrlJob(u, this);
        job->setRunExecutables(false);
        connect(job, &KJob::result, this, [this](KJob *j) {
            if (j->error() && j->error() != KJob::KilledJobError)
                Q_EMIT failed(j->errorString());
        });
        job->start();
    }
}

QVariantList Opener::appsFor(const QString &mimeType) const
{
    QVariantList out;
    if (mimeType.isEmpty())
        return out;
    const KService::List services = KApplicationTrader::queryByMimeType(mimeType);
    for (const KService::Ptr &s : services) {
        if (s->noDisplay())
            continue;
        QVariantMap m;
        m[QStringLiteral("id")] = s->desktopEntryName();
        m[QStringLiteral("name")] = s->name();
        m[QStringLiteral("icon")] = s->icon();
        out.append(m);
    }
    return out;
}

// KIO looks at the file on the main thread before it starts an app (for the working folder and the list of recent
// files). For a file on a share all of that is done on a thread, and the app is started with what was found.
void Opener::openOnShare(const QUrl &url)
{
    lookUp(url.toLocalFile(), [url] {
        const QString path = url.toLocalFile();
        return QFileInfo::exists(path) ? QMimeDatabase().mimeTypeForFile(path).name() : QString();
    }, [this, url](const QString &mimeName) {
        if (mimeName.isEmpty()) {
            Q_EMIT failed(tr("“%1” doesn't exist.").arg(url.toLocalFile()));
            return;
        }
        const QMimeType mime = QMimeDatabase().mimeTypeForName(mimeName);
        const KService::Ptr service = KApplicationTrader::preferredService(mimeName);
        // folders, programs, scripts and launchers have rules of their own, and so has a file no app is chosen for
        const bool plain = service && !service->runOnDiscreteGpu() && !mime.inherits(QStringLiteral("inode/directory"))
            && !mime.inherits(QStringLiteral("application/x-desktop")) && !mime.inherits(QStringLiteral("application/x-executable"))
            && !mime.inherits(QStringLiteral("application/x-ms-dos-executable")) && !mime.inherits(QStringLiteral("application/x-shellscript"))
            && service->exec() != QLatin1String("xdg-open") && service->exec() != QLatin1String("kde-open");
        if (plain) {
            launch(*service, {url});
            return;
        }
        auto *job = new KIO::OpenUrlJob(url, mimeName, this);
        job->setRunExecutables(false);
        connect(job, &KJob::result, this, [this](KJob *j) {
            if (j->error() && j->error() != KJob::KilledJobError)
                Q_EMIT failed(j->errorString());
        });
        job->start();
    });
}

void Opener::launch(const KService &service, const QList<QUrl> &urls)
{
    if (urls.size() > 1 && !service.allowMultipleFiles()) { // an app that takes one file at a time runs once for each
        for (const QUrl &u : urls)
            launch(service, {u});
        return;
    }
    const KIO::DesktopExecParser parser(service, urls);
    QStringList args = parser.resultingArguments();
    if (args.isEmpty()) {
        Q_EMIT failed(parser.errorMessage());
        return;
    }
    const QString program = args.takeFirst();
    auto *job = new KIO::CommandLauncherJob(program, args, this);
    job->setDesktopName(service.desktopEntryName());
    job->setWorkingDirectory(!service.workingDirectory().isEmpty() ? service.workingDirectory() : QFileInfo(urls.first().toLocalFile()).absolutePath());
    connect(job, &KJob::result, this, [this](KJob *j) {
        if (j->error())
            Q_EMIT failed(j->errorString());
    });
    job->start();
    aside([urls, app = service.desktopEntryName()] {
        for (const QUrl &u : urls)
            KRecentDocument::add(u, app);
        return true;
    });
}

void Opener::openWith(const QString &serviceId, const QList<QUrl> &urls)
{
    const KService::Ptr service = KService::serviceByDesktopName(serviceId);
    if (!service) {
        Q_EMIT failed(tr("That app isn't installed any more."));
        return;
    }
    for (const QUrl &u : urls)
        if (const QString archive = takenFrom(u.toLocalFile()); !archive.isEmpty())
            m_tempUse[archive].given = true;
    if (!urls.isEmpty() && onShare(urls.first()) && !service->runOnDiscreteGpu()) {
        launch(*service, urls);
        return;
    }
    auto *job = new KIO::ApplicationLauncherJob(service, this);
    job->setUrls(urls);
    connect(job, &KJob::result, this, [this](KJob *j) {
        if (j->error())
            Q_EMIT failed(j->errorString());
    });
    job->start();
}

QVariantList Opener::allApps() const
{
    KService::List services = KApplicationTrader::query([](const KService::Ptr &s) { return !s->noDisplay() && !s->exec().isEmpty(); });
    QCollator byName;
    byName.setCaseSensitivity(Qt::CaseInsensitive);
    std::sort(services.begin(), services.end(), [&byName](const KService::Ptr &a, const KService::Ptr &b) { return byName.compare(a->name(), b->name()) < 0; });
    QVariantList out;
    out.reserve(services.size());
    for (const KService::Ptr &s : std::as_const(services))
        out.append(QVariantMap{{QStringLiteral("id"), s->desktopEntryName()}, {QStringLiteral("name"), s->name()}, {QStringLiteral("icon"), s->icon()}});
    return out;
}

void Opener::setDefaultApp(const QString &mimeType, const QString &serviceId)
{
    const KService::Ptr service = KService::serviceByDesktopName(serviceId);
    if (service && !mimeType.isEmpty())
        KApplicationTrader::setPreferredService(mimeType, service);
}

void Opener::requestCompletions(const QString &typed, bool hidden)
{
    QString text = typed;
    if (text == QLatin1String("~") || text.startsWith(QLatin1String("~/")))
        text.replace(0, 1, QDir::homePath());
    if (!text.startsWith(QLatin1Char('/'))) {
        Q_EMIT completionsReady(typed, {});
        return;
    }
    const int slash = text.lastIndexOf(QLatin1Char('/'));
    const QString dir = text.left(slash + 1), prefix = text.mid(slash + 1);
    QThreadPool::globalInstance()->start([self = QPointer<Opener>(this), typed, dir, prefix, hidden] {
        QDir::Filters want = QDir::Dirs | QDir::NoDotAndDotDot;
        if (hidden || prefix.startsWith(QLatin1Char('.')))
            want |= QDir::Hidden;
        QStringList found;
        const QStringList names = QDir(dir).entryList(want, QDir::Name | QDir::IgnoreCase);
        for (const QString &n : names) {
            if (n.startsWith(prefix, Qt::CaseInsensitive))
                found << dir + n + QLatin1Char('/');
            if (found.size() == 8)
                break;
        }
        // back on the main thread (the Opener is only touched there)
        QMetaObject::invokeMethod(qApp, [self, typed, found] { if (self) Q_EMIT self->completionsReady(typed, found); }, Qt::QueuedConnection);
    });
}

QString Opener::readText(const QUrl &url, int maxBytes)
{
    QFile f(url.toLocalFile());
    if (!url.isLocalFile() || !f.open(QIODevice::ReadOnly))
        return {};
    const QByteArray bytes = f.read(maxBytes);
    if (bytes.contains('\0'))
        return {}; // not text
    return QString::fromUtf8(bytes);
}

void Opener::setFrontWindow(QQuickWindow *w)
{
    if (w == m_front)
        return;
    m_front = w;
    Q_EMIT frontWindowChanged();
}

void Opener::openTerminal(const QUrl &dir)
{
    if (!dir.isLocalFile())
        return;
    const QString path = dir.toLocalFile();
    for (const QString &term : {QStringLiteral("kitty"), QStringLiteral("foot"), QStringLiteral("konsole"), QStringLiteral("alacritty")}) {
        const QString exe = QStandardPaths::findExecutable(term);
        if (exe.isEmpty())
            continue;
        const QStringList args = term == QLatin1String("konsole") ? QStringList{QStringLiteral("--workdir"), path}
                                                                  : QStringList{term == QLatin1String("foot") ? QStringLiteral("--working-directory") : QStringLiteral("--directory"), path};
        QProcess::startDetached(exe, args);
        return;
    }
    Q_EMIT failed(tr("No terminal app found."));
}

void Opener::requestFreeSpace(const QUrl &url)
{
    if (!url.isLocalFile()) {
        Q_EMIT freeSpaceReady(url, QString());
        return;
    }
    aside([path = QFile::encodeName(url.toLocalFile())] {
        struct statvfs st;
        return ::statvfs(path.constData(), &st) == 0 && st.f_blocks > 0 ? qint64(st.f_bavail) * qint64(st.f_frsize) : qint64(-1);
    }).then(this, [this, url](qint64 free) { Q_EMIT freeSpaceReady(url, free < 0 ? QString() : tr("%1 free").arg(formatSize(free))); });
}

QString Opener::formatSize(qlonglong bytes) const
{
    return QLocale().formattedDataSize(bytes, 1, QLocale::DataSizeTraditionalFormat);
}

QVariantMap Opener::info(const QUrl &url)
{
    QVariantMap m;
    if (url.scheme() == QLatin1String("trash")) { // from the listing: with the name and place it had, and no drive is asked
        static const QMimeDatabase db;
        const FileItem i = TrashBin::known(url).value_or(FileItem());
        const QMimeType type = db.mimeTypeForFile(i.name, QMimeDatabase::MatchExtension);
        return {{QStringLiteral("name"), i.name.isEmpty() ? url.fileName() : i.name},
                {QStringLiteral("path"), i.remote && !i.remote->origin.isEmpty() ? i.remote->origin : url.toString()},
                {QStringLiteral("isDir"), i.isDir},
                {QStringLiteral("type"), i.isDir ? tr("Folder") : type.comment()},
                {QStringLiteral("size"), i.isDir ? qlonglong(-1) : qlonglong(i.size)},
                {QStringLiteral("modified"), i.hasTime ? QDateTime::fromMSecsSinceEpoch(i.mtime) : QDateTime()},
                {QStringLiteral("accessed"), QDateTime()},
                {QStringLiteral("iconName"), i.isDir ? QStringLiteral("folder") : type.iconName()},
                {QStringLiteral("isLocal"), false},
                {QStringLiteral("isTrash"), true}};
    }
    const KFileItem item(url);
    m[QStringLiteral("name")] = item.text();
    m[QStringLiteral("path")] = url.isLocalFile() ? url.toLocalFile() : url.toString();
    m[QStringLiteral("isDir")] = item.isDir();
    m[QStringLiteral("type")] = item.isDir() ? tr("Folder") : item.mimeComment();
    m[QStringLiteral("size")] = item.isDir() ? -1 : qlonglong(item.size());
    m[QStringLiteral("modified")] = item.time(KFileItem::ModificationTime);
    m[QStringLiteral("accessed")] = item.time(KFileItem::AccessTime);
    m[QStringLiteral("iconName")] = item.iconName();
    m[QStringLiteral("isLocal")] = url.isLocalFile();
    m[QStringLiteral("isTrash")] = false;
    if (url.isLocalFile()) {
        const QFileInfo fi(url.toLocalFile());
        m[QStringLiteral("owner")] = fi.owner();
        m[QStringLiteral("group")] = fi.group();
        QString perm;
        const auto p = fi.permissions();
        perm += p & QFile::ReadOwner ? 'r' : '-';
        perm += p & QFile::WriteOwner ? 'w' : '-';
        perm += p & QFile::ExeOwner ? 'x' : '-';
        perm += p & QFile::ReadGroup ? 'r' : '-';
        perm += p & QFile::WriteGroup ? 'w' : '-';
        perm += p & QFile::ExeGroup ? 'x' : '-';
        perm += p & QFile::ReadOther ? 'r' : '-';
        perm += p & QFile::WriteOther ? 'w' : '-';
        perm += p & QFile::ExeOther ? 'x' : '-';
        m[QStringLiteral("permissions")] = perm;
        if (fi.isSymLink())
            m[QStringLiteral("linkTarget")] = fi.symLinkTarget();
    }
    return m;
}

// KIO's size count, left running after Properties closed, would keep the file worker busy: every folder opened
// meanwhile would stay empty until it finished, and it can walk into huge folders and slow network mounts.
void Opener::measureFolder(const QUrl &url)
{
    stopMeasuring();
    const int gen = m_sizeGen;
    const QString path = url.isLocalFile() ? url.toLocalFile() : TrashBin::pathOf(url);
    if (path.isEmpty()) {
        auto *job = KIO::directorySize(url);
        m_sizeJob = job;
        connect(job, &KJob::result, this, [this, url, job, gen](KJob *) {
            if (gen == m_sizeGen)
                Q_EMIT dirSizeReady(url, qlonglong(job->totalSize()), int(job->totalFiles()), int(job->totalSubdirs()), true);
        });
        return;
    }
    auto cancel = std::make_shared<std::atomic_bool>(false);
    m_sizeCancel = cancel;
    const std::string root = QFile::encodeName(path).toStdString();
    std::thread([self = QPointer<Opener>(this), url, root, cancel, gen] {
        qint64 bytes = 0, files = 0, dirs = 0;
        // answers go back to the main thread; the Opener is only looked at there
        auto post = [&](bool done) {
            if (cancel->load())
                return;
            QMetaObject::invokeMethod(qApp, [self, url, gen, bytes, files, dirs, done] {
                if (!self || gen != self->m_sizeGen)
                    return;
                if (done && qEnvironmentVariableIsSet("STARFILES_DEBUG"))
                    qWarning() << "folder size" << url.toLocalFile() << bytes << "bytes" << files << "files" << dirs << "dirs";
                Q_EMIT self->dirSizeReady(url, bytes, int(files), int(dirs), done);
            }, Qt::QueuedConnection);
        };
        struct stat rootSt;
        if (::stat(root.c_str(), &rootSt) != 0 || !S_ISDIR(rootSt.st_mode)) {
            post(true);
            return;
        }
        QElapsedTimer sent;
        sent.start();
        std::vector<std::string> todo{root};
        // a file with several names (hard links) is counted once, like KIO and du do; all of it is on one drive, so
        // the inode number alone tells them apart
        std::unordered_set<ino_t> linked;
        while (!todo.empty() && !cancel->load()) {
            const std::string dir = std::move(todo.back());
            todo.pop_back();
            DIR *d = ::opendir(dir.c_str());
            if (!d)
                continue; // unreadable: left out, like KIO does
            const int fd = ::dirfd(d);
            while (const dirent *e = ::readdir(d)) {
                if (cancel->load())
                    break;
                const char *n = e->d_name;
                if (n[0] == '.' && (n[1] == 0 || (n[1] == '.' && n[2] == 0)))
                    continue;
                struct stat st;
                if (::fstatat(fd, n, &st, AT_SYMLINK_NOFOLLOW) != 0)
                    continue;
                if (S_ISDIR(st.st_mode)) {
                    ++dirs;
                    // another drive or a network mount inside this folder is counted as a folder but not entered
                    if (st.st_dev == rootSt.st_dev)
                        todo.push_back(dir + '/' + n);
                } else if (S_ISLNK(st.st_mode)) {
                    ++files; // a link is an item of its own; its target is not followed (KIO doesn't add link sizes either)
                } else if (st.st_nlink < 2 || linked.insert(st.st_ino).second) {
                    ++files;
                    bytes += st.st_size;
                }
            }
            ::closedir(d);
            if (sent.elapsed() > 200) {
                post(false);
                sent.restart();
            }
        }
        post(true);
    }).detach();
}

void Opener::stopMeasuring()
{
    ++m_sizeGen;
    if (m_sizeCancel)
        m_sizeCancel->store(true);
    m_sizeCancel.reset();
    if (m_sizeJob)
        m_sizeJob->kill();
}

Opener::~Opener()
{
    // a count still walking must not post to an application that is going away
    if (m_sizeCancel)
        m_sizeCancel->store(true);
}

namespace {
// The file types handled as archives: opened in the archive window and offered "Extract".
bool isArchiveMime(const QString &mime)
{
    static const QSet<QString> types = [] {
        QSet<QString> t;
        for (const char *name : {"epub+zip", "gzip", "java-archive", "vnd.android.app-bundle", "vnd.android.package-archive", "vnd.appimage",
                 "vnd.bzip3", "vnd.comicbook-rar", "vnd.comicbook+zip", "vnd.debian.binary-package", "vnd.efi.iso", "vnd.ms-cab-compressed",
                 "vnd.ms-htmlhelp", "vnd.oasis.opendocument.text", "vnd.openofficeorg.extension",
                 "vnd.openxmlformats-officedocument.wordprocessingml.document", "vnd.rar", "vnd.snap", "vnd.squashfs", "x-7z-compressed",
                 "x-archive", "x-arj", "x-bzip", "x-bzip-compressed-tar", "x-bzip1", "x-bzip1-compressed-tar", "x-bzip2",
                 "x-bzip2-compressed-tar", "x-bzip3", "x-bzip3-compressed-tar", "x-cb7", "x-cbt", "x-cd-image", "x-compress",
                 "x-compressed-tar", "x-cpio", "x-cpio-compressed", "x-java-archive", "x-lha", "x-lrzip", "x-lrzip-compressed-tar", "x-lz4",
                 "x-lz4-compressed-tar", "x-lzip", "x-lzip-compressed-tar", "x-lzma", "x-lzma-compressed-tar", "x-lzop", "x-rar", "x-rpm",
                 "x-rzip", "x-rzip-compressed-tar", "x-source-rpm", "x-tar", "x-tarz", "x-tzo", "x-xpinstall", "x-xz",
                 "x-xz-compressed-tar", "x-zip-compressed-fb2", "x-zpaq", "x-zstd-compressed-tar", "zip", "zstd"})
            t.insert(QStringLiteral("application/") + QLatin1String(name));
        return t;
    }();
    if (types.contains(mime))
        return true;
    static QMimeDatabase db;
    const QMimeType mt = db.mimeTypeForName(mime);
    if (!mt.isValid())
        return false;
    for (const QString &t : std::as_const(types))
        if (mt.inherits(t))
            return true;
    return false;
}

struct ServiceMenu {
    QString path;
    KService::Ptr service;
    QStringList mimes; // as written in the file (KService drops "all/all" and friends)
};

// all service menu files, read once
const QList<ServiceMenu> &serviceMenus()
{
    static QList<ServiceMenu> list;
    static bool loaded = false;
    if (loaded)
        return list;
    loaded = true;
    const QStringList dirs = QStandardPaths::locateAll(QStandardPaths::GenericDataLocation, QStringLiteral("kio/servicemenus"), QStandardPaths::LocateDirectory);
    QSet<QString> seen;
    for (const QString &d : dirs) {
        const auto files = QDir(d).entryInfoList({QStringLiteral("*.desktop")}, QDir::Files);
        for (const QFileInfo &fi : files) {
            if (seen.contains(fi.fileName()))
                continue; // the user's copy wins over the system one
            seen.insert(fi.fileName());
            KService::Ptr svc(new KService(fi.absoluteFilePath()));
            if (!svc->isValid() || svc->actions().isEmpty())
                continue;
            const KDesktopFile df(fi.absoluteFilePath());
            list.append({fi.absoluteFilePath(), svc, df.desktopGroup().readXdgListEntry(QStringLiteral("MimeType"))});
        }
    }
    return list;
}

bool serviceMatches(const KService &svc, const QStringList &mimes, const QList<QUrl> &urls, const QString &mime)
{
    const QString tryExec = svc.property<QString>(QStringLiteral("TryExec"));
    if (!tryExec.isEmpty() && QStandardPaths::findExecutable(tryExec).isEmpty() && !QFileInfo(tryExec).isExecutable())
        return false;
    const QStringList protocols = svc.property<QStringList>(QStringLiteral("X-KDE-Protocols"));
    if (!protocols.isEmpty()) {
        for (const QUrl &u : urls)
            if (!protocols.contains(u.scheme()) && !(u.isLocalFile() && protocols.contains(QStringLiteral("file"))))
                return false;
    }
    const int minUrls = svc.property<int>(QStringLiteral("X-KDE-MinNumberOfUrls"));
    if (minUrls > urls.size())
        return false;
    const QStringList onlyShowIn = svc.property<QStringList>(QStringLiteral("OnlyShowIn"));
    if (!onlyShowIn.isEmpty() && !onlyShowIn.contains(QStringLiteral("KDE")))
        ;// shown anyway: this is not Plasma, but its menu entries are still useful
    static QMimeDatabase db;
    const QMimeType mt = db.mimeTypeForName(mime);
    for (const QString &t : mimes) {
        if (t == QLatin1String("all/all") || t == mime)
            return true;
        if (t == QLatin1String("all/allfiles") && mime != QLatin1String("inode/directory"))
            return true;
        if (mt.isValid() && mt.inherits(t))
            return true;
        if (t.endsWith(QLatin1String("/*")) && mime.startsWith(t.left(t.size() - 1)))
            return true;
    }
    return false;
}
}

QVariantList Opener::extraActions(const QList<QUrl> &urls, const QString &mimeType) const
{
    QVariantList out;
    if (urls.isEmpty() || !urls.first().isLocalFile())
        return out;
    auto entry = [](const QString &id, const QString &text, const QString &icon) {
        return QVariantMap{{QStringLiteral("id"), id}, {QStringLiteral("text"), text}, {QStringLiteral("icon"), icon}};
    };
    {
        bool allArchives = ExtractJob::available() || ExtractJob::canUnlock();
        static QMimeDatabase db;
        for (const QUrl &u : urls)
            allArchives = allArchives && isArchiveMime(db.mimeTypeForFile(u.toLocalFile(), onShare(u) ? QMimeDatabase::MatchExtension : QMimeDatabase::MatchDefault).name());
        if (allArchives) {
            out.append(entry(QStringLiteral("xa:extract-here"), tr("Extract here"), QStringLiteral("archive-extract")));
            if (urls.size() == 1) {
                out.append(entry(QStringLiteral("xa:extract-folder"), tr("Extract to “%1/”").arg(archiveFolderName(urls.first().toLocalFile())), QStringLiteral("archive-extract")));
                out.append(entry(QStringLiteral("xa:extract-to"), tr("Extract to…"), QStringLiteral("archive-extract")));
            }
        }
        if (!compressFormats().isEmpty())
            out.append(entry(QStringLiteral("xa:compress"), tr("Compress…"), QStringLiteral("archive-insert")));
    }
    for (const ServiceMenu &m : serviceMenus()) {
        if (!serviceMatches(*m.service, m.mimes, urls, mimeType))
            continue;
        for (const KServiceAction &a : m.service->actions()) {
            if (a.isSeparator() || a.text().isEmpty())
                continue;
            out.append(entry(QStringLiteral("svc:") + m.path + QLatin1Char('#') + a.name(), a.text(), a.icon()));
        }
    }
    return out;
}

void Opener::runExtraAction(const QString &id, const QList<QUrl> &urls)
{
    if (urls.isEmpty())
        return;
    auto launch = [this](const QString &exe, const QStringList &args, const QString &dir) {
        auto *job = new KIO::CommandLauncherJob(exe, args, this);
        if (!dir.isEmpty())
            job->setWorkingDirectory(dir);
        connect(job, &KJob::result, this, [this](KJob *j) {
            if (j->error())
                Q_EMIT failed(j->errorString());
        });
        job->start();
    };
    if (id == QLatin1String("xa:extract-here")) {
        for (const QUrl &u : urls)
            extractArchive(u.toLocalFile(), QFileInfo(u.toLocalFile()).absolutePath(), false);
    } else if (id == QLatin1String("xa:extract-folder")) {
        const QFileInfo fi(urls.first().toLocalFile());
        extractArchive(fi.absoluteFilePath(), fi.absolutePath() + QLatin1Char('/') + archiveFolderName(fi.absoluteFilePath()), false);
    } else if (id.startsWith(QLatin1String("svc:"))) {
        const int hash = id.lastIndexOf(QLatin1Char('#'));
        const QString path = id.mid(4, hash - 4);
        const QString action = id.mid(hash + 1);
        for (const ServiceMenu &m : serviceMenus()) {
            if (m.path != path)
                continue;
            for (const KServiceAction &a : m.service->actions()) {
                if (a.name() != action)
                    continue;
                auto *job = new KIO::ApplicationLauncherJob(a, this);
                job->setUrls(urls);
                connect(job, &KJob::result, this, [this](KJob *j) {
                    if (j->error())
                        Q_EMIT failed(j->errorString());
                });
                job->start();
                return;
            }
        }
    }
}

int Opener::permissionsOf(const QUrl &url)
{
    if (!url.isLocalFile())
        return -1;
    const auto p = QFileInfo(url.toLocalFile()).permissions();
    int bits = 0;
    auto set = [&](QFileDevice::Permission flag, int bit) { if (p & flag) bits |= bit; };
    set(QFileDevice::ReadOwner, 0400);  set(QFileDevice::WriteOwner, 0200);  set(QFileDevice::ExeOwner, 0100);
    set(QFileDevice::ReadGroup, 0040);  set(QFileDevice::WriteGroup, 0020);  set(QFileDevice::ExeGroup, 0010);
    set(QFileDevice::ReadOther, 0004);  set(QFileDevice::WriteOther, 0002);  set(QFileDevice::ExeOther, 0001);
    return bits; // 0755 style
}

QString Opener::currentUser() const
{
    return qEnvironmentVariable("USER");
}

void Opener::setPermissions(const QUrl &url, int bits, bool recursive, const QString &name)
{
    // bits come from the dialog as plain rwxrwxrwx bits (0777 style)
    KJob *job = url.isLocalFile() ? static_cast<KJob *>(FileJob::setMode(url.toLocalFile(), uint(bits) & 07777, recursive))
                                  : KIO::chmod(KFileItemList{KFileItem(url)}, bits & 07777, 07777, QString(), QString(), recursive);
    connect(job, &KJob::result, this, [this, url, name](KJob *j) {
        if (j->error() == KJob::KilledJobError)
            return;
        Q_EMIT permissionsChanged(j->error() == 0, j->errorString());
        if (!name.isEmpty())
            Q_EMIT renameWanted(url, name);
    });
    Q_EMIT progressJob(job, tr("Changing permissions of “%1”").arg(url.fileName()));
    if (url.isLocalFile())
        job->start();
}

bool Opener::extractsOnOpen(const QUrl &url) const
{
    if (!url.isLocalFile() || !ExtractJob::available())
        return false;
    static QMimeDatabase db;
    // (on a share by its name: reading the file could take many seconds)
    const QString mime = db.mimeTypeForFile(url.toLocalFile(), onShare(url) ? QMimeDatabase::MatchExtension : QMimeDatabase::MatchDefault).name();
    if (!isArchiveMime(mime))
        return false;
    // a plain .zip is always ours (a game launcher that registers itself for zip must not take every zip file)
    if (mime == QLatin1String("application/zip"))
        return true;
    const KService::Ptr app = KApplicationTrader::preferredService(mime);
    // no app chosen, Nakazora Files itself (handing the file over would only start it again), or Xarchiver (which can
    // still be the default for archives)
    return !app || app->desktopEntryName() == QLatin1String("starfiles") || app->desktopEntryName() == QLatin1String("xarchiver");
}

// The tools print one line per file: unrar "attributes size date time  name" between two dashed lines, bsdtar like
// "ls -l" (permissions, links, owner, group, size, three date fields, name).
// bsdtar takes ordinary text for a list of files ("mtree") and names files that aren't there: a squeezed text file,
// which 7z reads right. With -vv its last line says what it took the file for.
static bool textTakenForList(const QList<QByteArray> &lines)
{
    return std::any_of(lines.crbegin(), lines.crend(), [](const QByteArray &l) { return l.startsWith("Archive Format: mtree"); });
}

static bool isRar(const QString &archivePath)
{
    QFile f(archivePath);
    return f.open(QIODevice::ReadOnly) && f.read(4) == "Rar!";
}

void Opener::listArchive(const QString &archivePath)
{
    lookUp(archivePath, [archivePath] { return isRar(archivePath); }, [this, archivePath](bool rar) { startListArchive(archivePath, rar); });
}

void Opener::startListArchive(const QString &archivePath, bool isRar)
{
    const bool rar = isRar && !QStandardPaths::findExecutable(QStringLiteral("unrar")).isEmpty();
    auto *p = new QProcess(this);
    connect(p, &QProcess::finished, this, [this, p, archivePath, rar](int code, QProcess::ExitStatus st) {
        static const QRegularExpression rarLine(QStringLiteral("^\\s*(\\S+)\\s+(\\d+)\\s+\\d{4}-\\d\\d-\\d\\d\\s+\\d\\d:\\d\\d\\s\\s(.+)$"));
        static const QRegularExpression tarLine(QStringLiteral("^(\\S+)\\s+\\d+\\s+\\S+\\s+\\S+\\s+(\\d+)\\s+\\S+\\s+\\S+\\s+\\S+\\s(.+)$"));
        const QLocale loc;
        QVariantList files;
        int total = 0;
        qint64 bytes = 0;
        QList<QByteArray> lines = p->readAllStandardOutput().split('\n');
        const bool madeUp = !rar && textTakenForList(lines);
        if (madeUp)
            lines.clear();
        for (const QByteArray &raw : std::as_const(lines)) {
            const auto m = (rar ? rarLine : tarLine).match(QString::fromUtf8(raw));
            if (!m.hasMatch())
                continue;
            const QString attr = m.captured(1);
            if (attr.startsWith(QLatin1Char('d')) || (rar && attr.contains(QLatin1Char('D'))))
                continue; // folders show through the files in them
            const qint64 size = m.captured(2).toLongLong();
            bytes += size;
            if (++total <= 3000)
                files.append(QVariantMap{{QStringLiteral("name"), m.captured(3)},
                                         {QStringLiteral("size"), loc.formattedDataSize(size, 1, QLocale::DataSizeTraditionalFormat)}});
        }
        QString error;
        if (total == 0) {
            const QString said = QString::fromUtf8(p->readAllStandardError()).trimmed();
            const bool locked = said.contains(QLatin1String("assword"), Qt::CaseInsensitive) || said.contains(QLatin1String("ncrypted"));
            if (!rar && !locked && (madeUp || st != QProcess::NormalExit || code != 0) && ExtractJob::canUnlock()) {
                p->deleteLater();
                listWithSevenZ(archivePath);
                return;
            }
            if (st != QProcess::NormalExit || code != 0)
                error = locked ? tr("The list of files is locked with a password.") : tr("The contents couldn't be read.");
            else
                error = tr("The archive is empty.");
        }
        Q_EMIT archiveListed(archivePath, files, total, (total == 1 ? tr("1 file") : tr("%1 files").arg(total)) + QStringLiteral("   ·   ") + loc.formattedDataSize(bytes, 1, QLocale::DataSizeTraditionalFormat), error);
        p->deleteLater();
    });
    connect(p, &QProcess::errorOccurred, this, [this, p, archivePath](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) {
            Q_EMIT archiveListed(archivePath, {}, 0, QString(), tr("The contents couldn't be read."));
            p->deleteLater();
        }
    });
    if (rar)
        p->start(QStringLiteral("unrar"), {QStringLiteral("l"), QStringLiteral("-p-"), archivePath});
    else // -vv: see textTakenForList
        p->start(QStringLiteral("bsdtar"), {QStringLiteral("-t"), QStringLiteral("-vv"), QStringLiteral("-f"), archivePath});
    p->closeWriteChannel(); // a question (a password) gets no answer
}

// The brief list of what bsdtar can't read (a single squeezed file), through the archive window's own reader
void Opener::listWithSevenZ(const QString &archivePath)
{
    ++m_arcs[archivePath].users;
    auto once = std::make_shared<QMetaObject::Connection>();
    *once = connect(this, &Opener::archiveRead, this, [this, archivePath, once](const QString &path, const QString &summary, const QString &error) {
        if (path != archivePath)
            return;
        disconnect(*once);
        const QLocale loc;
        const QList<ArcFile> all = m_arcs.value(archivePath).files;
        QVariantList files;
        for (const ArcFile &f : all.first(qMin<qsizetype>(all.size(), 3000)))
            files.append(QVariantMap{{QStringLiteral("name"), f.path},
                                     {QStringLiteral("size"), f.size < 0 ? QString() : loc.formattedDataSize(f.size, 1, QLocale::DataSizeTraditionalFormat)}});
        Q_EMIT archiveListed(archivePath, files, int(all.size()), summary, error);
        forgetArchive(archivePath);
    });
    listArc(archivePath, true);
}

void Opener::extractArchive(const QString &archivePath, const QString &destDir, bool openAfter, const QString &password)
{
    lookUp(destDir, [destDir] { return QDir().mkpath(destDir); }, [=, this](bool made) {
        if (!made) {
            Q_EMIT extractFinished(false, destDir, openAfter, tr("Couldn't create the folder “%1”.").arg(destDir));
            return;
        }
        if (!ExtractJob::available() && !ExtractJob::canUnlock()) {
            Q_EMIT extractFinished(false, destDir, openAfter, tr("Neither bsdtar nor 7z is installed: nothing here can unpack archives."));
            return;
        }
        startExtract(archivePath, destDir, openAfter, password, !ExtractJob::available());
    });
}

// sevenZ: unpack with 7z. The first try is bsdtar (unrar for RAR); what it can't read gets one more try with 7z,
// which knows more formats.
void Opener::startExtract(const QString &archivePath, const QString &destDir, bool openAfter, const QString &password, bool sevenZ)
{
    auto *job = new ExtractJob(archivePath, destDir, this);
    job->setPassword(password);
    job->setSevenZ(sevenZ);
    connect(job, &KJob::result, this, [this, job, archivePath, destDir, openAfter, password, sevenZ](KJob *j) {
        if (j->error() == 0) {
            Q_EMIT extractFinished(true, destDir, openAfter, job->warning());
            if (!job->skipped().isEmpty())
                Q_EMIT filesLeftOut(job->skipped());
        } else if (j->error() == KJob::KilledJobError)
            return;
        else if (job->needsPassword() && ExtractJob::canUnlock())
            Q_EMIT passwordNeeded(archivePath, destDir, openAfter, !password.isEmpty()); // our own box asks
        else if (job->needsPassword())
            Q_EMIT extractFinished(false, destDir, openAfter, tr("This archive is locked with a password. Unlocking needs 7z, which isn't installed."));
        else if (!sevenZ && job->worthRetrying() && ExtractJob::canUnlock())
            job->removeWritten(this, [=, this, error = j->errorText()](bool gone) {
                if (gone)
                    startExtract(archivePath, destDir, openAfter, password, true); // what the first try left is gone: 7z starts clean
                else
                    Q_EMIT extractFinished(false, destDir, openAfter, error);
            });
        else
            Q_EMIT extractFinished(false, destDir, openAfter, j->errorText());
    });
    Q_EMIT progressJob(job, tr("Extracting “%1”").arg(QFileInfo(archivePath).fileName()));
    job->start();
}

QString Opener::archiveFolderName(const QString &archivePath) const
{
    QString name = QFileInfo(archivePath).fileName();
    for (const QString &s : {QStringLiteral(".tar.gz"), QStringLiteral(".tar.xz"), QStringLiteral(".tar.bz2"), QStringLiteral(".tar.zst")})
        if (name.endsWith(s, Qt::CaseInsensitive))
            return name.left(name.size() - s.size());
    const int dot = name.lastIndexOf(QLatin1Char('.'));
    return dot > 0 ? name.left(dot) : name;
}

void Opener::pickFolder(const QUrl &start)
{
    if (!m_chooserFactory)
        return;
    QVariantMap params;
    params[QStringLiteral("title")] = tr("Choose a folder");
    params[QStringLiteral("acceptLabel")] = tr("Select");
    params[QStringLiteral("mode")] = QStringLiteral("dir");
    params[QStringLiteral("multiple")] = false;
    params[QStringLiteral("filters")] = QVariantList();
    params[QStringLiteral("folder")] = start.isValid() ? start : QUrl::fromLocalFile(QDir::homePath());
    params[QStringLiteral("suggestedName")] = QString();
    QQuickWindow *w = m_chooserFactory(params);
    if (!w)
        return;
    connect(w, SIGNAL(chosen(QVariant, QString)), this, SLOT(onPickerChosen(QVariant, QString)));
    connect(w, SIGNAL(canceled()), this, SLOT(onPickerCanceled()));
}

void Opener::onPickerChosen(const QVariant &urls, const QString &)
{
    // the picker goes first: what the choice starts (a copy that has a question to ask) must find the window that
    // asked for it in front again, not this one
    if (auto *w = qobject_cast<QQuickWindow *>(sender())) {
        w->close();
        w->deleteLater();
    }
    const QVariantList l = urls.toList();
    if (!l.isEmpty())
        Q_EMIT folderPicked(l.first().toUrl().toLocalFile());
}

void Opener::onPickerCanceled()
{
    if (auto *w = qobject_cast<QQuickWindow *>(sender())) {
        w->close();
        w->deleteLater();
    }
    Q_EMIT folderPickCanceled();
}

// ---------------------------------------------------------------- the archive window

void Opener::readArchive(const QString &archivePath)
{
    ++m_arcs[archivePath].users; // every window that shows it counts (forgetArchive)
    listArc(archivePath);
}

// The password for a locked archive, kept in memory until the app quits (never written anywhere), and one more
// try at reading it.
void Opener::unlockArchive(const QString &archivePath, const QString &password)
{
    m_arcPw.insert(archivePath, password);
    if (m_arcs.contains(archivePath))
        listArc(archivePath);
}

// One line of `bsdtar -tv` ("ls -l": permissions, links, owner, group, size, three date fields, one space, the name)
// split as tarLine would match it.
static bool splitTarLine(const QByteArray &line, QString &attr, qint64 &size, QString &name)
{
    const char *p = line.constData(), *end = p + line.size();
    auto isSpace = [](char c) { return c == ' ' || c == '\t'; };
    const char *field[8][2];
    for (int i = 0; i < 8; ++i) {
        if (i > 0) {
            if (p == end || !isSpace(*p))
                return false;
            while (p != end && isSpace(*p))
                ++p;
        }
        field[i][0] = p;
        while (p != end && !isSpace(*p))
            ++p;
        field[i][1] = p;
        if (field[i][0] == field[i][1])
            return false;
    }
    if (p == end || !isSpace(*p) || p + 1 == end) // one space, then a name of at least one character
        return false;
    for (const int digits : {1, 4})
        for (const char *c = field[digits][0]; c != field[digits][1]; ++c)
            if (*c < '0' || *c > '9')
                return false;
    attr = QString::fromLatin1(field[0][0], field[0][1] - field[0][0]);
    size = QByteArray(field[4][0], field[4][1] - field[4][0]).toLongLong();
    name = QString::fromUtf8(p + 1, end - p - 1);
    return true;
}

// The name a file squeezed on its own (notes.txt.xz) has once unpacked: 7z takes the ending off
static QString unsqueezedName(const QString &archivePath)
{
    const QFileInfo fi(archivePath);
    return fi.suffix().isEmpty() || fi.completeBaseName().isEmpty() ? fi.fileName() + QLatin1Char('~') : fi.completeBaseName();
}

// With a password the list comes from 7z (password on its input): one block of "Key = value" lines per item.
// trySeven: the second try, for what bsdtar can't read (a single file squeezed with gzip, xz, zstd or bzip2).
void Opener::listArc(const QString &archivePath, bool trySeven)
{
    const bool share = ::onShare(archivePath);
    lookUp(archivePath, [archivePath, share] {
        if (share)
            return lookAtArc(archivePath);
        ArcFacts f;
        f.rar = isRar(archivePath);
        return f;
    }, [this, archivePath, trySeven, share](const ArcFacts &facts) {
        if (m_arcs.value(archivePath).users <= 0) // closed before the share answered
            return;
        if (share)
            m_arcFacts.insert(archivePath, facts);
        startListArc(archivePath, trySeven, facts.rar);
    });
}

Opener::ArcFacts Opener::lookAtArc(const QString &archivePath)
{
    const QFileInfo fi(archivePath);
    const QMimeType mime = QMimeDatabase().mimeTypeForFile(archivePath);
    ArcFacts f;
    f.rar = isRar(archivePath);
    // (reached through a link, it is changed where it really is)
    f.writable = fi.isWritable() && QFileInfo(QFileInfo(fi.canonicalFilePath()).absolutePath()).isWritable();
    f.mime = mime.name();
    f.kind = mime.comment();
    f.size = fi.size();
    f.changed = fi.lastModified();
    return f;
}

Opener::ArcFacts Opener::arcFacts(const QString &archivePath) const
{
    return ::onShare(archivePath) ? m_arcFacts.value(archivePath) : lookAtArc(archivePath);
}

void Opener::startListArc(const QString &archivePath, bool trySeven, bool isRar)
{
    const QString password = m_arcPw.value(archivePath);
    const bool seven = (trySeven || !password.isEmpty()) && ExtractJob::canUnlock();
    const bool rar = isRar && !QStandardPaths::findExecutable(QStringLiteral("unrar")).isEmpty();
    auto *p = new QProcess(this);
    connect(p, &QProcess::finished, this, [this, p, archivePath, rar, seven, password](int code, QProcess::ExitStatus st) {
        // the same lines listArchive reads
        static const QRegularExpression rarLine(QStringLiteral("^\\s*(\\S+)\\s+(\\d+)\\s+\\d{4}-\\d\\d-\\d\\d\\s+\\d\\d:\\d\\d\\s\\s(.+)$"));
        static const QRegularExpression tarLine(QStringLiteral("^(\\S+)\\s+\\d+\\s+\\S+\\s+\\S+\\s+(\\d+)\\s+\\S+\\s+\\S+\\s+\\S+\\s(.+)$"));
        Arc arc;
        arc.users = m_arcs.value(archivePath).users;
        if (arc.users <= 0) { // closed before the list arrived
            p->deleteLater();
            return;
        }
        qint64 bytes = 0;
        QList<QByteArray> lines = p->readAllStandardOutput().split('\n');
        const bool madeUp = !seven && !rar && textTakenForList(lines);
        if (madeUp)
            lines.clear();
        if (seven) {
            // turned into the "attributes size name" the loop below reads
            QList<QByteArray> rows;
            QByteArray path, size = "0";
            bool dir = false;
            // xz, zstd and bzip2 keep neither the name nor (the last two) the size of what they hold
            if (st == QProcess::NormalExit && code == 0
                && std::none_of(lines.cbegin(), lines.cend(), [](const QByteArray &l) { return l.startsWith("Path = "); })
                && std::any_of(lines.cbegin(), lines.cend(), [](const QByteArray &l) { return l.startsWith("Size = "); }))
                path = unsqueezedName(archivePath).toUtf8();
            auto flush = [&] {
                if (!path.isEmpty())
                    rows << (dir ? "d " : "- ") + size + ' ' + path;
                path.clear();
                size = "0";
                dir = false;
            };
            for (const QByteArray &line : std::as_const(lines)) {
                if (line.startsWith("Path = ")) {
                    flush();
                    path = line.mid(7);
                } else if (line.startsWith("Size = "))
                    size = line.mid(7).trimmed().isEmpty() ? QByteArray("-1") : line.mid(7).trimmed(); // -1: not known
                else if (line.startsWith("Attributes = D") || line.startsWith("Folder = +"))
                    dir = true;
            }
            flush();
            lines = rows;
        }
        static const QRegularExpression sevenLine(QStringLiteral("^(\\S) (-?\\d+) (.+)$"));
        for (const QByteArray &raw : std::as_const(lines)) {
            QString attr, path;
            qint64 size = 0;
            if (!seven && !rar) {
                // bsdtar's lines (zip, 7z, tar...) read field by field: the same as tarLine, without running a
                // regular expression over each of 20 000 lines
                if (!splitTarLine(raw, attr, size, path))
                    continue;
            } else {
                const auto m = (seven ? sevenLine : rarLine).match(QString::fromUtf8(raw));
                if (!m.hasMatch())
                    continue;
                attr = m.captured(1);
                size = m.captured(2).toLongLong();
                path = m.captured(3);
            }
            if (attr.startsWith(QLatin1Char('d')) || (rar && attr.contains(QLatin1Char('D'))))
                continue; // folders show through the files in them
            if (!rar && !seven && attr.startsWith(QLatin1Char('l'))) // a link is listed as "name -> where it points"
                path = path.section(QStringLiteral(" -> "), 0, 0);
            if (path.startsWith(QLatin1String("./"))) {
                arc.dotSlash = true;
                path.remove(0, 2);
            }
            if (path.isEmpty())
                continue;
            arc.files.append({path, size});
            bytes = size < 0 || bytes < 0 ? -1 : bytes + size;
        }
        QString error;
        bool locked = false;
        if (arc.files.isEmpty()) {
            const QString said = QString::fromUtf8(p->readAllStandardError()).trimmed();
            if (st != QProcess::NormalExit || code != 0 || madeUp) {
                locked = (seven && !password.isEmpty()) || said.contains(QLatin1String("assword"), Qt::CaseInsensitive) || said.contains(QLatin1String("ncrypted"));
                error = locked ? tr("The list of files is locked with a password.") : tr("The contents couldn't be read.");
                if (!locked && !rar && !seven && ExtractJob::canUnlock()) {
                    p->deleteLater();
                    listArc(archivePath, true);
                    return;
                }
            } else
                error = tr("The archive is empty.");
        }
        const int n = arc.files.size();
        m_arcs.insert(archivePath, arc);
        const QString summary = n == 1 ? tr("1 file") : tr("%1 files").arg(n);
        Q_EMIT archiveRead(archivePath, bytes < 0 ? summary : summary + QStringLiteral("   ·   ") + QLocale().formattedDataSize(bytes, 1, QLocale::DataSizeTraditionalFormat), error);
        if (locked && ExtractJob::canUnlock())
            Q_EMIT archiveLocked(archivePath, !password.isEmpty()); // with a password already given: it was wrong
        p->deleteLater();
    });
    connect(p, &QProcess::errorOccurred, this, [this, p, archivePath](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) {
            Q_EMIT archiveRead(archivePath, QString(), tr("The contents couldn't be read."));
            p->deleteLater();
        }
    });
    if (seven) {
        p->start(QStringLiteral("7z"), {QStringLiteral("l"), QStringLiteral("-slt"), QStringLiteral("-ba"), QStringLiteral("--"), archivePath});
        p->write(password.toUtf8() + '\n');
    } else if (rar)
        p->start(QStringLiteral("unrar"), {QStringLiteral("l"), QStringLiteral("-p-"), archivePath});
    else // -vv: see textTakenForList
        p->start(QStringLiteral("bsdtar"), {QStringLiteral("-t"), QStringLiteral("-vv"), QStringLiteral("-f"), archivePath});
    p->closeWriteChannel(); // a question (a password) gets no answer
}

QVariantList Opener::compressFormats() const
{
    QVariantList out;
    auto add = [&out](CompressJob::Format f, const QString &text, bool lockable) {
        if (CompressJob::available(f))
            out.append(QVariantMap{{QStringLiteral("format"), int(f)}, {QStringLiteral("text"), text},
                                   {QStringLiteral("suffix"), CompressJob::suffix(f)}, {QStringLiteral("lockable"), lockable}});
    };
    add(CompressJob::Zip, tr("ZIP (opens everywhere)"), true);
    add(CompressJob::SevenZ, tr("7z (smallest)"), true);
    add(CompressJob::TarZst, tr("tar.zst (fast)"), false);
    add(CompressJob::TarGz, tr("tar.gz"), false);
    add(CompressJob::TarXz, tr("tar.xz"), false);
    return out;
}

// A name for the archive of these items that nothing has yet: the item's own name for one, the folder's for several.
QString Opener::freeArchiveName(const QList<QUrl> &urls, const QString &suffix)
{
    if (urls.isEmpty() || !urls.first().isLocalFile())
        return {};
    const QFileInfo first(urls.first().toLocalFile());
    QString base = urls.size() == 1 ? (first.isDir() ? first.fileName() : first.completeBaseName()) : first.dir().dirName();
    if (base.isEmpty())
        base = tr("Archive");
    const QDir dir = first.dir();
    QString name = base;
    // a split archive's parts count as taken too (name.zip.001)
    auto taken = [&](const QString &n) { return dir.exists(n + suffix) || dir.exists(n + suffix + QStringLiteral(".001")); };
    for (int i = 2; taken(name); ++i)
        name = QStringLiteral("%1 (%2)").arg(base).arg(i);
    return name;
}

void Opener::compress(const QList<QUrl> &urls, const QString &name, int format, int level, const QString &password, int splitMb)
{
    QStringList inputs;
    for (const QUrl &u : urls)
        if (u.isLocalFile())
            inputs << u.toLocalFile();
    if (inputs.isEmpty() || name.trimmed().isEmpty() || name.contains(QLatin1Char('/'))) {
        Q_EMIT compressFinished(false, QString(), tr("That name can't be used."));
        return;
    }
    const auto f = CompressJob::Format(qBound(0, format, int(CompressJob::TarZst)));
    const QString archive = QFileInfo(inputs.first()).dir().absoluteFilePath(name.trimmed() + CompressJob::suffix(f));
    auto *job = new CompressJob(inputs, archive, f, this);
    job->setLevel(level);
    if (f == CompressJob::Zip || f == CompressJob::SevenZ) {
        job->setPassword(password);
        job->setSplitMb(splitMb);
    }
    connect(job, &KJob::result, this, [this, job, archive](KJob *j) {
        if (j->error() == KJob::KilledJobError)
            return;
        const QStringList made = job->made();
        Q_EMIT compressFinished(j->error() == 0, made.isEmpty() ? archive : made.first(), j->error() ? j->errorText() : QString());
    });
    Q_EMIT progressJob(job, tr("Compressing “%1”").arg(QFileInfo(archive).fileName()));
    job->start();
}

const QList<Opener::ArcFile> *Opener::arcFiles(const QString &archivePath) const
{
    const auto it = m_arcs.constFind(archivePath);
    return it == m_arcs.constEnd() ? nullptr : &it->files;
}

void Opener::forgetArchive(const QString &archivePath)
{
    auto it = m_arcs.find(archivePath);
    if (it != m_arcs.end() && --it->users <= 0) {
        m_arcs.erase(it);
        m_arcFacts.remove(archivePath);
        tidyTemp();
    }
}

QVariantList Opener::archiveFolder(const QString &archivePath, const QString &inner) const
{
    struct Dir {
        int files = 0;
        qint64 bytes = 0;
    };
    const auto it = m_arcs.constFind(archivePath);
    if (it == m_arcs.constEnd())
        return {};
    const QString prefix = inner.isEmpty() ? QString() : inner + QLatin1Char('/');
    QMap<QString, Dir> dirs;
    QList<ArcFile> files;
    for (const ArcFile &f : it->files) {
        if (!f.path.startsWith(prefix))
            continue;
        const QString rest = f.path.mid(prefix.size());
        const int slash = rest.indexOf(QLatin1Char('/'));
        if (slash < 0) {
            files.append({rest, f.size});
        } else {
            Dir &d = dirs[rest.left(slash)];
            ++d.files;
            d.bytes += f.size;
        }
    }
    QCollator order;
    order.setNumericMode(true);
    order.setCaseSensitivity(Qt::CaseInsensitive);
    // sorted by keys made once per name: comparing 20 000 names with the collator at every step is too slow
    auto sorted = [&order](qsizetype n, auto nameOf) {
        QList<std::pair<QCollatorSortKey, qsizetype>> keys;
        keys.reserve(n);
        for (qsizetype i = 0; i < n; ++i)
            keys.append({order.sortKey(nameOf(i)), i});
        std::sort(keys.begin(), keys.end(), [](const auto &a, const auto &b) { return a.first.compare(b.first) < 0; });
        QList<qsizetype> out;
        out.reserve(n);
        for (const auto &k : std::as_const(keys))
            out.append(k.second);
        return out;
    };
    const QStringList dirKeys = dirs.keys();
    QStringList dirNames;
    for (qsizetype i : sorted(dirKeys.size(), [&](qsizetype i) { return dirKeys.at(i); }))
        dirNames.append(dirKeys.at(i));
    {
        QList<ArcFile> byName;
        for (qsizetype i : sorted(files.size(), [&](qsizetype i) { return files.at(i).path; }))
            byName.append(files.at(i));
        files = std::move(byName);
    }
    const QLocale loc;
    static QMimeDatabase db;
    // the type from the file ending, looked up once per ending
    QHash<QString, std::pair<QString, bool>> typeBySuffix; // ending -> icon, is a picture
    QVariantList out;
    out.reserve(dirNames.size() + files.size());
    for (const QString &name : std::as_const(dirNames)) {
        const Dir &d = dirs[name];
        out.append(QVariantMap{{QStringLiteral("name"), name}, {QStringLiteral("path"), prefix + name}, {QStringLiteral("dir"), true},
                               {QStringLiteral("icon"), QStringLiteral("folder")},
                               {QStringLiteral("size"), (d.files == 1 ? tr("1 file") : tr("%1 files").arg(d.files)) + QStringLiteral("  ·  ") + loc.formattedDataSize(d.bytes, 1, QLocale::DataSizeTraditionalFormat)}});
    }
    for (const ArcFile &f : std::as_const(files)) {
        const qsizetype dot = f.path.lastIndexOf(QLatin1Char('.'));
        const QString suffix = dot > 0 ? f.path.mid(dot + 1).toLower() : QString();
        auto type = suffix.isEmpty() ? typeBySuffix.end() : typeBySuffix.find(suffix);
        std::pair<QString, bool> t;
        if (type != typeBySuffix.end()) {
            t = *type;
        } else {
            const QMimeType mime = db.mimeTypeForFile(f.path, QMimeDatabase::MatchExtension);
            t = {mime.iconName(), mime.name().startsWith(QLatin1String("image/"))};
            if (!suffix.isEmpty())
                typeBySuffix.insert(suffix, t);
        }
        out.append(QVariantMap{{QStringLiteral("name"), f.path}, {QStringLiteral("path"), prefix + f.path}, {QStringLiteral("dir"), false},
                               {QStringLiteral("icon"), t.first},
                               {QStringLiteral("image"), t.second},
                               {QStringLiteral("bytes"), double(f.size)},
                               {QStringLiteral("size"), f.size < 0 ? QString() : loc.formattedDataSize(f.size, 1, QLocale::DataSizeTraditionalFormat)}});
    }
    return out;
}

// A hidden folder beside the archive (the same drive: the system drive may have no room for a film); the cache
// folder when that place can't be written to.
// (`dir`: the one it has already. May ask a share, so for one it runs on a thread.) `number` tells it from the one the
// same archive had before, which may still be on its way out (removeTemp).
QString Opener::makeArcTempDir(const QString &archivePath, QString dir, int number)
{
    if (!dir.isEmpty() && QDir(dir).exists())
        return dir;
    const QFileInfo fi(archivePath);
    const QString name = QStringLiteral(".starfiles-view-%1-%2").arg(qHash(archivePath), 8, 16, QLatin1Char('0')).arg(QCoreApplication::applicationPid())
        + (number > 0 ? QLatin1Char('-') + QString::number(number) : QString());
    dir = fi.absolutePath() + QLatin1Char('/') + name;
    if (!QDir().mkpath(dir)) {
        dir = QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + QLatin1Char('/') + name;
        QDir().mkpath(dir);
    }
    QFile list(arcTempList());
    QDir().mkpath(QFileInfo(list).absolutePath());
    if (list.open(QIODevice::Append))
        list.write(dir.toUtf8() + '\n');
    return dir;
}

QString Opener::arcTempList()
{
    return QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + QStringLiteral("/archive-view-folders.txt");
}

void Opener::pullOut(const QString &archivePath, const QStringList &innerPaths, const QString &ticket)
{
    const auto it = m_arcs.constFind(archivePath);
    if (it == m_arcs.constEnd() || innerPaths.isEmpty()) {
        Q_EMIT pulledOut(ticket, {}, tr("The archive is no longer open."));
        return;
    }
    if (m_arcEditing.contains(archivePath)) {
        Q_EMIT pulledOut(ticket, {}, tr("The archive is being changed. Try again when that is done."));
        return;
    }
    QStringList members;
    QList<ArcFile> files;
    qint64 bytes = 0;
    for (const QString &inner : innerPaths) {
        members << (it->dotSlash ? QStringLiteral("./") + inner : inner);
        const QString below = inner + QLatin1Char('/');
        for (const ArcFile &f : it->files) {
            if (f.path != inner && !f.path.startsWith(below))
                continue;
            bytes += qMax<qint64>(0, f.size);
            files << f;
        }
    }
    TempUse &use = m_tempUse[archivePath];
    ++use.pulls; // until pullDone
    if (use.number < 0) // settled here: a second one can be asked for before a share has answered the first
        use.number = m_tempCount++;
    struct Found {
        QString temp;
        bool allThere = true; // everything asked for was pulled out before, whole
    };
    lookUp(archivePath, [archivePath, files, had = m_arcTemp.value(archivePath), number = use.number] {
        Found found{makeArcTempDir(archivePath, had, number)};
        for (const ArcFile &f : files) {
            const QFileInfo have(found.temp + QLatin1Char('/') + f.path);
            found.allThere = found.allThere && have.isFile() && have.size() == f.size;
            if (!found.allThere)
                break;
        }
        return found;
    }, [=, this](const Found &found) {
        m_arcTemp.insert(archivePath, found.temp); // removed later, also when its window is closed by now
        if (!m_arcs.contains(archivePath) || m_arcEditing.contains(archivePath)) { // meanwhile, on a share
            pullDone(archivePath, ticket, {}, m_arcs.contains(archivePath) ? tr("The archive is being changed. Try again when that is done.") : tr("The archive is no longer open."));
            return;
        }
        QList<QUrl> urls;
        for (const QString &inner : innerPaths)
            urls << QUrl::fromLocalFile(found.temp + QLatin1Char('/') + inner);
        if (found.allThere) {
            pullDone(archivePath, ticket, urls, QString());
            return;
        }
        QStringList names;
        for (const ArcFile &f : files)
            names << f.path;
        startPull(archivePath, members, names, bytes, ticket, urls,
                  innerPaths.size() == 1 ? tr("Getting “%1” out of the archive").arg(innerPaths.first().section(QLatin1Char('/'), -1))
                                         : tr("Getting %1 items out of the archive").arg(innerPaths.size()),
                  false);
    });
}

void Opener::pullDone(const QString &archivePath, const QString &ticket, const QList<QUrl> &urls, const QString &error)
{
    Q_EMIT pulledOut(ticket, urls, error); // whoever asked hands it on now: only then is it no longer in use here
    --m_tempUse[archivePath].pulls;
    if (!m_arcs.contains(archivePath))
        tidyTemp();
}

// The files of a drag. Qt can't say whether another program took them: on Hyprland it reports every drop outside our
// windows as ignored. But a program that takes them has to ask where they are.
class OfferedFiles : public QMimeData
{
public:
    explicit OfferedFiles(std::function<void()> asked) : m_asked(std::move(asked))
    {
        // Qt itself looks at them while the drag starts, before events are handled again: that doesn't count
        QTimer::singleShot(0, this, [this] { m_out = true; });
    }

protected:
    QVariant retrieveData(const QString &type, QMetaType as) const override
    {
        if (m_out)
            m_asked();
        return QMimeData::retrieveData(type, as);
    }

private:
    const std::function<void()> m_asked;
    bool m_out = false;
};

QMimeData *Opener::filesToDrag(const QString &archivePath, const QString &uriList)
{
    auto *files = new OfferedFiles([self = QPointer(this), archivePath] {
        if (self)
            self->m_tempUse[archivePath].given = true; // at once: some programs never report the end of the drag
    });
    files->setData(QStringLiteral("text/uri-list"), uriList.toUtf8());
    return files;
}

void Opener::dragOut(const QString &archivePath, const QString &uriList, const QImage &badge, const QPoint &hotSpot)
{
    // exec comes back when the drag is over, and the window that asked may be gone by then: so not from within its call
    QMetaObject::invokeMethod(this, [=, this] {
        const bool before = m_tempUse.value(archivePath).given;
        if (m_droppedHere)
            m_droppedHere(); // an older drop doesn't count
        auto *drag = new QDrag(this);
        drag->setMimeData(filesToDrag(archivePath, uriList));
        drag->setPixmap(QPixmap::fromImage(badge));
        drag->setHotSpot(hotSpot);
        drag->exec(Qt::CopyAction);
        // our own windows ask too, and what they took is copied by a job
        if (m_droppedHere && m_droppedHere())
            m_tempUse[archivePath].given = before;
        Q_EMIT dragEnded(archivePath);
    }, Qt::QueuedConnection);
}

QString Opener::takenFrom(const QString &path) const
{
    QString archive;
    qsizetype longest = 0; // the folder of an archive that is in an archive is inside the other one's
    for (auto it = m_arcTemp.cbegin(); it != m_arcTemp.cend(); ++it)
        if (it.value().size() > longest && path.startsWith(it.value() + QLatin1Char('/'))) {
            archive = it.key();
            longest = it.value().size();
        }
    return archive;
}

bool Opener::tempInUse(const QString &archivePath) const
{
    const TempUse use = m_tempUse.value(archivePath);
    return m_arcs.contains(archivePath) || use.given || use.pulls > 0 || !use.toViewer.hasExpired() || (m_jobsRunning && m_jobsRunning());
}

// Removes the hidden folders of archives that no window shows any more, and comes back a little later for those that
// are still in use
void Opener::tidyTemp()
{
    bool waiting = false;
    for (auto it = m_arcTemp.cbegin(); it != m_arcTemp.cend(); ++it) {
        const QString archive = it.key(), dir = it.value();
        if (m_arcs.contains(archive) || m_tempUse.value(archive).given)
            continue; // its window closing brings us back here; or it stays until the end
        waiting = true;
        if (tempInUse(archive))
            continue;
        QDBusMessage m = QDBusMessage::createMethodCall(QStringLiteral("org.starfiles.StarView"), QStringLiteral("/"),
                                                        QStringLiteral("org.starfiles.StarView"), QStringLiteral("Shows"));
        m << dir;
        auto *watch = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(m, 3000), this);
        connect(watch, &QDBusPendingCallWatcher::finished, this, [this, watch, archive, dir] {
            watch->deleteLater();
            const QDBusPendingReply<bool> shows = *watch;
            // no answer (it is busy) is no permission: only a viewer that isn't running, or says no, is done with it
            const bool free = shows.isError() ? shows.error().type() == QDBusError::ServiceUnknown : !shows.value();
            if (free && m_arcTemp.value(archive) == dir && !tempInUse(archive))
                removeTemp(archive);
        });
    }
    if (waiting)
        m_tidy.start();
}

void Opener::removeTemp(const QString &archivePath)
{
    const QString dir = m_arcTemp.take(archivePath);
    m_tempGoing.insert(dir);
    aside([dir, unpacked = m_tempUse.take(archivePath).unpacked] {
        // A file that wasn't unpacked, or was changed since, is somebody's work (a picture that was edited and saved
        // there): that is not taken away while the app runs
        QDirIterator it(dir, QDir::Files | QDir::Hidden | QDir::NoSymLinks, QDirIterator::Subdirectories);
        while (it.hasNext()) {
            const QFileInfo fi = it.nextFileInfo();
            const auto known = unpacked.constFind(fi.filePath().mid(dir.size() + 1));
            if (known == unpacked.cend() || fi.lastModified() > *known)
                return false;
        }
        // (a drive that was taken away can be back by the end)
        return QFileInfo::exists(dir) && QDir(dir).removeRecursively();
    }).then(this, [this, dir](bool gone) {
        if (gone)
            m_tempGoing.remove(dir); // otherwise it is tried once more at the end
    });
}

// each path with all it holds; links themselves, never what they lead to
static bool removeAll(const QStringList &paths)
{
    for (const QString &path : paths) {
        const QFileInfo fi(path);
        if (fi.isDir() && !fi.isSymLink())
            QDir(fi.absoluteFilePath()).removeRecursively();
        else
            QFile::remove(fi.absoluteFilePath());
    }
    return true;
}

// sevenZ: the second try, with 7z, for what bsdtar couldn't unpack (chosen items are written over, so nothing
// of the first try stays)
void Opener::startPull(const QString &archivePath, const QStringList &members, const QStringList &files, qint64 bytes, const QString &ticket,
                       const QList<QUrl> &urls, const QString &title, bool sevenZ)
{
    auto *job = new ExtractJob(archivePath, m_arcTemp.value(archivePath), this);
    job->setMembers(members, bytes);
    const bool hadPassword = m_arcPw.contains(archivePath);
    job->setPassword(m_arcPw.value(archivePath));
    job->setSevenZ(sevenZ);
    connect(job, &KJob::result, this, [=, this](KJob *j) {
        const QDateTime now = QDateTime::currentDateTime().addSecs(1); // (some drives round the time up)
        for (const QString &file : files)
            m_tempUse[archivePath].unpacked.insert(file, now);
        if (j->error() == 0) {
            pullDone(archivePath, ticket, urls, QString());
            return;
        }
        if (j->error() != KJob::KilledJobError && !sevenZ && job->worthRetrying() && ExtractJob::canUnlock()) {
            startPull(archivePath, members, files, bytes, ticket, urls, title, true);
            return;
        }
        // What a failed or stopped run left must not pass for the real files the next time they are asked for
        // (a file bsdtar couldn't unpack is as long as the real one). This is our own hidden folder.
        const QString error = j->error() == KJob::KilledJobError ? tr("Cancelled.") : j->errorText();
        const bool locked = job->needsPassword() && ExtractJob::canUnlock();
        QStringList paths;
        for (const QUrl &u : urls)
            paths << u.toLocalFile();
        ToolRun::onDrive(::onShare(paths.value(0)), this, [paths] { return removeAll(paths); }, [=, this](bool) {
            pullDone(archivePath, ticket, {}, error);
            if (locked)
                Q_EMIT archiveLocked(archivePath, hadPassword);
        });
    });
    Q_EMIT progressJob(job, title);
    job->start();
}

// ------------------------------------------------------------------ changing an archive

QString Opener::whyNotEditable(const QString &archivePath) const
{
    const auto it = m_arcs.constFind(archivePath);
    if (it == m_arcs.constEnd())
        return tr("The archive is no longer open.");
    if (!ArchiveEditJob::available())
        return tr("Changing an archive needs 7z, which isn't installed.");
    // by the file's own kind: a .docx, .jar or .apk is a zip inside, and must not be changed like one
    const ArcFacts facts = arcFacts(archivePath);
    static const QSet<QString> kinds{QStringLiteral("application/zip"), QStringLiteral("application/x-7z-compressed"), QStringLiteral("application/x-tar")};
    if (!kinds.contains(facts.mime))
        return tr("Only zip, 7z and plain tar archives can be changed.");
    static const QRegularExpression part(QStringLiteral("\\.\\d{3,}$"));
    if (part.match(archivePath).hasMatch())
        return tr("An archive that is split into parts can't be changed.");
    if (m_arcPw.contains(archivePath))
        return tr("A locked archive can't be changed.");
    if (it->dotSlash)
        return tr("This archive writes its names with “./” in front: changing it could leave it with two kinds of names.");
    if (!facts.writable)
        return tr("The archive or its folder can't be written to.");
    if (m_arcEditing.contains(archivePath))
        return tr("The archive is being changed. Try again when that is done.");
    return {};
}

bool Opener::archiveEditable(const QString &archivePath) const
{
    const QString why = whyNotEditable(archivePath);
    return why.isEmpty() || m_arcEditing.contains(archivePath); // busy for a moment is not read-only
}

bool Opener::archiveHas(const QString &archivePath, const QString &innerPath) const
{
    const auto it = m_arcs.constFind(archivePath);
    if (it == m_arcs.constEnd() || innerPath.isEmpty())
        return false;
    const QString below = innerPath + QLatin1Char('/');
    for (const ArcFile &f : it->files)
        if (f.path == innerPath || f.path.startsWith(below))
            return true;
    return false;
}

void Opener::runArchiveEdit(const QString &archivePath, ArchiveEditJob *job, const QStringList &stale, const QString &title)
{
    m_arcEditing.insert(archivePath);
    connect(job, &KJob::result, this, [this, archivePath, stale](KJob *j) {
        if (j->error() != 0) { // stopped or failed: the archive is as it was
            m_arcEditing.remove(archivePath);
            Q_EMIT archiveEdited(archivePath, false, j->error() == KJob::KilledJobError ? tr("Cancelled.") : j->errorText());
            return;
        }
        // copies taken out earlier for opening or dragging are no longer what the archive holds
        QStringList paths;
        if (const QString temp = m_arcTemp.value(archivePath); !temp.isEmpty())
            for (const QString &inner : stale)
                paths << temp + QLatin1Char('/') + inner;
        ToolRun::onDrive(::onShare(paths.value(0)), this, [paths] { return removeAll(paths); }, [this, archivePath](bool) {
            m_arcEditing.remove(archivePath);
            Q_EMIT archiveEdited(archivePath, true, QString());
            if (m_arcs.contains(archivePath))
                listArc(archivePath);
        });
    });
    Q_EMIT progressJob(job, title);
    job->start();
}

void Opener::archiveDelete(const QString &archivePath, const QStringList &innerPaths)
{
    if (const QString why = whyNotEditable(archivePath); !why.isEmpty() || innerPaths.isEmpty()) {
        Q_EMIT archiveEdited(archivePath, false, why);
        return;
    }
    auto *job = new ArchiveEditJob(archivePath, this);
    job->remove(innerPaths);
    runArchiveEdit(archivePath, job, innerPaths, tr("Deleting from “%1”").arg(QFileInfo(archivePath).fileName()));
}

void Opener::archiveRename(const QString &archivePath, const QString &innerPath, const QString &newName)
{
    QString why = whyNotEditable(archivePath);
    const QString name = newName.trimmed();
    const int cut = innerPath.lastIndexOf(QLatin1Char('/'));
    const QString target = innerPath.left(cut + 1) + name;
    if (why.isEmpty() && (name.isEmpty() || name.contains(QLatin1Char('/')) || name == QLatin1String(".") || name == QLatin1String("..")))
        why = tr("That name can't be used.");
    if (why.isEmpty() && target == innerPath)
        return; // the same name: nothing to do
    // 7z would make a second entry of that name beside the first
    if (why.isEmpty() && archiveHas(archivePath, target))
        why = tr("“%1” is already there.").arg(name);
    if (!why.isEmpty() || !archiveHas(archivePath, innerPath)) {
        Q_EMIT archiveEdited(archivePath, false, why);
        return;
    }
    auto *job = new ArchiveEditJob(archivePath, this);
    job->rename({innerPath, target});
    runArchiveEdit(archivePath, job, {innerPath}, tr("Renaming in “%1”").arg(QFileInfo(archivePath).fileName()));
}

void Opener::archiveAdd(const QString &archivePath, const QString &inner, const QList<QUrl> &urls, bool replace)
{
    if (const QString why = whyNotEditable(archivePath); !why.isEmpty()) {
        Q_EMIT archiveEdited(archivePath, false, why);
        return;
    }
    m_arcEditing.insert(archivePath); // held while the items are looked through, then by the job
    // on a network drive: any of them is
    QString far = archivePath;
    for (const QUrl &u : urls)
        if (onShare(u))
            far = u.toLocalFile();
    struct Look {
        QString why;
        // the items by the folder they are in (7z stores them under their names, read from there)
        QList<QPair<QString, QStringList>> groups;
    };
    lookUp(far, [archivePath, urls] {
        Look found;
        QSet<QString> seen;
        const QString real = QFileInfo(archivePath).canonicalFilePath(); // the new archive is made beside this one
        for (const QUrl &u : urls) {
            const QFileInfo fi(u.toLocalFile());
            const QString item = fi.absoluteFilePath(), realItem = fi.canonicalFilePath();
            if (!u.isLocalFile() || (!fi.exists() && !fi.isSymLink()))
                found.why = tr("Only files and folders on this computer can be added.");
            else if (item == archivePath || archivePath.startsWith(item + QLatin1Char('/'))
                     || (!realItem.isEmpty() && (realItem == real || real.startsWith(realItem + QLatin1Char('/')))))
                found.why = tr("An archive can't be put into itself.");
            else if (fi.isSymLink()) // 7z would store the link itself, not what it points to
                found.why = tr("“%1” is a link: only the link would be stored. Add the file or folder it points to.").arg(fi.fileName());
            else if (seen.contains(fi.fileName()))
                found.why = tr("Two of the items are called “%1”.").arg(fi.fileName());
            if (!found.why.isEmpty())
                break;
            seen.insert(fi.fileName());
            const QString dir = fi.absolutePath();
            if (found.groups.isEmpty() || found.groups.last().first != dir)
                found.groups.append({dir, {}});
            found.groups.last().second << fi.fileName();
        }
        return found;
    }, [=, this](const Look &found) {
        if (!found.why.isEmpty() || found.groups.isEmpty()) {
            m_arcEditing.remove(archivePath);
            Q_EMIT archiveEdited(archivePath, false, found.why);
            return;
        }
        addToArchive(archivePath, inner, urls, found.groups, replace);
    });
}

void Opener::addToArchive(const QString &archivePath, const QString &inner, const QList<QUrl> &urls, const QList<QPair<QString, QStringList>> &groups, bool replace)
{
    const QString prefix = inner.isEmpty() ? QString() : inner + QLatin1Char('/');
    const QList<ArcFile> have = m_arcs.value(archivePath).files;
    QPointer<Opener> self(this);
    // what of it is in the archive already: looked up on a thread, a dropped folder may hold a great many files
    (void)QtConcurrent::run([=] {
        QSet<QString> files, folders;
        for (const ArcFile &f : have) {
            files.insert(f.path);
            for (int at = f.path.lastIndexOf(QLatin1Char('/')); at > 0; at = f.path.lastIndexOf(QLatin1Char('/'), at - 1)) {
                const QString dir = f.path.left(at);
                if (folders.contains(dir))
                    break;
                folders.insert(dir);
            }
        }
        QStringList clashes; // files that are there under the same path
        QString wrong;       // a file where the archive has a folder, or the other way round
        auto asFile = [&](const QString &target) {
            if (files.contains(target))
                clashes << target;
            else if (folders.contains(target))
                wrong = target;
        };
        auto asFolder = [&](const QString &target) {
            if (files.contains(target))
                wrong = target;
        };
        for (const auto &group : groups)
            for (const QString &name : group.second) {
                const QString path = group.first + QLatin1Char('/') + name;
                const QFileInfo fi(path);
                if (!fi.isDir() || fi.isSymLink()) {
                    asFile(prefix + name);
                    continue;
                }
                asFolder(prefix + name);
                QDirIterator it(path, QDir::AllEntries | QDir::NoDotAndDotDot | QDir::Hidden | QDir::System, QDirIterator::Subdirectories); // links are not followed
                const int cut = group.first.size() + 1;
                while (it.hasNext()) {
                    const QFileInfo sub = it.nextFileInfo();
                    const QString target = prefix + sub.absoluteFilePath().mid(cut);
                    if (sub.isDir() && !sub.isSymLink())
                        asFolder(target);
                    else
                        asFile(target);
                }
            }
        QMetaObject::invokeMethod(self.data(), [=] {
            if (!self)
                return;
            self->m_arcEditing.remove(archivePath);
            if (!wrong.isEmpty()) {
                Q_EMIT self->archiveEdited(archivePath, false, tr("“%1” is a folder on one side and a file on the other.").arg(wrong));
                return;
            }
            if (!clashes.isEmpty() && !replace) {
                Q_EMIT self->archiveAddAsks(archivePath, inner, urls, int(clashes.size()));
                return;
            }
            if (!self->m_arcs.contains(archivePath)) // closed meanwhile
                return;
            auto *job = new ArchiveEditJob(archivePath, self);
            QStringList stale;
            if (inner.isEmpty()) {
                // at the top the names are the paths: 7z writes over what has the same path
                for (const auto &group : groups) {
                    job->add(group.first, group.second);
                    stale += group.second;
                }
            } else {
                // 7z can only add at the top. So: what would be written over goes first (a rename onto a name
                // that is there makes a second entry), entries at the top that have an item's name step aside
                // under a spare name, the items are added at the top, and one rename moves them into the folder
                // and the others back.
                for (qsizetype from = 0; from < clashes.size();) { // not more names per run than a command line takes
                    QStringList some;
                    for (qsizetype bytes = 0; from < clashes.size() && bytes < 100000; ++from) {
                        some << clashes.at(from);
                        bytes += clashes.at(from).toUtf8().size() + 1;
                    }
                    job->remove(some);
                }
                const QString spare = QStringLiteral(".starfiles-aside-%1-").arg(QRandomGenerator::global()->generate(), 8, 16, QLatin1Char('0'));
                QStringList aside, place, back;
                for (const auto &group : groups)
                    for (const QString &name : group.second) {
                        if (self->archiveHas(archivePath, name)) {
                            aside << name << spare + name;
                            back << spare + name << name;
                        }
                        place << name << prefix + name;
                        stale << prefix + name;
                    }
                job->rename(aside);
                for (const auto &group : groups)
                    job->add(group.first, group.second);
                job->rename(place + back);
            }
            self->runArchiveEdit(archivePath, job, stale, tr("Adding to “%1”").arg(QFileInfo(archivePath).fileName()));
        }, Qt::QueuedConnection);
    });
}

void Opener::testArchive(const QString &archivePath)
{
    const bool seven = ExtractJob::canUnlock();
    if (seven || QStandardPaths::findExecutable(QStringLiteral("unrar")).isEmpty()) {
        startTest(archivePath, seven, false);
        return;
    }
    lookUp(archivePath, [archivePath] { return isRar(archivePath); }, [this, archivePath](bool rar) { startTest(archivePath, false, rar); });
}

void Opener::startTest(const QString &archivePath, bool seven, bool unrar)
{
    if (!seven && !unrar) {
        Q_EMIT archiveTested(archivePath, false, tr("Testing an archive needs 7z, which isn't installed."));
        return;
    }
    auto *p = new QProcess(this);
    const QString password = m_arcPw.value(archivePath);
    const int files = int(m_arcs.value(archivePath).files.size());
    connect(p, &QProcess::finished, this, [this, p, archivePath, files](int code, QProcess::ExitStatus st) {
        QString why;
        for (const QString &line : QString::fromUtf8(p->readAllStandardError()).split(QLatin1Char('\n'), Qt::SkipEmptyParts))
            if (why.isEmpty() && (line.contains(QLatin1String("ERROR")) || line.contains(QLatin1String("rror:")) || line.contains(QLatin1String("Wrong password"))))
                why = line.trimmed();
        const bool ok = st == QProcess::NormalExit && code == 0;
        Q_EMIT archiveTested(archivePath, ok, ok ? (files == 1 ? tr("The archive is whole: its file was read without a fault.")
                                                               : tr("The archive is whole: all %1 files were read without a fault.").arg(files))
                                                 : why.isEmpty() ? tr("The archive is damaged: not all of it could be read.") : tr("The archive is damaged. %1").arg(why));
        p->deleteLater();
    });
    connect(p, &QProcess::errorOccurred, this, [this, p, archivePath](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) {
            Q_EMIT archiveTested(archivePath, false, tr("%1 couldn't be started.").arg(p->program()));
            p->deleteLater();
        }
    });
    if (seven) {
        // -p alone makes 7z ask on its input: the password is never an argument other programs could read
        QStringList args{QStringLiteral("t"), QStringLiteral("-bd"), QStringLiteral("-bso0"), QStringLiteral("-bsp0"), QStringLiteral("-y")};
        if (!password.isEmpty())
            args << QStringLiteral("-p");
        p->start(QStringLiteral("7z"), args << QStringLiteral("--") << archivePath);
        if (!password.isEmpty())
            p->write(password.toUtf8() + '\n');
    } else {
        p->start(QStringLiteral("unrar"), {QStringLiteral("t"), QStringLiteral("-p-"), QStringLiteral("-y"), QStringLiteral("-idq"), QStringLiteral("--"), archivePath});
    }
    p->closeWriteChannel();
}

QVariantMap Opener::archiveInfo(const QString &archivePath) const
{
    const auto it = m_arcs.constFind(archivePath);
    if (it == m_arcs.constEnd())
        return {};
    qint64 bytes = 0;
    QSet<QString> folders;
    for (const ArcFile &f : it->files) {
        bytes = f.size < 0 || bytes < 0 ? -1 : bytes + f.size;
        for (int at = f.path.lastIndexOf(QLatin1Char('/')); at > 0; at = f.path.lastIndexOf(QLatin1Char('/'), at - 1)) {
            const QString dir = f.path.left(at);
            if (folders.contains(dir))
                break;
            folders.insert(dir);
        }
    }
    const ArcFacts facts = arcFacts(archivePath);
    const QLocale loc;
    const QString why = whyNotEditable(archivePath);
    return {{QStringLiteral("kind"), facts.kind},
            {QStringLiteral("files"), loc.toString(it->files.size())},
            {QStringLiteral("folders"), loc.toString(folders.size())},
            {QStringLiteral("size"), bytes < 0 ? tr("not known") : loc.formattedDataSize(bytes, 1, QLocale::DataSizeTraditionalFormat)},
            {QStringLiteral("packed"), loc.formattedDataSize(facts.size, 1, QLocale::DataSizeTraditionalFormat)},
            // how much smaller the archive is than what it holds
            {QStringLiteral("ratio"), bytes > facts.size ? tr("%1 % of the full size").arg(loc.toString(double(facts.size) * 100.0 / double(bytes), 'f', 1)) : QString()},
            {QStringLiteral("modified"), facts.changed.toString(ClockStyle::instance()->dateTime())},
            {QStringLiteral("where"), QFileInfo(archivePath).absolutePath()},
            {QStringLiteral("locked"), m_arcPw.contains(archivePath)},
            {QStringLiteral("editable"), why.isEmpty()},
            {QStringLiteral("whyNot"), why}};
}

// ------------------------------------------------------------------ per-folder views

QString Opener::folderKey(const QUrl &url)
{
    return url.adjusted(QUrl::StripTrailingSlash | QUrl::NormalizePathSegments).toString();
}

static QString folderViewsFile()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + QStringLiteral("/starfiles/folderviews.json");
}

void Opener::loadFolderViews()
{
    if (m_viewsLoaded)
        return;
    m_viewsLoaded = true;
    QFile f(folderViewsFile());
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    for (auto it = o.begin(); it != o.end(); ++it)
        if (it.value().isObject())
            m_views.insert(it.key(), it.value().toObject().toVariantMap());
}

void Opener::saveFolderViews()
{
    // the newest 3000 folders are kept
    constexpr int kKeep = 3000;
    if (m_views.size() > kKeep) {
        QList<QPair<qint64, QString>> byAge;
        byAge.reserve(m_views.size());
        for (auto it = m_views.cbegin(); it != m_views.cend(); ++it)
            byAge.append({it.value().value(QStringLiteral("t")).toLongLong(), it.key()});
        std::sort(byAge.begin(), byAge.end());
        for (qsizetype i = 0; i < byAge.size() - kKeep; ++i)
            m_views.remove(byAge.at(i).second);
    }
    QJsonObject o;
    for (auto it = m_views.cbegin(); it != m_views.cend(); ++it)
        o.insert(it.key(), QJsonObject::fromVariantMap(it.value()));
    const QString path = folderViewsFile();
    QDir().mkpath(QFileInfo(path).absolutePath());
    QFile f(path + QStringLiteral(".tmp"));
    if (!f.open(QIODevice::WriteOnly) || f.write(QJsonDocument(o).toJson(QJsonDocument::Compact)) < 0) {
        qWarning() << "could not save folder views to" << path << f.errorString();
        return;
    }
    f.close();
    QFile::remove(path);
    if (!f.rename(path))
        qWarning() << "could not save folder views to" << path << f.errorString();
}

QVariantMap Opener::folderView(const QUrl &url)
{
    loadFolderViews();
    QVariantMap m = m_views.value(folderKey(url));
    m.remove(QStringLiteral("t"));
    return m;
}

void Opener::setFolderView(const QUrl &url, const QVariantMap &view)
{
    if (!url.isValid() || url.isEmpty())
        return;
    loadFolderViews();
    QVariantMap m = view;
    m.insert(QStringLiteral("t"), QDateTime::currentSecsSinceEpoch());
    m_views.insert(folderKey(url), m);
    if (!m_viewsSave) {
        m_viewsSave = new QTimer(this);
        m_viewsSave->setSingleShot(true);
        m_viewsSave->setInterval(1500);
        connect(m_viewsSave, &QTimer::timeout, this, &Opener::saveFolderViews);
        // the app can quit inside the 1.5 s
        connect(qApp, &QCoreApplication::aboutToQuit, this, [this] {
            if (m_viewsSave->isActive()) {
                m_viewsSave->stop();
                saveFolderViews();
            }
        });
    }
    m_viewsSave->start();
}

void Opener::forgetFolderViews()
{
    loadFolderViews();
    m_views.clear();
    QFile::remove(folderViewsFile());
    if (m_viewsSave)
        m_viewsSave->stop();
}

// ------------------------------------------------------------------ checksums

void Opener::hashFile(const QUrl &url)
{
    cancelHash();
    auto cancel = std::make_shared<std::atomic_bool>(false);
    m_hashCancel = cancel;
    const QString path = url.toLocalFile();
    QPointer<Opener> self(this);
    QThread *t = QThread::create([self, url, path, cancel] {
        auto report = [&](const QString &md5, const QString &sha1, const QString &sha256, const QString &error) {
            QMetaObject::invokeMethod(qApp, [self, url, md5, sha1, sha256, error] {
                if (self)
                    Q_EMIT self->hashDone(url, md5, sha1, sha256, error);
            }, Qt::QueuedConnection);
        };
        const int fd = ::open(QFile::encodeName(path).constData(), O_RDONLY | O_CLOEXEC);
        if (fd < 0) {
            report({}, {}, {}, QString::fromLocal8Bit(strerror(errno)));
            return;
        }
        posix_fadvise(fd, 0, 0, POSIX_FADV_SEQUENTIAL);
        struct stat st {};
        fstat(fd, &st);
        const double total = st.st_size > 0 ? double(st.st_size) : 1.0;
        QCryptographicHash md5(QCryptographicHash::Md5), sha1(QCryptographicHash::Sha1), sha256(QCryptographicHash::Sha256);
        QByteArray buf(1 << 20, Qt::Uninitialized);
        qint64 done = 0;
        QElapsedTimer since;
        since.start();
        for (;;) {
            if (cancel->load()) {
                ::close(fd);
                report({}, {}, {}, {});
                return;
            }
            const ssize_t n = ::read(fd, buf.data(), buf.size());
            if (n < 0) {
                if (errno == EINTR)
                    continue;
                const QString err = QString::fromLocal8Bit(strerror(errno));
                ::close(fd);
                report({}, {}, {}, err);
                return;
            }
            if (n == 0)
                break;
            const QByteArrayView chunk(buf.constData(), n);
            md5.addData(chunk);
            sha1.addData(chunk);
            sha256.addData(chunk);
            done += n;
            if (since.elapsed() > 150) {
                since.restart();
                const double f = done / total;
                QMetaObject::invokeMethod(qApp, [self, url, f] {
                    if (self)
                        Q_EMIT self->hashProgress(url, f);
                }, Qt::QueuedConnection);
            }
        }
        ::close(fd);
        report(QString::fromLatin1(md5.result().toHex()), QString::fromLatin1(sha1.result().toHex()), QString::fromLatin1(sha256.result().toHex()), {});
    });
    connect(t, &QThread::finished, t, &QObject::deleteLater);
    t->start(QThread::LowPriority);
}

void Opener::cancelHash()
{
    if (m_hashCancel)
        m_hashCancel->store(true);
    m_hashCancel.reset();
}

// ------------------------------------------------------------------ who has it open

QVariantList Opener::holdersOf(const QStringList &pathsIn)
{
    // a path, and the same with "/" after it for what lies inside a folder
    QSet<QString> exact;
    QStringList inside;
    for (const QString &p : pathsIn) {
        const QString clean = QDir::cleanPath(QFileInfo(p).canonicalFilePath().isEmpty() ? p : QFileInfo(p).canonicalFilePath());
        exact.insert(clean);
        if (QFileInfo(clean).isDir())
            inside.append(clean == QLatin1String("/") ? clean : clean + QLatin1Char('/'));
    }
    auto matches = [&](const QString &target) {
        if (exact.contains(target))
            return true;
        for (const QString &pre : inside)
            if (target.startsWith(pre))
                return true;
        return false;
    };
    auto readLink = [](const QByteArray &link) {
        char buf[4096];
        const ssize_t n = ::readlink(link.constData(), buf, sizeof(buf) - 1);
        if (n <= 0)
            return QString();
        QString s = QFile::decodeName(QByteArray(buf, int(n)));
        // the kernel adds this to a file or folder that is gone
        if (s.endsWith(QLatin1String(" (deleted)")))
            s.chop(10);
        return s;
    };
    QVariantList out;
    const QByteArray self = QByteArray::number(qint64(::getpid()));
    DIR *proc = ::opendir("/proc");
    if (!proc)
        return out;
    while (dirent *d = ::readdir(proc)) {
        if (d->d_name[0] < '1' || d->d_name[0] > '9')
            continue;
        const QByteArray pid(d->d_name);
        if (pid == self)
            continue;
        const QByteArray base = "/proc/" + pid;
        QString what;
        const QString cwd = readLink(base + "/cwd");
        if (!cwd.isEmpty() && matches(cwd))
            what = QStringLiteral("folder");
        if (what.isEmpty()) {
            DIR *fds = ::opendir((base + "/fd").constData());
            if (!fds)
                continue; // another user's program: not readable, left out
            while (dirent *f = ::readdir(fds)) {
                if (f->d_name[0] == '.')
                    continue;
                const QString target = readLink(base + "/fd/" + f->d_name);
                if (!target.isEmpty() && target.startsWith(QLatin1Char('/')) && matches(target)) {
                    what = QStringLiteral("file");
                    break;
                }
            }
            ::closedir(fds);
        }
        if (what.isEmpty())
            continue;
        QFile comm(QString::fromLatin1(base + "/comm"));
        QString name = comm.open(QIODevice::ReadOnly) ? QString::fromUtf8(comm.readAll()).trimmed() : QString();
        if (name.isEmpty())
            name = QStringLiteral("?");
        out.append(QVariantMap{{QStringLiteral("pid"), pid.toInt()}, {QStringLiteral("name"), name}, {QStringLiteral("what"), what}});
    }
    ::closedir(proc);
    return out;
}

QString Opener::holderNames(const QVariantList &holders)
{
    QStringList names;
    for (const QVariant &v : holders) {
        const QVariantMap m = v.toMap();
        names.append(QStringLiteral("%1 (%2)").arg(m.value(QStringLiteral("name")).toString()).arg(m.value(QStringLiteral("pid")).toInt()));
    }
    return names.join(QStringLiteral(", "));
}

void Opener::findHolders(const QList<QUrl> &urls, const QString &ticket)
{
    QStringList paths;
    for (const QUrl &u : urls)
        if (u.isLocalFile())
            paths.append(u.toLocalFile());
    if (paths.isEmpty()) {
        Q_EMIT holdersFound(ticket, {});
        return;
    }
    QPointer<Opener> self(this);
    QThreadPool::globalInstance()->start([self, paths, ticket] {
        const QVariantList found = holdersOf(paths);
        QMetaObject::invokeMethod(qApp, [self, ticket, found] {
            if (self)
                Q_EMIT self->holdersFound(ticket, found);
        }, Qt::QueuedConnection);
    });
}

bool Opener::opensInStarView(const QString &mimeType) const
{
    const KService::Ptr app = KApplicationTrader::preferredService(mimeType);
    return app && app->desktopEntryName() == QLatin1String("starview");
}

void Opener::lookWith(const QStringList &paths, int index, const QString &ticket, int opened)
{
    if (paths.isEmpty())
        return;
    if (const QString archive = takenFrom(paths.first()); !archive.isEmpty())
        m_tempUse[archive].toViewer.setRemainingTime(kViewerStarts);
    if (opened > 0)
        aside([files = paths.mid(index, qMin(opened, KRecentDocument::maximumItems()))] {
            for (const QString &file : files)
                KRecentDocument::add(QUrl::fromLocalFile(file), QStringLiteral("starview"));
            return true;
        });
    // the viewer quits 25 s after its window closed; while it runs it answers at once, so ask it first (without waiting)
    QDBusMessage m = QDBusMessage::createMethodCall(QStringLiteral("org.starfiles.StarView"), QStringLiteral("/"),
                                                    QStringLiteral("org.starfiles.StarView"), QStringLiteral("Open"));
    m << paths << index;
    auto *watch = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(m, 3000), this);
    connect(watch, &QDBusPendingCallWatcher::finished, this, [this, watch, paths, index, ticket] {
        watch->deleteLater();
        if (!watch->isError())
            return;
        // not running: start it from beside this program (both are installed together)
        QStringList args;
        if (index >= 0)
            args << QStringLiteral("--index") << QString::number(index);
        args << QStringLiteral("--") << paths;
        const QString program = QCoreApplication::applicationDirPath() + QStringLiteral("/starview");
        if (!QProcess::startDetached(program, args))
            Q_EMIT lookFailed(ticket);
    });
}

bool Opener::isArchive(const QString &mimeType) const
{
    return isArchiveMime(mimeType);
}

void Opener::compareTexts(const QUrl &left, const QUrl &right, const QString &ticket)
{
    QPointer<Opener> self(this);
    QThreadPool::globalInstance()->start([self, left, right, ticket] {
        constexpr qint64 kMaxBytes = 4 << 20;
        constexpr int kMaxRows = 50000;
        QVariantList rows;
        int changes = 0;
        QString error;
        const QString a = left.toLocalFile(), b = right.toLocalFile();
        if (QFileInfo(a).size() > kMaxBytes || QFileInfo(b).size() > kMaxBytes) {
            error = tr("Too big to compare here (more than 4 MB).");
        } else {
            // GNU diff marks every line: ' ' in both, '-' only on the left, '+' only on the right (%l: without its own
            // line end, so a last line without one can't run into the next)
            QProcess diff;
            diff.start(QStringLiteral("diff"), {QStringLiteral("--text"), QStringLiteral("--old-line-format=-%l\n"), QStringLiteral("--new-line-format=+%l\n"),
                                                QStringLiteral("--unchanged-line-format= %l\n"), QStringLiteral("--"), a, b});
            if (!diff.waitForFinished(20000) || diff.exitStatus() != QProcess::NormalExit || diff.exitCode() > 1) {
                diff.kill();
                const QString why = QString::fromUtf8(diff.readAllStandardError()).trimmed();
                error = why.isEmpty() ? tr("The files could not be compared.") : why;
            } else {
                const QList<QByteArray> lines = diff.readAllStandardOutput().split('\n');
                QStringList removed, added;
                int ln = 0, rn = 0;
                // a run of removed lines followed by added ones is shown as changed lines side by side
                auto flush = [&] {
                    const qsizetype n = qMax(removed.size(), added.size());
                    if (n > 0)
                        ++changes;
                    for (qsizetype i = 0; i < n && rows.size() < kMaxRows; ++i) {
                        const bool hasL = i < removed.size(), hasR = i < added.size();
                        rows.append(QVariantMap{{QStringLiteral("l"), hasL ? removed.at(i) : QString()},
                                                {QStringLiteral("r"), hasR ? added.at(i) : QString()},
                                                {QStringLiteral("ln"), hasL ? ++ln : 0},
                                                {QStringLiteral("rn"), hasR ? ++rn : 0},
                                                {QStringLiteral("kind"), hasL && hasR ? QStringLiteral("changed") : hasL ? QStringLiteral("removed") : QStringLiteral("added")}});
                    }
                    removed.clear();
                    added.clear();
                };
                for (qsizetype i = 0; i < lines.size() && rows.size() < kMaxRows; ++i) {
                    const QByteArray &line = lines.at(i);
                    if (line.isEmpty())
                        continue; // only the end of the output: every real line carries its mark
                    const QString text = QString::fromUtf8(line.mid(1)).replace(QLatin1Char('\t'), QStringLiteral("    ")).remove(QLatin1Char('\r'));
                    if (line.at(0) == '-') {
                        if (!added.isEmpty())
                            flush();
                        removed.append(text);
                    } else if (line.at(0) == '+') {
                        added.append(text);
                    } else {
                        flush();
                        rows.append(QVariantMap{{QStringLiteral("l"), text}, {QStringLiteral("r"), text}, {QStringLiteral("ln"), ++ln},
                                                {QStringLiteral("rn"), ++rn}, {QStringLiteral("kind"), QStringLiteral("same")}});
                    }
                }
                flush();
            }
        }
        QMetaObject::invokeMethod(qApp, [self, ticket, rows, changes, error] {
            if (self)
                Q_EMIT self->textsCompared(ticket, rows, changes, error);
        }, Qt::QueuedConnection);
    });
}

QVariantList Opener::convertFormats(const QString &kind) const
{
    QVariantList out;
    for (const auto &[id, text] : ConvertJob::formatsFor(kind))
        if (ConvertJob::available(id))
            out.append(QVariantMap{{QStringLiteral("id"), id}, {QStringLiteral("text"), text}});
    return out;
}

void Opener::convert(const QList<QUrl> &urls, const QString &format)
{
    QStringList paths;
    for (const QUrl &u : urls)
        if (u.isLocalFile())
            paths.append(u.toLocalFile());
    if (paths.isEmpty())
        return;
    auto *job = new ConvertJob(paths, format, this);
    connect(job, &KJob::result, this, [this](KJob *j) {
        if (j->error() != 0 && j->error() != KJob::KilledJobError)
            Q_EMIT convertFailed(j->errorText());
    });
    Q_EMIT progressJob(job, paths.size() == 1 ? tr("Converting “%1” to %2").arg(QFileInfo(paths.first()).fileName(), format.toUpper())
                                              : tr("Converting %1 files to %2").arg(paths.size()).arg(format.toUpper()));
    job->start();
}
