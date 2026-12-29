#include "sampler.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QSet>
#include <algorithm>
#include <functional>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <pwd.h>
#include <sys/statvfs.h>
#include <unistd.h>

using namespace procfs;

namespace {
QString readLine(const QString &path)
{
    return QString::fromUtf8(readFile(path, 4096)).trimmed();
}

// "Realtek Semiconductor Co., Ltd. RTL8125 2.5GbE Controller" from the PCI id database
QString pciName(const QString &vendorHex, const QString &deviceHex)
{
    QFile f(QStringLiteral("/usr/share/hwdata/pci.ids"));
    if (!f.open(QIODevice::ReadOnly))
        return {};
    const QByteArray v = vendorHex.toLatin1().toLower().remove(0, 2); // "0x10ec" -> "10ec"
    const QByteArray d = deviceHex.toLatin1().toLower().remove(0, 2);
    QString vendorName;
    bool inVendor = false;
    while (!f.atEnd()) {
        const QByteArray line = f.readLine();
        if (line.startsWith('#') || line.trimmed().isEmpty())
            continue;
        if (line[0] != '\t') {
            if (inVendor)
                break;
            if (line.startsWith(v + "  ")) {
                inVendor = true;
                vendorName = QString::fromUtf8(line.mid(6)).trimmed();
            }
        } else if (inVendor && line.size() > 1 && line[1] != '\t' && line.mid(1).startsWith(d + "  ")) {
            QString dev = QString::fromUtf8(line.mid(7)).trimmed();
            const int br = dev.indexOf(QLatin1Char('['));   // "RTL8111/8168 PCI Express Gigabit Ethernet Controller"
            if (br > 0)
                dev = dev.left(br).trimmed();
            QString vend = vendorName.section(QLatin1Char(' '), 0, 0); // "Realtek"
            return vend + QLatin1Char(' ') + dev;
        }
    }
    return vendorName;
}

// unit part of a cgroup path: ".../app.slice/app-foo.scope" -> "app-foo.scope"
QString unitOf(const QString &cgroup)
{
    return cgroup.section(QLatin1Char('/'), -1);
}
}

Sampler::Sampler(QObject *parent)
    : QObject(parent)
{
    m_me = getuid();
}

Sampler::~Sampler() = default;

void Sampler::start(int intervalMs)
{
    m_clock.start();
    m_desktop.loadAndWatch();
    readCpuStatic();
    m_timer = new QTimer(this);
    m_timer->setTimerType(Qt::CoarseTimer);
    connect(m_timer, &QTimer::timeout, this, &Sampler::tick);
    emit started();
    tick();
    setInterval(intervalMs);
}

void Sampler::setInterval(int intervalMs)
{
    if (!m_timer)
        return;
    if (intervalMs <= 0)
        m_timer->stop();
    else
        m_timer->start(intervalMs);
}

void Sampler::sampleNow()
{
    tick();
}

QString Sampler::userName(uid_t uid)
{
    auto it = m_users.constFind(uid);
    if (it != m_users.cend())
        return *it;
    QString name = QString::number(uid);
    if (const passwd *pw = getpwuid(uid))
        name = QString::fromLocal8Bit(pw->pw_name);
    m_users.insert(uid, name);
    return name;
}

