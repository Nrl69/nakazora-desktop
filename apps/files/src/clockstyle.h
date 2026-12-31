#pragma once

#include <QFileSystemWatcher>
#include <QObject>
#include <QString>
#include <QTimer>

// How times are written: as the desktop's clock does (12 or 24 hours, am or AM, 09:05 or 9:05). Read from the
// settings of the desktop shell and followed while the program runs; without that shell, the system's language decides.
class ClockStyle : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString time READ time NOTIFY changed)           // a Qt time format, e.g. "hh:mm ap"
    Q_PROPERTY(QString dateTime READ dateTime NOTIFY changed)   // with the day before it
public:
    static ClockStyle *instance();
    // `files`: where the settings may lie; of several the one changed last counts (tests give their own)
    explicit ClockStyle(const QStringList &files, QObject *parent = nullptr);

    QString time() const { return m_time; }
    QString dateTime() const { return QStringLiteral("d MMM yyyy, ") + m_time; }

    // the format these settings ask for, "" when they say nothing about it
    static QString fromSettings(const QByteArray &json);
    static QString fromSystem();

Q_SIGNALS:
    void changed();

private:
    void read();
    void watch();

    QStringList m_files;
    QFileSystemWatcher m_watcher;
    QTimer m_soon;
    QString m_time;
};
