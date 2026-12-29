#pragma once

#include <atomic>

// The sampling thread: reads /proc, /sys, NVML, sock_diag and Hyprland once per interval, turns counters into rates,
// sorts processes into apps / background / system, and hands the GUI one immutable Snapshot.

#include "apps.h"
#include "gpu.h"
#include "netproc.h"
#include "procreader.h"

#include <QElapsedTimer>
#include <QHash>
#include <QObject>
#include <QStringList>
#include <QTimer>
#include <memory>

struct Proc {
    int pid = 0, ppid = 0;
    quint64 start = 0;           // start time in ticks; (pid, start) names one process for good
    QString comm, user, exe, cmdline, cgroup, unit;
    uid_t uid = 0;
    char state = '?';
    int nice = 0, policy = 0, threads = 0;
    quint64 cpuTicks = 0;
    double cpu = 0;              // percent of all cores together (Task Manager's convention)
    qint64 privKb = 0;           // own memory: Private_Clean + Private_Dirty (estimated between readings, see sampler.cpp)
    bool privExact = false;      // false: the process could not be read (another user's), privKb = RssAnon + RssShmem
    qint64 pssKb = -1, rssKb = 0, swapKb = 0, hwmKb = 0, vmKb = 0;
    double readBps = 0, writeBps = 0;
    qint64 ioRead = -1, ioWrite = -1;
    double netBps = 0;           // TCP only
    quint64 netBytes = 0; // TCP bytes counted in this snapshot (raw, for App history)
    int gpu = 0;                 // percent (3D/compute engine)
    quint64 gpuMem = 0;          // bytes
    int group = -1;
    bool kernel = false;         // the "Linux kernel" row: all kernel threads added together
    quint64 key() const { return (quint64(pid) << 40) ^ start; }
};

enum Category { CatApp = 0, CatBackground = 1, CatSystem = 2 };

struct Group {
    QString key, name, icon, desktopId;
    int category = CatBackground;
    int mainPid = 0;
    QList<int> members;          // indices into Snapshot::procs, main process first
    QStringList titles, addresses; // windows (apps only)
};

struct DiskInfo {
    QString dev, model, mounts, type;
    int index = 0;
    quint64 capacity = 0, formatted = 0;
    bool system = false, swap = false;
    double active = 0, readBps = 0, writeBps = 0, responseMs = 0;
};

struct NetInfo {
    QString name, kind, adapter;
    double rxBps = 0, txBps = 0;  // bytes per second
    qint64 speedMbps = -1;
    QStringList ipv4, ipv6;
};

struct CpuStatic {
    QString name, virtualization;
    double baseGHz = 0;
    int sockets = 1, cores = 0, logical = 0;
    qint64 l1Kb = 0, l2Kb = 0, l3Kb = 0;
};

struct Snapshot {
    qint64 msec = 0;
    double interval = 1;
    QList<Proc> procs;
    QHash<int, int> byPid;
    QList<Group> groups;
    double cpu = 0, cpuKernel = 0, freqGHz = 0;
    QList<double> cores;
    int processes = 0, threads = 0, handles = 0;
    qint64 uptimeSec = 0;
    procfs::MemInfo mem;
    qint64 installedKb = 0, zramUsedKb = 0, zramOrigKb = 0;
    QList<DiskInfo> disks;
    QList<NetInfo> nets;
    GpuSample gpu;
    double diskPercent = 0, netPercent = 0;
};
using SnapshotPtr = std::shared_ptr<const Snapshot>;

class Sampler : public QObject
{
    Q_OBJECT
public:
    explicit Sampler(QObject *parent = nullptr);
    ~Sampler() override;
    // filled once at start, read-only afterwards (safe to read from the GUI thread after started())
    const CpuStatic &cpuInfo() const { return m_cpuStatic; }
    const GpuStatic &gpuInfo() const { return m_gpu.info(); }
    bool gpuAvailable() const { return m_gpu.available(); }
    bool netAvailable() const { return m_net.available(); }

public slots:
    void start(int intervalMs);
    void setInterval(int intervalMs); // 0 = paused
    void sampleNow();
    // false while no page shows per-process columns: only /proc/PID/stat per process, no smaps_rollup, io or per-process
    // GPU readings, per-process TCP every 10th tick (for App history)
    void setDetailed(bool detailed) { m_detailed.store(detailed); }

signals:
    void started();
    void snapshot(SnapshotPtr snap);

private:
    std::atomic<bool> m_detailed {true};
    qint64 m_lastNetMs = -1;
    qint64 m_rollupDebtMs = 0;
    QHash<int, GpuProc> m_gpuProcs; // per-process GPU figures from the last full GPU reading
    QHash<int, double> m_netRates; // pid -> TCP bytes/s from the last socket listing
    struct Memo {
        qint64 privKb = -1, pssKb = -1, anonAtRollup = 0, shmemAtRollup = 0, fileAtRollup = 0;
        qint64 rollupMs = -1;     // when smaps_rollup was last read (-1 never)
        bool unreadable = false;
        QString exe, cmdline, name, comm, cgroup;
        qint64 cgroupMs = -1;
        bool namesRead = false;  // exe/cmdline read once per process (another user's exe can't be read; don't retry every tick)
        quint64 lastTicks = 0;
        qint64 lastRead = -1, lastWrite = -1;
        quint64 seen = 0;
    };
    void readCpuStatic();
    void tick();
    void classify(Snapshot &s, const QList<HyprWindow> &wins);
    void readDisks(Snapshot &s, double dt);
    void readNets(Snapshot &s, double dt);
    QString userName(uid_t uid);

    QTimer *m_timer = nullptr;
    QElapsedTimer m_clock;
    qint64 m_lastMs = -1;
    quint64 m_tickNo = 0;
    procfs::StatSys m_lastStat;
    QHash<quint64, Memo> m_memo;
    QHash<uid_t, QString> m_users;
    QHash<QString, procfs::DiskStat> m_lastDisk;
    QHash<QString, procfs::NetDev> m_lastNet;
    QList<DiskInfo> m_diskStatic;
    qint64 m_diskStaticMs = -1;
    QHash<QString, NetInfo> m_netStatic;
    qint64 m_netStaticMs = -1;
    CpuStatic m_cpuStatic;
    qint64 m_installedKb = 0;
    DesktopEntries m_desktop;
    Gpu m_gpu;
    NetProc m_net;
    uid_t m_me = 0;
    int m_ncpu = 1;
};
