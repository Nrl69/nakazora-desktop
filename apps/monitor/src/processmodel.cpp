#include "processmodel.h"

#include "format.h"

#include <QFileInfo>
#include <algorithm>
#include <sched.h>

namespace {
const char *categoryName(int c)
{
    switch (c) {
    case CatApp: return "Apps";
    case CatBackground: return "Background processes";
    default: return "System processes";
    }
}
QString statusOf(char state)
{
    switch (state) {
    case 'T':
    case 't': return QStringLiteral("Suspended");
    case 'Z': return QStringLiteral("Zombie");
    case 'D': return QStringLiteral("Waiting (disk)");
    default: return QStringLiteral("Running");
    }
}
QString priorityName(int nice, int policy)
{
    if (policy == SCHED_FIFO || policy == SCHED_RR)
        return QStringLiteral("Realtime");
    if (nice <= -10)
        return QStringLiteral("High");
    if (nice < 0)
        return QStringLiteral("Above normal");
    if (nice == 0)
        return QStringLiteral("Normal");
    if (nice < 19)
        return QStringLiteral("Below normal");
    return QStringLiteral("Low");
}
}

ProcessModel::ProcessModel(QObject *parent)
    : QAbstractListModel(parent)
{
}

int ProcessModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_rows.size());
}

QHash<int, QByteArray> ProcessModel::roleNames() const
{
    return {
        {KeyRole, "key"}, {KindRole, "kind"}, {DepthRole, "depth"}, {ExpandableRole, "expandable"}, {ExpandedRole, "expanded"},
        {NameRole, "name"}, {IconRole, "icon"}, {CountRole, "count"}, {PidRole, "pid"}, {StartRole, "start"},
        {StatusRole, "status"}, {SuspendedRole, "suspended"}, {EfficientRole, "efficient"}, {UserNameRole, "userName"},
        {TypeRole, "type"}, {ProcNameRole, "procName"}, {CmdlineRole, "cmdline"}, {ExeRole, "exe"},
        {DescriptionRole, "description"}, {CpuRole, "cpu"}, {CpuTextRole, "cpuText"}, {CpuHeatRole, "cpuHeat"},
        {MemRole, "mem"}, {MemTextRole, "memText"}, {MemHeatRole, "memHeat"}, {PssTextRole, "pssText"},
        {RssTextRole, "rssText"}, {SwapTextRole, "swapText"}, {CommitTextRole, "commitText"}, {PeakTextRole, "peakText"},
        {DiskTextRole, "diskText"}, {DiskHeatRole, "diskHeat"}, {NetTextRole, "netText"}, {NetHeatRole, "netHeat"},
        {GpuTextRole, "gpuText"}, {GpuHeatRole, "gpuHeat"}, {GpuMemTextRole, "gpuMemText"}, {GpuMemHeatRole, "gpuMemHeat"}, {ThreadsRole, "threads"},
        {PriorityRole, "priority"}, {PriorityTextRole, "priorityText"}, {NiceRole, "nice"}, {CpuTimeTextRole, "cpuTimeText"},
        {IoReadTextRole, "ioReadText"}, {IoWriteTextRole, "ioWriteText"}, {UnitRole, "unit"}, {AddressRole, "address"},
        {CategoryRole, "category"}, {SelectedRole, "selected"}, {ExactRole, "exact"},
    };
}

