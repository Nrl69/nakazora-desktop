#include "perfdata.h"

#include "format.h"

#include <QSysInfo>

namespace {
constexpr int kKeep = 241; // enough for 60 s at the fastest speed (0.5 s) plus one

// empty when the graphics card doesn't tell (-1): the window then leaves the line out
QString percentText(int value)
{
    return value >= 0 ? fmt::percent(value) : QString();
}

QString wattsText(const GpuSample &gpu)
{
    if (gpu.powerW < 0)
        return {};
    const QString now = QStringLiteral("%1 W").arg(qRound(gpu.powerW));
    return gpu.powerLimitW > 0 ? QStringLiteral("%1 / %2 W").arg(now).arg(qRound(gpu.powerLimitW)) : now;
}
}

PerfData::PerfData(Sampler *sampler, QObject *parent)
    : QObject(parent), m_sampler(sampler)
{
}

void PerfData::setIntervalMs(int ms)
{
    const int pts = ms > 0 ? qMax(2, 60000 / ms + 1) : m_points;
    if (pts != m_points) {
        m_points = pts;
        emit pointsChanged();
    }
}

QList<qreal> PerfData::push(const QString &key, qreal v)
{
    QList<qreal> &h = m_hist[key];
    h.append(v);
    if (h.size() > kKeep)
        h.remove(0, h.size() - kKeep);
    return h;
}

