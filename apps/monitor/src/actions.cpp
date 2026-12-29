#include "actions.h"

#include "apps.h"
#include "procreader.h"

#include <QClipboard>
#include <QDateTime>
#include <QDesktopServices>
#include <QDir>
#include <QFileInfo>
#include <QGuiApplication>
#include <QPointer>
#include <QSocketNotifier>
#include <QTimer>
#include <QUrl>
#include <QUrlQuery>
#include <cerrno>
#include <csignal>
#include <cstring>
#include <sched.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <unistd.h>

namespace {
int pidfdOpen(int pid)
{
    return int(syscall(SYS_pidfd_open, pid, 0));
}
int pidfdSignal(int fd, int sig)
{
    return int(syscall(SYS_pidfd_send_signal, fd, sig, nullptr, 0));
}
int ioprioSet(int tid, int cls, int data)
{
    // IOPRIO_WHO_PROCESS = 1 (a tid), value = class << 13 | data
    return int(syscall(SYS_ioprio_set, 1, tid, (cls << 13) | data));
}
QString err(const char *what)
{
    const int e = errno;
    if (e == EPERM || e == EACCES)
        return QStringLiteral("%1: access denied. The process belongs to another user, or your limits don't allow it.").arg(QString::fromUtf8(what));
    if (e == ESRCH)
        return QStringLiteral("%1: the process has already ended.").arg(QString::fromUtf8(what));
    return QStringLiteral("%1: %2").arg(QString::fromUtf8(what), QString::fromLocal8Bit(strerror(e)));
}
QString gone()
{
    return QStringLiteral("The process has already ended (or its number now belongs to a different program, which was left alone).");
}
}

Actions::Actions(QObject *parent)
    : QObject(parent)
{
}

int Actions::openVerified(int pid, qint64 start)
{
    if (pid <= 1)
        return -1;
    const int fd = pidfdOpen(pid);
    if (fd < 0)
        return -1;
    // the pidfd now pins one process; check it is the one we mean (its start time), else the pid was reused
    const procfs::StatFields st = procfs::parseStat(procfs::readFile(QStringLiteral("/proc/%1/stat").arg(pid)));
    if (!st.ok || qint64(st.startTicks) != start) {
        ::close(fd);
        return -1;
    }
    return fd;
}

QList<int> Actions::threads(int pid)
{
    QList<int> out;
    const QStringList t = QDir(QStringLiteral("/proc/%1/task").arg(pid)).entryList(QDir::Dirs | QDir::NoDotAndDotDot);
    for (const QString &s : t)
        out.append(s.toInt());
    return out;
}

QString Actions::signalVerified(int pid, qint64 start, int sig)
{
    const int fd = openVerified(pid, start);
    if (fd < 0)
        return gone();
    QString result;
    if (pidfdSignal(fd, sig) < 0) {
        result = err("End task");
        ::close(fd);
        return result;
    }
    if (sig == SIGKILL) {
        ::close(fd);
        emit processEnded(pid);
        return {};
    }
    // SIGTERM first; if it is still there after 3 seconds, SIGKILL through the same pidfd (it cannot point elsewhere)
    auto *exit = new QSocketNotifier(fd, QSocketNotifier::Read, this);
    auto *timer = new QTimer(this);
    timer->setSingleShot(true);
    auto finish = [this, fd, exit, timer, pid](bool kill) {
        if (kill)
            pidfdSignal(fd, SIGKILL);
        exit->deleteLater();
        timer->deleteLater();
        ::close(fd);
        emit processEnded(pid);
    };
    connect(exit, &QSocketNotifier::activated, this, [finish, exit] {
        exit->setEnabled(false);
        finish(false);
    });
    connect(timer, &QTimer::timeout, this, [finish, exit] {
        exit->setEnabled(false);
        finish(true);
    });
    timer->start(3000);
    return result;
}

QString Actions::endProcess(int pid, qint64 start, bool force)
{
    return signalVerified(pid, start, force ? SIGKILL : SIGTERM);
}

QString Actions::endProcesses(const QVariantList &pairs)
{
    QStringList errors;
    for (int i = 0; i + 1 < pairs.size(); i += 2) {
        const QString e = signalVerified(pairs[i].toInt(), pairs[i + 1].toLongLong(), SIGTERM);
        if (!e.isEmpty() && !errors.contains(e))
            errors.append(e);
    }
    return errors.join(QLatin1Char('\n'));
}

int Actions::priorityOf(int nice, int policy) const
{
    if (policy == SCHED_FIFO || policy == SCHED_RR)
        return Realtime;
    if (nice <= -10)
        return High;
    if (nice < 0)
        return AboveNormal;
    if (nice == 0)
        return Normal;
    if (nice < 19)
        return BelowNormal;
    return Low;
}

static int niceFor(int level)
{
    switch (level) {
    case Actions::High: return -10;
    case Actions::AboveNormal: return -5;
    case Actions::BelowNormal: return 5;
    case Actions::Low: return 19;
    default: return 0;
    }
}

QVariantList Actions::allowedPriorities() const
{
    rlimit rn {}, rr {};
    getrlimit(RLIMIT_NICE, &rn);
    getrlimit(RLIMIT_RTPRIO, &rr);
    // RLIMIT_NICE n allows nice values down to 20 - n
    const int lowestNice = 20 - int(rn.rlim_cur == RLIM_INFINITY ? 40 : rn.rlim_cur);
    QVariantList out;
    for (int l = Realtime; l <= Low; ++l) {
        if (l == Realtime)
            out.append(rr.rlim_cur == RLIM_INFINITY || rr.rlim_cur >= 1);
        else
            out.append(niceFor(l) >= lowestNice);
    }
    return out;
}

