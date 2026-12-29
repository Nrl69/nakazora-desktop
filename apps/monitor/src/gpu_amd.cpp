// AMD cards, read from the amdgpu kernel driver's files:
//   /sys/class/drm/cardN/device     use, memory, and a hwmon folder with temperature, power, clocks and fan
//   /proc/PID/fdinfo/FD             per program: time on each part of the chip, and memory
// Meaning of the files: https://docs.kernel.org/gpu/amdgpu/ and https://docs.kernel.org/gpu/drm-usage-stats.html
#include "gpu.h"

#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QSet>
#include <QSysInfo>
#include <optional>

#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>

namespace {
QByteArray readFile(const QString &path)
{
    QFile f(path);
    return f.open(QIODevice::ReadOnly) ? f.readAll().trimmed() : QByteArray();
}

std::optional<quint64> readNumber(const QString &path)
{
    bool ok = false;
    const quint64 value = readFile(path).toULongLong(&ok);
    return ok ? std::optional(value) : std::nullopt;
}

// "Radeon RX 7900 XT" for a card with the PCI number 1002:744c, from the list "744c  Navi 31 [Radeon RX 7900 XT]"
QString nameFromPciIds(const QString &path, const QByteArray &vendor, const QByteArray &device)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return {};
    bool inVendor = false;
    while (!f.atEnd()) {
        const QByteArray line = f.readLine();
        if (line.startsWith('#') || line.startsWith("\t\t") || line.trimmed().isEmpty())
            continue;
        if (!line.startsWith('\t')) {
            if (inVendor)
                break;
            inVendor = line.startsWith(vendor);
        } else if (inVendor && line.mid(1).startsWith(device)) {
            const QByteArray name = line.mid(1 + device.size()).trimmed();
            const qsizetype open = name.indexOf('['), close = name.lastIndexOf(']');
            return QString::fromUtf8(open >= 0 && close > open ? name.mid(open + 1, close - open - 1) : name);
        }
    }
    return {};
}

class AmdGpu : public GpuSource
{
public:
    AmdGpu(const QString &device, const QString &proc, const QString &pciIds);
    GpuStatic info() const override { return m_info; }
    GpuSample sample(bool withProcs) override;

private:
    // nanoseconds a program has spent on each part of the chip since it started
    struct Busy {
        quint64 graphics = 0, encode = 0, decode = 0;
    };
    void addProcs(GpuSample &s);

    QString m_device, m_hwmon, m_proc;
    QByteArray m_pciAddress;
    QHash<int, Busy> m_last;
    QElapsedTimer m_sinceLast;
    GpuStatic m_info;
};

AmdGpu::AmdGpu(const QString &device, const QString &proc, const QString &pciIds)
    : m_device(device), m_proc(proc)
{
    const QStringList hwmons = QDir(device + QStringLiteral("/hwmon")).entryList({QStringLiteral("hwmon*")}, QDir::Dirs);
    if (!hwmons.isEmpty())
        m_hwmon = device + QStringLiteral("/hwmon/") + hwmons.first();

    for (const QByteArray &line : readFile(device + QStringLiteral("/uevent")).split('\n'))
        if (line.startsWith("PCI_SLOT_NAME="))
            m_pciAddress = line.mid(14);
    m_info.pciLocation = QString::fromLatin1(m_pciAddress);
    m_info.driver = QStringLiteral("amdgpu (Linux %1)").arg(QSysInfo::kernelVersion());
    m_info.memTotal = readNumber(device + QStringLiteral("/mem_info_vram_total")).value_or(0);
    // the numbers are written as 0x1002
    m_info.name = nameFromPciIds(pciIds, readFile(device + QStringLiteral("/vendor")).mid(2), readFile(device + QStringLiteral("/device")).mid(2));
    m_info.name = m_info.name.isEmpty() ? QStringLiteral("AMD graphics") : QStringLiteral("AMD ") + m_info.name;
}

GpuSample AmdGpu::sample(bool withProcs)
{
    GpuSample s;
    s.ok = true;
    s.util = int(readNumber(m_device + QStringLiteral("/gpu_busy_percent")).value_or(0));
    if (const auto busy = readNumber(m_device + QStringLiteral("/mem_busy_percent")))
        s.memUtil = int(*busy);
    s.memTotal = m_info.memTotal;
    s.memUsed = readNumber(m_device + QStringLiteral("/mem_info_vram_used")).value_or(0);

    if (!m_hwmon.isEmpty()) {
        const auto sensor = [this](const char *name) { return readNumber(m_hwmon + QLatin1Char('/') + QLatin1String(name)); };
        if (const auto milliCelsius = sensor("temp1_input"))
            s.temperature = int(*milliCelsius / 1000);
        auto microWatts = sensor("power1_average");
        if (!microWatts)
            microWatts = sensor("power1_input");
        if (microWatts)
            s.powerW = *microWatts / 1e6;
        if (const auto cap = sensor("power1_cap"))
            s.powerLimitW = *cap / 1e6;
        if (const auto hertz = sensor("freq1_input"))
            s.clockMHz = int(*hertz / 1000000);
        if (const auto hertz = sensor("freq2_input"))
            s.memClockMHz = int(*hertz / 1000000);
        if (const auto level = sensor("pwm1"))
            s.fanPercent = int(*level * 100 / 255);
    }
    if (withProcs)
        addProcs(s);
    return s;
}

