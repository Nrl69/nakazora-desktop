#include "startup.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusReply>
#include <QDBusVariant>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>
#include <algorithm>

namespace {
// Lua string values from the Hyprland config's variables.lua: `local x = "..."` and `key = x .. "..."` forms only
// (enough to turn vars.terminal into the real command; anything fancier is left as written)
QHash<QString, QString> luaStringVars(const QString &file, QHash<QString, QString> locals)
{
    QHash<QString, QString> vars;
    QFile f(file);
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text))
        return vars;
    static const QRegularExpression assign(QStringLiteral("^\\s*(local\\s+)?(\\w+)\\s*=\\s*(.+?),?\\s*$"));
    static const QRegularExpression part(QStringLiteral("\"([^\"]*)\"|'([^']*)'|(\\w+)|(\\.\\.)|(\\S)"));
    while (!f.atEnd()) {
        const QString line = QString::fromUtf8(f.readLine());
        const QRegularExpressionMatch m = assign.match(line);
        if (!m.hasMatch())
            continue;
        QString value;
        bool ok = true;
        for (auto it = part.globalMatch(m.captured(3)); it.hasNext() && ok;) {
            const QRegularExpressionMatch p = it.next();
            if (p.capturedStart(1) >= 0) value += p.captured(1);
            else if (p.capturedStart(2) >= 0) value += p.captured(2);
            else if (p.capturedStart(3) >= 0 && locals.contains(p.captured(3))) value += locals.value(p.captured(3));
            else if (p.capturedStart(4) >= 0) continue;
            else ok = false;
        }
        if (!ok || value.isEmpty())
            continue;
        (m.capturedStart(1) >= 0 ? locals : vars).insert(m.captured(2), value);
    }
    return vars;
}

// the program a startup line really runs: without nakazora-run/app2unit/uwsm/env wrappers
QString realCommand(QString cmd)
{
    cmd = cmd.trimmed();
    for (;;) {
        const QString first = cmd.section(QLatin1Char(' '), 0, 0);
        if ((first == QLatin1String("app2unit") || first == QLatin1String("uwsm") || first == QLatin1String("systemd-run")) && cmd.contains(QLatin1String(" -- ")))
            cmd = cmd.section(QStringLiteral(" -- "), 1).trimmed();
        else if (first.endsWith(QLatin1String("/nakazora-run"))) // nakazora-run SLICE [name=NAME] COMMAND
            cmd = cmd.section(QLatin1Char(' '), 2).trimmed();
        else if (first == QLatin1String("uwsm") && cmd.startsWith(QLatin1String("uwsm app ")))
            cmd = cmd.mid(9).trimmed();
        else if (first == QLatin1String("env"))
            cmd = cmd.section(QLatin1Char(' '), 1).trimmed();
        else if (first.contains(QLatin1Char('=')) && !first.startsWith(QLatin1Char('-')))
            cmd = cmd.section(QLatin1Char(' '), 1).trimmed();
        else
            return cmd;
    }
}
QString configHome()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation);
}

struct DesktopFile {
    QString name, icon, exec, onlyShowIn, notShowIn, tryExec;
    bool hidden = false, gnomeDisabled = false;
};

DesktopFile readDesktop(const QString &path)
{
    DesktopFile d;
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text))
        return d;
    bool main = false;
    while (!f.atEnd()) {
        const QString line = QString::fromUtf8(f.readLine()).trimmed();
        if (line.startsWith(QLatin1Char('['))) {
            main = line == QLatin1String("[Desktop Entry]");
            continue;
        }
        const int eq = line.indexOf(QLatin1Char('='));
        if (!main || eq < 0)
            continue;
        const QString k = line.left(eq).trimmed(), v = line.mid(eq + 1).trimmed();
        if (k == QLatin1String("Name")) d.name = v;
        else if (k == QLatin1String("Icon")) d.icon = v;
        else if (k == QLatin1String("Exec")) d.exec = v;
        else if (k == QLatin1String("OnlyShowIn")) d.onlyShowIn = v;
        else if (k == QLatin1String("NotShowIn")) d.notShowIn = v;
        else if (k == QLatin1String("TryExec")) d.tryExec = v;
        else if (k == QLatin1String("Hidden")) d.hidden = v.compare(QLatin1String("true"), Qt::CaseInsensitive) == 0;
        else if (k == QLatin1String("X-GNOME-Autostart-enabled")) d.gnomeDisabled = v.compare(QLatin1String("false"), Qt::CaseInsensitive) == 0;
    }
    return d;
}