QVariant ProcessModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() >= m_rows.size())
        return {};
    const Row &r = m_rows[index.row()];
    const bool num = r.kind != HeaderRow;
    switch (role) {
    case KeyRole: return r.key;
    case KindRole: return r.kind;
    case DepthRole: return r.depth;
    case ExpandableRole: return r.expandable;
    case ExpandedRole: return r.kind == HeaderRow ? (!m_collapsedHeaders.contains(r.key) || !m_filter.isEmpty()) : m_expanded.contains(r.key);
    case NameRole: return r.name;
    case IconRole: return r.icon;
    case CountRole: return r.count;
    case PidRole: return r.pid;
    case StartRole: return r.start;
    case StatusRole: return r.status;
    case SuspendedRole: return r.suspended;
    case EfficientRole: return r.efficient;
    case UserNameRole: return r.user;
    case TypeRole: return r.type;
    case ProcNameRole: return r.procName;
    case CmdlineRole: return r.cmdline;
    case ExeRole: return r.exe;
    case DescriptionRole: return r.description;
    case CpuRole: return r.cpu;
    case CpuTextRole: return num ? fmt::cpu(r.cpu) : QString();
    case CpuHeatRole: return fmt::heatCpu(r.cpu);
    case MemRole: return r.memKb;
    case MemTextRole: return num ? fmt::mb(r.memKb) : QString();
    case MemHeatRole: return fmt::heatMem(r.memKb);
    case PssTextRole: return r.pssKb >= 0 ? fmt::mb(r.pssKb) : QString();
    case RssTextRole: return num ? fmt::mb(r.rssKb) : QString();
    case SwapTextRole: return num ? fmt::mb(r.swapKb) : QString();
    case CommitTextRole: return num ? fmt::mb(r.memKb + r.swapKb) : QString();
    case PeakTextRole: return num ? fmt::mb(r.peakKb) : QString();
    case DiskTextRole: return num ? (r.ioRead < 0 && r.kind == ProcRow ? QString() : fmt::mbps(r.disk)) : QString();
    case DiskHeatRole: return fmt::heatDisk(r.disk);
    case NetTextRole: return num ? fmt::netMbps(r.net) : QString();
    case NetHeatRole: return fmt::heatNet(r.net);
    case GpuTextRole: return num ? fmt::percent(r.gpu) : QString();
    case GpuHeatRole: return fmt::heatCpu(r.gpu);
    case GpuMemTextRole: return num ? fmt::mb(qint64(r.gpuMem / 1024)) : QString();
    case GpuMemHeatRole: return fmt::heatGpuMem(r.gpuMem);
    case ThreadsRole: return r.threads;
    case PriorityRole: return r.policy == SCHED_FIFO || r.policy == SCHED_RR ? 0 : r.nice <= -10 ? 1 : r.nice < 0 ? 2 : r.nice == 0 ? 3 : r.nice < 19 ? 4 : 5;
    case PriorityTextRole: return r.kind == ProcRow ? priorityName(r.nice, r.policy) : QString();
    case NiceRole: return r.nice;
    case CpuTimeTextRole: return num ? fmt::duration(qint64(r.cpuTicks / quint64(procfs::clockTicks()))) : QString();
    case IoReadTextRole: return r.ioRead >= 0 ? fmt::bytes(double(r.ioRead)) : QString();
    case IoWriteTextRole: return r.ioWrite >= 0 ? fmt::bytes(double(r.ioWrite)) : QString();
    case UnitRole: return r.unit;
    case AddressRole: return r.address;
    case CategoryRole: return r.category;
    case SelectedRole: return r.key == m_selectedKey;
    case ExactRole: return r.exact;
    }
    return {};
}

qint64 ProcessModel::memOf(const Proc &p) const
{
    if (m_memoryKind == QLatin1String("pss"))
        return p.pssKb >= 0 ? p.pssKb : p.privKb;
    if (m_memoryKind == QLatin1String("rss"))
        return p.rssKb;
    return p.privKb;
}

ProcessModel::Row ProcessModel::procRow(const Proc &p, int depth) const
{
    Row r;
    r.key = QStringLiteral("p:%1:%2").arg(p.pid).arg(p.start);
    r.kind = ProcRow;
    r.depth = depth;
    r.pid = p.pid;
    r.start = qint64(p.start);
    r.name = p.kernel ? QStringLiteral("Linux kernel (%1 threads)").arg(p.threads) : p.comm;
    r.procName = p.comm;
    r.status = statusOf(p.state);
    r.suspended = p.state == 'T' || p.state == 't';
    r.efficient = p.nice == 19;
    r.user = p.user;
    r.cmdline = p.cmdline;
    r.exe = p.exe;
    r.description = p.kernel ? QStringLiteral("Kernel threads") : (p.exe.isEmpty() ? p.comm : QFileInfo(p.exe).fileName());
    r.unit = p.unit;
    r.cpu = p.cpu;
    r.memKb = memOf(p);
    r.exact = p.privExact || m_memoryKind == QLatin1String("rss");
    r.pssKb = p.pssKb;
    r.rssKb = p.rssKb;
    r.swapKb = p.swapKb;
    r.peakKb = p.hwmKb;
    r.disk = p.readBps + p.writeBps;
    r.net = p.netBps;
    r.gpu = p.gpu;
    r.gpuMem = p.gpuMem;
    r.threads = p.threads;
    r.nice = p.nice;
    r.policy = p.policy;
    r.cpuTicks = p.cpuTicks;
    r.ioRead = p.ioRead;
    r.ioWrite = p.ioWrite;
    return r;
}

