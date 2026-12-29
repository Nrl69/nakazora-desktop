#pragma once

// Number formatting in Task Manager's style. Sizes use 1024 steps like Windows (and like btop with base_10_sizes off),
// network speeds are bits per second in 1000 steps, again like Windows.

#include <QString>

namespace fmt {

inline QString one(double v)
{
    return QString::number(v, 'f', 1);
}

// "512 KB", "123.4 MB", "1.2 GB"
inline QString kb(qint64 kb)
{
    if (kb < 0)
        return QString();
    if (kb < 1024)
        return QStringLiteral("%1 KB").arg(kb);
    if (kb < 1024 * 1024)
        return QStringLiteral("%1 MB").arg(one(kb / 1024.0));
    return QStringLiteral("%1 GB").arg(one(kb / 1048576.0));
}

// memory column: always MB like Task Manager's Processes page
inline QString mb(qint64 kb)
{
    if (kb < 0)
        return QString();
    return QStringLiteral("%1 MB").arg(one(kb / 1024.0));
}

inline QString bytes(double b)
{
    return kb(qint64(b / 1024.0));
}

// disk column: "0.1 MB/s", 0 shows as "0 MB/s"
inline QString mbps(double bytesPerSec)
{
    if (bytesPerSec < 0.05 * 1048576)
        return bytesPerSec <= 0 ? QStringLiteral("0 MB/s") : QStringLiteral("0.1 MB/s");
    return QStringLiteral("%1 MB/s").arg(one(bytesPerSec / 1048576.0));
}

// network column: "0 Mbps", "0.1 Mbps", "12.3 Mbps"
inline QString netMbps(double bytesPerSec)
{
    const double mbit = bytesPerSec * 8 / 1e6;
    if (mbit < 0.05)
        return bytesPerSec <= 0 ? QStringLiteral("0 Mbps") : QStringLiteral("0.1 Mbps");
    return QStringLiteral("%1 Mbps").arg(one(mbit));
}

// performance page: "120 Kbps", "4.5 Mbps", "1.2 Gbps"
inline QString bits(double bytesPerSec)
{
    const double b = bytesPerSec * 8;
    if (b < 1000)
        return QStringLiteral("%1 Kbps").arg(b <= 0 ? QStringLiteral("0") : one(b / 1000));
    if (b < 1e6)
        return QStringLiteral("%1 Kbps").arg(QString::number(b / 1000, 'f', 0));
    if (b < 1e9)
        return QStringLiteral("%1 Mbps").arg(one(b / 1e6));
    return QStringLiteral("%1 Gbps").arg(one(b / 1e9));
}

// performance page disk speeds: "0 KB/s", "512 KB/s", "12.3 MB/s"
inline QString rate(double bytesPerSec)
{
    if (bytesPerSec < 1048576)
        return QStringLiteral("%1 KB/s").arg(QString::number(bytesPerSec / 1024, 'f', 0));
    if (bytesPerSec < 1073741824.0)
        return QStringLiteral("%1 MB/s").arg(one(bytesPerSec / 1048576.0));
    return QStringLiteral("%1 GB/s").arg(one(bytesPerSec / 1073741824.0));
}

// "12.3/37.5 GB": both in GB like Task Manager's Committed line
inline QString gbPair(qint64 usedKb, qint64 totalKb)
{
    return QStringLiteral("%1/%2 GB").arg(one(usedKb / 1048576.0), one(totalKb / 1048576.0));
}

inline QString percent(double p)
{
    return QStringLiteral("%1%").arg(QString::number(p, 'f', 0));
}

inline QString cpu(double p)
{
    return QStringLiteral("%1%").arg(QString::number(p, 'f', p >= 100 ? 0 : 1));
}

// "0:01:23", "12:34:56", "3:12:34:56" (days first when there are any)
inline QString duration(qint64 sec)
{
    const qint64 d = sec / 86400, h = (sec / 3600) % 24, m = (sec / 60) % 60, s = sec % 60;
    if (d > 0)
        return QStringLiteral("%1:%2:%3:%4").arg(d).arg(h, 2, 10, QLatin1Char('0')).arg(m, 2, 10, QLatin1Char('0')).arg(s, 2, 10, QLatin1Char('0'));
    return QStringLiteral("%1:%2:%3").arg(h).arg(m, 2, 10, QLatin1Char('0')).arg(s, 2, 10, QLatin1Char('0'));
}

// heat-map level 0 (faint) .. 5 (strongest) for each column, see Theme.qml for the colours
inline int heatCpu(double p) { return p >= 60 ? 5 : p >= 30 ? 4 : p >= 10 ? 3 : p >= 2 ? 2 : p > 0.05 ? 1 : 0; }
inline int heatMem(qint64 kb) { return kb >= 4096 * 1024 ? 5 : kb >= 1536 * 1024 ? 4 : kb >= 500 * 1024 ? 3 : kb >= 100 * 1024 ? 2 : kb > 0 ? 1 : 0; }
// GPU memory in bytes; most apps use tens to a few hundred MB, so the steps are sized for that
inline int heatGpuMem(quint64 b) { const double m = double(b) / 1048576.0; return m >= 2048 ? 5 : m >= 1024 ? 4 : m >= 300 ? 3 : m >= 50 ? 2 : m > 0 ? 1 : 0; }
inline int heatDisk(double bps) { return bps >= 50e6 ? 5 : bps >= 10e6 ? 4 : bps >= 1e6 ? 3 : bps >= 1e5 ? 2 : bps > 0 ? 1 : 0; }
inline int heatNet(double bps) { const double m = bps * 8 / 1e6; return m >= 100 ? 5 : m >= 10 ? 4 : m >= 1 ? 3 : m >= 0.1 ? 2 : m > 0 ? 1 : 0; }

} // namespace fmt