void PerfData::setSnapshot(const SnapshotPtr &snap)
{
    const Snapshot &s = *snap;
    const CpuStatic &cs = m_sampler->cpuInfo();

    // ---- CPU ----
    QVariantMap c;
    c[QStringLiteral("name")] = cs.name;
    c[QStringLiteral("utilization")] = s.cpu;
    c[QStringLiteral("utilizationText")] = fmt::percent(s.cpu);
    c[QStringLiteral("speedText")] = QStringLiteral("%1 GHz").arg(QString::number(s.freqGHz, 'f', 2));
    c[QStringLiteral("baseSpeedText")] = QStringLiteral("%1 GHz").arg(QString::number(cs.baseGHz, 'f', 2));
    c[QStringLiteral("processes")] = s.processes;
    c[QStringLiteral("threads")] = s.threads;
    c[QStringLiteral("handles")] = s.handles;
    c[QStringLiteral("uptime")] = fmt::duration(s.uptimeSec);
    c[QStringLiteral("sockets")] = cs.sockets;
    c[QStringLiteral("cores")] = cs.cores;
    c[QStringLiteral("logical")] = cs.logical;
    c[QStringLiteral("virtualization")] = cs.virtualization;
    c[QStringLiteral("l1")] = fmt::kb(cs.l1Kb);
    c[QStringLiteral("l2")] = fmt::kb(cs.l2Kb);
    c[QStringLiteral("l3")] = fmt::kb(cs.l3Kb);
    c[QStringLiteral("history")] = QVariant::fromValue(push(QStringLiteral("cpu"), s.cpu));
    c[QStringLiteral("kernelHistory")] = QVariant::fromValue(push(QStringLiteral("cpuKernel"), s.cpuKernel));
    QVariantList cores;
    for (int i = 0; i < s.cores.size(); ++i)
        cores.append(QVariant::fromValue(push(QStringLiteral("core%1").arg(i), s.cores[i])));
    c[QStringLiteral("coreHistories")] = cores;
    m_cpu = c;

    // ---- memory ----
    const procfs::MemInfo &m = s.mem;
    const qint64 cacheKb = qMax<qint64>(0, m.buffersKb + m.cachedKb + m.sReclaimableKb - m.shmemKb);
    const qint64 modifiedKb = m.dirtyKb + m.writebackKb;
    const qint64 standbyKb = qMax<qint64>(0, cacheKb - modifiedKb);
    const qint64 inUseKb = qMax<qint64>(0, m.totalKb - m.availableKb);
    const qint64 compUsedKb = qMax<qint64>(0, m.totalKb - m.freeKb - cacheKb);
    QVariantMap mm;
    mm[QStringLiteral("totalText")] = QStringLiteral("%1 GB").arg(fmt::one(s.installedKb / 1048576.0));
    mm[QStringLiteral("usableText")] = fmt::kb(m.totalKb);
    mm[QStringLiteral("inUse")] = inUseKb;
    mm[QStringLiteral("total")] = m.totalKb;
    mm[QStringLiteral("percent")] = m.totalKb ? inUseKb * 100.0 / m.totalKb : 0;
    mm[QStringLiteral("inUseText")] = fmt::kb(inUseKb);
    mm[QStringLiteral("compressedText")] = fmt::kb(s.zramUsedKb);
    mm[QStringLiteral("compressedOrigText")] = fmt::kb(s.zramOrigKb);
    mm[QStringLiteral("availableText")] = fmt::kb(m.availableKb);
    mm[QStringLiteral("committedText")] = fmt::gbPair(m.committedKb, m.commitLimitKb);
    mm[QStringLiteral("cachedText")] = fmt::kb(cacheKb);
    mm[QStringLiteral("kernelReclaimText")] = fmt::kb(m.sReclaimableKb);
    mm[QStringLiteral("kernelUsedText")] = fmt::kb(m.sUnreclaimKb + m.kernelStackKb + m.pageTablesKb);
    mm[QStringLiteral("swapText")] = fmt::gbPair(m.swapTotalKb - m.swapFreeKb, m.swapTotalKb);
    mm[QStringLiteral("hardwareReservedText")] = fmt::kb(qMax<qint64>(0, s.installedKb - m.totalKb));
    mm[QStringLiteral("history")] = QVariant::fromValue(push(QStringLiteral("mem"), m.totalKb ? inUseKb * 100.0 / m.totalKb : 0));
    // composition bar: fractions of usable memory
    const double t = m.totalKb > 0 ? double(m.totalKb) : 1;
    mm[QStringLiteral("compInUse")] = compUsedKb / t;
    mm[QStringLiteral("compModified")] = modifiedKb / t;
    mm[QStringLiteral("compStandby")] = standbyKb / t;
    mm[QStringLiteral("compFree")] = m.freeKb / t;
    mm[QStringLiteral("compInUseText")] = fmt::kb(compUsedKb);
    mm[QStringLiteral("compModifiedText")] = fmt::kb(modifiedKb);
    mm[QStringLiteral("compStandbyText")] = fmt::kb(standbyKb);
    mm[QStringLiteral("compFreeText")] = fmt::kb(m.freeKb);
    m_memory = mm;

    // ---- disks ----
    QVariantList dl;
    for (const DiskInfo &d : s.disks) {
        QVariantMap dm;
        dm[QStringLiteral("index")] = d.index;
        dm[QStringLiteral("dev")] = d.dev;
        dm[QStringLiteral("title")] = d.mounts.isEmpty() ? QStringLiteral("Disk %1").arg(d.index) : QStringLiteral("Disk %1 (%2)").arg(d.index).arg(d.mounts);
        dm[QStringLiteral("model")] = d.model.isEmpty() ? d.dev : d.model;
        dm[QStringLiteral("type")] = d.type;
        dm[QStringLiteral("active")] = d.active;
        dm[QStringLiteral("activeText")] = fmt::percent(d.active);
        dm[QStringLiteral("readText")] = fmt::rate(d.readBps);
        dm[QStringLiteral("writeText")] = fmt::rate(d.writeBps);
        dm[QStringLiteral("responseText")] = QStringLiteral("%1 ms").arg(fmt::one(d.responseMs));
        dm[QStringLiteral("capacityText")] = fmt::bytes(double(d.capacity));
        dm[QStringLiteral("formattedText")] = d.formatted ? fmt::bytes(double(d.formatted)) : QString();
        dm[QStringLiteral("system")] = d.system ? QStringLiteral("Yes") : QStringLiteral("No");
        dm[QStringLiteral("pageFile")] = d.swap ? QStringLiteral("Yes") : QStringLiteral("No");
        dm[QStringLiteral("history")] = QVariant::fromValue(push(QStringLiteral("disk:%1:a").arg(d.dev), d.active));
        dm[QStringLiteral("readHistory")] = QVariant::fromValue(push(QStringLiteral("disk:%1:r").arg(d.dev), d.readBps / 1024.0));
        dm[QStringLiteral("writeHistory")] = QVariant::fromValue(push(QStringLiteral("disk:%1:w").arg(d.dev), d.writeBps / 1024.0));
        dl.append(dm);
    }
    m_disks = dl;

    // ---- network adapters ----
    QVariantList nl;
    for (const NetInfo &n : s.nets) {
        QVariantMap nm;
        nm[QStringLiteral("name")] = n.name;
        nm[QStringLiteral("kind")] = n.kind;
        nm[QStringLiteral("adapter")] = n.adapter;
        nm[QStringLiteral("sendText")] = fmt::bits(n.txBps);
        nm[QStringLiteral("receiveText")] = fmt::bits(n.rxBps);
        nm[QStringLiteral("ipv4")] = n.ipv4.join(QStringLiteral(", "));
        nm[QStringLiteral("ipv6")] = n.ipv6.value(0);
        nm[QStringLiteral("speedText")] = n.speedMbps > 0 ? (n.speedMbps >= 1000 ? QStringLiteral("%1 Gbps").arg(n.speedMbps / 1000.0) : QStringLiteral("%1 Mbps").arg(n.speedMbps)) : QString();
        nm[QStringLiteral("dnsName")] = QSysInfo::machineHostName();
        // kilobits per second for the graph
        nm[QStringLiteral("rxHistory")] = QVariant::fromValue(push(QStringLiteral("net:%1:r").arg(n.name), n.rxBps * 8 / 1000.0));
        nm[QStringLiteral("txHistory")] = QVariant::fromValue(push(QStringLiteral("net:%1:t").arg(n.name), n.txBps * 8 / 1000.0));
        nl.append(nm);
    }
    m_nets = nl;

    // ---- GPU ----
    QVariantMap g;
    const GpuStatic &gs = m_sampler->gpuInfo();
    g[QStringLiteral("available")] = s.gpu.ok;
    if (s.gpu.ok) {
        g[QStringLiteral("name")] = gs.name;
        g[QStringLiteral("driver")] = gs.driver;
        g[QStringLiteral("cuda")] = gs.cudaVersion;
        g[QStringLiteral("location")] = gs.pciLocation;
        g[QStringLiteral("utilization")] = s.gpu.util;
        g[QStringLiteral("utilizationText")] = fmt::percent(s.gpu.util);
        g[QStringLiteral("memText")] = fmt::gbPair(qint64(s.gpu.memUsed / 1024), qint64(s.gpu.memTotal / 1024));
        g[QStringLiteral("memUsedText")] = fmt::bytes(double(s.gpu.memUsed));
        g[QStringLiteral("memTotalText")] = fmt::bytes(double(s.gpu.memTotal));
        g[QStringLiteral("temperature")] = s.gpu.temperature >= 0 ? QStringLiteral("%1 °C").arg(s.gpu.temperature) : QString();
        g[QStringLiteral("power")] = wattsText(s.gpu);
        g[QStringLiteral("clock")] = s.gpu.clockMHz >= 0 ? QStringLiteral("%1 MHz").arg(s.gpu.clockMHz) : QString();
        g[QStringLiteral("memClock")] = s.gpu.memClockMHz >= 0 ? QStringLiteral("%1 MHz").arg(s.gpu.memClockMHz) : QString();
        g[QStringLiteral("fan")] = s.gpu.fanPercent >= 0 ? QStringLiteral("%1%").arg(s.gpu.fanPercent) : QString();
        g[QStringLiteral("history")] = QVariant::fromValue(push(QStringLiteral("gpu"), s.gpu.util));
        g[QStringLiteral("encHistory")] = QVariant::fromValue(push(QStringLiteral("gpu:enc"), s.gpu.encUtil));
        g[QStringLiteral("decHistory")] = QVariant::fromValue(push(QStringLiteral("gpu:dec"), s.gpu.decUtil));
        g[QStringLiteral("memCtlHistory")] = QVariant::fromValue(push(QStringLiteral("gpu:mc"), s.gpu.memUtil));
        g[QStringLiteral("memHistory")] = QVariant::fromValue(push(QStringLiteral("gpu:mem"), s.gpu.memTotal ? s.gpu.memUsed * 100.0 / s.gpu.memTotal : 0));
        g[QStringLiteral("encText")] = percentText(s.gpu.encUtil);
        g[QStringLiteral("decText")] = percentText(s.gpu.decUtil);
        g[QStringLiteral("memCtlText")] = percentText(s.gpu.memUtil);
    }
    m_gpu = g;

    // ---- header row of the Processes page ----
    QVariantMap h;
    h[QStringLiteral("cpu")] = fmt::percent(s.cpu);
    h[QStringLiteral("mem")] = fmt::percent(m.totalKb ? inUseKb * 100.0 / m.totalKb : 0);
    h[QStringLiteral("disk")] = fmt::percent(s.diskPercent);
    h[QStringLiteral("net")] = fmt::percent(s.netPercent);
    h[QStringLiteral("gpu")] = s.gpu.ok ? fmt::percent(s.gpu.util) : QString();
    h[QStringLiteral("gpuMem")] = s.gpu.ok && s.gpu.memTotal ? fmt::percent(s.gpu.memUsed * 100.0 / s.gpu.memTotal) : QString();
    h[QStringLiteral("cpuValue")] = s.cpu;
    h[QStringLiteral("memValue")] = m.totalKb ? inUseKb * 100.0 / m.totalKb : 0;
    m_header = h;

    emit headerChanged();
    if (m_active)
        emit updated();
}