// package names owning files, one pacman call for all of them; files no package owns are left out
QHash<QString, QString> owners(const QStringList &files)
{
    QHash<QString, QString> out;
    if (files.isEmpty() || QStandardPaths::findExecutable(QStringLiteral("pacman")).isEmpty())
        return out;
    // -Qo (not -Qqo): its lines name the file, so files no package owns can't shift the answers
    QProcess p;
    p.start(QStringLiteral("pacman"), QStringList{QStringLiteral("-Qo")} + files);
    p.waitForFinished(5000);
    // "/etc/xdg/autostart/x.desktop is owned by pkg 1.2-3"
    for (const QByteArray &line : p.readAllStandardOutput().split('\n')) {
        const int at = line.indexOf(" is owned by ");
        if (at < 0)
            continue;
        out.insert(QString::fromUtf8(line.left(at)), QString::fromUtf8(line.mid(at + 13)).section(QLatin1Char(' '), 0, 0));
    }
    return out;
}

bool desktopApplies(const DesktopFile &d, QString *why)
{
    const QStringList current = qEnvironmentVariable("XDG_CURRENT_DESKTOP").split(QLatin1Char(':'), Qt::SkipEmptyParts);
    auto anyIn = [&](const QString &list) {
        for (const QString &x : list.split(QLatin1Char(';'), Qt::SkipEmptyParts))
            if (current.contains(x, Qt::CaseInsensitive))
                return true;
        return false;
    };
    if (!d.onlyShowIn.isEmpty() && !anyIn(d.onlyShowIn)) {
        *why = QStringLiteral("Only for %1").arg(d.onlyShowIn.split(QLatin1Char(';'), Qt::SkipEmptyParts).join(QStringLiteral(", ")));
        return false;
    }
    if (!d.notShowIn.isEmpty() && anyIn(d.notShowIn)) {
        *why = QStringLiteral("Not for this desktop");
        return false;
    }
    if (!d.tryExec.isEmpty() && QStandardPaths::findExecutable(d.tryExec).isEmpty() && !QFileInfo(d.tryExec).isExecutable()) {
        *why = QStringLiteral("Program not installed");
        return false;
    }
    return true;
}

QString impactFor(qint64 ms)
{
    if (ms < 0)
        return QStringLiteral("Not measured");
    if (ms < 30)
        return QStringLiteral("None");
    if (ms < 300)
        return QStringLiteral("Low");
    if (ms < 1000)
        return QStringLiteral("Medium");
    return QStringLiteral("High");
}

// the time a user unit took to start (inactive -> active), from systemd's own timestamps; -1 when not known
qint64 unitStartMs(const QString &unit)
{
    QDBusInterface mgr(QStringLiteral("org.freedesktop.systemd1"), QStringLiteral("/org/freedesktop/systemd1"),
                       QStringLiteral("org.freedesktop.systemd1.Manager"), QDBusConnection::sessionBus());
    const QDBusReply<QDBusObjectPath> path = mgr.call(QStringLiteral("GetUnit"), unit);
    if (!path.isValid())
        return -1;
    QDBusInterface props(QStringLiteral("org.freedesktop.systemd1"), path.value().path(), QStringLiteral("org.freedesktop.DBus.Properties"), QDBusConnection::sessionBus());
    auto get = [&](const char *name) -> qint64 {
        const QDBusReply<QDBusVariant> r = props.call(QStringLiteral("Get"), QStringLiteral("org.freedesktop.systemd1.Unit"), QString::fromLatin1(name));
        return r.isValid() ? r.value().variant().toLongLong() : 0;
    };
    const qint64 exit = get("InactiveExitTimestampMonotonic"), enter = get("ActiveEnterTimestampMonotonic");
    if (exit <= 0 || enter <= 0 || enter < exit)
        return -1;
    return (enter - exit) / 1000;
}