void Sampler::readCpuStatic()
{
    const QByteArray info = readFile(QStringLiteral("/proc/cpuinfo"), 1 << 20);
    QSet<QByteArray> sockets;
    QSet<QByteArray> cores;
    bool vmx = false;
    QByteArray physId;
    for (const QByteArray &line : info.split('\n')) {
        const qsizetype c = line.indexOf(':');
        if (c < 0)
            continue;
        const QByteArray k = line.left(c).trimmed(), v = line.mid(c + 1).trimmed();
        if (k == "model name" && m_cpuStatic.name.isEmpty())
            m_cpuStatic.name = QString::fromUtf8(v).simplified();
        else if (k == "physical id") {
            physId = v;
            sockets.insert(v);
        } else if (k == "core id")
            cores.insert(physId + ':' + v);
        else if (k == "processor")
            ++m_cpuStatic.logical;
        else if (k == "flags" && !vmx)
            vmx = v.contains(" vmx") || v.contains(" svm") || v.startsWith("vmx") || v.startsWith("svm");
    }
    m_cpuStatic.sockets = qMax(1, int(sockets.size()));
    m_cpuStatic.cores = cores.isEmpty() ? m_cpuStatic.logical : int(cores.size());
    m_ncpu = qMax(1, m_cpuStatic.logical);
    m_cpuStatic.virtualization = !vmx ? QStringLiteral("Not capable")
        : QFileInfo::exists(QStringLiteral("/dev/kvm")) ? QStringLiteral("Enabled") : QStringLiteral("Disabled");
    qint64 khz = readLine(QStringLiteral("/sys/devices/system/cpu/cpu0/cpufreq/base_frequency")).toLongLong();
    if (khz <= 0)
        khz = readLine(QStringLiteral("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq")).toLongLong();
    m_cpuStatic.baseGHz = khz / 1e6;

    // caches: add up each distinct cache once (a shared L3 is listed under every core)
    QSet<QString> seen;
    const QStringList cpus = QDir(QStringLiteral("/sys/devices/system/cpu")).entryList({QStringLiteral("cpu[0-9]*")}, QDir::Dirs);
    for (const QString &cpu : cpus) {
        const QString base = QStringLiteral("/sys/devices/system/cpu/%1/cache").arg(cpu);
        const QStringList idx = QDir(base).entryList({QStringLiteral("index*")}, QDir::Dirs);
        for (const QString &i : idx) {
            const QString p = base + QLatin1Char('/') + i + QLatin1Char('/');
            const int level = readLine(p + QStringLiteral("level")).toInt();
            const QString key = QStringLiteral("%1|%2|%3").arg(level).arg(readLine(p + QStringLiteral("type")), readLine(p + QStringLiteral("shared_cpu_list")));
            if (seen.contains(key))
                continue;
            seen.insert(key);
            QString size = readLine(p + QStringLiteral("size"));
            qint64 kb = size.left(size.size() - 1).toLongLong();
            if (size.endsWith(QLatin1Char('M')))
                kb *= 1024;
            if (level == 1)
                m_cpuStatic.l1Kb += kb;
            else if (level == 2)
                m_cpuStatic.l2Kb += kb;
            else if (level == 3)
                m_cpuStatic.l3Kb += kb;
        }
    }

    // installed RAM: memory blocks the kernel knows about (online + offline), unlike MemTotal which leaves out firmware and kernel reservations
    const qint64 block = readLine(QStringLiteral("/sys/devices/system/memory/block_size_bytes")).toLongLong(nullptr, 16);
    const int blocks = int(QDir(QStringLiteral("/sys/devices/system/memory")).entryList({QStringLiteral("memory*")}, QDir::Dirs).size());
    m_installedKb = block > 0 ? block / 1024 * blocks : 0;
}

