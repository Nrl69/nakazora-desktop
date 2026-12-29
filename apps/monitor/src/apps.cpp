#include "apps.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSettings>
#include <QStandardPaths>
#include <cerrno>
#include <cstring>
#include <poll.h>
#include <sys/inotify.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

namespace {
// a minimal reader for [Desktop Entry]: QSettings mangles some keys (semicolon lists, locale suffixes)
DesktopEntry parseDesktop(const QString &path, bool &skip)
{
    DesktopEntry e;
    skip = false;
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text)) {
        skip = true;
        return e;
    }
    bool inMain = false;
    while (!f.atEnd()) {
        const QString line = QString::fromUtf8(f.readLine()).trimmed();
        if (line.startsWith(QLatin1Char('['))) {
            inMain = line == QLatin1String("[Desktop Entry]");
            continue;
        }
        if (!inMain)
            continue;
        const int eq = line.indexOf(QLatin1Char('='));
        if (eq < 0)
            continue;
        const QString key = line.left(eq).trimmed();
        const QString val = line.mid(eq + 1).trimmed();
        if (key == QLatin1String("Name"))
            e.name = val;
        else if (key == QLatin1String("Icon"))
            e.icon = val;
        else if (key == QLatin1String("Comment"))
            e.comment = val;
        else if (key == QLatin1String("StartupWMClass"))
            e.wmClass = val;
        else if (key == QLatin1String("Exec")) {
            // "env FOO=1 app --x": the program is the first word that is not env or an assignment
            QString first;
            for (const QString &w : val.split(QLatin1Char(' '), Qt::SkipEmptyParts)) {
                if (w == QLatin1String("env") || w.contains(QLatin1Char('=')))
                    continue;
                first = w;
                break;
            }
            e.exec = QFileInfo(first.remove(QLatin1Char('"'))).fileName();
        } else if (key == QLatin1String("Type") && val != QLatin1String("Application"))
            skip = true;
    }
    e.path = path;
    e.id = QFileInfo(path).completeBaseName();
    return e;
}
}

void DesktopEntries::load()
{
    m_entries.clear();
    m_byClass.clear();
    m_byId.clear();
    m_byExec.clear();
    // earlier folders win (user entries override system ones)
    const QStringList dirs = QStandardPaths::standardLocations(QStandardPaths::ApplicationsLocation);
    for (const QString &dir : dirs) {
        QDir d(dir);
        const QFileInfoList files = d.entryInfoList({QStringLiteral("*.desktop")}, QDir::Files);
        for (const QFileInfo &fi : files) {
            const QString id = fi.completeBaseName();
            if (m_byId.contains(id.toLower()))
                continue;
            bool skip = false;
            DesktopEntry e = parseDesktop(fi.filePath(), skip);
            if (skip || e.name.isEmpty())
                continue;
            const int idx = int(m_entries.size());
            m_entries.append(e);
            m_byId.insert(id.toLower(), idx);
            // reverse-DNS ids (org.kde.dolphin): also findable by the last part
            if (id.count(QLatin1Char('.')) >= 2)
                m_byId.insert(id.section(QLatin1Char('.'), -1).toLower(), idx);
            if (!e.wmClass.isEmpty() && !m_byClass.contains(e.wmClass.toLower()))
                m_byClass.insert(e.wmClass.toLower(), idx);
            if (!e.exec.isEmpty() && !m_byExec.contains(e.exec.toLower()))
                m_byExec.insert(e.exec.toLower(), idx);
        }
    }
}

DesktopEntries::~DesktopEntries()
{
    if (m_inotify >= 0)
        ::close(m_inotify);
}

void DesktopEntries::loadAndWatch()
{
    m_inotify = ::inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (m_inotify < 0)
        qWarning("App names will not follow changes: inotify_init1: %s", strerror(errno));
    m_unwatched = QStandardPaths::standardLocations(QStandardPaths::ApplicationsLocation);
    // watch first: a file that changes while the folders are being read is then read again
    watchFolders();
    load();
}

// watches the folders that are not watched yet; true if one of them exists now
bool DesktopEntries::watchFolders()
{
    if (m_inotify < 0)
        return false;
    return m_unwatched.removeIf([this](const QString &dir) {
        const int wd = ::inotify_add_watch(m_inotify, QFile::encodeName(dir).constData(),
                                           IN_CLOSE_WRITE | IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO | IN_ONLYDIR);
        if (wd < 0)
            return false;
        m_watched.insert(wd, dir);
        return true;
    }) > 0;
}

