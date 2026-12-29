#pragma once

// One list model behind the Processes, Details and Users pages. The tree (category headers, apps, their processes)
// is flattened into rows here; QML gets a plain list with a depth per row. On every sample the new row list is matched
// to the old one by key, so rows move, appear and vanish in place and the view keeps its scroll position and selection.

#include "sampler.h"

#include <QAbstractListModel>
#include <QSet>

class ProcessModel : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(int mode READ mode WRITE setMode NOTIFY modeChanged)
    Q_PROPERTY(QString sortColumn READ sortColumn WRITE setSortColumn NOTIFY sortChanged)
    Q_PROPERTY(bool sortDescending READ sortDescending WRITE setSortDescending NOTIFY sortChanged)
    Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY filterChanged)
    Q_PROPERTY(bool groupByType READ groupByType WRITE setGroupByType NOTIFY groupByTypeChanged)
    Q_PROPERTY(QString memoryKind READ memoryKind WRITE setMemoryKind NOTIFY memoryKindChanged)
    Q_PROPERTY(QString selectedKey READ selectedKey WRITE setSelectedKey NOTIFY selectedChanged)
    Q_PROPERTY(QVariantMap selected READ selected NOTIFY selectedChanged)
    Q_PROPERTY(int selectedRow READ selectedRow NOTIFY selectedChanged)

public:
    enum Mode { Processes = 0, Details = 1, Users = 2 };
    Q_ENUM(Mode)
    enum Kind { HeaderRow = 0, GroupRow = 1, ProcRow = 2, UserRow = 3 };
    Q_ENUM(Kind)
    enum Roles {
        KeyRole = Qt::UserRole + 1, KindRole, DepthRole, ExpandableRole, ExpandedRole, NameRole, IconRole, CountRole,
        PidRole, StartRole, StatusRole, SuspendedRole, EfficientRole, UserNameRole, TypeRole, ProcNameRole, CmdlineRole,
        ExeRole, DescriptionRole, CpuRole, CpuTextRole, CpuHeatRole, MemRole, MemTextRole, MemHeatRole, PssTextRole,
        RssTextRole, SwapTextRole, CommitTextRole, PeakTextRole, DiskTextRole, DiskHeatRole, NetTextRole, NetHeatRole,
        GpuTextRole, GpuHeatRole, GpuMemTextRole, GpuMemHeatRole, ThreadsRole, PriorityRole, PriorityTextRole, NiceRole, CpuTimeTextRole,
        IoReadTextRole, IoWriteTextRole, UnitRole, AddressRole, CategoryRole, SelectedRole, ExactRole
    };

    explicit ProcessModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    int mode() const { return m_mode; }
    void setMode(int m);
    QString sortColumn() const { return m_sortColumn; }
    void setSortColumn(const QString &c);
    bool sortDescending() const { return m_desc; }
    void setSortDescending(bool d);
    QString filter() const { return m_filter; }
    void setFilter(const QString &f);
    bool groupByType() const { return m_groupByType; }
    void setGroupByType(bool g);
    QString memoryKind() const { return m_memoryKind; }
    void setMemoryKind(const QString &k);
    QString selectedKey() const { return m_selectedKey; }
    void setSelectedKey(const QString &k);
    QVariantMap selected() const;
    int selectedRow() const;

    Q_INVOKABLE void toggleExpanded(const QString &key);
    Q_INVOKABLE void expandAll(bool expand);
    Q_INVOKABLE void sortBy(const QString &column);
    // processes of a row for "End task": [pid, start, ...]; a group gives all its members, a process its whole tree when tree = true
    Q_INVOKABLE QVariantList targetsOf(const QString &key, bool tree) const;
    Q_INVOKABLE int rowOfPid(int pid) const;
    Q_INVOKABLE void selectPid(int pid);

    void setSnapshot(const SnapshotPtr &snap);

signals:
    void modeChanged();
    void sortChanged();
    void filterChanged();
    void groupByTypeChanged();
    void memoryKindChanged();
    void selectedChanged();

private:
    struct Row {
        QString key;
        int kind = ProcRow;
        int depth = 0;
        bool expandable = false;
        int category = 0;
        int count = 0;
        QString name, icon, status, user, type, procName, cmdline, exe, description, unit, address;
        int pid = 0;
        qint64 start = 0;
        bool suspended = false, efficient = false, exact = true;
        double cpu = 0, disk = 0, net = 0;
        qint64 memKb = 0, pssKb = -1, rssKb = 0, swapKb = 0, peakKb = 0;
        int gpu = 0;
        quint64 gpuMem = 0;
        int threads = 0, nice = 0, policy = 0;
        quint64 cpuTicks = 0;
        qint64 ioRead = -1, ioWrite = -1;
    };
    void rebuild();
    Row procRow(const Proc &p, int depth) const;
    Row sumRow(const QList<int> &members) const;
    bool matches(const Proc &p) const;
    void sortRows(QList<Row> &rows) const;
    void apply(QList<Row> next);
    static bool sameOnScreen(const Row &a, const Row &b);
    QVariantMap rowMap(const Row &r) const;
    qint64 memOf(const Proc &p) const;

    SnapshotPtr m_snap;
    QList<Row> m_rows;
    QSet<QString> m_expanded;
    QSet<QString> m_collapsedHeaders;
    int m_mode = Processes;
    QString m_sortColumn = QStringLiteral("name");
    bool m_desc = false;
    QString m_filter;
    bool m_groupByType = true;
    QString m_memoryKind = QStringLiteral("private");
    QString m_selectedKey;
    bool m_forceAll = true; // next apply() refreshes every row (after a sort, filter, expand or setting change)
};
