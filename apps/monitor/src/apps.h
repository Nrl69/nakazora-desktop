#pragma once

// Who is an "app": the .desktop entries (names and icons) and the windows Hyprland has open (which process owns which
// window). Task Manager's "Apps" group is processes with a window; everything else is background or system.

#include <QHash>
#include <QList>
#include <QString>
#include <QStringList>

struct DesktopEntry {
    QString id;       // file name without .desktop
    QString name;
    QString icon;
    QString comment;
    QString exec;     // first word of Exec, base name
    QString wmClass;
    QString path;
};

class DesktopEntries
{
public:
    DesktopEntries() = default;
    ~DesktopEntries();
    Q_DISABLE_COPY_MOVE(DesktopEntries)
    void load();
    // load(), then have the kernel note every change to the .desktop files for reloadIfChanged()
    void loadAndWatch();
    // loads again if a file was added, removed or rewritten since the last call; costs one read() when nothing was
    void reloadIfChanged();
    // best match for a window class, then for an executable name; nullptr when nothing fits
    const DesktopEntry *forClass(const QString &cls) const;
    const DesktopEntry *forExe(const QString &exeBase) const;
    const DesktopEntry *forId(const QString &id) const;

private:
    bool watchFolders();

    int m_inotify = -1;
    QHash<int, QString> m_watched; // inotify watch -> folder
    QStringList m_unwatched;       // folders that do not exist (yet)
    QList<DesktopEntry> m_entries;
    QHash<QString, int> m_byClass, m_byId, m_byExec; // lower-case keys
};

struct HyprWindow {
    int pid = 0;
    QString address, cls, title;
    bool hidden = false;
};

namespace hypr {
// path of the Hyprland command socket, empty outside Hyprland
QString socketPath();
// sends one request ("j/clients", "eval ...") and returns the reply
QByteArray request(const QByteArray &cmd, int timeoutMs = 300);
QList<HyprWindow> clients();
// Lua long-bracket quoting, so any text can be passed to hl.exec_cmd unchanged
QByteArray luaString(const QString &s);
bool exec(const QString &command);
bool focusWindow(const QString &address);
}
