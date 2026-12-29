// The AMD source against a made-up card and made-up programs in a temporary folder.
#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QTest>

#include "gpu.h"

class TestGpuAmd : public QObject
{
    Q_OBJECT
    QTemporaryDir m_dir;
    QString path(const char *p) const { return m_dir.filePath(QLatin1String(p)); }
    void write(const char *file, const QByteArray &content)
    {
        QDir().mkpath(QFileInfo(path(file)).path());
        QFile f(path(file));
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write(content);
    }
    void program(int pid, int fd, const char *client, quint64 graphics, int kib)
    {
        const QByteArray base = "proc/" + QByteArray::number(pid), number = QByteArray::number(fd);
        QDir().mkpath(path((base + "/fd").constData()));
        QFile::link(QStringLiteral("/dev/dri/renderD128"), path((base + "/fd/" + number).constData()));
        write((base + "/fdinfo/" + number).constData(),
              "pos:\t0\ndrm-driver:\tamdgpu\ndrm-client-id:\t" + QByteArray(client) + "\ndrm-pdev:\t0000:03:00.0\ndrm-memory-vram:\t"
                  + QByteArray::number(kib) + " KiB\ndrm-engine-gfx:\t" + QByteArray::number(graphics) + " ns\n");
    }
    std::unique_ptr<GpuSource> open() { return openAmdGpu(path("sys"), path("proc"), path("pci.ids")); }

private slots:
    void init()
    {
        QDir(m_dir.path()).removeRecursively();
        QDir().mkpath(m_dir.path());
        // the graphics inside the processor, and a card of its own
        write("sys/class/drm/card0/device/vendor", "0x1002\n");
        write("sys/class/drm/card0/device/gpu_busy_percent", "1\n");
        write("sys/class/drm/card0/device/mem_info_vram_total", "536870912\n");
        write("sys/class/drm/card1/device/vendor", "0x1002\n");
        write("sys/class/drm/card1/device/device", "0x744c\n");
        write("sys/class/drm/card1/device/uevent", "DRIVER=amdgpu\nPCI_SLOT_NAME=0000:03:00.0\n");
        write("sys/class/drm/card1/device/gpu_busy_percent", "37\n");
        write("sys/class/drm/card1/device/mem_info_vram_total", "21458059264\n");
        write("sys/class/drm/card1/device/mem_info_vram_used", "1073741824\n");
        write("sys/class/drm/card1/device/hwmon/hwmon3/temp1_input", "54000\n");
        write("sys/class/drm/card1/device/hwmon/hwmon3/power1_average", "87000000\n");
        write("sys/class/drm/card1/device/hwmon/hwmon3/freq1_input", "2405000000\n");
        write("sys/class/drm/card1/device/hwmon/hwmon3/pwm1", "51\n");
        write("pci.ids", "# comment\n1001  Other\n\t744c  Wrong\n1002  Advanced Micro Devices, Inc.\n\t7448  Navi 31\n"
                         "\t744c  Navi 31 [Radeon RX 7900 XT]\n\t\t1002 0e3b  Something\n1003  Next\n");
    }
    void theLargerCardIsUsed()
    {
        const auto gpu = open();
        QVERIFY(gpu);
        QCOMPARE(gpu->info().name, QStringLiteral("AMD Radeon RX 7900 XT"));
        QCOMPARE(gpu->info().pciLocation, QStringLiteral("0000:03:00.0"));
        const GpuSample s = gpu->sample(false);
        QVERIFY(s.ok);
        QCOMPARE(s.util, 37);
        QCOMPARE(s.memUsed, 1073741824ull);
        QCOMPARE(s.temperature, 54);
        QCOMPARE(s.powerW, 87.0);
        QCOMPARE(s.clockMHz, 2405);
        QCOMPARE(s.fanPercent, 20);
    }
    void whatTheCardDoesNotTellIsMinusOne()
    {
        const GpuSample s = open()->sample(false);
        QCOMPARE(s.memUtil, -1);
        QCOMPARE(s.powerLimitW, -1.0);
        QCOMPARE(s.memClockMHz, -1);
    }
    void programsAreMeasuredBetweenTwoSamples()
    {
        // the second file number is the same client again and must not count twice
        program(100, 5, "7", 1000, 2048);
        program(100, 6, "7", 1000, 2048);
        program(200, 5, "8", 1000, 512);
        const auto gpu = open();
        const GpuSample first = gpu->sample(true);
        QCOMPARE(first.procs.value(100).memBytes, 2048ull * 1024);
        QCOMPARE(first.procs.value(100).smUtil, 0);
        QTest::qWait(50);
        // more than the time that passed: at most 100 %
        program(100, 5, "7", 1000 + 60000000000ull, 2048);
        program(100, 6, "7", 1000 + 60000000000ull, 2048);
        const GpuSample second = gpu->sample(true);
        QCOMPARE(second.procs.value(100).smUtil, 100);
        QCOMPARE(second.procs.value(200).smUtil, 0);
    }
    void noCard()
    {
        QDir(path("sys")).removeRecursively();
        QVERIFY(!open());
    }
};

QTEST_GUILESS_MAIN(TestGpuAmd)
#include "test_gpu_amd.moc"