// Only the user's own programs can be read. A program has one "client" per opening of the card, which can show up
// under several file numbers.
void AmdGpu::addProcs(GpuSample &s)
{
    const qint64 elapsed = m_sinceLast.isValid() ? m_sinceLast.nsecsElapsed() : 0;
    m_sinceLast.start();
    QHash<int, Busy> now;
    for (const QString &entry : QDir(m_proc).entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
        bool ok = false;
        const int pid = entry.toInt(&ok);
        if (!ok)
            continue;
        const QString base = m_proc + QLatin1Char('/') + entry;
        DIR *fds = opendir(QFile::encodeName(base + QStringLiteral("/fd")).constData());
        if (!fds)
            continue;
        QSet<QByteArray> clients;
        while (const dirent *fd = readdir(fds)) {
            char target[32];
            const ssize_t length = readlinkat(dirfd(fds), fd->d_name, target, sizeof target);
            if (length < 9 || qstrncmp(target, "/dev/dri/", 9) != 0)
                continue;
            QHash<QByteArray, QByteArray> values;
            for (const QByteArray &line : readFile(base + QStringLiteral("/fdinfo/") + QLatin1String(fd->d_name)).split('\n')) {
                const qsizetype colon = line.indexOf(':');
                if (colon > 0)
                    values.insert(line.left(colon), line.mid(colon + 1).trimmed());
            }
            const QByteArray client = values.value("drm-client-id");
            if (client.isEmpty() || clients.contains(client) || values.value("drm-pdev") != m_pciAddress)
                continue;
            clients.insert(client);
            // "123 ns", "456 KiB"
            const auto number = [&values](const char *key) { return values.value(key).split(' ').first().toULongLong(); };
            Busy &busy = now[pid];
            busy.graphics += number("drm-engine-gfx") + number("drm-engine-compute");
            busy.encode += number("drm-engine-enc") + number("drm-engine-enc_1");
            busy.decode += number("drm-engine-dec");
            GpuProc &p = s.procs[pid];
            p.pid = pid;
            p.memBytes += number("drm-memory-vram") * 1024;
        }
        closedir(fds);
    }
    if (elapsed > 0) {
        for (auto it = now.cbegin(); it != now.cend(); ++it) {
            const auto before = m_last.constFind(it.key());
            if (before == m_last.cend())
                continue;
            // a client that was closed takes its time along, so the sum can shrink
            const auto percent = [elapsed](quint64 from, quint64 to) {
                return to > from ? int(qMin<quint64>(100, (to - from) * 100 / quint64(elapsed))) : 0;
            };
            GpuProc &p = s.procs[it.key()];
            p.smUtil = percent(before->graphics, it->graphics);
            p.encUtil = percent(before->encode, it->encode);
            p.decUtil = percent(before->decode, it->decode);
        }
    }
    m_last = now;
}
}

std::unique_ptr<GpuSource> openAmdGpu(const QString &sys, const QString &proc, const QString &pciIds)
{
    // a card of its own has more memory than the one inside the processor
    QString best;
    quint64 bestMemory = 0;
    const QDir drm(sys + QStringLiteral("/class/drm"));
    for (const QString &card : drm.entryList({QStringLiteral("card*")}, QDir::Dirs | QDir::NoDotAndDotDot)) {
        const QString device = drm.filePath(card) + QStringLiteral("/device");
        if (card.contains(QLatin1Char('-')) || readFile(device + QStringLiteral("/vendor")) != "0x1002"
            || !QFileInfo::exists(device + QStringLiteral("/gpu_busy_percent")))
            continue;
        const quint64 memory = readNumber(device + QStringLiteral("/mem_info_vram_total")).value_or(0);
        if (best.isEmpty() || memory > bestMemory) {
            best = device;
            bestMemory = memory;
        }
    }
    if (best.isEmpty())
        return nullptr;
    return std::make_unique<AmdGpu>(best, proc, pciIds);
}