ProcessModel::Row ProcessModel::sumRow(const QList<int> &members) const
{
    Row r;
    r.ioRead = 0;
    r.ioWrite = 0;
    r.pssKb = 0;
    for (int i : members) {
        const Proc &p = m_snap->procs[i];
        r.cpu += p.cpu;
        r.memKb += memOf(p);
        if (p.pssKb >= 0)
            r.pssKb += p.pssKb;
        r.rssKb += p.rssKb;
        r.swapKb += p.swapKb;
        r.peakKb += p.hwmKb;
        r.disk += p.readBps + p.writeBps;
        r.net += p.netBps;
        r.gpu += p.gpu;
        r.gpuMem += p.gpuMem;
        r.threads += p.threads;
        r.cpuTicks += p.cpuTicks;
        r.ioRead += qMax<qint64>(0, p.ioRead);
        r.ioWrite += qMax<qint64>(0, p.ioWrite);
        if (p.state == 'T' || p.state == 't')
            r.suspended = true;
        if (p.nice == 19)
            r.efficient = true;
        if (!p.privExact)
            r.exact = false;
    }
    r.cpu = qMin(r.cpu, 100.0);
    r.gpu = qMin(r.gpu, 100);
    r.count = int(members.size());
    return r;
}

bool ProcessModel::matches(const Proc &p) const
{
    if (m_filter.isEmpty())
        return true;
    bool isNum = false;
    const int pid = m_filter.toInt(&isNum);
    if (isNum && p.pid == pid)
        return true;
    return p.comm.contains(m_filter, Qt::CaseInsensitive) || p.cmdline.contains(m_filter, Qt::CaseInsensitive)
        || p.user.compare(m_filter, Qt::CaseInsensitive) == 0;
}

void ProcessModel::sortRows(QList<Row> &rows) const
{
    const QString c = m_sortColumn;
    const bool desc = m_desc;
    auto cmp = [&](const Row &a, const Row &b) {
        int r = 0;
        auto num = [&](double x, double y) { r = x < y ? -1 : x > y ? 1 : 0; };
        if (c == QLatin1String("cpu")) num(a.cpu, b.cpu);
        else if (c == QLatin1String("mem")) num(double(a.memKb), double(b.memKb));
        else if (c == QLatin1String("disk")) num(a.disk, b.disk);
        else if (c == QLatin1String("net")) num(a.net, b.net);
        else if (c == QLatin1String("gpu")) num(a.gpu, b.gpu);
        else if (c == QLatin1String("gpuMem")) num(double(a.gpuMem), double(b.gpuMem));
        else if (c == QLatin1String("pid")) num(a.pid, b.pid);
        else if (c == QLatin1String("pss")) num(double(a.pssKb), double(b.pssKb));
        else if (c == QLatin1String("rss")) num(double(a.rssKb), double(b.rssKb));
        else if (c == QLatin1String("swap")) num(double(a.swapKb), double(b.swapKb));
        else if (c == QLatin1String("commit")) num(double(a.memKb + a.swapKb), double(b.memKb + b.swapKb));
        else if (c == QLatin1String("peak")) num(double(a.peakKb), double(b.peakKb));
        else if (c == QLatin1String("threads")) num(a.threads, b.threads);
        else if (c == QLatin1String("cpuTime")) num(double(a.cpuTicks), double(b.cpuTicks));
        else if (c == QLatin1String("priority")) num(a.nice, b.nice);
        else if (c == QLatin1String("ioRead")) num(double(a.ioRead), double(b.ioRead));
        else if (c == QLatin1String("ioWrite")) num(double(a.ioWrite), double(b.ioWrite));
        else if (c == QLatin1String("status")) r = a.status.compare(b.status, Qt::CaseInsensitive);
        else if (c == QLatin1String("user")) r = a.user.compare(b.user, Qt::CaseInsensitive);
        else if (c == QLatin1String("type")) num(a.category, b.category);
        else if (c == QLatin1String("procName")) r = a.procName.compare(b.procName, Qt::CaseInsensitive);
        else if (c == QLatin1String("cmdline")) r = a.cmdline.compare(b.cmdline, Qt::CaseInsensitive);
        else if (c == QLatin1String("description")) r = a.description.compare(b.description, Qt::CaseInsensitive);
        else if (c == QLatin1String("unit")) r = a.unit.compare(b.unit, Qt::CaseInsensitive);
        if (r == 0) {
            // ties (and the name column): by name, then pid, always ascending so equal rows never swap places
            const int n = a.name.compare(b.name, Qt::CaseInsensitive);
            if (c == QLatin1String("name"))
                return desc ? n > 0 : n < 0;
            if (n != 0)
                return n < 0;
            return a.pid < b.pid;
        }
        return desc ? r > 0 : r < 0;
    };
    std::stable_sort(rows.begin(), rows.end(), cmp);
}

