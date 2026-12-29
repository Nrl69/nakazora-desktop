#include "services.h"
#include "history.h"

#include "procreader.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QSet>
#include <algorithm>
#include <unistd.h>

namespace {
struct Unit {
    QString name, description, active, sub;
};

QList<Unit> listUnits(const QDBusConnection &bus)
{
    QList<Unit> out;
    QDBusMessage call = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.systemd1"), QStringLiteral("/org/freedesktop/systemd1"),
                                                       QStringLiteral("org.freedesktop.systemd1.Manager"), QStringLiteral("ListUnits"));
    const QDBusMessage reply = bus.call(call, QDBus::Block, 5000);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
        return out;
    // a(ssssssouso): name, description, load, active, sub, following, path, job id, job type, job path
    const QDBusArgument arg = reply.arguments().first().value<QDBusArgument>();
    arg.beginArray();
    while (!arg.atEnd()) {
        Unit u;
        QString load, following, jobType;
        QDBusObjectPath path, jobPath;
        uint jobId = 0;
        arg.beginStructure();
        arg >> u.name >> u.description >> load >> u.active >> u.sub >> following >> path >> jobId >> jobType >> jobPath;
        arg.endStructure();
        if (u.name.endsWith(QLatin1String(".service")) && load != QLatin1String("not-found"))
            out.append(u);
    }
    arg.endArray();
    return out;
}

// installed services that are not loaded right now (stopped and never needed this boot)
QList<Unit> unloadedFiles(const QDBusConnection &bus, const QSet<QString> &loaded)
{
    QList<Unit> out;
    QDBusMessage call = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.systemd1"), QStringLiteral("/org/freedesktop/systemd1"),
                                                       QStringLiteral("org.freedesktop.systemd1.Manager"), QStringLiteral("ListUnitFiles"));
    const QDBusMessage reply = bus.call(call, QDBus::Block, 5000);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
        return out;
    const QDBusArgument arg = reply.arguments().first().value<QDBusArgument>();
    arg.beginArray();
    while (!arg.atEnd()) {
        QString path, state;
        arg.beginStructure();
        arg >> path >> state;
        arg.endStructure();
        const QString name = QFileInfo(path).fileName();
        if (!name.endsWith(QLatin1String(".service")) || name.contains(QLatin1Char('@')) || loaded.contains(name)
            || state == QLatin1String("masked") || state == QLatin1String("alias"))
            continue;
        Unit u;
        u.name = name;
        u.active = QStringLiteral("inactive");
        QFile f(path);
        if (f.open(QIODevice::ReadOnly | QIODevice::Text))
            while (!f.atEnd()) {
                const QString line = QString::fromUtf8(f.readLine()).trimmed();
                if (line.startsWith(QLatin1String("Description="))) {
                    u.description = line.mid(12);
                    break;
                }
            }
        out.append(u);
    }
    arg.endArray();
    return out;
}

// main process of a running service: the first pid in its cgroup (no D-Bus round trip per unit)
int mainPid(const QString &unit, bool user)
{
    QStringList dirs;
    if (user) {
        const QString base = QStringLiteral("/sys/fs/cgroup/user.slice/user-%1.slice/user@%1.service").arg(getuid());
        for (const QString &slice : {QStringLiteral("session.slice"), QStringLiteral("app.slice"), QStringLiteral("background.slice"), QString()})
            dirs.append(base + (slice.isEmpty() ? QString() : QLatin1Char('/') + slice) + QLatin1Char('/') + unit);
    } else {
        dirs.append(QStringLiteral("/sys/fs/cgroup/system.slice/") + unit);
    }
    for (const QString &d : dirs) {
        const QByteArray procs = procfs::readFile(d + QStringLiteral("/cgroup.procs"), 4096);
        if (!procs.isEmpty())
            return procs.split('\n').first().toInt();
    }
    return 0;
}
}

Services::Services(QObject *parent)
    : QObject(parent)
{
}

void Services::refresh()
{
    QVariantList rows;
    for (int pass = 0; pass < 2; ++pass) {
        const bool user = pass == 1;
        const QDBusConnection bus = user ? QDBusConnection::sessionBus() : QDBusConnection::systemBus();
        QList<Unit> units = listUnits(bus);
        QSet<QString> loaded;
        for (const Unit &u : std::as_const(units))
            loaded.insert(u.name);
        units += unloadedFiles(bus, loaded);
        for (const Unit &u : std::as_const(units)) {
            QVariantMap r;
            const bool running = u.active == QLatin1String("active") || u.active == QLatin1String("reloading") || u.active == QLatin1String("activating");
            r[QStringLiteral("name")] = History::unescapeUnit(u.name.chopped(8)); // ".service"
            r[QStringLiteral("unit")] = u.name;
            r[QStringLiteral("description")] = u.description;
            r[QStringLiteral("status")] = u.active == QLatin1String("failed") ? QStringLiteral("Failed") : running ? QStringLiteral("Running") : QStringLiteral("Stopped");
            const int pid = running ? mainPid(u.name, user) : 0;
            r[QStringLiteral("pid")] = pid;
            r[QStringLiteral("pidText")] = pid > 0 ? QString::number(pid) : QString();
            r[QStringLiteral("group")] = user ? QStringLiteral("User") : QStringLiteral("System");
            rows.append(r);
        }
    }
    std::stable_sort(rows.begin(), rows.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap().value(QStringLiteral("name")).toString().compare(b.toMap().value(QStringLiteral("name")).toString(), Qt::CaseInsensitive) < 0;
    });
    m_items = rows;
    emit changed();
}
