// NVIDIA cards, read through NVML: the library nvidia-smi itself uses. It is opened at run time (dlopen), so the
// program also starts where the NVIDIA driver isn't installed.
#include "gpu.h"

#include <dlfcn.h>
#include <QDateTime>

#include "nvml_min.h"

namespace {
// NVML's exported symbols carry version suffixes, and dlsym needs the exact names
struct Api {
    decltype(&nvmlInit_v2) init = nullptr;
    decltype(&nvmlShutdown) shutdown = nullptr;
    decltype(&nvmlDeviceGetHandleByIndex_v2) handleByIndex = nullptr;
    decltype(&nvmlDeviceGetName) name = nullptr;
    decltype(&nvmlSystemGetDriverVersion) driver = nullptr;
    decltype(&nvmlSystemGetCudaDriverVersion_v2) cuda = nullptr;
    decltype(&nvmlDeviceGetPciInfo_v3) pci = nullptr;
    decltype(&nvmlDeviceGetMemoryInfo) memory = nullptr;
    decltype(&nvmlDeviceGetMemoryInfo_v2) memory2 = nullptr;
    decltype(&nvmlDeviceGetUtilizationRates) utilization = nullptr;
    decltype(&nvmlDeviceGetEncoderUtilization) encoder = nullptr;
    decltype(&nvmlDeviceGetDecoderUtilization) decoder = nullptr;
    decltype(&nvmlDeviceGetTemperature) temperature = nullptr;
    decltype(&nvmlDeviceGetPowerUsage) power = nullptr;
    decltype(&nvmlDeviceGetEnforcedPowerLimit) powerLimit = nullptr;
    decltype(&nvmlDeviceGetClockInfo) clock = nullptr;
    decltype(&nvmlDeviceGetFanSpeed) fan = nullptr;
    decltype(&nvmlDeviceGetGraphicsRunningProcesses_v3) graphicsProcs = nullptr;
    decltype(&nvmlDeviceGetComputeRunningProcesses_v3) computeProcs = nullptr;
    decltype(&nvmlDeviceGetProcessUtilization) procUtil = nullptr;
};
Api api;

template <typename T>
void load(void *lib, T &fn, const char *sym)
{
    fn = reinterpret_cast<T>(dlsym(lib, sym));
}

class NvidiaGpu : public GpuSource
{
public:
    NvidiaGpu();
    ~NvidiaGpu() override;
    bool found() const { return m_device != nullptr; }
    GpuStatic info() const override { return m_info; }
    GpuSample sample(bool withProcs) override;

private:
    void *m_lib = nullptr;
    nvmlDevice_t m_device = nullptr;
    unsigned long long m_lastSeen = 0;
    GpuStatic m_info;
};

NvidiaGpu::NvidiaGpu()
{
    m_lib = dlopen("libnvidia-ml.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!m_lib)
        return;
    load(m_lib, api.init, "nvmlInit_v2");
    load(m_lib, api.shutdown, "nvmlShutdown");
    load(m_lib, api.handleByIndex, "nvmlDeviceGetHandleByIndex_v2");
    load(m_lib, api.name, "nvmlDeviceGetName");
    load(m_lib, api.driver, "nvmlSystemGetDriverVersion");
    load(m_lib, api.cuda, "nvmlSystemGetCudaDriverVersion_v2");
    load(m_lib, api.pci, "nvmlDeviceGetPciInfo_v3");
    load(m_lib, api.memory, "nvmlDeviceGetMemoryInfo");
    load(m_lib, api.memory2, "nvmlDeviceGetMemoryInfo_v2");
    load(m_lib, api.utilization, "nvmlDeviceGetUtilizationRates");
    load(m_lib, api.encoder, "nvmlDeviceGetEncoderUtilization");
    load(m_lib, api.decoder, "nvmlDeviceGetDecoderUtilization");
    load(m_lib, api.temperature, "nvmlDeviceGetTemperature");
    load(m_lib, api.power, "nvmlDeviceGetPowerUsage");
    load(m_lib, api.powerLimit, "nvmlDeviceGetEnforcedPowerLimit");
    load(m_lib, api.clock, "nvmlDeviceGetClockInfo");
    load(m_lib, api.fan, "nvmlDeviceGetFanSpeed");
    load(m_lib, api.graphicsProcs, "nvmlDeviceGetGraphicsRunningProcesses_v3");
    load(m_lib, api.computeProcs, "nvmlDeviceGetComputeRunningProcesses_v3");
    load(m_lib, api.procUtil, "nvmlDeviceGetProcessUtilization");
    if (!api.init || !api.handleByIndex || api.init() != NVML_SUCCESS) {
        dlclose(m_lib);
        m_lib = nullptr;
        return;
    }
    nvmlDevice_t dev = nullptr;
    if (api.handleByIndex(0, &dev) != NVML_SUCCESS)
        return;
    m_device = dev;
    char buf[NVML_DEVICE_NAME_V2_BUFFER_SIZE] = {};
    if (api.name && api.name(dev, buf, sizeof buf) == NVML_SUCCESS)
        m_info.name = QString::fromUtf8(buf);
    char drv[NVML_SYSTEM_DRIVER_VERSION_BUFFER_SIZE] = {};
    if (api.driver && api.driver(drv, sizeof drv) == NVML_SUCCESS)
        m_info.driver = QString::fromUtf8(drv);
    int cuda = 0;
    if (api.cuda && api.cuda(&cuda) == NVML_SUCCESS)
        m_info.cudaVersion = QStringLiteral("%1.%2").arg(cuda / 1000).arg((cuda % 1000) / 10);
    nvmlPciInfo_t pci {};
    if (api.pci && api.pci(dev, &pci) == NVML_SUCCESS)
        m_info.pciLocation = QStringLiteral("PCI bus %1, device %2, function 0").arg(pci.bus).arg(pci.device);
    nvmlMemory_t mem {};
    if (api.memory && api.memory(dev, &mem) == NVML_SUCCESS)
        m_info.memTotal = mem.total;
    // per-process samples are asked for "since" a time stamp in microseconds; start from now
    m_lastSeen = quint64(QDateTime::currentMSecsSinceEpoch()) * 1000;
}

NvidiaGpu::~NvidiaGpu()
{
    if (m_lib) {
        if (api.shutdown)
            api.shutdown();
        dlclose(m_lib);
    }
}

GpuSample NvidiaGpu::sample(bool withProcs)
{
    GpuSample s;
    const nvmlDevice_t dev = m_device;
    s.ok = true;
    nvmlUtilization_t u {};
    if (api.utilization && api.utilization(dev, &u) == NVML_SUCCESS) {
        s.util = int(u.gpu);
        s.memUtil = int(u.memory);
    }
    unsigned v = 0, period = 0;
    if (api.encoder && api.encoder(dev, &v, &period) == NVML_SUCCESS)
        s.encUtil = int(v);
    if (api.decoder && api.decoder(dev, &v, &period) == NVML_SUCCESS)
        s.decUtil = int(v);
    // v2 keeps the driver's reserved memory out of "used", as nvidia-smi does (v1 counts it as used)
    nvmlMemory_v2_t mem2 {};
    mem2.version = nvmlMemory_v2;
    nvmlMemory_t mem {};
    if (api.memory2 && api.memory2(dev, &mem2) == NVML_SUCCESS) {
        s.memUsed = mem2.used;
        s.memTotal = mem2.total;
    } else if (api.memory && api.memory(dev, &mem) == NVML_SUCCESS) {
        s.memUsed = mem.used;
        s.memTotal = mem.total;
    }
    if (api.temperature && api.temperature(dev, NVML_TEMPERATURE_GPU, &v) == NVML_SUCCESS)
        s.temperature = int(v);
    if (api.power && api.power(dev, &v) == NVML_SUCCESS)
        s.powerW = v / 1000.0;
    if (api.powerLimit && api.powerLimit(dev, &v) == NVML_SUCCESS)
        s.powerLimitW = v / 1000.0;
    if (api.clock && api.clock(dev, NVML_CLOCK_GRAPHICS, &v) == NVML_SUCCESS)
        s.clockMHz = int(v);
    if (api.clock && api.clock(dev, NVML_CLOCK_MEM, &v) == NVML_SUCCESS)
        s.memClockMHz = int(v);
    if (api.fan && api.fan(dev, &v) == NVML_SUCCESS)
        s.fanPercent = int(v);

    if (!withProcs) // the per-process lists are most of the cost and only the table pages show them
        return s;

    // memory per process: graphics and compute lists (a process can be in both; take the larger figure)
    auto addProcs = [&](decltype(api.graphicsProcs) fn) {
        if (!fn)
            return;
        unsigned count = 64;
        nvmlProcessInfo_t infos[64];
        if (fn(dev, &count, infos) != NVML_SUCCESS)
            return;
        for (unsigned i = 0; i < count; ++i) {
            GpuProc &p = s.procs[int(infos[i].pid)];
            p.pid = int(infos[i].pid);
            if (infos[i].usedGpuMemory != NVML_VALUE_NOT_AVAILABLE)
                p.memBytes = qMax<quint64>(p.memBytes, infos[i].usedGpuMemory);
        }
    };
    addProcs(api.graphicsProcs);
    addProcs(api.computeProcs);

    // utilisation per process: the driver keeps recent samples; average each process's samples since the last call
    if (api.procUtil) {
        unsigned count = 0;
        // first call with no buffer gives the needed count
        nvmlReturn_t r = api.procUtil(dev, nullptr, &count, m_lastSeen);
        if ((r == NVML_ERROR_INSUFFICIENT_SIZE || r == NVML_SUCCESS) && count > 0) {
            QList<nvmlProcessUtilizationSample_t> buf(static_cast<qsizetype>(count));
            if (api.procUtil(dev, buf.data(), &count, m_lastSeen) == NVML_SUCCESS) {
                QHash<int, int> n;
                QHash<int, GpuProc> sum;
                unsigned long long newest = m_lastSeen;
                for (unsigned i = 0; i < count; ++i) {
                    const auto &e = buf[int(i)];
                    GpuProc &p = sum[int(e.pid)];
                    p.smUtil += int(e.smUtil);
                    p.encUtil += int(e.encUtil);
                    p.decUtil += int(e.decUtil);
                    ++n[int(e.pid)];
                    newest = qMax(newest, e.timeStamp);
                }
                for (auto it = sum.cbegin(); it != sum.cend(); ++it) {
                    const int c = qMax(1, n.value(it.key()));
                    GpuProc &p = s.procs[it.key()];
                    p.pid = it.key();
                    p.smUtil = qBound(0, it->smUtil / c, 100);
                    p.encUtil = qBound(0, it->encUtil / c, 100);
                    p.decUtil = qBound(0, it->decUtil / c, 100);
                }
                m_lastSeen = newest;
            }
        }
    }
    return s;
}
}

std::unique_ptr<GpuSource> openNvidiaGpu()
{
    auto gpu = std::make_unique<NvidiaGpu>();
    if (!gpu->found())
        return nullptr;
    return gpu;
}
