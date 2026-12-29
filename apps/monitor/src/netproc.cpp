#include "netproc.h"

#include "procreader.h"

#include <QDir>
#include <QSet>
#include <dirent.h>
#include <cstdio>
#include <QFile>
#include <cerrno>
#include <cstring>
#include <linux/inet_diag.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <linux/sock_diag.h>
#include <linux/tcp.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

NetProc::NetProc()
{
    m_fd = ::socket(AF_NETLINK, SOCK_DGRAM | SOCK_CLOEXEC, NETLINK_SOCK_DIAG);
}

NetProc::~NetProc()
{
    if (m_fd >= 0)
        ::close(m_fd);
}

bool NetProc::dump(int family, QHash<quint64, quint64> &out)
{
    struct {
        nlmsghdr nlh;
        inet_diag_req_v2 req;
    } msg {};
    msg.nlh.nlmsg_len = sizeof msg;
    msg.nlh.nlmsg_type = SOCK_DIAG_BY_FAMILY;
    msg.nlh.nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP;
    msg.req.sdiag_family = quint8(family);
    msg.req.sdiag_protocol = IPPROTO_TCP;
    msg.req.idiag_states = ~0u;
    msg.req.idiag_ext = 1 << (INET_DIAG_INFO - 1);
    sockaddr_nl sa {};
    sa.nl_family = AF_NETLINK;
    if (::sendto(m_fd, &msg, sizeof msg, 0, reinterpret_cast<sockaddr *>(&sa), sizeof sa) < 0)
        return false;

    alignas(nlmsghdr) char buf[32768];
    while (true) {
        ssize_t len = ::recv(m_fd, buf, sizeof buf, 0);
        if (len < 0 && errno == EINTR)
            continue;
        if (len <= 0)
            return false;
        for (auto *h = reinterpret_cast<nlmsghdr *>(buf); NLMSG_OK(h, len); h = NLMSG_NEXT(h, len)) {
            if (h->nlmsg_type == NLMSG_DONE)
                return true;
            if (h->nlmsg_type == NLMSG_ERROR)
                return false;
            auto *d = static_cast<inet_diag_msg *>(NLMSG_DATA(h));
            if (d->idiag_inode == 0)
                continue;
            int attrLen = int(h->nlmsg_len) - int(NLMSG_LENGTH(sizeof *d));
            for (auto *a = reinterpret_cast<rtattr *>(d + 1); RTA_OK(a, attrLen); a = RTA_NEXT(a, attrLen)) {
                if (a->rta_type != INET_DIAG_INFO)
                    continue;
                tcp_info ti {};
                std::memcpy(&ti, RTA_DATA(a), qMin<size_t>(RTA_PAYLOAD(a), sizeof ti));
                out[d->idiag_inode] = ti.tcpi_bytes_acked + ti.tcpi_bytes_received;
            }
        }
    }
}

void NetProc::rescanFds(const QSet<int> *only)
{
    if (!only)
        m_owner.clear();
    char target[64];
    char path[96];
    const QList<int> pids = only ? QList<int>(only->cbegin(), only->cend()) : procfs::listPids();
    for (int pid : pids) {
        std::snprintf(path, sizeof path, "/proc/%d/fd", pid);
        DIR *d = ::opendir(path); // other users' processes fail here at once
        if (!d)
            continue;
        const int base = int(std::strlen(path));
        while (dirent *e = ::readdir(d)) {
            if (e->d_name[0] == '.')
                continue;
            std::snprintf(path + base, sizeof path - size_t(base), "/%s", e->d_name);
            const ssize_t n = ::readlink(path, target, sizeof target - 1);
            if (n <= 9 || std::strncmp(target, "socket:[", 8) != 0)
                continue;
            target[n] = 0;
            const quint64 inode = std::strtoull(target + 8, nullptr, 10);
            if (inode)
                m_owner.insert(inode, pid);
        }
        path[base] = 0;
        ::closedir(d);
    }
    if (!only) {
        const QList<int> all = procfs::listPids();
        m_scannedPids = QSet<int>(all.cbegin(), all.cend());
    }
}

QHash<int, quint64> NetProc::sample()
{
    QHash<int, quint64> perPid;
    if (m_fd < 0)
        return perPid;
    QHash<quint64, quint64> now;
    dump(AF_INET, now);
    dump(AF_INET6, now);
    ++m_tick;

    bool needScan = false;
    for (auto it = now.cbegin(); it != now.cend(); ++it) {
        auto s = m_socks.find(it.key());
        quint64 delta = 0;
        if (s != m_socks.end()) {
            delta = it.value() >= s->bytes ? it.value() - s->bytes : 0;
            s->bytes = it.value();
            s->seenTick = m_tick;
        } else {
            // a socket opened since the last look: what it moved so far happened within this interval (not on the very first call)
            if (m_tick > 1)
                delta = it.value();
            m_socks.insert(it.key(), {it.value(), m_tick});
        }
        if (!delta)
            continue;
        const int pid = m_owner.value(it.key(), 0);
        if (pid) {
            perPid[pid] += delta;
        } else if (!m_unowned.contains(it.key())) {
            m_pending[it.key()] += delta;
            needScan = needScan || !m_tried.contains(it.key());
        }
    }
    // Finding a socket's owner means reading fd links (a full pass over every process is costly), so it is done only
    // for sockets that moved data and were never placed. First a quick pass over the processes that already own
    // sockets plus processes started since the last full pass (new sockets nearly always come from those); a full pass
    // at most every 30 ticks. Bytes wait in m_pending until their owner is known.
    const bool fullDue = !m_pending.isEmpty() && (m_lastFull == 0 || m_tick - m_lastFull >= 30);
    if (needScan || fullDue) {
        if (needScan) {
            QSet<int> likely(m_owner.cbegin(), m_owner.cend());
            for (int pid : procfs::listPids())
                if (!m_scannedPids.contains(pid))
                    likely.insert(pid);
            rescanFds(&likely);
            for (auto it = m_pending.cbegin(); it != m_pending.cend(); ++it)
                m_tried.insert(it.key()); // a quick pass didn't place these: only a full pass will
        }
        bool full = false;
        for (auto it = m_pending.cbegin(); it != m_pending.cend() && !full; ++it)
            full = !m_owner.contains(it.key());
        full = full && (m_lastFull == 0 || m_tick - m_lastFull >= 30);
        if (full) {
            rescanFds(nullptr);
            m_lastFull = m_tick;
        }
        for (auto it = m_pending.begin(); it != m_pending.end();) {
            const int pid = m_owner.value(it.key(), 0);
            if (pid) {
                perPid[pid] += it.value();
                m_tried.remove(it.key());
                it = m_pending.erase(it);
            } else if (full) {
                m_unowned.insert(it.key()); // another user's socket: never readable, don't scan for it again
                m_tried.remove(it.key());
                it = m_pending.erase(it);
            } else {
                ++it;
            }
        }
    }
    for (auto it = m_socks.begin(); it != m_socks.end();) {
        if (it->seenTick != m_tick) {
            m_unowned.remove(it.key());
            m_pending.remove(it.key());
            m_owner.remove(it.key());
            m_tried.remove(it.key());
            it = m_socks.erase(it);
        } else {
            ++it;
        }
    }
    return perPid;
}