void Sampler::tick()
{
    auto snap = std::make_shared<Snapshot>();
    Snapshot &s = *snap;
    const qint64 now = m_clock.elapsed();
    const double dt = m_lastMs < 0 ? 0 : (now - m_lastMs) / 1000.0;
    s.msec = now;
    s.interval = dt;
    ++m_tickNo;

    // ---- system CPU ----
    const StatSys st = parseProcStat(readFile(QStringLiteral("/proc/stat"), 256 * 1024));
    if (m_lastMs >= 0) {
        auto pct = [](const CpuTimes &a, const CpuTimes &b, bool kernel) {
            const double total = double(b.total()) - double(a.total());
            if (total <= 0)
                return 0.0;
            const double busy = kernel ? double(b.kernel()) - double(a.kernel()) : double(b.busy()) - double(a.busy());
            return qBound(0.0, busy * 100.0 / total, 100.0);
        };
        s.cpu = pct(m_lastStat.all, st.all, false);
        s.cpuKernel = pct(m_lastStat.all, st.all, true);
        for (int i = 0; i < st.cores.size(); ++i)
            s.cores.append(i < m_lastStat.cores.size() ? pct(m_lastStat.cores[i], st.cores[i], false) : 0.0);
    } else {
        for (int i = 0; i < st.cores.size(); ++i)
            s.cores.append(0.0);
    }
    m_lastStat = st;
    double khz = 0;
    int nf = 0;
    for (int i = 0; i < m_ncpu; ++i) {
        const qint64 f = readLine(QStringLiteral("/sys/devices/system/cpu/cpu%1/cpufreq/scaling_cur_freq").arg(i)).toLongLong();
        if (f > 0) {
            khz += double(f);
            ++nf;
        }
    }
    s.freqGHz = nf ? khz / nf / 1e6 : 0;
    s.uptimeSec = qint64(readLine(QStringLiteral("/proc/uptime")).section(QLatin1Char(' '), 0, 0).toDouble());
    s.handles = readLine(QStringLiteral("/proc/sys/fs/file-nr")).section(QLatin1Char('\t'), 0, 0).toInt();
    // ---- memory ----
    s.mem = parseMeminfo(readFile(QStringLiteral("/proc/meminfo")));
    s.installedKb = qMax(m_installedKb, s.mem.totalKb);
    const QStringList mm = readLine(QStringLiteral("/sys/block/zram0/mm_stat")).simplified().split(QLatin1Char(' '));
    if (mm.size() >= 3) {
        s.zramOrigKb = mm[0].toLongLong() / 1024;
        s.zramUsedKb = mm[2].toLongLong() / 1024;
    }
    // ---- processes ----
    const bool detailed = m_detailed.load();
    const QList<int> pids = listPids();
    const double hz = double(clockTicks());
    s.procs.reserve(pids.size());
    Proc kernel;
    kernel.kernel = true;
    kernel.pid = 2;
    kernel.comm = QStringLiteral("Linux kernel");
    kernel.user = QStringLiteral("root");
    kernel.state = 'S';
    int kthreads = 0;
    quint64 kernelDelta = 0;
    // smaps_rollup is the slow part (the kernel walks every page table), so it gets a time budget per tick and goes to
    // the processes whose reading is oldest; in between, the own-memory figure follows RssAnon/RssShmem changes from the
    // cheap status file.
    const qint64 budgetMs = qMax<qint64>(2, qint64((dt > 0 ? dt : 1.0) * 1000 * 0.003));
    QList<QPair<qint64, int>> rollupQueue; // (last reading, index in procs)

    for (int pid : pids) {
        ProcInfo pi;
        // off the table pages only stat is needed (process and thread counts, kernel CPU); status is the costly file
        if (!readProc(pid, pi, detailed ? ReadStatus : 0))
            continue;
        const quint64 k = (quint64(pid) << 40) ^ pi.startTicks;
        Memo &m = m_memo[k];
        const bool fresh = m.seen == 0;
        m.seen = m_tickNo;
        const quint64 delta = (!fresh && pi.cpuTicks >= m.lastTicks) ? pi.cpuTicks - m.lastTicks : 0;
        m.lastTicks = pi.cpuTicks;
        s.threads += qMax(1, pi.threads);
        if (pi.kernelThread) {
            ++kthreads;
            kernelDelta += delta;
            kernel.cpuTicks += pi.cpuTicks;
            continue;
        }
        const bool execd = !m.comm.isEmpty() && m.comm != pi.comm;
        // the cgroup is set at start (and once more when a launcher moves the process into its own scope): read it
        // for new processes, after an exec, and every 10 s, not on every tick
        if (m.cgroup.isEmpty() || execd || now - m.cgroupMs >= 10000) {
            m.cgroup = readCgroupOf(pid);
            m.cgroupMs = now;
        }
        pi.cgroup = m.cgroup;
        if (detailed) {
            const Io io = readIoOf(pid);
            pi.ioReadBytes = io.readBytes;
            pi.ioWriteBytes = io.writeBytes;
        }
        Proc p;
        p.pid = pid;
        p.ppid = pi.ppid;
        p.start = pi.startTicks;
        p.comm = pi.comm;
        p.uid = pi.uid;
        p.user = userName(pi.uid);
        p.state = pi.state;
        p.nice = pi.nice;
        p.policy = pi.policy;
        p.threads = pi.threads;
        p.cpuTicks = pi.cpuTicks;
        p.cpu = dt > 0 ? qBound(0.0, double(delta) * 100.0 / (dt * hz * m_ncpu), 100.0) : 0.0;
        p.rssKb = pi.rssKb;
        p.swapKb = pi.swapKb;
        p.hwmKb = pi.hwmKb;
        p.vmKb = pi.vmSizeKb;
        p.cgroup = pi.cgroup;
        p.unit = unitOf(pi.cgroup);
        p.ioRead = pi.ioReadBytes;
        p.ioWrite = pi.ioWriteBytes;
        if (dt > 0 && !fresh) {
            if (pi.ioReadBytes >= 0 && m.lastRead >= 0 && pi.ioReadBytes >= m.lastRead)
                p.readBps = double(pi.ioReadBytes - m.lastRead) / dt;
            if (pi.ioWriteBytes >= 0 && m.lastWrite >= 0 && pi.ioWriteBytes >= m.lastWrite)
                p.writeBps = double(pi.ioWriteBytes - m.lastWrite) / dt;
        }
        m.lastRead = pi.ioReadBytes;
        m.lastWrite = pi.ioWriteBytes;
        // read again after an exec (the kernel name changes then; a process seen between fork and exec has its parent's)
        if (fresh || !m.namesRead || execd || m.comm.isEmpty()) {
            m.namesRead = true;
            m.comm = pi.comm;
            m.exe = readExe(pid);
            m.cmdline = readCmdline(pid);
            m.name = pi.comm;
            // the kernel cuts names at 15 characters (at-spi-bus-laun): take the full one from the program file or argv[0]
            if (pi.comm.size() >= 15) {
                const QString fromExe = QFileInfo(m.exe).fileName();
                const QString fromArg = QFileInfo(m.cmdline.section(QLatin1Char(' '), 0, 0)).fileName();
                if (fromExe.startsWith(pi.comm))
                    m.name = fromExe;
                else if (fromArg.startsWith(pi.comm))
                    m.name = fromArg;
            }
        }
        p.exe = m.exe;
        p.cmdline = m.cmdline;
        p.comm = m.name;
        // own memory, see the comment above the loop
        if (m.unreadable || pi.uid != m_me) {
            p.privKb = pi.rssAnonKb + pi.rssShmemKb;
            p.privExact = false;
        } else {
            // read again only when the cheap counters moved (or the reading is 30 s old): with them unchanged the
            // private figure is almost surely unchanged too, and most processes sit idle
            const qint64 moved = qAbs(pi.rssAnonKb - m.anonAtRollup) + qAbs(pi.rssShmemKb - m.shmemAtRollup) + qAbs(pi.rssFileKb - m.fileAtRollup);
            if (m.rollupMs < 0 || moved >= 256 || now - m.rollupMs >= 30000)
                rollupQueue.append({m.rollupMs, int(s.procs.size())});
            if (m.privKb >= 0) {
                p.privKb = qMax<qint64>(0, m.privKb + (pi.rssAnonKb - m.anonAtRollup) + (pi.rssShmemKb - m.shmemAtRollup));
                p.pssKb = m.pssKb;
                p.privExact = true;
            } else {
                p.privKb = pi.rssAnonKb + pi.rssShmemKb;
            }
        }
        s.procs.append(p);
    }
    // oldest readings first (never read = -1 sorts first)
    std::sort(rollupQueue.begin(), rollupQueue.end(), [](const auto &a, const auto &b) { return a.first < b.first; });
    QElapsedTimer budget;
    budget.start();
    // one reading can overshoot (a big process takes several ms): the overshoot comes off the next ticks' budget
    const qint64 credit = budgetMs - m_rollupDebtMs;
    for (const auto &[when, idx] : rollupQueue) {
        if ((budget.elapsed() >= credit || !detailed) && when >= 0)
            break;
        Proc &p = s.procs[idx];
        Memo &m = m_memo[p.key()];
        const Rollup r = parseRollup(readFile(QStringLiteral("/proc/%1/smaps_rollup").arg(p.pid)));
        const QByteArray status = readFile(QStringLiteral("/proc/%1/status").arg(p.pid));
        if (r.privateKb < 0) {
            m.unreadable = true;
            continue;
        }
        m.privKb = r.privateKb;
        m.pssKb = r.pssKb;
        m.anonAtRollup = qMax<qint64>(0, statusKb(status, "RssAnon"));
        m.shmemAtRollup = qMax<qint64>(0, statusKb(status, "RssShmem"));
        m.fileAtRollup = qMax<qint64>(0, statusKb(status, "RssFile"));
        m.rollupMs = now;
        p.privKb = r.privateKb;
        p.pssKb = r.pssKb;
        p.privExact = true;
    }
    m_rollupDebtMs = qMax<qint64>(0, budget.elapsed() - credit);
    kernel.threads = kthreads;
    kernel.cpu = dt > 0 ? qBound(0.0, double(kernelDelta) * 100.0 / (dt * hz * m_ncpu), 100.0) : 0.0;
    s.procs.append(kernel);
    s.processes = int(s.procs.size());
    for (auto it = m_memo.begin(); it != m_memo.end();) {
        if (it->seen != m_tickNo)
            it = m_memo.erase(it);
        else
            ++it;
    }
    for (int i = 0; i < s.procs.size(); ++i)
        s.byPid.insert(s.procs[i].pid, i);
    // ---- network per process, GPU per process ----
    // listing TCP sockets makes the kernel walk its whole connection table, whatever the number of sockets: every 2nd
    // tick at speeds under 2 s (rates carried over in between), every 10th with no per-process column on screen (then
    // only App history uses it). Byte counters are totals, so only sockets that open and close in between are missed.
    const bool netTick = m_lastNetMs < 0 || (detailed ? (dt >= 1.5 || m_tickNo % 2 == 0) : m_tickNo % 10 == 0);
    if (m_net.available() && netTick) {
        const QHash<int, quint64> net = m_net.sample();
        const double netDt = m_lastNetMs < 0 ? 0 : (now - m_lastNetMs) / 1000.0;
        m_lastNetMs = now;
        m_netRates.clear();
        if (netDt > 0)
            for (auto it = net.cbegin(); it != net.cend(); ++it) {
                const int i = s.byPid.value(it.key(), -1);
                if (i >= 0) {
                    s.procs[i].netBps = double(it.value()) / netDt;
                    s.procs[i].netBytes = it.value();
                    m_netRates.insert(it.key(), s.procs[i].netBps);
                }
            }
    } else {
        for (auto it = m_netRates.cbegin(); it != m_netRates.cend(); ++it) {
            const int i = s.byPid.value(it.key(), -1);
            if (i >= 0)
                s.procs[i].netBps = it.value();
        }
    }
    // per-process GPU lists every 2nd tick at speeds under 2 s (carried over in between), never off the table pages
    const bool gpuProcs = detailed && (dt >= 1.5 || m_tickNo % 2 == 1);
    s.gpu = m_gpu.sample(gpuProcs);
    if (gpuProcs)
        m_gpuProcs = s.gpu.procs;
    else if (detailed)
        s.gpu.procs = m_gpuProcs;
    for (auto it = s.gpu.procs.cbegin(); it != s.gpu.procs.cend(); ++it) {
        const int i = s.byPid.value(it.key(), -1);
        if (i >= 0) {
            s.procs[i].gpu = it->smUtil;
            s.procs[i].gpuMem = it->memBytes;
        }
    }
    readDisks(s, dt);
    readNets(s, dt);
    m_desktop.reloadIfChanged();
    classify(s, hypr::clients());

    m_lastMs = now;
    emit snapshot(snap);
}

