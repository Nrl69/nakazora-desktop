#include "portal.h"
#include "dirwatch.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDir>
#include <QFileInfo>
#include <QUrl>

namespace {
QString bytesToPath(const QVariant &v)
{
    const QByteArray ba = v.toByteArray();
    return QString::fromLocal8Bit(ba.constData(), qstrnlen(ba.constData(), ba.size()));
}

// a(sa(us)): [(name, [(kind, pattern)])] where kind 0 = glob, 1 = MIME type
QVariantList parseFilters(const QVariant &v)
{
    QVariantList out;
    if (!v.canConvert<QDBusArgument>())
        return out;
    const QDBusArgument arg = v.value<QDBusArgument>();
    arg.beginArray();
    while (!arg.atEnd()) {
        QString name;
        QStringList globs, mimes;
        arg.beginStructure();
        arg >> name;
        arg.beginArray();
        while (!arg.atEnd()) {
            uint kind = 0;
            QString pattern;
            arg.beginStructure();
            arg >> kind >> pattern;
            arg.endStructure();
            (kind == 0 ? globs : mimes).append(pattern);
        }
        arg.endArray();
        arg.endStructure();
        out.append(QVariantMap{{QStringLiteral("name"), name}, {QStringLiteral("globs"), globs}, {QStringLiteral("mimes"), mimes}});
    }
    arg.endArray();
    return out;
}

QStringList parseByteArrays(const QVariant &v)
{
    QStringList out;
    if (!v.canConvert<QDBusArgument>())
        return out;
    const QDBusArgument arg = v.value<QDBusArgument>();
    arg.beginArray();
    while (!arg.atEnd()) {
        QByteArray ba;
        arg >> ba;
        out << QString::fromLocal8Bit(ba.constData(), qstrnlen(ba.constData(), ba.size()));
    }
    arg.endArray();
    return out;
}
}

ChooserPortal::ChooserPortal(WindowFactory factory, QObject *parent)
    : QObject(parent)
    , m_factory(std::move(factory))
{
    new FileChooserAdaptor(this);
    QDBusConnection::sessionBus().registerObject(QStringLiteral("/org/freedesktop/portal/desktop"), this, QDBusConnection::ExportAdaptors);
}

bool ChooserPortal::registerService()
{
    auto bus = QDBusConnection::sessionBus();
    if (!bus.isConnected())
        return false;
    return bus.interface()->registerService(QStringLiteral("org.freedesktop.impl.portal.desktop.starfiles"), QDBusConnectionInterface::DontQueueService,
                                            QDBusConnectionInterface::DontAllowReplacement).value() == QDBusConnectionInterface::ServiceRegistered;
}

void ChooserPortal::request(const QString &kind, const QDBusMessage &message, const QString &handle, const QString &title, const QVariantMap &options)
{
    QVariantMap params;
    params[QStringLiteral("title")] = title;
    params[QStringLiteral("acceptLabel")] = options.value(QStringLiteral("accept_label")).toString();
    params[QStringLiteral("multiple")] = options.value(QStringLiteral("multiple")).toBool();
    params[QStringLiteral("filters")] = parseFilters(options.value(QStringLiteral("filters")));
    QString mode = QStringLiteral("open");
    if (kind == QLatin1String("save"))
        mode = QStringLiteral("save");
    if (kind == QLatin1String("savefiles") || (kind == QLatin1String("open") && options.value(QStringLiteral("directory")).toBool()))
        mode = QStringLiteral("dir");
    params[QStringLiteral("mode")] = mode;
    if (mode == QLatin1String("dir"))
        params[QStringLiteral("multiple")] = kind == QLatin1String("open") && options.value(QStringLiteral("multiple")).toBool();

    QString folder = bytesToPath(options.value(QStringLiteral("current_folder")));
    QString name = options.value(QStringLiteral("current_name")).toString();
    const QString currentFile = bytesToPath(options.value(QStringLiteral("current_file")));
    if (!currentFile.isEmpty()) {
        folder = QFileInfo(currentFile).absolutePath();
        if (name.isEmpty())
            name = QFileInfo(currentFile).fileName();
    }
    // (a share isn't asked, it could hold every dialog up: the dialog goes home when the folder turns out to be gone)
    if (folder.isEmpty() || (!onShare(folder) && !QFileInfo(folder).isDir()))
        folder = QDir::homePath();
    params[QStringLiteral("folder")] = QUrl::fromLocalFile(folder);
    params[QStringLiteral("suggestedName")] = name;

    Pending p;
    p.message = message;
    if (kind == QLatin1String("savefiles"))
        p.saveFiles = parseByteArrays(options.value(QStringLiteral("files")));
    QQuickWindow *w = m_factory(params);
    if (!w) {
        QDBusConnection::sessionBus().send(message.createReply(QVariantList{1u, QVariantMap()}));
        return;
    }
    p.window = w;
    // the portal calls Close() on this object when the app cancels the request
    p.requestObject = new QObject(this);
    new RequestAdaptor(p.requestObject, this, handle);
    QDBusConnection::sessionBus().registerObject(handle, p.requestObject, QDBusConnection::ExportAdaptors);
    m_pending.insert(handle, p);

    connect(w, SIGNAL(chosen(QVariant, QString)), this, SLOT(onChosen(QVariant, QString)));
    connect(w, SIGNAL(canceled()), this, SLOT(onCanceled()));
    w->setProperty("portalHandle", handle);
}

