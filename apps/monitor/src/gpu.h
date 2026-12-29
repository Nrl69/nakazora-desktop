#pragma once

// Numbers of the graphics card. Each maker has a source of its own: gpu_nvidia.cpp and gpu_amd.cpp. Gpu uses the
// first one that finds a card; without any, the graphics parts of the window stay hidden.

#include <QHash>
#include <QList>
#include <QString>
#include <memory>

struct GpuProc {
    int pid = 0;
    quint64 memBytes = 0;
    int smUtil = 0, encUtil = 0, decUtil = 0; // percent, averaged over the last interval
};

struct GpuSample {
    bool ok = false;
    // -1 = this card doesn't tell
    int util = 0, memUtil = -1, encUtil = -1, decUtil = -1; // percent
    quint64 memUsed = 0, memTotal = 0;
    int temperature = -1;      // C
    double powerW = -1, powerLimitW = -1;
    int clockMHz = -1, memClockMHz = -1;
    int fanPercent = -1;
    QHash<int, GpuProc> procs;
};

struct GpuStatic {
    QString name, driver, cudaVersion, pciLocation;
    quint64 memTotal = 0;
};

class GpuSource
{
public:
    virtual ~GpuSource() = default;
    virtual GpuStatic info() const = 0;
    virtual GpuSample sample(bool withProcs) = 0;
};

// each returns nullptr when there is no such card
std::unique_ptr<GpuSource> openNvidiaGpu();
// the folders are parameters for the tests
std::unique_ptr<GpuSource> openAmdGpu(const QString &sys = QStringLiteral("/sys"), const QString &proc = QStringLiteral("/proc"),
                                      const QString &pciIds = QStringLiteral("/usr/share/hwdata/pci.ids"));

class Gpu
{
public:
    Gpu();
    bool available() const { return m_source != nullptr; }
    const GpuStatic &info() const { return m_info; }
    // withProcs: also the figures per process, which are most of the cost
    GpuSample sample(bool withProcs = true);

private:
    std::unique_ptr<GpuSource> m_source;
    GpuStatic m_info;
};
