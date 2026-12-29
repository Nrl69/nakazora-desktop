// Parsing of /proc text and the formatting helpers, fed with fixed text (no live system needed).
#include <QTest>

#include "format.h"
#include "history.h"
#include "procreader.h"

class TestProcReader : public QObject
{
    Q_OBJECT
private slots:
    void statWithSpacesAndParens()
    {
        // a name with a space and a ')' inside: fields must be counted from the last ')'
        const QByteArray s = "1234 (Web Co) (x)) S 1 1234 1234 0 -1 4194560 100 0 0 0 250 50 0 0 20 5 17 0 98765 1000000 200 "
                             "18446744073709551615 1 1 0 0 0 0 0 0 0 0 0 0 17 3 0 0 0 0 0";
        const procfs::StatFields f = procfs::parseStat(s);
        QVERIFY(f.ok);
        QCOMPARE(f.comm, QStringLiteral("Web Co) (x)"));
        QCOMPARE(f.state, 'S');
        QCOMPARE(f.ppid, 1);
        QCOMPARE(f.utime, quint64(250));
        QCOMPARE(f.stime, quint64(50));
        QCOMPARE(f.nice, 5);
        QCOMPARE(f.threads, 17);
        QCOMPARE(f.startTicks, quint64(98765));
        QCOMPARE(f.policy, 0);
    }
    void kernelThreadFlag()
    {
        const QByteArray s = "2 (kthreadd) S 0 0 0 0 -1 2129984 0 0 0 0 0 1 0 0 20 0 1 0 2 0 0 18446744073709551615 0 0 0 0 0 0 0 2147483647 0 0 0 0 0 1 0 0 0 0 0";
        const procfs::StatFields f = procfs::parseStat(s);
        QVERIFY(f.ok);
        QVERIFY(f.flags & 0x00200000);
    }
    void statusAndRollup()
    {
        const QByteArray status = "Name:\tzen\nUid:\t1000\t1000\t1000\t1000\nVmRSS:\t  228152 kB\nRssAnon:\t  130000 kB\nRssFile:\t   75000 kB\nRssShmem:\t   23152 kB\nVmSwap:\t       0 kB\n";
        QCOMPARE(procfs::statusKb(status, "VmRSS"), qint64(228152));
        QCOMPARE(procfs::statusKb(status, "RssShmem"), qint64(23152));
        QCOMPARE(procfs::statusKb(status, "Missing"), qint64(-1));
        QCOMPARE(procfs::statusUid(status), uid_t(1000));
        const QByteArray rollup = "55d0-7ffd ---p 00000000 00:00 0 [rollup]\nRss:              213240 kB\nPss:              140000 kB\n"
                                  "Pss_Anon:         120000 kB\nShared_Clean:      60000 kB\nShared_Dirty:       1000 kB\n"
                                  "Private_Clean:      2240 kB\nPrivate_Dirty:     150000 kB\nSwap:                  0 kB\n";
        const procfs::Rollup r = procfs::parseRollup(rollup);
        QCOMPARE(r.rssKb, qint64(213240));
        QCOMPARE(r.pssKb, qint64(140000));
        QCOMPARE(r.privateKb, qint64(152240));
        QCOMPARE(procfs::parseRollup(QByteArray()).privateKb, qint64(-1));
    }
    void ioAndCgroup()
    {
        const procfs::Io io = procfs::parseIo("rchar: 1\nwchar: 2\nsyscr: 3\nsyscw: 4\nread_bytes: 4096\nwrite_bytes: 8192\ncancelled_write_bytes: 0\n");
        QCOMPARE(io.readBytes, qint64(4096));
        QCOMPARE(io.writeBytes, qint64(8192));
        QCOMPARE(procfs::parseCgroup("0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-x.scope\n"),
                 QStringLiteral("/user.slice/user-1000.slice/user@1000.service/app.slice/app-x.scope"));
    }
    void procStat()
    {
        const QByteArray t = "cpu  100 5 50 1000 10 1 2 0 0 0\ncpu0 50 2 25 500 5 1 1 0 0 0\ncpu1 50 3 25 500 5 0 1 0 0 0\nctxt 999\nbtime 1700000000\nprocs_running 3\n";
        const procfs::StatSys s = procfs::parseProcStat(t);
        QCOMPARE(s.cores.size(), 2);
        QCOMPARE(s.all.user, quint64(100));
        QCOMPARE(s.all.busy(), quint64(100 + 5 + 50 + 1 + 2));
        QCOMPARE(s.all.total(), quint64(158 + 1000 + 10));
        QCOMPARE(s.bootTime, quint64(1700000000));
        QCOMPARE(s.running, 3);
    }
    void diskAndNet()
    {
        const QList<procfs::DiskStat> d = procfs::parseDiskstats(" 259       0 nvme0n1 1000 0 80000 500 2000 0 160000 900 0 1200 1400 0 0 0 0 0 0\n");
        QCOMPARE(d.size(), 1);
        QCOMPARE(d[0].name, QStringLiteral("nvme0n1"));
        QCOMPARE(d[0].readSectors, quint64(80000));
        QCOMPARE(d[0].writeSectors, quint64(160000));
        QCOMPARE(d[0].ioMs, quint64(1200));
        const QList<procfs::NetDev> n = procfs::parseNetDev("Inter-|   Receive\n face |bytes\n  enp4s0: 123456 100 0 0 0 0 0 0 654321 90 0 0 0 0 0 0\n");
        QCOMPARE(n.size(), 1);
        QCOMPARE(n[0].name, QStringLiteral("enp4s0"));
        QCOMPARE(n[0].rxBytes, quint64(123456));
        QCOMPARE(n[0].txBytes, quint64(654321));
    }
    void appIds()
    {
        QCOMPARE(History::appIdOfUnit(QStringLiteral("app-Hyprland-zen-c9e882c8.scope")), QStringLiteral("zen"));
        QCOMPARE(History::appIdOfUnit(QStringLiteral("app-vesktop-7258.scope")), QStringLiteral("vesktop"));
        QCOMPARE(History::appIdOfUnit(QStringLiteral("app-org.example.Editor-71123.scope")), QStringLiteral("org.example.Editor"));
        QCOMPARE(History::appIdOfUnit(QStringLiteral("app-Hyprland-code-oss-f4b9cbd9.scope")), QStringLiteral("code-oss"));
        QCOMPARE(History::appIdOfUnit(QStringLiteral("pipewire.service")), QStringLiteral("pipewire"));
        QCOMPARE(History::appIdOfUnit(QStringLiteral("kitty-1533-7.scope")), QStringLiteral("kitty"));
        QCOMPARE(History::appIdOfUnit(QStringLiteral("app-Hyprland-my\\x2dnotes-1a2b3c4d.scope")), QStringLiteral("my-notes"));
        QCOMPARE(History::appIdOfUnit(QStringLiteral("dbus-:1.24-org.a11y.atspi.Registry.scope")), QStringLiteral("org.a11y.atspi.Registry"));
        QCOMPARE(History::appIdOfUnit(QStringLiteral("app-geoclue\\x2ddemo\\x2dagent@autostart.service")), QStringLiteral("geoclue-demo-agent"));
        QCOMPARE(History::unescapeUnit(QStringLiteral("a\\x2db\\x2")), QStringLiteral("a-b\\x2"));
    }
    void formatting()
    {
        QCOMPARE(fmt::mb(337408), QStringLiteral("329.5 MB")); // 337408 kB = 329.5 MiB
        QCOMPARE(fmt::kb(512), QStringLiteral("512 KB"));
        QCOMPARE(fmt::kb(32774008), QStringLiteral("31.3 GB"));
        QCOMPARE(fmt::mbps(0), QStringLiteral("0 MB/s"));
        QCOMPARE(fmt::mbps(1000), QStringLiteral("0.1 MB/s"));
        QCOMPARE(fmt::netMbps(125000), QStringLiteral("1.0 Mbps"));
        QCOMPARE(fmt::bits(125000), QStringLiteral("1.0 Mbps"));
        QCOMPARE(fmt::duration(3725), QStringLiteral("1:02:05"));
        QCOMPARE(fmt::duration(90061), QStringLiteral("1:01:01:01"));
        QCOMPARE(fmt::gbPair(13 * 1048576, 47 * 1048576), QStringLiteral("13.0/47.0 GB"));
        QCOMPARE(fmt::heatCpu(0), 0);
        QCOMPARE(fmt::heatCpu(65), 5);
    }
};

QTEST_GUILESS_MAIN(TestProcReader)
#include "test_procreader.moc"
