#pragma once

// Everything read from /proc and /sys. Parsing is split from file reading so the tests can feed fixed text.

#include <QByteArray>
#include <QList>
#include <QString>
#include <QStringList>
#include <sys/types.h>

namespace procfs {

constexpr qint64 Unknown = -1;

struct ProcInfo {
    int pid = 0;
    int ppid = 0;
    QString comm;          // /proc/PID/comm (15 chars at most)
    char state = '?';      // R S D T Z I ...
    quint64 cpuTicks = 0;  // utime + stime
    quint64 startTicks = 0; // start time since boot, in clock ticks: together with the pid it names one process
    int nice = 0;
    int policy = 0;        // scheduling policy (0 normal, 1 FIFO, 2 RR, 3 batch, 5 idle)
    int threads = 0;
    bool kernelThread = false;
    uid_t uid = 0;
    // from status (always readable)
    qint64 rssKb = 0, rssAnonKb = 0, rssFileKb = 0, rssShmemKb = 0, swapKb = 0, hwmKb = 0, vmSizeKb = 0;
    // from smaps_rollup (only for processes we may read; Unknown otherwise)
    qint64 privateKb = Unknown, pssKb = Unknown;
    // from io (only own processes; Unknown otherwise)
    qint64 ioReadBytes = Unknown, ioWriteBytes = Unknown;
    QString cgroup;        // the v2 path, e.g. /user.slice/user-1000.slice/user@1000.service/app.slice/app-x.scope
};

struct StatFields {
    bool ok = false;
    int ppid = 0;
    char state = '?';
    quint64 utime = 0, stime = 0, startTicks = 0;
    int nice = 0, threads = 0, policy = 0;
    unsigned flags = 0;
    QString comm;
};

// /proc/PID/stat: the name sits in parentheses and may itself contain spaces and ')', so fields are counted from the last ')'
StatFields parseStat(const QByteArray &text);
// "Key:   123 kB" lines; returns -1 when the key is missing
qint64 statusKb(const QByteArray &status, const char *key);
uid_t statusUid(const QByteArray &status);
// smaps_rollup: fills privateKb (Private_Clean + Private_Dirty), pssKb, and rss/swap for cross checks
struct Rollup { qint64 rssKb = Unknown, pssKb = Unknown, privateKb = Unknown, swapKb = Unknown; };
Rollup parseRollup(const QByteArray &text);
struct Io { qint64 readBytes = Unknown, writeBytes = Unknown; };
Io parseIo(const QByteArray &text);
QString parseCgroup(const QByteArray &text);

QByteArray readFile(const QString &path, qint64 max = 64 * 1024);
QList<int> listPids();
// one process; false when it went away while reading
// stat always; the rest on request (each file is one more open/read per process per tick)
enum ReadFlag { ReadRollup = 1, ReadIo = 2, ReadCgroup = 4, ReadStatus = 8 };
bool readProc(int pid, ProcInfo &out, int flags);
QString readCgroupOf(int pid);
Io readIoOf(int pid);
QString readCmdline(int pid);
QString readExe(int pid);

// ---- system wide ----
struct CpuTimes {
    quint64 user = 0, nice = 0, system = 0, idle = 0, iowait = 0, irq = 0, softirq = 0, steal = 0;
    quint64 busy() const { return user + nice + system + irq + softirq + steal; }
    quint64 kernel() const { return system + irq + softirq; }
    quint64 total() const { return busy() + idle + iowait; }
};
struct StatSys {
    CpuTimes all;
    QList<CpuTimes> cores;
    quint64 contextSwitches = 0;
    quint64 bootTime = 0;
    int running = 0;
};
StatSys parseProcStat(const QByteArray &text);

struct MemInfo {
    qint64 totalKb = 0, freeKb = 0, availableKb = 0, buffersKb = 0, cachedKb = 0, swapCachedKb = 0,
           dirtyKb = 0, writebackKb = 0, sReclaimableKb = 0, sUnreclaimKb = 0, kernelStackKb = 0, pageTablesKb = 0,
           shmemKb = 0, swapTotalKb = 0, swapFreeKb = 0, committedKb = 0, commitLimitKb = 0;
};
MemInfo parseMeminfo(const QByteArray &text);

struct DiskStat { QString name; quint64 reads = 0, readSectors = 0, readMs = 0, writes = 0, writeSectors = 0, writeMs = 0, ioMs = 0; };
QList<DiskStat> parseDiskstats(const QByteArray &text);

struct NetDev { QString name; quint64 rxBytes = 0, txBytes = 0; };
QList<NetDev> parseNetDev(const QByteArray &text);

long clockTicks();
long pageKb();

} // namespace procfs
