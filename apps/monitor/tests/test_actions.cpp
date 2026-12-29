// End task, priority, efficiency mode and affinity, tried ONLY on child processes this test starts itself
// ("sleep"), never on anything else on the machine.
#include <QProcess>
#include <QSignalSpy>
#include <QTest>
#include <sched.h>
#include <sys/resource.h>
#include <sys/wait.h>

#include "actions.h"
#include "procreader.h"

namespace {
struct Child {
    QProcess proc;
    int pid = 0;
    qint64 start = 0;
    bool startSleep()
    {
        proc.start(QStringLiteral("sleep"), {QStringLiteral("60")});
        if (!proc.waitForStarted(3000))
            return false;
        pid = int(proc.processId());
        const procfs::StatFields f = procfs::parseStat(procfs::readFile(QStringLiteral("/proc/%1/stat").arg(pid)));
        start = qint64(f.startTicks);
        return f.ok && f.comm == QLatin1String("sleep");
    }
    ~Child()
    {
        if (proc.state() != QProcess::NotRunning) {
            proc.kill();
            proc.waitForFinished(3000);
        }
    }
};
procfs::StatFields statOf(int pid)
{
    return procfs::parseStat(procfs::readFile(QStringLiteral("/proc/%1/stat").arg(pid)));
}
}

class TestActions : public QObject
{
    Q_OBJECT
private slots:
    void wrongStartTimeIsRefused()
    {
        Child c;
        QVERIFY(c.startSleep());
        Actions a;
        // same pid, different start time = "a different program got this number": must be left alone
        const QString e = a.endProcess(c.pid, c.start + 1, true);
        QVERIFY(!e.isEmpty());
        QVERIFY(!c.proc.waitForFinished(300));
        QCOMPARE(Actions::openVerified(c.pid, c.start + 1), -1);
        QCOMPARE(Actions::openVerified(1, 0), -1); // never pid 1
    }
    void endTaskTerminates()
    {
        Child c;
        QVERIFY(c.startSleep());
        Actions a;
        QSignalSpy ended(&a, &Actions::processEnded);
        QCOMPARE(a.endProcess(c.pid, c.start), QString());
        QVERIFY(c.proc.waitForFinished(3000));
        QCOMPARE(c.proc.exitStatus(), QProcess::CrashExit); // killed by SIGTERM
        QTRY_COMPARE(ended.count(), 1);
    }
    void endProcessesList()
    {
        Child c1, c2;
        QVERIFY(c1.startSleep());
        QVERIFY(c2.startSleep());
        Actions a;
        QCOMPARE(a.endProcesses({c1.pid, c1.start, c2.pid, c2.start}), QString());
        QVERIFY(c1.proc.waitForFinished(3000));
        QVERIFY(c2.proc.waitForFinished(3000));
    }
    void priorityLevels()
    {
        Child c;
        QVERIFY(c.startSleep());
        Actions a;
        QCOMPARE(a.setPriority(c.pid, c.start, Actions::Low), QString());
        QCOMPARE(statOf(c.pid).nice, 19);
        QCOMPARE(a.priorityOf(19, SCHED_OTHER), int(Actions::Low));
        // going back up is allowed down to 20 - RLIMIT_NICE
        const QVariantList allowed = a.allowedPriorities();
        QCOMPARE(allowed.size(), 6);
        QCOMPARE(a.setPriority(c.pid, c.start, Actions::Normal), QString());
        QCOMPARE(statOf(c.pid).nice, 0);
        if (allowed[Actions::High].toBool()) {
            QCOMPARE(a.setPriority(c.pid, c.start, Actions::High), QString());
            QCOMPARE(statOf(c.pid).nice, -10);
        }
        // realtime on a sleeping child is harmless; it proves the policy change works, then back to normal
        if (allowed[Actions::Realtime].toBool()) {
            QCOMPARE(a.setPriority(c.pid, c.start, Actions::Realtime), QString());
            QCOMPARE(statOf(c.pid).policy, int(SCHED_RR));
            QCOMPARE(a.setPriority(c.pid, c.start, Actions::Normal), QString());
            QCOMPARE(statOf(c.pid).policy, int(SCHED_OTHER));
        }
    }
    void efficiencyMode()
    {
        Child c;
        QVERIFY(c.startSleep());
        Actions a;
        QCOMPARE(a.setEfficiency(c.pid, c.start, true), QString());
        QCOMPARE(statOf(c.pid).nice, 19);
        QCOMPARE(a.setEfficiency(c.pid, c.start, false), QString());
        QCOMPARE(statOf(c.pid).nice, 0);
    }
    void affinity()
    {
        Child c;
        QVERIFY(c.startSleep());
        Actions a;
        QVariantList only0;
        for (int i = 0; i < a.cpuCount(); ++i)
            only0.append(i == 0);
        QCOMPARE(a.setAffinity(c.pid, c.start, only0), QString());
        const QVariantList now = a.affinity(c.pid);
        QCOMPARE(now.value(0).toBool(), true);
        if (now.size() > 1)
            QCOMPARE(now.value(1).toBool(), false);
        QVariantList none;
        for (int i = 0; i < a.cpuCount(); ++i)
            none.append(false);
        QVERIFY(!a.setAffinity(c.pid, c.start, none).isEmpty());
    }
};

QTEST_GUILESS_MAIN(TestActions)
#include "test_actions.moc"