QString unitDescription(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text))
        return {};
    while (!f.atEnd()) {
        const QString line = QString::fromUtf8(f.readLine()).trimmed();
        if (line.startsWith(QLatin1String("Description=")))
            return line.mid(12);
    }
    return {};
}
}

StartupApps::StartupApps(QObject *parent)
    : QObject(parent)
{
}

QString StartupApps::userAutostartDir()
{
    return configHome() + QStringLiteral("/autostart");
}

namespace {
bool inNakazora()
{
    return qEnvironmentVariable("XDG_CURRENT_DESKTOP").split(QLatin1Char(':')).contains(QLatin1String("Nakazora"));
}
}

QString StartupApps::hyprExecsFile()
{
    if (inNakazora())
        return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + QStringLiteral("/nakazora/current/hypr/hyprland/execs.lua");
    return configHome() + QStringLiteral("/hypr/hyprland.lua");
}

void StartupApps::addHyprland(QVariantList &items, const QString &file, const QString &reason) const
{
    QFile config(file);
    if (!config.open(QIODevice::ReadOnly | QIODevice::Text))
        return;
    static const QRegularExpression re(QStringLiteral("^\\s*(--\\s*)?hl\\.exec_cmd\\((.*)\\)\\s*$"));
    const QString folder = QFileInfo(file).absolutePath();
    // Nakazora's variables.lua works this one out when it runs
    const QString root = QDir::cleanPath(folder + QStringLiteral("/../.."));
    QHash<QString, QString> vars = luaStringVars(folder + QStringLiteral("/../variables.lua"), {{QStringLiteral("root"), root}});
    vars.insert(QStringLiteral("root"), root);
    while (!config.atEnd()) {
        const QString line = QString::fromUtf8(config.readLine());
        const QRegularExpressionMatch m = re.match(line);
        if (!m.hasMatch())
            continue;
        // Lua expression -> command text: vars.x replaced by its value, string pieces joined
        QString shown;
        static const QRegularExpression part(QStringLiteral("\"([^\"]*)\"|'([^']*)'|vars\\.(\\w+)|(\\.\\.)|(\\S+)"));
        for (auto it = part.globalMatch(m.captured(2)); it.hasNext();) {
            const QRegularExpressionMatch p = it.next();
            if (p.capturedStart(1) >= 0) shown += p.captured(1);
            else if (p.capturedStart(2) >= 0) shown += p.captured(2);
            else if (p.capturedStart(3) >= 0) shown += vars.value(p.captured(3), QStringLiteral("vars.%1 ").arg(p.captured(3))); // unknown: keep the name apart
            else if (p.capturedStart(5) >= 0) shown += p.captured(5);
        }
        shown = shown.simplified();
        QString name = realCommand(shown).section(QLatin1Char(' '), 0, 0);
        if (name.startsWith(QLatin1String("vars.")))
            name = name.mid(5);
        name = QFileInfo(name).fileName();
        QVariantMap it;
        it[QStringLiteral("id")] = QStringLiteral("hypr:%1").arg(items.size());
        it[QStringLiteral("name")] = name;
        it[QStringLiteral("icon")] = name;
        it[QStringLiteral("publisher")] = QStringLiteral("Hyprland config");
        it[QStringLiteral("status")] = m.captured(1).isEmpty() ? QStringLiteral("Enabled") : QStringLiteral("Disabled");
        it[QStringLiteral("impact")] = QStringLiteral("Not measured");
        it[QStringLiteral("type")] = QStringLiteral("Hyprland (%1)").arg(QFileInfo(file).fileName());
        it[QStringLiteral("command")] = shown;
        it[QStringLiteral("path")] = file;
        it[QStringLiteral("editable")] = false;
        it[QStringLiteral("reason")] = reason;
        items.append(it);
    }
}

