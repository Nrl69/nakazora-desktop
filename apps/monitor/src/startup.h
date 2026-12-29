#pragma once

// Startup apps: three places things start from at login on this desktop.
//  - Hyprland's own config (hl.exec_cmd lines): listed read-only. Hyprland reloads that file the moment
//    it is saved, so an edit from here could break the running desktop; the row says where to change it instead.
//  - XDG autostart entries (~/.config/autostart, /etc/xdg/autostart): systemd's autostart generator starts them here.
//    Turning one off writes Hidden=true into the user's copy, the standard way.
//  - systemd user units with an [Install] section: systemctl --user enable / disable (no password needed).

#include <QObject>
#include <QVariantList>

class StartupApps : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList items READ items NOTIFY changed)
    Q_PROPERTY(QString biosTime READ biosTime NOTIFY changed)

public:
    explicit StartupApps(QObject *parent = nullptr);
    QVariantList items() const { return m_items; }
    QString biosTime() const { return m_biosTime; }

    Q_INVOKABLE void refresh();
    // "" on success, otherwise the reason
    Q_INVOKABLE QString setEnabled(const QString &id, bool enabled);

    // folders, overridable by tests (MM_TEST_HOME style): the user autostart dir, system dirs and the Hyprland execs file
    static QString userAutostartDir();
    static QString hyprExecsFile();

signals:
    void changed();

private:
    // the programs a Hyprland config starts; `reason` tells why they can't be switched off here
    void addHyprland(QVariantList &items, const QString &file, const QString &reason) const;

    QVariantList m_items;
    QString m_biosTime;
};
