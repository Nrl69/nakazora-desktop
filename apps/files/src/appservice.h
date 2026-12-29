#pragma once

#include <QDBusAbstractAdaptor>
#include <QObject>
#include <QUrl>

// Lets a second `starfiles` call hand its folder to the window that is already open (so opening is instant), and
// answers the org.freedesktop.FileManager1 calls other apps make ("Show in folder", "Open containing folder").
class AppService : public QObject
{
    Q_OBJECT
public:
    explicit AppService(QObject *parent = nullptr);
    // The command line with every name in it made whole: "note.txt" is a file in the folder the terminal is in, not an
    // address on the web. Addresses ("trash:/", "smb://nas"), "/..." and "~..." stay as they are.
    static QStringList absolute(const QStringList &args);
    // Tries to become the one running instance. Returns false when another one answered (its window was asked to open `args`).
    // `notify` false: just exit when another one runs (no window is asked for)
    static bool becomeOnlyInstance(const QStringList &args, bool notify = true);
    bool registerFileManager();

Q_SIGNALS:
    // open `folder`, with `select` (when valid) selected in it
    void openRequested(const QUrl &folder, const QUrl &select);
    // Nakazora Files was started again while it is running: that asks for one more window
    void launched(const QUrl &folder, const QUrl &select);
    void showProperties(const QUrl &url);
};

class StarAdaptor : public QDBusAbstractAdaptor
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.starfiles.StarFiles")
public:
    explicit StarAdaptor(AppService *s);
public Q_SLOTS:
    void Open(const QStringList &paths);

private:
    AppService *m_service;
};

class FileManager1Adaptor : public QDBusAbstractAdaptor
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.FileManager1")
public:
    explicit FileManager1Adaptor(AppService *s);
public Q_SLOTS:
    void ShowFolders(const QStringList &uris, const QString &startupId);
    void ShowItems(const QStringList &uris, const QString &startupId);
    void ShowItemProperties(const QStringList &uris, const QString &startupId);

private:
    AppService *m_service;
};