void ProcessModel::rebuild()
{
    if (!m_snap)
        return;
    const Snapshot &s = *m_snap;
    QList<Row> next;
    next.reserve(s.procs.size() + 16);

    if (m_mode == Details) {
        QList<Row> rows;
        for (const Proc &p : s.procs)
            if (matches(p))
                rows.append(procRow(p, 0));
        sortRows(rows);
        next = rows;
    } else if (m_mode == Users) {
        QHash<uid_t, QList<int>> byUser;
        for (int i = 0; i < s.procs.size(); ++i)
            if (!s.procs[i].kernel)
                byUser[s.procs[i].uid].append(i);
        QList<Row> users;
        for (auto it = byUser.cbegin(); it != byUser.cend(); ++it) {
            Row u = sumRow(it.value());
            u.kind = UserRow;
            u.key = QStringLiteral("u:%1").arg(it.key());
            u.name = s.procs[it.value().first()].user;
            u.user = u.name;
            u.pid = int(it.key());
            u.expandable = true;
            u.icon = QStringLiteral("@person");
            u.status = QString();
            users.append(u);
        }
        sortRows(users);
        for (const Row &u : users) {
            next.append(u);
            if (!m_expanded.contains(u.key))
                continue;
            QList<Row> kids;
            for (int i : byUser.value(uid_t(u.pid)))
                if (matches(s.procs[i]))
                    kids.append(procRow(s.procs[i], 1));
            sortRows(kids);
            next.append(kids);
        }
    } else {
        // Processes: headers (when grouped by type) > groups > member processes
        QList<Row> groups[3];
        QHash<QString, QList<Row>> children;
        for (int gi = 0; gi < s.groups.size(); ++gi) {
            const Group &g = s.groups[gi];
            bool any = m_filter.isEmpty() || g.name.contains(m_filter, Qt::CaseInsensitive);
            if (!any)
                for (int i : g.members)
                    if (matches(s.procs[i])) {
                        any = true;
                        break;
                    }
            if (!any)
                continue;
            Row r = sumRow(g.members);
            const Proc &mp = s.procs[g.members.first()];
            r.kind = g.members.size() == 1 && g.category != CatApp ? ProcRow : GroupRow;
            r.key = QStringLiteral("g:") + g.key;
            r.category = g.category;
            r.name = g.name.isEmpty() ? mp.comm : g.name;
            if (mp.kernel)
                r.name = QStringLiteral("Linux kernel");
            r.icon = g.icon;
            r.pid = mp.pid;
            r.start = qint64(mp.start);
            r.user = mp.user;
            r.procName = mp.comm;
            r.exe = mp.exe;
            r.cmdline = mp.cmdline;
            r.unit = mp.unit;
            r.nice = mp.nice;
            r.policy = mp.policy;
            r.description = g.titles.value(0);
            r.address = g.addresses.value(0);
            r.status = statusOf(mp.state);
            if (g.category == CatApp)
                r.type = QStringLiteral("App");
            else if (g.category == CatBackground)
                r.type = QStringLiteral("Background process");
            else
                r.type = QStringLiteral("System process");
            r.expandable = g.members.size() > 1 || (g.category == CatApp && g.titles.size() > 0);
            if (mp.kernel) {
                r.count = mp.threads;
                r.expandable = false;
            }
            if (r.expandable && m_expanded.contains(r.key)) {
                QList<Row> kids;
                for (int i : g.members)
                    kids.append(procRow(s.procs[i], 1));
                sortRows(kids);
                // window titles of an app go first, like Task Manager lists an app's windows above its processes
                if (g.category == CatApp)
                    for (int w = 0; w < g.titles.size(); ++w) {
                        Row t;
                        t.kind = ProcRow;
                        t.key = QStringLiteral("w:") + g.addresses.value(w);
                        t.depth = 1;
                        t.name = g.titles[w].isEmpty() ? r.name : g.titles[w];
                        t.icon = QStringLiteral("@window");
                        t.address = g.addresses.value(w);
                        t.pid = r.pid;
                        t.start = r.start;
                        t.category = g.category;
                        t.ioRead = 0;
                        kids.prepend(t);
                    }
                children.insert(r.key, kids);
            }
            groups[m_groupByType ? g.category : 0].append(r);
        }
        for (int c = 0; c < 3; ++c) {
            if (groups[c].isEmpty())
                continue;
            sortRows(groups[c]);
            if (m_groupByType) {
                Row h;
                h.kind = HeaderRow;
                h.key = QStringLiteral("h:%1").arg(c);
                h.name = QString::fromLatin1(categoryName(c));
                h.count = int(groups[c].size());
                h.category = c;
                h.expandable = true;
                next.append(h);
                if (m_collapsedHeaders.contains(h.key) && m_filter.isEmpty()) // a search shows its matches in every section
                    continue;
            }
            for (const Row &r : groups[c]) {
                next.append(r);
                const auto kids = children.value(r.key);
                for (const Row &k : kids)
                    next.append(k);
            }
        }
    }
    apply(next);
}

