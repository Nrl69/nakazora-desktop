#pragma once

// Network bytes per process, TCP only. Linux keeps no per-process byte counters a normal user can read; the closest is
// each TCP socket's own counters (tcp_info bytes_received / bytes_acked), which sock_diag hands out without privileges.
// Sockets are matched to processes through /proc/PID/fd (only our own processes are readable). UDP has no counters,
// so QUIC/HTTP3, games and voice calls are not seen: the column is labelled "Network (TCP)" for that reason.

#include <QHash>
#include <QSet>

class NetProc
{
public:
    NetProc();
    ~NetProc();
    // bytes moved (sent + received) per pid since the previous call
    QHash<int, quint64> sample();
    bool available() const { return m_fd >= 0; }

private:
    struct Sock { quint64 bytes = 0; quint64 seenTick = 0; };
    bool dump(int family, QHash<quint64, quint64> &out);
    void rescanFds(const QSet<int> *only);
    int m_fd = -1;
    quint64 m_tick = 0;
    QHash<quint64, Sock> m_socks;     // inode -> last byte count
    QHash<quint64, int> m_owner;      // inode -> pid
    QHash<quint64, quint64> m_pending; // inode -> bytes moved while its owner wasn't known yet
    QSet<quint64> m_unowned;          // inodes a scan couldn't place (other users' processes)
    QSet<quint64> m_tried;            // pending inodes a quick pass already looked for
    QSet<int> m_scannedPids;          // pids that existed at the last full pass
    quint64 m_lastFull = 0;
};
