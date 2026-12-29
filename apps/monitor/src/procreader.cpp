#include "procreader.h"

#include <QDir>
#include <QFile>
#include <cerrno>
#include <cstdlib>
#include <fcntl.h>
#include <unistd.h>

namespace procfs {

namespace {
constexpr unsigned PF_KTHREAD = 0x00200000;

// skips leading spaces, reads an unsigned number, moves p past it
quint64 takeU(const char *&p, const char *end)
{
    while (p < end && (*p == ' ' || *p == '\t'))
        ++p;
    quint64 v = 0;
    while (p < end && *p >= '0' && *p <= '9')
        v = v * 10 + quint64(*p++ - '0');
    return v;
}
qint64 takeS(const char *&p, const char *end)
{
    while (p < end && (*p == ' ' || *p == '\t'))
        ++p;
    bool neg = false;
    if (p < end && *p == '-') {
        neg = true;
        ++p;
    }
    const qint64 v = qint64(takeU(p, end));
    return neg ? -v : v;
}
void skipField(const char *&p, const char *end)
{
    while (p < end && *p == ' ')
        ++p;
    while (p < end && *p != ' ')
        ++p;
}
// value of "Key:" in a key/value file, or -1
qint64 keyValue(const QByteArray &text, const char *key)
{
    const QByteArray k = QByteArray(key) + ':';
    qsizetype i = 0;
    while (true) {
        i = text.indexOf(k, i);
        if (i < 0)
            return -1;
        if (i == 0 || text[i - 1] == '\n')
            break;
        i += k.size();
    }
    const char *p = text.constData() + i + k.size();
    const char *end = text.constData() + text.size();
    return qint64(takeU(p, end));
}
}

StatFields parseStat(const QByteArray &text)
{
    StatFields s;
    const qsizetype open = text.indexOf('(');
    const qsizetype close = text.lastIndexOf(')');
    if (open < 0 || close < open)
        return s;
    s.comm = QString::fromUtf8(text.mid(open + 1, close - open - 1));
    const char *p = text.constData() + close + 1;
    const char *end = text.constData() + text.size();
    while (p < end && *p == ' ')
        ++p;
    if (p >= end)
        return s;
    s.state = *p++;                    // 3 state
    s.ppid = int(takeS(p, end));       // 4 ppid
    for (int f = 5; f <= 8; ++f)       // pgrp session tty_nr tpgid
        skipField(p, end);
    s.flags = unsigned(takeU(p, end)); // 9 flags
    for (int f = 10; f <= 13; ++f)     // minflt cminflt majflt cmajflt
        skipField(p, end);
    s.utime = takeU(p, end);           // 14
    s.stime = takeU(p, end);           // 15
    takeS(p, end);                     // 16 cutime
    takeS(p, end);                     // 17 cstime
    takeS(p, end);                     // 18 priority
    s.nice = int(takeS(p, end));       // 19 nice
    s.threads = int(takeS(p, end));    // 20 num_threads
    takeS(p, end);                     // 21 itrealvalue
    s.startTicks = takeU(p, end);      // 22 starttime
    for (int f = 23; f <= 40; ++f)     // vsize .. rt_priority
        skipField(p, end);
    s.policy = int(takeU(p, end));     // 41 policy
    s.ok = true;
    return s;
}

qint64 statusKb(const QByteArray &status, const char *key)
{
    return keyValue(status, key);
}

uid_t statusUid(const QByteArray &status)
{
    const qint64 v = keyValue(status, "Uid"); // first value = real uid
    return v < 0 ? uid_t(-1) : uid_t(v);
}

Rollup parseRollup(const QByteArray &text)
{
    Rollup r;
    if (text.isEmpty())
        return r;
    r.rssKb = keyValue(text, "Rss");
    r.pssKb = keyValue(text, "Pss");
    const qint64 pc = keyValue(text, "Private_Clean"), pd = keyValue(text, "Private_Dirty");
    if (pc >= 0 && pd >= 0)
        r.privateKb = pc + pd;
    r.swapKb = keyValue(text, "Swap");
    return r;
}

Io parseIo(const QByteArray &text)
{
    Io io;
    if (text.isEmpty())
        return io;
    io.readBytes = keyValue(text, "read_bytes");
    io.writeBytes = keyValue(text, "write_bytes");
    return io;
}

QString parseCgroup(const QByteArray &text)
{
    // cgroup v2 only: a single "0::/path" line
    for (const QByteArray &line : text.split('\n'))
        if (line.startsWith("0::"))
            return QString::fromUtf8(line.mid(3));
    return {};
}

QByteArray readFile(const QString &path, qint64 max)
{
    // plain read(): QFile would stat the file and /proc files report size 0
    const QByteArray p = QFile::encodeName(path);
    const int fd = ::open(p.constData(), O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return {};
    QByteArray out;
    char buf[8192];
    while (out.size() < max) {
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

QList<int> listPids()
{
    QList<int> pids;
    const QStringList names = QDir(QStringLiteral("/proc")).entryList(QDir::Dirs | QDir::NoDotAndDotDot);
    pids.reserve(names.size());
    for (const QString &n : names) {
        bool ok = false;
        const int pid = n.toInt(&ok);
        if (ok)
            pids.append(pid);
    }
    return pids;
}

bool readProc(int pid, ProcInfo &out, int flags)
{
    const QString base = QStringLiteral("/proc/%1/").arg(pid);
    const StatFields st = parseStat(readFile(base + QStringLiteral("stat")));
    if (!st.ok)
        return false;
    out.pid = pid;
    out.ppid = st.ppid;
    out.comm = st.comm;
    out.state = st.state;
    out.cpuTicks = st.utime + st.stime;
    out.startTicks = st.startTicks;
    out.nice = st.nice;
    out.policy = st.policy;
    out.threads = st.threads;
    out.kernelThread = (st.flags & PF_KTHREAD) != 0;
    if (out.kernelThread)
        return true;
    if (!(flags & ReadStatus))
        return true;
    const QByteArray status = readFile(base + QStringLiteral("status"));
    if (status.isEmpty())
        return false;
    out.uid = statusUid(status);
    out.rssKb = qMax<qint64>(0, statusKb(status, "VmRSS"));
    out.rssAnonKb = qMax<qint64>(0, statusKb(status, "RssAnon"));
    out.rssFileKb = qMax<qint64>(0, statusKb(status, "RssFile"));
    out.rssShmemKb = qMax<qint64>(0, statusKb(status, "RssShmem"));
    out.swapKb = qMax<qint64>(0, statusKb(status, "VmSwap"));
    out.hwmKb = qMax<qint64>(0, statusKb(status, "VmHWM"));
    out.vmSizeKb = qMax<qint64>(0, statusKb(status, "VmSize"));
    if (flags & ReadRollup) {
        const Rollup r = parseRollup(readFile(base + QStringLiteral("smaps_rollup")));
        out.privateKb = r.privateKb;
        out.pssKb = r.pssKb;
    }
    if (flags & ReadIo) {
        const Io io = readIoOf(pid);
        out.ioReadBytes = io.readBytes;
        out.ioWriteBytes = io.writeBytes;
    }
    if (flags & ReadCgroup)
        out.cgroup = readCgroupOf(pid);
    return true;
}

QString readCgroupOf(int pid)
{
    return parseCgroup(readFile(QStringLiteral("/proc/%1/cgroup").arg(pid), 4096));
}

Io readIoOf(int pid)
{
    return parseIo(readFile(QStringLiteral("/proc/%1/io").arg(pid)));
}

QString readCmdline(int pid)
{
    QByteArray c = readFile(QStringLiteral("/proc/%1/cmdline").arg(pid), 16 * 1024);
    while (c.endsWith('\0'))
        c.chop(1);
    c.replace('\0', ' ');
    return QString::fromUtf8(c);
}

QString readExe(int pid)
{
    return QFile::symLinkTarget(QStringLiteral("/proc/%1/exe").arg(pid));
}

StatSys parseProcStat(const QByteArray &text)
{
    StatSys s;
    for (const QByteArray &line : text.split('\n')) {
        if (line.startsWith("cpu")) {
            const char *p = line.constData() + 3;
            const char *end = line.constData() + line.size();
            const bool all = p < end && *p == ' ';
            while (p < end && *p != ' ')
                ++p;
            CpuTimes t;
            t.user = takeU(p, end);
            t.nice = takeU(p, end);
            t.system = takeU(p, end);
            t.idle = takeU(p, end);
            t.iowait = takeU(p, end);
            t.irq = takeU(p, end);
            t.softirq = takeU(p, end);
            t.steal = takeU(p, end);
            if (all)
                s.all = t;
            else
                s.cores.append(t);
        } else if (line.startsWith("ctxt ")) {
            const char *p = line.constData() + 5;
            s.contextSwitches = takeU(p, line.constData() + line.size());
        } else if (line.startsWith("btime ")) {
            const char *p = line.constData() + 6;
            s.bootTime = takeU(p, line.constData() + line.size());
        } else if (line.startsWith("procs_running ")) {
            const char *p = line.constData() + 14;
            s.running = int(takeU(p, line.constData() + line.size()));
        }
    }
    return s;
}

MemInfo parseMeminfo(const QByteArray &t)
{
    MemInfo m;
    auto k = [&](const char *key) { return qMax<qint64>(0, keyValue(t, key)); };
    m.totalKb = k("MemTotal");
    m.freeKb = k("MemFree");
    m.availableKb = k("MemAvailable");
    m.buffersKb = k("Buffers");
    m.cachedKb = k("Cached");
    m.swapCachedKb = k("SwapCached");
    m.dirtyKb = k("Dirty");
    m.writebackKb = k("Writeback");
    m.sReclaimableKb = k("SReclaimable");
    m.sUnreclaimKb = k("SUnreclaim");
    m.kernelStackKb = k("KernelStack");
    m.pageTablesKb = k("PageTables");
    m.shmemKb = k("Shmem");
    m.swapTotalKb = k("SwapTotal");
    m.swapFreeKb = k("SwapFree");
    m.committedKb = k("Committed_AS");
    m.commitLimitKb = k("CommitLimit");
    return m;
}

QList<DiskStat> parseDiskstats(const QByteArray &text)
{
    QList<DiskStat> out;
    for (const QByteArray &line : text.split('\n')) {
        const QList<QByteArray> f = line.simplified().split(' ');
        if (f.size() < 14)
            continue;
        DiskStat d;
        d.name = QString::fromLatin1(f[2]);
        d.reads = f[3].toULongLong();
        d.readSectors = f[5].toULongLong();
        d.readMs = f[6].toULongLong();
        d.writes = f[7].toULongLong();
        d.writeSectors = f[9].toULongLong();
        d.writeMs = f[10].toULongLong();
        d.ioMs = f[12].toULongLong();
        out.append(d);
    }
    return out;
}

QList<NetDev> parseNetDev(const QByteArray &text)
{
    QList<NetDev> out;
    for (const QByteArray &line : text.split('\n')) {
        const qsizetype colon = line.indexOf(':');
        if (colon < 0)
            continue;
        const QList<QByteArray> f = line.mid(colon + 1).simplified().split(' ');
        if (f.size() < 9)
            continue;
        NetDev n;
        n.name = QString::fromLatin1(line.left(colon).trimmed());
        n.rxBytes = f[0].toULongLong();
        n.txBytes = f[8].toULongLong();
        out.append(n);
    }
    return out;
}

long clockTicks()
{
    static const long t = sysconf(_SC_CLK_TCK);
    return t > 0 ? t : 100;
}

long pageKb()
{
    static const long k = sysconf(_SC_PAGESIZE) / 1024;
    return k > 0 ? k : 4;
}

} // namespace procfs