// true when everything the table shows for the row would read the same (figures compared at their shown precision)
bool ProcessModel::sameOnScreen(const Row &a, const Row &b)
{
    auto tenth = [](double v) { return qRound64(v * 10); };
    return a.kind == b.kind && a.depth == b.depth && a.expandable == b.expandable && a.count == b.count && a.name == b.name
        && a.icon == b.icon && a.status == b.status && a.suspended == b.suspended && a.efficient == b.efficient
        && a.user == b.user && a.exact == b.exact && tenth(a.cpu) == tenth(b.cpu) && a.memKb / 102 == b.memKb / 102
        && a.pssKb / 102 == b.pssKb / 102 && a.rssKb / 102 == b.rssKb / 102 && a.swapKb / 102 == b.swapKb / 102
        && a.peakKb / 102 == b.peakKb / 102 && qRound64(a.disk / 104857.6) == qRound64(b.disk / 104857.6)
        && qRound64(a.net / 12500) == qRound64(b.net / 12500) && (a.disk > 0) == (b.disk > 0) && (a.net > 0) == (b.net > 0) && a.gpu == b.gpu && a.gpuMem >> 20 == b.gpuMem >> 20
        && a.threads == b.threads && a.nice == b.nice && a.policy == b.policy && a.cpuTicks / 100 == b.cpuTicks / 100
        && a.ioRead >> 20 == b.ioRead >> 20 && a.ioWrite >> 20 == b.ioWrite >> 20 && a.description == b.description
        && a.type == b.type && a.unit == b.unit;
}

