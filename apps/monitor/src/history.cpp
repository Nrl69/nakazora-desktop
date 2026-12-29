#include "history.h"

#include "apps.h"
#include "format.h"
#include "procreader.h"
#include "sampler.h"

#include <QDate>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <algorithm>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

namespace {
constexpr int kDays = 30;

// holds an exclusive lock on the history file's lock while alive (the timer and the window may write at the same time)
class FileLock
{
public:
    FileLock()
    {
        const QString dir = QFileInfo(History::filePath()).absolutePath();
        QDir().mkpath(dir);
        m_fd = ::open(QFile::encodeName(dir + QStringLiteral("/history.lock")).constData(), O_RDWR | O_CREAT | O_CLOEXEC, 0600);
        if (m_fd >= 0)
            ::flock(m_fd, LOCK_EX);
    }
    ~FileLock()
    {
        if (m_fd >= 0) {
            ::flock(m_fd, LOCK_UN);
            ::close(m_fd);
        }
    }

private:
    int m_fd = -1;
};

QJsonObject readJson()
{
    QFile f(History::filePath());
    if (!f.open(QIODevice::ReadOnly))
        return {};
    return QJsonDocument::fromJson(f.readAll()).object();
}

bool writeJson(const QJsonObject &o)
{
    QSaveFile f(History::filePath());
    if (!f.open(QIODevice::WriteOnly))
        return false;
    f.write(QJsonDocument(o).toJson(QJsonDocument::Compact));
    return f.commit();
}

void addTo(QJsonObject &root, const QString &app, const char *field, double amount)
{
    if (amount <= 0 || app.isEmpty())
        return;
    const QString today = QDate::currentDate().toString(Qt::ISODate);
    QJsonObject days = root.value(QStringLiteral("days")).toObject();
    QJsonObject day = days.value(today).toObject();
    QJsonObject a = day.value(app).toObject();
    a.insert(QLatin1String(field), a.value(QLatin1String(field)).toDouble() + amount);
    day.insert(app, a);
    days.insert(today, day);
    root.insert(QStringLiteral("days"), days);
}

void prune(QJsonObject &root)
{
    QJsonObject days = root.value(QStringLiteral("days")).toObject();
    const QDate cutoff = QDate::currentDate().addDays(-kDays);
    for (const QString &k : days.keys())
        if (QDate::fromString(k, Qt::ISODate) < cutoff)
            days.remove(k);
    root.insert(QStringLiteral("days"), days);
    if (!root.contains(QStringLiteral("since")))
        root.insert(QStringLiteral("since"), QDate::currentDate().toString(Qt::ISODate));
}

QString userServiceDir()
{
    return QStringLiteral("/sys/fs/cgroup/user.slice/user-%1.slice/user@%1.service").arg(getuid());
}
}

History::History(QObject *parent)
    : QObject(parent)
{
    load();
}

QString History::filePath()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/nakazora-monitor/history.json");
}

bool History::timerInstalled() const
{
    return QFileInfo::exists(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
                             + QStringLiteral("/systemd/user/nakazora-monitor-record.timer"));
}

QString History::unescapeUnit(const QString &name)
{
    // systemd escapes '-' and other bytes in unit names as \xNN (app-geoclue\x2ddemo.scope)
    QByteArray out;
    const QByteArray in = name.toUtf8();
    for (qsizetype i = 0; i < in.size(); ++i) {
        bool ok = false;
        if (in[i] == '\\' && i + 3 < in.size() && in[i + 1] == 'x') {
            const int v = in.mid(i + 2, 2).toInt(&ok, 16);
            if (ok) {
                out.append(char(v));
                i += 3;
                continue;
            }
        }
        out.append(in[i]);
    }
    return QString::fromUtf8(out);
}