void DesktopEntries::reloadIfChanged()
{
    if (m_inotify < 0)
        return;
    bool changed = false;
    alignas(inotify_event) char buf[16384];
    for (;;) {
        const ssize_t n = ::read(m_inotify, buf, sizeof buf);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            break;
        for (const char *p = buf; p < buf + n;) {
            const auto *ev = reinterpret_cast<const inotify_event *>(p);
            p += sizeof(inotify_event) + ev->len;
            if (ev->mask & IN_Q_OVERFLOW)
                changed = true;
            else if (ev->mask & IN_IGNORED) { // the folder itself is gone: wait for it to come back
                if (m_watched.contains(ev->wd))
                    m_unwatched.append(m_watched.take(ev->wd));
                changed = true;
            } else if (ev->len && QByteArrayView(ev->name).endsWith(".desktop"))
                changed = true; // mimeinfo.cache and the like live in the same folders
        }
    }
    if (watchFolders())
        changed = true;
    if (changed)
        load();
}

const DesktopEntry *DesktopEntries::forClass(const QString &cls) const
{
    const QString k = cls.toLower();
    if (k.isEmpty())
        return nullptr;
    for (const QHash<QString, int> *h : {&m_byClass, &m_byId, &m_byExec}) {
        const auto it = h->constFind(k);
        if (it != h->cend())
            return &m_entries[*it];
    }
    return nullptr;
}

const DesktopEntry *DesktopEntries::forExe(const QString &exeBase) const
{
    auto it = m_byExec.constFind(exeBase.toLower());
    return it == m_byExec.cend() ? nullptr : &m_entries[*it];
}

const DesktopEntry *DesktopEntries::forId(const QString &id) const
{
    auto it = m_byId.constFind(id.toLower());
    return it == m_byId.cend() ? nullptr : &m_entries[*it];
}

namespace hypr {

QString socketPath()
{
    const QByteArray sig = qgetenv("HYPRLAND_INSTANCE_SIGNATURE");
    const QByteArray run = qgetenv("XDG_RUNTIME_DIR");
    if (sig.isEmpty() || run.isEmpty())
        return {};
    return QString::fromLocal8Bit(run + "/hypr/" + sig + "/.socket.sock");
}

QByteArray request(const QByteArray &cmd, int timeoutMs)
{
    const QByteArray path = QFile::encodeName(socketPath());
    if (path.isEmpty())
        return {};
    const int fd = ::socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0)
        return {};
    sockaddr_un sa {};
    sa.sun_family = AF_UNIX;
    if (size_t(path.size()) >= sizeof sa.sun_path) {
        ::close(fd);
        return {};
    }
    memcpy(sa.sun_path, path.constData(), size_t(path.size()));
    if (::connect(fd, reinterpret_cast<sockaddr *>(&sa), sizeof sa) < 0 || ::write(fd, cmd.constData(), size_t(cmd.size())) != cmd.size()) {
        ::close(fd);
        return {};
    }
    QByteArray out;
    char buf[16384];
    pollfd p {fd, POLLIN, 0};
    while (::poll(&p, 1, timeoutMs) > 0) {
        const ssize_t n = ::read(fd, buf, sizeof buf);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            break;
        out.append(buf, n);
    }
    ::close(fd);
    return out;
}

QList<HyprWindow> clients()
{
    QList<HyprWindow> out;
    const QJsonArray arr = QJsonDocument::fromJson(request("j/clients")).array();
    for (const QJsonValue &v : arr) {
        const QJsonObject o = v.toObject();
        if (!o.value(QLatin1String("mapped")).toBool(true))
            continue;
        HyprWindow w;
        w.pid = o.value(QLatin1String("pid")).toInt();
        w.address = o.value(QLatin1String("address")).toString();
        w.cls = o.value(QLatin1String("class")).toString();
        if (w.cls.isEmpty())
            w.cls = o.value(QLatin1String("initialClass")).toString();
        w.title = o.value(QLatin1String("title")).toString();
        w.hidden = o.value(QLatin1String("hidden")).toBool();
        if (w.pid > 0)
            out.append(w);
    }
    return out;
}

QByteArray luaString(const QString &s)
{
    // pick a bracket level whose closer does not occur in the text
    QByteArray u = s.toUtf8();
    QByteArray eq;
    while (u.contains("]" + eq + "]"))
        eq += '=';
    return "[" + eq + "[" + u + "]" + eq + "]";
}

static bool ok(const QByteArray &reply)
{
    return reply.trimmed() == "ok";
}

bool exec(const QString &command)
{
    return ok(request("eval hl.exec_cmd(" + luaString(command) + ")"));
}

bool focusWindow(const QString &address)
{
    return ok(request("eval hl.dispatch(hl.dsp.focus({ window = " + luaString(QStringLiteral("address:") + address) + " }))"));
}

} // namespace hypr