void ProcessModel::apply(QList<Row> next)
{
    const int oldSel = selectedRow();
    QSet<QString> keys;
    keys.reserve(next.size());
    for (const Row &r : next)
        keys.insert(r.key);
    // 1. rows that are gone, in contiguous runs from the bottom
    for (int i = int(m_rows.size()) - 1; i >= 0; --i) {
        if (keys.contains(m_rows[i].key))
            continue;
        int first = i;
        while (first > 0 && !keys.contains(m_rows[first - 1].key))
            --first;
        beginRemoveRows({}, first, i);
        m_rows.remove(first, i - first + 1);
        endRemoveRows();
        i = first;
    }
    // 2. walk the new order: keep, move up, or insert
    QList<bool> changed(next.size(), false);
    for (int i = 0; i < next.size(); ++i) {
        if (i < m_rows.size() && m_rows[i].key == next[i].key) {
            changed[i] = !sameOnScreen(m_rows[i], next[i]);
            m_rows[i] = next[i];
            continue;
        }
        int j = -1;
        for (int k = i + 1; k < m_rows.size(); ++k)
            if (m_rows[k].key == next[i].key) {
                j = k;
                break;
            }
        if (j < 0) {
            beginInsertRows({}, i, i);
            m_rows.insert(i, next[i]);
            endInsertRows();
        } else {
            beginMoveRows({}, j, j, {}, i);
            m_rows.move(j, i);
            endMoveRows();
            changed[i] = !sameOnScreen(m_rows[i], next[i]);
            m_rows[i] = next[i];
        }
    }
    // only rows whose shown figures changed (idle processes mostly don't), in contiguous runs: every dataChanged makes
    // the view re-read all roles of those rows
    if (m_forceAll) {
        if (!m_rows.isEmpty())
            emit dataChanged(index(0), index(int(m_rows.size()) - 1));
        m_forceAll = false;
    } else {
        for (int i = 0; i < changed.size(); ++i) {
            if (!changed[i])
                continue;
            int last = i;
            while (last + 1 < changed.size() && changed[last + 1])
                ++last;
            emit dataChanged(index(i), index(last));
            i = last;
        }
    }
    if (!m_selectedKey.isEmpty() && selectedRow() < 0) {
        m_selectedKey.clear();
        emit selectedChanged();
    } else if (selectedRow() != oldSel || !m_selectedKey.isEmpty()) {
        emit selectedChanged();
    }
}

void ProcessModel::setSnapshot(const SnapshotPtr &snap)
{
    m_snap = snap;
    rebuild();
}

void ProcessModel::setMode(int m)
{
    if (m == m_mode)
        return;
    m_mode = m;
    emit modeChanged();
    m_forceAll = true;
    rebuild();
}

void ProcessModel::setSortColumn(const QString &c)
{
    if (c == m_sortColumn)
        return;
    m_sortColumn = c;
    emit sortChanged();
    m_forceAll = true;
    rebuild();
}

void ProcessModel::setSortDescending(bool d)
{
    if (d == m_desc)
        return;
    m_desc = d;
    emit sortChanged();
    m_forceAll = true;
    rebuild();
}

void ProcessModel::sortBy(const QString &column)
{
    // like Task Manager: a click on the sorted column flips it; a new column starts with the biggest values on top (names A-Z)
    if (column == m_sortColumn)
        m_desc = !m_desc;
    else {
        m_sortColumn = column;
        m_desc = !(column == QLatin1String("name") || column == QLatin1String("procName") || column == QLatin1String("user")
                   || column == QLatin1String("status") || column == QLatin1String("description") || column == QLatin1String("cmdline")
                   || column == QLatin1String("type") || column == QLatin1String("unit") || column == QLatin1String("pid"));
    }
    emit sortChanged();
    m_forceAll = true;
    rebuild();
}

void ProcessModel::setFilter(const QString &f)
{
    if (f == m_filter)
        return;
    m_filter = f.trimmed();
    emit filterChanged();
    m_forceAll = true;
    rebuild();
}

void ProcessModel::setGroupByType(bool g)
{
    if (g == m_groupByType)
        return;
    m_groupByType = g;
    emit groupByTypeChanged();
    m_forceAll = true;
    rebuild();
}

void ProcessModel::setMemoryKind(const QString &k)
{
    if (k == m_memoryKind)
        return;
    m_memoryKind = k;
    emit memoryKindChanged();
    m_forceAll = true;
    rebuild();
}

void ProcessModel::setSelectedKey(const QString &k)
{
    if (k == m_selectedKey)
        return;
    const int old = selectedRow();
    m_selectedKey = k;
    const int now = selectedRow();
    if (old >= 0)
        emit dataChanged(index(old), index(old), {SelectedRole});
    if (now >= 0)
        emit dataChanged(index(now), index(now), {SelectedRole});
    emit selectedChanged();
}

int ProcessModel::selectedRow() const
{
    if (m_selectedKey.isEmpty())
        return -1;
    for (int i = 0; i < m_rows.size(); ++i)
        if (m_rows[i].key == m_selectedKey)
            return i;
    return -1;
}

