#include "clockstyle.h"

#include <QDateTime>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QStandardPaths>
#include <QTimer>

ClockStyle *ClockStyle::instance()
{
    static ClockStyle *one = [] { // never deleted: the windows still ask for it while the program closes
        const QString shells = QStandardPaths::writableLocation(QStandardPaths::GenericStateLocation) + QStringLiteral("/quickshell/by-shell/");
        return new ClockStyle({shells + QStringLiteral("nakazora/settings.json"), shells + QStringLiteral("island/settings.json")});
    }();
    return one;
}

ClockStyle::ClockStyle(const QStringList &files, QObject *parent)
    : QObject(parent), m_files(files)
{
    // the shell may write a new file in place of the old one, or its first one: read a moment later, when it is done
    m_soon.setSingleShot(true);
    m_soon.setInterval(200);
    connect(&m_soon, &QTimer::timeout, this, &ClockStyle::read);
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, &m_soon, qOverload<>(&QTimer::start));
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, &m_soon, qOverload<>(&QTimer::start));
    read();
}

// Each file, and the folder it lies in or will lie in: the nearest one that exists already.
void ClockStyle::watch()
{
    QStringList wanted;
    for (const QString &path : std::as_const(m_files)) {
        if (QFileInfo::exists(path))
            wanted.append(path);
        QString folder = QFileInfo(path).path();
        while (!QFileInfo::exists(folder) && folder.size() > 1)
            folder = QFileInfo(folder).path();
        if (!wanted.contains(folder))
            wanted.append(folder);
    }
    QStringList gone = m_watcher.files() + m_watcher.directories();
    for (const QString &path : std::as_const(wanted))
        if (gone.removeAll(path) == 0)
            m_watcher.addPath(path);
    if (!gone.isEmpty())
        m_watcher.removePaths(gone);
}

void ClockStyle::read()
{
    watch(); // before reading: a change in between is seen
    QString format;
    QDateTime newest;
    for (const QString &path : std::as_const(m_files)) {
        QFile f(path);
        if (!f.open(QIODevice::ReadOnly))
            continue; // that shell isn't installed
        const QDateTime written = QFileInfo(f).lastModified();
        if (newest.isValid() && written <= newest)
            continue;
        if (const QString found = fromSettings(f.readAll()); !found.isEmpty()) {
            format = found;
            newest = written;
        }
    }
    if (format.isEmpty())
        format = fromSystem();
    if (format == m_time)
        return;
    m_time = format;
    Q_EMIT changed();
}

QString ClockStyle::fromSettings(const QByteArray &json)
{
    const QJsonObject o = QJsonDocument::fromJson(json).object();
    bool day24 = o.value(QLatin1String("use24h")).toBool(true), upper = o.value(QLatin1String("ampm")).toString() == QLatin1String("upper");
    // a format typed by hand can hold anything (seconds, a date): only how it counts the hours is taken from it
    if (const QString own = o.value(QLatin1String("clockCustom")).toString(); !own.isEmpty()) {
        day24 = !own.contains(QLatin1Char('a'), Qt::CaseInsensitive);
        upper = own.contains(QLatin1Char('A'));
    } else if (!o.contains(QLatin1String("use24h"))) {
        return {};
    }
    const bool zero = o.value(QLatin1String("leadingZero")).toBool(true);
    if (day24)
        return zero ? QStringLiteral("HH:mm") : QStringLiteral("H:mm");
    // also when the clock hides am and pm: next to a file's date nothing else tells morning from evening
    return (zero ? QStringLiteral("hh:mm ") : QStringLiteral("h:mm ")) + (upper ? QStringLiteral("AP") : QStringLiteral("ap"));
}

QString ClockStyle::fromSystem()
{
    const bool halves = QLocale::system().timeFormat(QLocale::ShortFormat).contains(QLatin1Char('a'), Qt::CaseInsensitive);
    return halves ? QStringLiteral("h:mm AP") : QStringLiteral("HH:mm");
}