void Sampler::classify(Snapshot &s, const QList<HyprWindow> &wins)
{
    // 1. apps: every process belongs to the nearest ancestor (itself included) that owns a window
    QHash<int, QList<const HyprWindow *>> winsByPid;
    for (const HyprWindow &w : wins)
        winsByPid[w.pid].append(&w);
    QHash<int, int> owner; // pid -> window pid, 0 = none
    std::function<int(int, int)> ownerOf = [&](int pid, int depth) -> int {
        auto it = owner.constFind(pid);
        if (it != owner.cend())
            return *it;
        int result = 0;
        if (winsByPid.contains(pid))
            result = pid;
        else if (depth < 64) {
            const int i = s.byPid.value(pid, -1);
            if (i >= 0 && s.procs[i].ppid > 1 && !s.procs[i].kernel)
                result = ownerOf(s.procs[i].ppid, depth + 1);
        }
        owner.insert(pid, result);
        return result;
    };

    QHash<int, int> appGroup; // window pid -> group index
    QHash<QString, int> unitGroup;
    for (int i = 0; i < s.procs.size(); ++i) {
        Proc &p = s.procs[i];
        if (p.kernel) {
            Group g;
            g.key = QStringLiteral("kernel");
            g.name = p.comm;
            g.icon = QStringLiteral("computer");
            g.category = CatSystem;
            g.mainPid = p.pid;
            g.members.append(i);
            p.group = int(s.groups.size());
            s.groups.append(g);
            continue;
        }
        const int w = p.uid == m_me ? ownerOf(p.pid, 0) : 0;
        if (w) {
            auto it = appGroup.constFind(w);
            int gi;
            if (it == appGroup.cend()) {
                Group g;
                const auto &list = winsByPid.value(w);
                const HyprWindow *first = list.value(0);
                const int wi = s.byPid.value(w, -1);
                const DesktopEntry *de = m_desktop.forClass(first ? first->cls : QString());
                if (!de && wi >= 0)
                    de = m_desktop.forExe(QFileInfo(s.procs[wi].exe).fileName());
                g.key = QStringLiteral("app:%1").arg(de ? de->id : (first ? first->cls : QString::number(w)));
                g.name = de ? de->name : (first && !first->cls.isEmpty() ? first->cls : (wi >= 0 ? s.procs[wi].comm : QString()));
                g.icon = de && !de->icon.isEmpty() ? de->icon : (first ? first->cls.toLower() : QString());
                g.desktopId = de ? de->id : QString();
                g.category = CatApp;
                g.mainPid = w;
                for (const HyprWindow *hw : list) {
                    g.titles.append(hw->title);
                    g.addresses.append(hw->address);
                }
                gi = int(s.groups.size());
                s.groups.append(g);
                appGroup.insert(w, gi);
            } else {
                gi = *it;
            }
            p.group = gi;
            if (p.pid == w)
                s.groups[gi].members.prepend(i);
            else
                s.groups[gi].members.append(i);
            continue;
        }
        // 2. everything else is grouped by its systemd unit (scope or service)
        const bool mine = p.uid == m_me;
        const bool session = p.cgroup.contains(QLatin1String("/session.slice/")) || p.cgroup.endsWith(QLatin1String("/init.scope"));
        const int cat = (!mine || session) ? CatSystem : CatBackground;
        const QString key = QStringLiteral("%1:%2").arg(cat).arg(p.cgroup.isEmpty() ? QString::number(p.pid) : p.cgroup);
        auto it = unitGroup.constFind(key);
        int gi;
        if (it == unitGroup.cend()) {
            Group g;
            g.key = key;
            g.category = cat;
            gi = int(s.groups.size());
            s.groups.append(g);
            unitGroup.insert(key, gi);
        } else {
            gi = *it;
        }
        p.group = gi;
        s.groups[gi].members.append(i);
    }
    // names and main processes of unit groups: the member whose parent is outside the group (lowest pid if several)
    for (Group &g : s.groups) {
        if (g.category == CatApp || g.key == QLatin1String("kernel") || g.members.isEmpty())
            continue;
        int best = g.members.first();
        QSet<int> inGroup;
        for (int i : g.members)
            inGroup.insert(s.procs[i].pid);
        for (int i : g.members) {
            const Proc &p = s.procs[i];
            const bool root = !inGroup.contains(p.ppid);
            const Proc &b = s.procs[best];
            const bool bestRoot = !inGroup.contains(b.ppid);
            if ((root && !bestRoot) || (root == bestRoot && p.pid < b.pid))
                best = i;
        }
        g.members.removeOne(best);
        g.members.prepend(best);
        const Proc &mp = s.procs[best];
        g.mainPid = mp.pid;
        const DesktopEntry *de = m_desktop.forExe(QFileInfo(mp.exe).fileName());
        if (!de)
            de = m_desktop.forExe(mp.comm);
        g.name = de ? de->name : mp.comm;
        g.icon = de && !de->icon.isEmpty() ? de->icon : QString();
        g.desktopId = de ? de->id : QString();
    }
}