QString History::appIdOfUnit(const QString &unit)
{
    // app-Hyprland-zen-c9e882c8.scope -> zen ; app-vesktop-7258.scope -> vesktop ; app-org.example.Editor-71123.scope -> org.example.Editor
    // app-flatpak-org.foo.Bar-1234.scope -> org.foo.Bar ; foo.service -> foo ; kitty-1533-7.scope -> kitty
    // dbus-:1.24-org.a11y.atspi.Registry.scope -> org.a11y.atspi.Registry
    QString u = unescapeUnit(unit);
    u.remove(QRegularExpression(QStringLiteral("\\.(scope|service)$")));
    const bool app = u.startsWith(QLatin1String("app-"));
    if (app)
        u = u.mid(4);
    static const QStringList launchers = {QStringLiteral("Hyprland-"), QStringLiteral("flatpak-"), QStringLiteral("gnome-"),
                                          QStringLiteral("kde-"), QStringLiteral("systemd-")};
    if (app)
        for (const QString &l : launchers)
            if (u.startsWith(l)) {
                u = u.mid(l.size());
                break;
            }
    u.remove(QRegularExpression(QStringLiteral("^dbus-:[0-9.]+-")));
    u.remove(QRegularExpression(QStringLiteral("@[^@]*$")));
    // trailing instance numbers, possibly several (kitty makes kitty-<pid>-<n> scopes for its shells)
    static const QRegularExpression tail(QStringLiteral("-([0-9a-f]{6,}|[0-9]+)$"));
    while (u.contains(tail) && u.indexOf(tail) > 0)
        u.remove(tail);
    return u;
}

bool History::recordOnce()
{
    FileLock lock;
    QJsonObject root = readJson();
    QJsonObject lastScopes = root.value(QStringLiteral("scopes")).toObject();
    QJsonObject lastProcs = root.value(QStringLiteral("procs")).toObject();
    QJsonObject newScopes, newProcs;
    const bool firstRun = !root.contains(QStringLiteral("scopes"));

    const QString base = userServiceDir();
    for (const QString &slice : {QStringLiteral("app.slice"), QStringLiteral("background.slice")}) {
        QDirIterator it(base + QLatin1Char('/') + slice, QDir::Dirs | QDir::NoDotAndDotDot, QDirIterator::Subdirectories);
        while (it.hasNext()) {
            const QString dir = it.next();
            const QString unit = QFileInfo(dir).fileName();
            if (!unit.endsWith(QLatin1String(".scope")) && !unit.endsWith(QLatin1String(".service")))
                continue;
            const QString app = appIdOfUnit(unit);
            // CPU: the cgroup's own counter (microseconds), what grew since the last run
            const QByteArray stat = procfs::readFile(dir + QStringLiteral("/cpu.stat"));
            qint64 usage = -1;
            for (const QByteArray &l : stat.split('\n'))
                if (l.startsWith("usage_usec "))
                    usage = l.mid(11).trimmed().toLongLong();
            if (usage >= 0) {
                const QString key = dir.mid(base.size());
                newScopes.insert(key, double(usage));
                const double last = lastScopes.value(key).toDouble(-1);
                const double delta = last >= 0 ? (usage >= last ? usage - last : usage) : (firstRun ? 0 : double(usage));
                addTo(root, app, "cpu", delta);
            }
            // disk: each process's lifetime read+write bytes (user cgroups have no io controller here)
            for (const QByteArray &line : procfs::readFile(dir + QStringLiteral("/cgroup.procs"), 1 << 20).split('\n')) {
                const int pid = line.toInt();
                if (pid <= 0)
                    continue;
                const procfs::StatFields st = procfs::parseStat(procfs::readFile(QStringLiteral("/proc/%1/stat").arg(pid)));
                const procfs::Io io = procfs::parseIo(procfs::readFile(QStringLiteral("/proc/%1/io").arg(pid)));
                if (!st.ok || io.readBytes < 0)
                    continue;
                const QString key = QStringLiteral("%1:%2").arg(pid).arg(st.startTicks);
                const double total = double(io.readBytes + io.writeBytes);
                newProcs.insert(key, total);
                const double last = lastProcs.value(key).toDouble(-1);
                addTo(root, app, "disk", last >= 0 ? qMax(0.0, total - last) : (firstRun ? 0 : total));
            }
        }
    }
    root.insert(QStringLiteral("scopes"), newScopes);
    root.insert(QStringLiteral("procs"), newProcs);
    prune(root);
    return writeJson(root);
}

