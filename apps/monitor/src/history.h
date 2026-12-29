#pragma once

// App history: resource use per app over the last 30 days.
//  - CPU time and disk bytes come from a systemd user timer that runs "nakazora-monitor --record" every 5 minutes
//    (recordOnce): it reads each app's cgroup CPU counter and its processes' /proc/PID/io totals, and adds what grew.
//  - Network bytes (TCP only) are added by the open window itself, since a once-every-5-minutes run cannot see rates.
// Apps are identified by their systemd scope name (app-Hyprland-zen-1234.scope -> "zen").

#include <QHash>
#include <QObject>
#include <QVariantList>

struct Snapshot;

class History : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList apps READ apps NOTIFY changed)
    Q_PROPERTY(QString since READ since NOTIFY changed)
    Q_PROPERTY(bool timerInstalled READ timerInstalled NOTIFY changed)

public:
    explicit History(QObject *parent = nullptr);
    QVariantList apps() const { return m_apps; }
    QString since() const { return m_since; }
    bool timerInstalled() const;

    Q_INVOKABLE void refresh();       // records now, then reloads the table
    Q_INVOKABLE void clear();         // "Delete usage history"
    void addLive(const Snapshot &s);  // network bytes per app, flushed to the file once a minute

    static bool recordOnce();
    static QString appIdOfUnit(const QString &unit);
    static QString unescapeUnit(const QString &name);
    static QString filePath();

signals:
    void changed();

private:
    void load();
    void flushNet();
    QVariantList m_apps;
    QString m_since;
    QHash<QString, double> m_pendingNet;
    qint64 m_lastFlush = 0;
};