void Sampler::readDisks(Snapshot &s, double dt)
{
    const qint64 now = s.msec;
    if (m_diskStaticMs < 0 || now - m_diskStaticMs > 10000) {
        m_diskStaticMs = now;
        m_diskStatic.clear();
        QStringList devs = QDir(QStringLiteral("/sys/block")).entryList(QDir::Dirs | QDir::NoDotAndDotDot);
        devs.erase(std::remove_if(devs.begin(), devs.end(), [](const QString &d) {
            return d.startsWith(QLatin1String("loop")) || d.startsWith(QLatin1String("ram")) || d.startsWith(QLatin1String("zram"))
                || d.startsWith(QLatin1String("dm-")) || d.startsWith(QLatin1String("sr")) || d.startsWith(QLatin1String("fd"));
        }), devs.end());
        std::sort(devs.begin(), devs.end());
        // mounts: device -> mount points
        QHash<QString, QStringList> mounts;
        for (const QByteArray &line : readFile(QStringLiteral("/proc/self/mounts"), 1 << 20).split('\n')) {
            const QList<QByteArray> f = line.split(' ');
            if (f.size() < 2 || !f[0].startsWith("/dev/"))
                continue;
            QString dev = QFileInfo(QString::fromLocal8Bit(f[0])).canonicalFilePath().section(QLatin1Char('/'), -1);
            QString mp = QString::fromLocal8Bit(f[1]).replace(QLatin1String("\\040"), QLatin1String(" "));
            if (!mounts[dev].contains(mp))
                mounts[dev].append(mp);
        }
        QSet<QString> swaps;
        for (const QByteArray &line : readFile(QStringLiteral("/proc/swaps")).split('\n').mid(1))
            if (line.startsWith("/dev/"))
                swaps.insert(QFileInfo(QString::fromLocal8Bit(line.split(' ').first())).canonicalFilePath().section(QLatin1Char('/'), -1));
        int index = 0;
        for (const QString &d : devs) {
            DiskInfo di;
            di.dev = d;
            di.index = index++;
            const QString base = QStringLiteral("/sys/block/") + d;
            di.capacity = readLine(base + QStringLiteral("/size")).toULongLong() * 512;
            if (di.capacity == 0) {
                --index;
                continue;
            }
            di.model = readLine(base + QStringLiteral("/device/model")).simplified();
            const QString real = QFileInfo(base).canonicalFilePath();
            const bool rotational = readLine(base + QStringLiteral("/queue/rotational")) == QLatin1String("1");
            const QString bus = real.contains(QLatin1String("/usb")) ? QStringLiteral("USB")
                : d.startsWith(QLatin1String("nvme")) ? QStringLiteral("NVMe")
                : real.contains(QLatin1String("/ata")) ? QStringLiteral("SATA") : QString();
            di.type = (rotational ? QStringLiteral("HDD") : QStringLiteral("SSD")) + (bus.isEmpty() ? QString() : QStringLiteral(" (%1)").arg(bus));
            QStringList parts = QDir(base).entryList({d + QLatin1Char('*')}, QDir::Dirs);
            parts.prepend(d);
            QStringList mps;
            for (const QString &part : parts) {
                if (swaps.contains(part))
                    di.swap = true;
                const QStringList m = mounts.value(part);
                if (m.isEmpty())
                    continue;
                struct statvfs sv {};
                if (statvfs(QFile::encodeName(m.first()).constData(), &sv) == 0)
                    di.formatted += quint64(sv.f_blocks) * sv.f_frsize;
                for (const QString &mp : m) {
                    if (mp == QLatin1String("/"))
                        di.system = true;
                    // the short, meaningful ones first; skip btrfs helper mounts like /var/cache
                    if (!mp.startsWith(QLatin1String("/var")) && !mp.startsWith(QLatin1String("/srv")) && !mp.startsWith(QLatin1String("/boot")))
                        mps.append(mp);
                }
            }
            std::sort(mps.begin(), mps.end(), [](const QString &a, const QString &b) { return a.size() != b.size() ? a.size() < b.size() : a < b; });
            if (mps.size() > 3)
                mps = mps.mid(0, 3);
            di.mounts = mps.join(QLatin1Char(' '));
            m_diskStatic.append(di);
        }
    }
    const QList<DiskStat> stats = parseDiskstats(readFile(QStringLiteral("/proc/diskstats"), 256 * 1024));
    QHash<QString, DiskStat> byName;
    for (const DiskStat &d : stats)
        byName.insert(d.name, d);
    for (DiskInfo di : m_diskStatic) {
        const DiskStat cur = byName.value(di.dev);
        auto last = m_lastDisk.constFind(di.dev);
        if (last != m_lastDisk.cend() && dt > 0) {
            di.active = qBound(0.0, double(cur.ioMs - last->ioMs) / (dt * 10.0), 100.0);
            di.readBps = double(cur.readSectors - last->readSectors) * 512.0 / dt;
            di.writeBps = double(cur.writeSectors - last->writeSectors) * 512.0 / dt;
            const quint64 ops = (cur.reads - last->reads) + (cur.writes - last->writes);
            di.responseMs = ops ? double((cur.readMs - last->readMs) + (cur.writeMs - last->writeMs)) / double(ops) : 0;
        }
        m_lastDisk.insert(di.dev, cur);
        s.diskPercent = qMax(s.diskPercent, di.active);
        s.disks.append(di);
    }
}