void History::addLive(const Snapshot &s)
{
    if (s.interval <= 0)
        return;
    for (const Proc &p : s.procs)
        if (p.netBytes > 0) // only our own processes' sockets can be matched, so these are all ours
            m_pendingNet[appIdOfUnit(p.unit)] += double(p.netBytes);
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    if (m_lastFlush == 0)
        m_lastFlush = now;
    if (now - m_lastFlush >= 60000)
        flushNet();
}

void History::flushNet()
{
    m_lastFlush = QDateTime::currentMSecsSinceEpoch();
    if (m_pendingNet.isEmpty())
        return;
    FileLock lock;
    QJsonObject root = readJson();
    for (auto it = m_pendingNet.cbegin(); it != m_pendingNet.cend(); ++it)
        addTo(root, it.key(), "net", it.value());
    m_pendingNet.clear();
    prune(root);
    writeJson(root);
}

void History::refresh()
{
    flushNet();
    recordOnce();
    load();
}

void History::clear()
{
    {
        FileLock lock;
        // keep the counters (so the next run adds only new use), drop the totals
        QJsonObject root = readJson();
        root.remove(QStringLiteral("days"));
        root.insert(QStringLiteral("since"), QDate::currentDate().toString(Qt::ISODate));
        writeJson(root);
    }
    m_pendingNet.clear();
    load();
}

void History::load()
{
    const QJsonObject root = readJson();
    QHash<QString, QVariantMap> totals;
    const QJsonObject days = root.value(QStringLiteral("days")).toObject();
    for (const QString &d : days.keys()) {
        const QJsonObject day = days.value(d).toObject();
        for (const QString &app : day.keys()) {
            const QJsonObject a = day.value(app).toObject();
            QVariantMap &t = totals[app];
            t[QStringLiteral("cpu")] = t.value(QStringLiteral("cpu")).toDouble() + a.value(QStringLiteral("cpu")).toDouble();
            t[QStringLiteral("disk")] = t.value(QStringLiteral("disk")).toDouble() + a.value(QStringLiteral("disk")).toDouble();
            t[QStringLiteral("net")] = t.value(QStringLiteral("net")).toDouble() + a.value(QStringLiteral("net")).toDouble();
        }
    }
    DesktopEntries de;
    de.load();
    QVariantList rows;
    for (auto it = totals.begin(); it != totals.end(); ++it) {
        QVariantMap r = it.value();
        const DesktopEntry *e = de.forId(it.key());
        if (!e)
            e = de.forClass(it.key());
        if (!e)
            e = de.forExe(it.key());
        r[QStringLiteral("id")] = it.key();
        r[QStringLiteral("name")] = e ? e->name : it.key();
        r[QStringLiteral("icon")] = e && !e->icon.isEmpty() ? e->icon : it.key();
        const double cpuSec = r.value(QStringLiteral("cpu")).toDouble() / 1e6;
        r[QStringLiteral("cpuSec")] = cpuSec;
        r[QStringLiteral("cpuText")] = fmt::duration(qint64(cpuSec));
        r[QStringLiteral("diskText")] = QStringLiteral("%1 MB").arg(fmt::one(r.value(QStringLiteral("disk")).toDouble() / 1048576.0));
        r[QStringLiteral("netText")] = QStringLiteral("%1 MB").arg(fmt::one(r.value(QStringLiteral("net")).toDouble() / 1048576.0));
        rows.append(r);
    }
    std::sort(rows.begin(), rows.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap().value(QStringLiteral("cpuSec")).toDouble() > b.toMap().value(QStringLiteral("cpuSec")).toDouble();
    });
    m_apps = rows;
    const QDate since = QDate::fromString(root.value(QStringLiteral("since")).toString(), Qt::ISODate);
    const QDate shown = since.isValid() ? qMax(since, QDate::currentDate().addDays(-kDays)) : QDate::currentDate();
    m_since = QLocale().toString(shown, QLocale::ShortFormat);
    emit changed();
}