void PerfData::setActive(bool active)
{
    if (active == m_active)
        return;
    m_active = active;
    if (m_active)
        emit updated();
}

QString PerfData::summaryText(const QString &page, int index) const
{
    QStringList out;
    auto line = [&](const QString &k, const QVariant &v) { out.append(QStringLiteral("\t%1\t%2").arg(k, v.toString())); };
    if (page == QLatin1String("cpu")) {
        out.append(QStringLiteral("CPU"));
        out.append(QStringLiteral("\t") + m_cpu.value(QStringLiteral("name")).toString());
        line(QStringLiteral("Utilization"), m_cpu.value(QStringLiteral("utilizationText")));
        line(QStringLiteral("Speed"), m_cpu.value(QStringLiteral("speedText")));
        line(QStringLiteral("Base speed"), m_cpu.value(QStringLiteral("baseSpeedText")));
        line(QStringLiteral("Sockets"), m_cpu.value(QStringLiteral("sockets")));
        line(QStringLiteral("Cores"), m_cpu.value(QStringLiteral("cores")));
        line(QStringLiteral("Logical processors"), m_cpu.value(QStringLiteral("logical")));
        line(QStringLiteral("Virtualization"), m_cpu.value(QStringLiteral("virtualization")));
        line(QStringLiteral("L1 cache"), m_cpu.value(QStringLiteral("l1")));
        line(QStringLiteral("L2 cache"), m_cpu.value(QStringLiteral("l2")));
        line(QStringLiteral("L3 cache"), m_cpu.value(QStringLiteral("l3")));
        line(QStringLiteral("Processes"), m_cpu.value(QStringLiteral("processes")));
        line(QStringLiteral("Threads"), m_cpu.value(QStringLiteral("threads")));
        line(QStringLiteral("Handles"), m_cpu.value(QStringLiteral("handles")));
        line(QStringLiteral("Up time"), m_cpu.value(QStringLiteral("uptime")));
    } else if (page == QLatin1String("memory")) {
        out.append(QStringLiteral("Memory"));
        out.append(QStringLiteral("\t") + m_memory.value(QStringLiteral("totalText")).toString());
        line(QStringLiteral("In use (Compressed)"), m_memory.value(QStringLiteral("inUseText")).toString() + QStringLiteral(" (") + m_memory.value(QStringLiteral("compressedText")).toString() + QLatin1Char(')'));
        line(QStringLiteral("Available"), m_memory.value(QStringLiteral("availableText")));
        line(QStringLiteral("Committed"), m_memory.value(QStringLiteral("committedText")));
        line(QStringLiteral("Cached"), m_memory.value(QStringLiteral("cachedText")));
        line(QStringLiteral("Swap"), m_memory.value(QStringLiteral("swapText")));
        line(QStringLiteral("Hardware reserved"), m_memory.value(QStringLiteral("hardwareReservedText")));
    } else if (page == QLatin1String("disk") && index < m_disks.size()) {
        const QVariantMap d = m_disks[index].toMap();
        out.append(d.value(QStringLiteral("title")).toString());
        out.append(QStringLiteral("\t") + d.value(QStringLiteral("model")).toString());
        line(QStringLiteral("Capacity"), d.value(QStringLiteral("capacityText")));
        line(QStringLiteral("Formatted"), d.value(QStringLiteral("formattedText")));
        line(QStringLiteral("System disk"), d.value(QStringLiteral("system")));
        line(QStringLiteral("Page file"), d.value(QStringLiteral("pageFile")));
        line(QStringLiteral("Type"), d.value(QStringLiteral("type")));
        line(QStringLiteral("Active time"), d.value(QStringLiteral("activeText")));
        line(QStringLiteral("Average response time"), d.value(QStringLiteral("responseText")));
        line(QStringLiteral("Read speed"), d.value(QStringLiteral("readText")));
        line(QStringLiteral("Write speed"), d.value(QStringLiteral("writeText")));
    } else if (page == QLatin1String("net") && index < m_nets.size()) {
        const QVariantMap n = m_nets[index].toMap();
        out.append(n.value(QStringLiteral("kind")).toString());
        out.append(QStringLiteral("\t") + n.value(QStringLiteral("adapter")).toString());
        line(QStringLiteral("Adapter name"), n.value(QStringLiteral("name")));
        line(QStringLiteral("DNS name"), n.value(QStringLiteral("dnsName")));
        line(QStringLiteral("Connection type"), n.value(QStringLiteral("kind")));
        line(QStringLiteral("IPv4 address"), n.value(QStringLiteral("ipv4")));
        line(QStringLiteral("IPv6 address"), n.value(QStringLiteral("ipv6")));
        line(QStringLiteral("Send"), n.value(QStringLiteral("sendText")));
        line(QStringLiteral("Receive"), n.value(QStringLiteral("receiveText")));
    } else if (page == QLatin1String("gpu")) {
        out.append(QStringLiteral("GPU 0"));
        out.append(QStringLiteral("\t") + m_gpu.value(QStringLiteral("name")).toString());
        line(QStringLiteral("Driver version"), m_gpu.value(QStringLiteral("driver")));
        line(QStringLiteral("Physical location"), m_gpu.value(QStringLiteral("location")));
        line(QStringLiteral("Utilization"), m_gpu.value(QStringLiteral("utilizationText")));
        line(QStringLiteral("Dedicated GPU memory"), m_gpu.value(QStringLiteral("memText")));
        line(QStringLiteral("GPU Temperature"), m_gpu.value(QStringLiteral("temperature")));
    }
    return out.join(QLatin1Char('\n'));
}
