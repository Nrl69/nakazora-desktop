#pragma once

#include <QDBusAbstractAdaptor>
#include <QDBusContext>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QObject>
#include <QPointer>
#include <QQuickWindow>
#include <QVariantMap>
#include <functional>

// Nakazora Files as the system's file dialog: implements org.freedesktop.impl.portal.FileChooser, the backend that
// xdg-desktop-portal calls when a browser (or any app) wants to open, upload or save a file. Each request opens
// a dialog window (Chooser.qml) and the answer goes back over D-Bus when the user picks something or cancels.
class ChooserPortal : public QObject
{
    Q_OBJECT
public:
    // creates the dialog window for the given parameters (mode, title, filters, ...); the portal connects to its signals
    using WindowFactory = std::function<QQuickWindow *(const QVariantMap &params)>;
    explicit ChooserPortal(WindowFactory factory, QObject *parent = nullptr);
    bool registerService();

    // called by the adaptor
    void request(const QString &kind, const QDBusMessage &message, const QString &handle, const QString &title, const QVariantMap &options);
    void closeRequest(const QString &handle);

private Q_SLOTS:
    void onChosen(const QVariant &urls, const QString &filterName);
    void onCanceled();

private:
    struct Pending {
        QDBusMessage message;
        QPointer<QQuickWindow> window;
        QObject *requestObject = nullptr;
        QStringList saveFiles; // for SaveFiles: the names to put in the chosen folder
        bool done = false;
    };
    void finish(const QString &handle, uint response, const QVariantMap &results);

    WindowFactory m_factory;
    QHash<QString, Pending> m_pending;
};

class FileChooserAdaptor : public QDBusAbstractAdaptor
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.impl.portal.FileChooser")
    Q_PROPERTY(uint version READ version)
public:
    explicit FileChooserAdaptor(ChooserPortal *portal);
    uint version() const { return 4; }
public Q_SLOTS:
    uint OpenFile(const QDBusObjectPath &handle, const QString &appId, const QString &parentWindow, const QString &title, const QVariantMap &options, const QDBusMessage &message, QVariantMap &results);
    uint SaveFile(const QDBusObjectPath &handle, const QString &appId, const QString &parentWindow, const QString &title, const QVariantMap &options, const QDBusMessage &message, QVariantMap &results);
    uint SaveFiles(const QDBusObjectPath &handle, const QString &appId, const QString &parentWindow, const QString &title, const QVariantMap &options, const QDBusMessage &message, QVariantMap &results);

private:
    ChooserPortal *m_portal;
};

// the org.freedesktop.impl.portal.Request object of one dialog: the portal calls Close() when the app cancels
class RequestAdaptor : public QDBusAbstractAdaptor
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.impl.portal.Request")
public:
    RequestAdaptor(QObject *parent, ChooserPortal *portal, const QString &handle);
public Q_SLOTS:
    void Close();

private:
    ChooserPortal *m_portal;
    QString m_handle;
};
