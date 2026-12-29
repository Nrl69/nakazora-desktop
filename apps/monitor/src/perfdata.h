#pragma once

// Everything the Performance page and the column headers show, as plain maps for QML, plus 60-second histories.

#include "sampler.h"

#include <QHash>
#include <QObject>
#include <QVariantMap>

class PerfData : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantMap cpu READ cpu NOTIFY updated)
    Q_PROPERTY(QVariantMap memory READ memory NOTIFY updated)
    Q_PROPERTY(QVariantList disks READ disks NOTIFY updated)
    Q_PROPERTY(QVariantList nets READ nets NOTIFY updated)
    Q_PROPERTY(QVariantMap gpu READ gpu NOTIFY updated)
    Q_PROPERTY(QVariantMap header READ header NOTIFY headerChanged)
    Q_PROPERTY(int points READ points NOTIFY pointsChanged)   // samples in 60 seconds at the current speed

public:
    explicit PerfData(Sampler *sampler, QObject *parent = nullptr);
    void setSnapshot(const SnapshotPtr &snap);
    void setIntervalMs(int ms);
    // only the Performance page shows the big maps; while it is hidden they are kept current but not announced, so the
    // QML bindings on that page don't run every tick
    void setActive(bool active);

    QVariantMap cpu() const { return m_cpu; }
    QVariantMap memory() const { return m_memory; }
    QVariantList disks() const { return m_disks; }
    QVariantList nets() const { return m_nets; }
    QVariantMap gpu() const { return m_gpu; }
    QVariantMap header() const { return m_header; }
    int points() const { return m_points; }

    // the text Task Manager puts on the clipboard for "Copy"
    Q_INVOKABLE QString summaryText(const QString &page, int index) const;

signals:
    void updated();
    void headerChanged();
    void pointsChanged();

private:
    QList<qreal> push(const QString &key, qreal v);
    Sampler *m_sampler;
    QHash<QString, QList<qreal>> m_hist;
    QVariantMap m_cpu, m_memory, m_gpu, m_header;
    QVariantList m_disks, m_nets;
    int m_points = 60;
    bool m_active = false;
};