void StartupApps::refresh()
{
    QVariantList items;

    // 1. Hyprland config, read-only
    const auto changeIn = [](const QString &file) {
        return QStringLiteral("Change this in ~/%1.").arg(QDir::home().relativeFilePath(file));
    };
    if (inNakazora()) {
        const QString settings = configHome() + QStringLiteral("/nakazora/");
        addHyprland(items, hyprExecsFile(), QStringLiteral("This is a part of Nakazora."));
        addHyprland(items, settings + QStringLiteral("hyprland-gui.lua"), QStringLiteral("Change this in Settings, Startup & environment (Super+O)."));
        addHyprland(items, settings + QStringLiteral("user.lua"), changeIn(settings + QStringLiteral("user.lua")));
    } else {
        addHyprland(items, hyprExecsFile(), changeIn(hyprExecsFile()));
    }

    // 2. XDG autostart: user files override system files of the same name
    QMap<QString, QString> files; // file name -> path that counts
    QStringList systemDirs = QStandardPaths::standardLocations(QStandardPaths::GenericConfigLocation);
    systemDirs.removeAll(configHome());
    for (auto it = systemDirs.crbegin(); it != systemDirs.crend(); ++it)
        for (const QFileInfo &fi : QDir(*it + QStringLiteral("/autostart")).entryInfoList({QStringLiteral("*.desktop")}, QDir::Files))
            files.insert(fi.fileName(), fi.filePath());
    for (const QFileInfo &fi : QDir(userAutostartDir()).entryInfoList({QStringLiteral("*.desktop")}, QDir::Files))
        files.insert(fi.fileName(), fi.filePath());
    QStringList systemPaths;
    for (const QString &p : std::as_const(files))
        if (!p.startsWith(userAutostartDir()))
            systemPaths.append(p);

    // 3. systemd user units (session bus)
    QStringList unitPaths;
    struct UnitFile { QString path, state; };
    QList<UnitFile> units;
    const QStringList disabledHere = QSettings().value(QStringLiteral("startup/disabledUnits")).toStringList();
    QDBusMessage call = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.systemd1"), QStringLiteral("/org/freedesktop/systemd1"),
                                                       QStringLiteral("org.freedesktop.systemd1.Manager"), QStringLiteral("ListUnitFiles"));
    const QDBusMessage reply = QDBusConnection::sessionBus().call(call, QDBus::Block, 5000);
    if (reply.type() == QDBusMessage::ReplyMessage && !reply.arguments().isEmpty()) {
        const QDBusArgument arg = reply.arguments().first().value<QDBusArgument>();
        arg.beginArray();
        while (!arg.atEnd()) {
            UnitFile u;
            arg.beginStructure();
            arg >> u.path >> u.state;
            arg.endStructure();
            const QString name = QFileInfo(u.path).fileName();
            // disabled units: only the user's own and the ones turned off on this page; every package ships
            // disabled units that were never meant to start at login, and listing them all buries the real entries
            const bool shownDisabled = u.state == QLatin1String("disabled") && (u.path.startsWith(configHome()) || disabledHere.contains(name));
            if ((u.state == QLatin1String("enabled") || shownDisabled) && !name.contains(QLatin1Char('@'))
                && (name.endsWith(QLatin1String(".service")) || name.endsWith(QLatin1String(".timer")) || name.endsWith(QLatin1String(".socket")) || name.endsWith(QLatin1String(".path")))) {
                units.append(u);
                if (!u.path.startsWith(configHome()))
                    unitPaths.append(u.path);
            }
        }
        arg.endArray();
    }

    const QHash<QString, QString> own = owners(systemPaths + unitPaths);

    for (auto it = files.cbegin(); it != files.cend(); ++it) {
        const DesktopFile d = readDesktop(it.value());
        QString why;
        const bool applies = desktopApplies(d, &why);
        // entries for other desktops (OnlyShowIn=KDE and the like) never start here and can't be switched on: leave them out
        if (!applies)
            continue;
        const bool user = it.value().startsWith(userAutostartDir());
        QVariantMap row;
        row[QStringLiteral("id")] = QStringLiteral("xdg:") + it.key();
        row[QStringLiteral("name")] = d.name.isEmpty() ? it.key() : d.name;
        row[QStringLiteral("icon")] = d.icon;
        row[QStringLiteral("publisher")] = user ? QStringLiteral("You") : own.value(it.value(), QStringLiteral("Unknown"));
        row[QStringLiteral("status")] = (!d.hidden && !d.gnomeDisabled && applies) ? QStringLiteral("Enabled") : QStringLiteral("Disabled");
        row[QStringLiteral("impact")] = QStringLiteral("Not measured");
        row[QStringLiteral("type")] = QStringLiteral("Autostart entry");
        row[QStringLiteral("command")] = d.exec;
        row[QStringLiteral("path")] = it.value();
        row[QStringLiteral("editable")] = applies;
        row[QStringLiteral("reason")] = applies ? QString() : why;
        items.append(row);
    }

    for (const UnitFile &u : std::as_const(units)) {
        const QString name = QFileInfo(u.path).fileName();
        const qint64 ms = u.state == QLatin1String("enabled") ? unitStartMs(name) : -1;
        QVariantMap row;
        row[QStringLiteral("id")] = QStringLiteral("unit:") + name;
        const QString desc = unitDescription(u.path);
        row[QStringLiteral("name")] = name;
        row[QStringLiteral("description")] = desc;
        row[QStringLiteral("icon")] = QStringLiteral("@unit");
        row[QStringLiteral("publisher")] = u.path.startsWith(configHome()) ? QStringLiteral("You") : own.value(u.path, QStringLiteral("Unknown"));
        row[QStringLiteral("status")] = u.state == QLatin1String("enabled") ? QStringLiteral("Enabled") : QStringLiteral("Disabled");
        row[QStringLiteral("impact")] = impactFor(ms);
        row[QStringLiteral("startupTime")] = ms >= 0 ? QStringLiteral("%1 ms").arg(ms) : QString();
        row[QStringLiteral("type")] = QStringLiteral("systemd user unit");
        row[QStringLiteral("command")] = desc;
        row[QStringLiteral("path")] = u.path;
        row[QStringLiteral("editable")] = true;
        items.append(row);
    }
    std::stable_sort(items.begin(), items.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap().value(QStringLiteral("name")).toString().compare(b.toMap().value(QStringLiteral("name")).toString(), Qt::CaseInsensitive) < 0;
    });
    m_items = items;

    // "Last BIOS time": firmware time as systemd measured it (system bus, readable by anyone)
    QDBusInterface props(QStringLiteral("org.freedesktop.systemd1"), QStringLiteral("/org/freedesktop/systemd1"),
                         QStringLiteral("org.freedesktop.DBus.Properties"), QDBusConnection::systemBus());
    auto get = [&](const char *n) -> qint64 {
        const QDBusReply<QDBusVariant> r = props.call(QStringLiteral("Get"), QStringLiteral("org.freedesktop.systemd1.Manager"), QString::fromLatin1(n));
        return r.isValid() ? r.value().variant().toLongLong() : 0;
    };
    const qint64 fw = get("FirmwareTimestampMonotonic"), loader = get("LoaderTimestampMonotonic");
    m_biosTime = fw > 0 ? QStringLiteral("%1 seconds").arg(QString::number((fw - loader) / 1e6, 'f', 1)) : QString();
    emit changed();
}

