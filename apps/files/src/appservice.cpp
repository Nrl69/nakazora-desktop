#include "appservice.h"
#include "dirwatch.h"

#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusInterface>
#include <QDir>
#include <QFileInfo>
#include <QRegularExpression>

namespace {
QUrl toUrl(const QString &s)
{
    if (s.startsWith(QLatin1Char('/')))
        return QUrl::fromLocalFile(s);
    if (s == QLatin1String("~") || s.startsWith(QLatin1String("~/")))
        return QUrl::fromLocalFile(QDir::homePath() + s.mid(1));
    const QUrl u = QUrl::fromUserInput(s, QDir::currentPath());
    return u;
}
}

AppService::AppService(QObject *parent)
    : QObject(parent)
{
    new StarAdaptor(this);
    QDBusConnection::sessionBus().registerObject(QStringLiteral("/org/starfiles/StarFiles"), this);
}

QStringList AppService::absolute(const QStringList &args)
{
    static const QRegularExpression asItIs(QStringLiteral("^(/|~|[A-Za-z][A-Za-z0-9+.-]*:(/|$))"));
    QStringList out;
    for (const QString &a : args)
        out << (asItIs.match(a).hasMatch() ? a : QDir::cleanPath(QDir::current().absoluteFilePath(a)));
    return out;
}

bool AppService::becomeOnlyInstance(const QStringList &args, bool notify)
{
    auto bus = QDBusConnection::sessionBus();
    if (!bus.isConnected())
        return true; // no session bus: just run
    if (bus.registerService(QStringLiteral("org.starfiles.StarFiles")))
        return true;
    if (!notify)
        return false;
    QDBusInterface iface(QStringLiteral("org.starfiles.StarFiles"), QStringLiteral("/org/starfiles/StarFiles"), QStringLiteral("org.starfiles.StarFiles"), bus);
    if (!iface.isValid())
        return true;
    const QStringList paths = absolute(args);
    iface.setTimeout(3000);
    iface.call(QDBus::Block, QStringLiteral("Open"), paths); // wait: exiting right away could drop the message
    return false;
}

bool AppService::registerFileManager()
{
    auto bus = QDBusConnection::sessionBus();
    new FileManager1Adaptor(this);
    if (!bus.registerObject(QStringLiteral("/org/freedesktop/FileManager1"), this, QDBusConnection::ExportAdaptors))
        return false;
    return bus.interface()->registerService(QStringLiteral("org.freedesktop.FileManager1"), QDBusConnectionInterface::DontQueueService,
                                            QDBusConnectionInterface::DontAllowReplacement).value() == QDBusConnectionInterface::ServiceRegistered;
}

StarAdaptor::StarAdaptor(AppService *s)
    : QDBusAbstractAdaptor(s)
    , m_service(s)
{
}

void StarAdaptor::Open(const QStringList &paths)
{
    if (paths.isEmpty()) {
        Q_EMIT m_service->launched(QUrl(), QUrl());
        return;
    }
    for (const QString &p : paths) {
        const QUrl u = toUrl(p);
        // on a share it isn't looked at here: the window that shows it does that without waiting
        if (u.isLocalFile() && !onShare(u.toLocalFile()) && QFileInfo(u.toLocalFile()).isFile())
            Q_EMIT m_service->launched(QUrl::fromLocalFile(QFileInfo(u.toLocalFile()).absolutePath()), u);
        else
            Q_EMIT m_service->launched(u, QUrl());
    }
}

FileManager1Adaptor::FileManager1Adaptor(AppService *s)
    : QDBusAbstractAdaptor(s)
    , m_service(s)
{
}

void FileManager1Adaptor::ShowFolders(const QStringList &uris, const QString &)
{
    for (const QString &s : uris)
        Q_EMIT m_service->openRequested(toUrl(s), QUrl());
}

void FileManager1Adaptor::ShowItems(const QStringList &uris, const QString &)
{
    for (const QString &s : uris) {
        const QUrl u = toUrl(s);
        QUrl parent = u.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash);
        Q_EMIT m_service->openRequested(parent, u);
    }
}

void FileManager1Adaptor::ShowItemProperties(const QStringList &uris, const QString &)
{
    for (const QString &s : uris)
        Q_EMIT m_service->showProperties(toUrl(s));
}