void Sampler::readNets(Snapshot &s, double dt)
{
    const qint64 now = s.msec;
    const QList<NetDev> devs = parseNetDev(readFile(QStringLiteral("/proc/net/dev")));
    if (m_netStaticMs < 0 || now - m_netStaticMs > 10000) {
        m_netStaticMs = now;
        QHash<QString, NetInfo> old = m_netStatic;
        m_netStatic.clear();
        for (const NetDev &d : devs) {
            if (d.name == QLatin1String("lo"))
                continue;
            const QString base = QStringLiteral("/sys/class/net/") + d.name;
            const QString oper = readLine(base + QStringLiteral("/operstate"));
            if (oper == QLatin1String("down") || oper == QLatin1String("lowerlayerdown"))
                continue;
            NetInfo n = old.value(d.name);
            n.name = d.name;
            const bool hasDevice = QFileInfo::exists(base + QStringLiteral("/device"));
            if (QFileInfo::exists(base + QStringLiteral("/wireless")) || QFileInfo::exists(base + QStringLiteral("/phy80211")))
                n.kind = QStringLiteral("Wi-Fi");
            else if (hasDevice)
                n.kind = QStringLiteral("Ethernet");
            else if (d.name.startsWith(QLatin1String("tailscale")) || d.name.startsWith(QLatin1String("wg")) || d.name.startsWith(QLatin1String("tun")))
                n.kind = QStringLiteral("VPN");
            else
                n.kind = QStringLiteral("Virtual");
            if (n.kind == QLatin1String("Virtual") && d.rxBytes + d.txBytes == 0)
                continue;
            if (n.adapter.isEmpty()) {
                if (hasDevice)
                    n.adapter = pciName(readLine(base + QStringLiteral("/device/vendor")), readLine(base + QStringLiteral("/device/device")));
                if (n.adapter.isEmpty())
                    n.adapter = d.name;
            }
            n.speedMbps = readLine(base + QStringLiteral("/speed")).toLongLong();
            n.ipv4.clear();
            n.ipv6.clear();
            m_netStatic.insert(d.name, n);
        }
        ifaddrs *ifa = nullptr;
        if (getifaddrs(&ifa) == 0) {
            for (ifaddrs *i = ifa; i; i = i->ifa_next) {
                if (!i->ifa_addr)
                    continue;
                auto it = m_netStatic.find(QString::fromLatin1(i->ifa_name));
                if (it == m_netStatic.end())
                    continue;
                char buf[INET6_ADDRSTRLEN] = {};
                if (i->ifa_addr->sa_family == AF_INET) {
                    inet_ntop(AF_INET, &reinterpret_cast<sockaddr_in *>(i->ifa_addr)->sin_addr, buf, sizeof buf);
                    it->ipv4.append(QString::fromLatin1(buf));
                } else if (i->ifa_addr->sa_family == AF_INET6) {
                    inet_ntop(AF_INET6, &reinterpret_cast<sockaddr_in6 *>(i->ifa_addr)->sin6_addr, buf, sizeof buf);
                    it->ipv6.append(QString::fromLatin1(buf));
                }
            }
            freeifaddrs(ifa);
        }
    }
    double totalBps = 0, totalLink = 0;
    QList<NetInfo> list;
    for (const NetDev &d : devs) {
        auto st = m_netStatic.constFind(d.name);
        if (st == m_netStatic.cend())
            continue;
        NetInfo n = *st;
        auto last = m_lastNet.constFind(d.name);
        if (last != m_lastNet.cend() && dt > 0) {
            n.rxBps = d.rxBytes >= last->rxBytes ? double(d.rxBytes - last->rxBytes) / dt : 0;
            n.txBps = d.txBytes >= last->txBytes ? double(d.txBytes - last->txBytes) / dt : 0;
        }
        m_lastNet.insert(d.name, d);
        if (n.kind == QLatin1String("Ethernet") || n.kind == QLatin1String("Wi-Fi")) {
            totalBps += n.rxBps + n.txBps;
            if (n.speedMbps > 0)
                totalLink += double(n.speedMbps) * 1e6 / 8;
        }
        list.append(n);
    }
    // physical adapters first (Ethernet, Wi-Fi), then VPN, then virtual; Task Manager lists them in that spirit
    auto rank = [](const NetInfo &n) { return n.kind == QLatin1String("Ethernet") ? 0 : n.kind == QLatin1String("Wi-Fi") ? 1 : n.kind == QLatin1String("VPN") ? 2 : 3; };
    std::stable_sort(list.begin(), list.end(), [&](const NetInfo &a, const NetInfo &b) { return rank(a) < rank(b); });
    s.nets = list;
    s.netPercent = totalLink > 0 ? qBound(0.0, totalBps * 100.0 / totalLink, 100.0) : 0;
}