QString StartupApps::setEnabled(const QString &id, bool enabled)
{
    if (id.startsWith(QLatin1String("hypr:")))
        return QStringLiteral("Lines in Hyprland's config are not changed from here: Hyprland reloads that file on save.");
    if (id.startsWith(QLatin1String("unit:"))) {
        const QString unit = id.mid(5);
        // only units this page listed; never a name that came from anywhere else
        bool listed = false;
        for (const QVariant &v : std::as_const(m_items))
            listed = listed || v.toMap().value(QStringLiteral("id")).toString() == id;
        if (!listed || unit.startsWith(QLatin1Char('-')))
            return QStringLiteral("Unknown startup entry.");
        QProcess p;
        p.start(QStringLiteral("systemctl"), {QStringLiteral("--user"), enabled ? QStringLiteral("enable") : QStringLiteral("disable"), unit});
        if (!p.waitForFinished(15000) || p.exitCode() != 0)
            return QStringLiteral("systemctl couldn't %1 %2: %3").arg(enabled ? QStringLiteral("enable") : QStringLiteral("disable"), unit,
                                                                   QString::fromUtf8(p.readAllStandardError()).trimmed());
        // remember units turned off here, so they stay in the list (other disabled packaged units are hidden)
        QSettings st;
        QStringList off = st.value(QStringLiteral("startup/disabledUnits")).toStringList();
        off.removeAll(unit);
        if (!enabled)
            off.append(unit);
        st.setValue(QStringLiteral("startup/disabledUnits"), off);
        refresh();
        return {};
    }
    if (id.startsWith(QLatin1String("xdg:"))) {
        const QString file = id.mid(4);
        if (file.contains(QLatin1Char('/')))
            return QStringLiteral("Bad entry name.");
        const QString userPath = userAutostartDir() + QLatin1Char('/') + file;
        QString source = userPath;
        if (!QFileInfo::exists(userPath)) {
            // the user's copy of a system entry, as the XDG spec has it
            QStringList systemDirs = QStandardPaths::standardLocations(QStandardPaths::GenericConfigLocation);
            systemDirs.removeAll(configHome());
            source.clear();
            for (const QString &d : systemDirs)
                if (QFileInfo::exists(d + QStringLiteral("/autostart/") + file)) {
                    source = d + QStringLiteral("/autostart/") + file;
                    break;
                }
            if (source.isEmpty())
                return QStringLiteral("The entry no longer exists.");
        }
        QFile in(source);
        if (!in.open(QIODevice::ReadOnly | QIODevice::Text))
            return QStringLiteral("Couldn't read %1.").arg(source);
        QStringList lines = QString::fromUtf8(in.readAll()).split(QLatin1Char('\n'));
        in.close();
        bool main = false, done = false;
        int mainEnd = -1;
        for (int i = 0; i < lines.size(); ++i) {
            const QString t = lines[i].trimmed();
            if (t.startsWith(QLatin1Char('['))) {
                if (main && mainEnd < 0)
                    mainEnd = i;
                main = t == QLatin1String("[Desktop Entry]");
                continue;
            }
            if (main && (t.startsWith(QLatin1String("Hidden=")) || t.startsWith(QLatin1String("X-GNOME-Autostart-enabled=")))) {
                lines[i] = t.startsWith(QLatin1String("Hidden=")) ? QStringLiteral("Hidden=%1").arg(enabled ? QStringLiteral("false") : QStringLiteral("true"))
                                                                 : QStringLiteral("X-GNOME-Autostart-enabled=%1").arg(enabled ? QStringLiteral("true") : QStringLiteral("false"));
                done = true;
            }
        }
        if (!done) {
            const QString add = QStringLiteral("Hidden=%1").arg(enabled ? QStringLiteral("false") : QStringLiteral("true"));
            if (mainEnd < 0) {
                while (!lines.isEmpty() && lines.last().trimmed().isEmpty())
                    lines.removeLast();
                lines.append(add);
                lines.append(QString());
            } else {
                lines.insert(mainEnd, add);
            }
        }
        QDir().mkpath(userAutostartDir());
        QSaveFile out(userPath);
        if (!out.open(QIODevice::WriteOnly | QIODevice::Text))
            return QStringLiteral("Couldn't write %1.").arg(userPath);
        out.write(lines.join(QLatin1Char('\n')).toUtf8());
        if (!out.commit())
            return QStringLiteral("Couldn't write %1.").arg(userPath);
        refresh();
        return {};
    }
    return QStringLiteral("Unknown entry.");
}