QVariantMap ProcessModel::rowMap(const Row &r) const
{
    QVariantMap m;
    m[QStringLiteral("key")] = r.key;
    m[QStringLiteral("kind")] = r.kind;
    m[QStringLiteral("name")] = r.name;
    m[QStringLiteral("pid")] = r.pid;
    m[QStringLiteral("start")] = r.start;
    m[QStringLiteral("exe")] = r.exe;
    m[QStringLiteral("cmdline")] = r.cmdline;
    m[QStringLiteral("procName")] = r.procName;
    m[QStringLiteral("user")] = r.user;
    m[QStringLiteral("address")] = r.address;
    m[QStringLiteral("category")] = r.category;
    m[QStringLiteral("efficient")] = r.efficient;
    m[QStringLiteral("nice")] = r.nice;
    m[QStringLiteral("policy")] = r.policy;
    m[QStringLiteral("count")] = r.count;
    m[QStringLiteral("unit")] = r.unit;
    m[QStringLiteral("memText")] = fmt::mb(r.memKb);
    m[QStringLiteral("rssText")] = fmt::mb(r.rssKb);
    m[QStringLiteral("pssText")] = r.pssKb >= 0 ? fmt::mb(r.pssKb) : QString();
    m[QStringLiteral("exact")] = r.exact;
    m[QStringLiteral("kernel")] = r.key == QLatin1String("g:kernel") || r.name.startsWith(QLatin1String("Linux kernel"));
    return m;
}

QVariantMap ProcessModel::selected() const
{
    const int r = selectedRow();
    return r < 0 ? QVariantMap() : rowMap(m_rows[r]);
}

void ProcessModel::toggleExpanded(const QString &key)
{
    if (key.startsWith(QLatin1String("h:"))) {
        if (!m_collapsedHeaders.remove(key))
            m_collapsedHeaders.insert(key);
    } else if (!m_expanded.remove(key)) {
        m_expanded.insert(key);
    }
    m_forceAll = true;
    rebuild();
}

void ProcessModel::expandAll(bool expand)
{
    m_collapsedHeaders.clear();
    if (!expand)
        m_expanded.clear();
    else
        for (const Row &r : std::as_const(m_rows))
            if (r.expandable)
                m_expanded.insert(r.key);
    m_forceAll = true;
    rebuild();
}

QVariantList ProcessModel::targetsOf(const QString &key, bool tree) const
{
    QVariantList out;
    if (!m_snap)
        return out;
    const Snapshot &s = *m_snap;
    auto add = [&](const Proc &p) {
        if (p.kernel)
            return;
        out.append(p.pid);
        out.append(qint64(p.start));
    };
    if (key.startsWith(QLatin1String("g:"))) {
        const QString gk = key.mid(2);
        for (const Group &g : s.groups)
            if (g.key == gk)
                for (int i : g.members)
                    add(s.procs[i]);
        return out;
    }
    if (key.startsWith(QLatin1String("p:"))) {
        const int pid = key.section(QLatin1Char(':'), 1, 1).toInt();
        const quint64 start = key.section(QLatin1Char(':'), 2, 2).toULongLong();
        const int i = s.byPid.value(pid, -1);
        if (i < 0 || s.procs[i].start != start)
            return out;
        add(s.procs[i]);
        if (tree) {
            // every descendant, breadth first
            QList<int> queue{pid};
            QSet<int> seen{pid};
            while (!queue.isEmpty()) {
                const int parent = queue.takeFirst();
                for (const Proc &p : s.procs)
                    if (p.ppid == parent && !seen.contains(p.pid)) {
                        seen.insert(p.pid);
                        queue.append(p.pid);
                        add(p);
                    }
            }
        }
    }
    return out;
}

int ProcessModel::rowOfPid(int pid) const
{
    for (int i = 0; i < m_rows.size(); ++i)
        if (m_rows[i].kind == ProcRow && m_rows[i].pid == pid)
            return i;
    return -1;
}

void ProcessModel::selectPid(int pid)
{
    const int r = rowOfPid(pid);
    if (r >= 0)
        setSelectedKey(m_rows[r].key);
}