QString Actions::setPriority(int pid, qint64 start, int level)
{
    const int fd = openVerified(pid, start);
    if (fd < 0)
        return gone();
    QString result;
    // nice and the scheduling policy belong to each thread on Linux, so every thread is changed
    for (int tid : threads(pid)) {
        if (level == Realtime) {
            sched_param sp {};
            sp.sched_priority = 1;
            if (sched_setscheduler(tid, SCHED_RR, &sp) < 0) {
                result = err("Set priority");
                break;
            }
        } else {
            sched_param sp {};
            const int cur = sched_getscheduler(tid);
            if (cur != SCHED_OTHER && cur >= 0 && sched_setscheduler(tid, SCHED_OTHER, &sp) < 0) {
                result = err("Set priority");
                break;
            }
            if (setpriority(PRIO_PROCESS, id_t(tid), niceFor(level)) < 0) {
                result = err("Set priority");
                break;
            }
        }
    }
    ::close(fd);
    return result;
}

QString Actions::setEfficiency(int pid, qint64 start, bool on)
{
    const int fd = openVerified(pid, start);
    if (fd < 0)
        return gone();
    QString result;
    // the Linux version of Efficiency mode: lowest CPU priority (nice 19) and disk access only when nothing else wants it
    for (int tid : threads(pid)) {
        if (setpriority(PRIO_PROCESS, id_t(tid), on ? 19 : 0) < 0) {
            result = err("Efficiency mode");
            break;
        }
        ioprioSet(tid, on ? 3 /* idle */ : 0 /* none: follows nice */, 0);
    }
    ::close(fd);
    return result;
}

int Actions::cpuCount() const
{
    const long n = sysconf(_SC_NPROCESSORS_CONF);
    return n > 0 ? int(n) : 1;
}

QVariantList Actions::affinity(int pid) const
{
    QVariantList out;
    cpu_set_t set;
    CPU_ZERO(&set);
    const bool ok = sched_getaffinity(pid, sizeof set, &set) == 0;
    for (int i = 0; i < cpuCount(); ++i)
        out.append(ok ? bool(CPU_ISSET(i, &set)) : true);
    return out;
}

QString Actions::setAffinity(int pid, qint64 start, const QVariantList &cpus)
{
    cpu_set_t set;
    CPU_ZERO(&set);
    int count = 0;
    for (int i = 0; i < cpus.size() && i < CPU_SETSIZE; ++i)
        if (cpus[i].toBool()) {
            CPU_SET(i, &set);
            ++count;
        }
    if (count == 0)
        return QStringLiteral("The process has to be allowed to run on at least one processor.");
    const int fd = openVerified(pid, start);
    if (fd < 0)
        return gone();
    QString result;
    for (int tid : threads(pid))
        if (sched_setaffinity(tid, sizeof set, &set) < 0) {
            result = err("Set affinity");
            break;
        }
    ::close(fd);
    return result;
}

QString Actions::runCommand(const QString &command)
{
    if (command.trimmed().isEmpty())
        return QStringLiteral("Type the name of a program to run.");
    if (hypr::exec(command.trimmed()))
        return {};
    return QStringLiteral("Couldn't start it: Hyprland did not accept the command.");
}

bool Actions::switchTo(const QString &address)
{
    return hypr::focusWindow(address);
}

void Actions::openFileLocation(const QString &path)
{
    if (path.isEmpty())
        return;
    QDesktopServices::openUrl(QUrl::fromLocalFile(QFileInfo(path).absolutePath()));
}

void Actions::searchOnline(const QString &text)
{
    QUrl url(QStringLiteral("https://duckduckgo.com/"));
    QUrlQuery q;
    q.addQueryItem(QStringLiteral("q"), text + QStringLiteral(" linux process"));
    url.setQuery(q);
    QDesktopServices::openUrl(url);
}

void Actions::copyText(const QString &text)
{
    QGuiApplication::clipboard()->setText(text);
}

QVariantMap Actions::properties(int pid, qint64 start) const
{
    QVariantMap m;
    const QString base = QStringLiteral("/proc/%1/").arg(pid);
    const procfs::StatFields st = procfs::parseStat(procfs::readFile(base + QStringLiteral("stat")));
    if (!st.ok || qint64(st.startTicks) != start)
        return m;
    m[QStringLiteral("exe")] = procfs::readExe(pid);
    m[QStringLiteral("cmdline")] = procfs::readCmdline(pid);
    m[QStringLiteral("cwd")] = QFileInfo(base + QStringLiteral("cwd")).symLinkTarget();
    m[QStringLiteral("cgroup")] = procfs::parseCgroup(procfs::readFile(base + QStringLiteral("cgroup")));
    // start time: boot time + start ticks
    const procfs::StatSys sys = procfs::parseProcStat(procfs::readFile(QStringLiteral("/proc/stat"), 256 * 1024));
    const qint64 started = qint64(sys.bootTime) + start / procfs::clockTicks();
    m[QStringLiteral("started")] = QDateTime::fromSecsSinceEpoch(started).toString(QStringLiteral("yyyy-MM-dd HH:mm:ss"));
    m[QStringLiteral("parent")] = st.ppid;
    const QStringList fds = QDir(base + QStringLiteral("fd")).entryList(QDir::Files | QDir::System | QDir::NoDotAndDotDot);
    m[QStringLiteral("handles")] = fds.isEmpty() ? QVariant(QStringLiteral("Not available")) : QVariant(int(fds.size()));
    return m;
}