void ChooserPortal::closeRequest(const QString &handle)
{
    finish(handle, 1, {});
}

void ChooserPortal::onChosen(const QVariant &urls, const QString &filterName)
{
    const QString handle = sender()->property("portalHandle").toString();
    QStringList uris;
    const QStringList saveFiles = m_pending.value(handle).saveFiles;
    const QVariantList list = urls.toList();
    for (const QVariant &v : list) {
        const QUrl u = v.toUrl();
        if (!saveFiles.isEmpty()) {
            // SaveFiles: the chosen folder gets each of the names the app asked for
            for (const QString &f : saveFiles) {
                QUrl child = u;
                child.setPath(QDir::cleanPath(u.path() + QLatin1Char('/') + f));
                uris << QString::fromLatin1(child.toEncoded());
            }
        } else {
            uris << QString::fromLatin1(u.toEncoded());
        }
    }
    QVariantMap results;
    results[QStringLiteral("uris")] = uris;
    results[QStringLiteral("writable")] = true;
    Q_UNUSED(filterName)
    finish(handle, 0, results);
}

void ChooserPortal::onCanceled()
{
    finish(sender()->property("portalHandle").toString(), 1, {});
}

void ChooserPortal::finish(const QString &handle, uint response, const QVariantMap &results)
{
    auto it = m_pending.find(handle);
    if (it == m_pending.end() || it->done)
        return;
    it->done = true;
    const QDBusMessage message = it->message;
    QPointer<QQuickWindow> window = it->window;
    QObject *requestObject = it->requestObject;
    m_pending.erase(it);
    QDBusConnection::sessionBus().send(message.createReply(QVariantList{response, results}));
    QDBusConnection::sessionBus().unregisterObject(handle);
    delete requestObject;
    if (window) {
        window->setProperty("portalHandle", QVariant());
        window->close();
        window->deleteLater();
    }
}

// ----------------------------------------------------------------- adaptors

FileChooserAdaptor::FileChooserAdaptor(ChooserPortal *portal)
    : QDBusAbstractAdaptor(portal)
    , m_portal(portal)
{
}

uint FileChooserAdaptor::OpenFile(const QDBusObjectPath &handle, const QString &, const QString &, const QString &title, const QVariantMap &options, const QDBusMessage &message, QVariantMap &)
{
    message.setDelayedReply(true); // the answer comes when the user has chosen
    m_portal->request(QStringLiteral("open"), message, handle.path(), title, options);
    return 0;
}

uint FileChooserAdaptor::SaveFile(const QDBusObjectPath &handle, const QString &, const QString &, const QString &title, const QVariantMap &options, const QDBusMessage &message, QVariantMap &)
{
    message.setDelayedReply(true); // the answer comes when the user has chosen
    m_portal->request(QStringLiteral("save"), message, handle.path(), title, options);
    return 0;
}

uint FileChooserAdaptor::SaveFiles(const QDBusObjectPath &handle, const QString &, const QString &, const QString &title, const QVariantMap &options, const QDBusMessage &message, QVariantMap &)
{
    message.setDelayedReply(true); // the answer comes when the user has chosen
    m_portal->request(QStringLiteral("savefiles"), message, handle.path(), title, options);
    return 0;
}

RequestAdaptor::RequestAdaptor(QObject *parent, ChooserPortal *portal, const QString &handle)
    : QDBusAbstractAdaptor(parent)
    , m_portal(portal)
    , m_handle(handle)
{
}

void RequestAdaptor::Close()
{
    m_portal->closeRequest(m_handle);
}
