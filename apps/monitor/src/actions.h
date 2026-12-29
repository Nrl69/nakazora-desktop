#pragma once

// What the app can change: end a process (or a tree), priority, CPU affinity, efficiency mode, start a command.
// Every action names a process by pid AND start time and goes through a pidfd opened after checking that start time:
// the list on screen can be a few seconds old (or paused), and a pid reused by another program (a game, say) must
// never be hit by mistake.

#include <QObject>
#include <QVariantList>

class Actions : public QObject
{
    Q_OBJECT
public:
    enum Priority { Realtime = 0, High, AboveNormal, Normal, BelowNormal, Low };
    Q_ENUM(Priority)

    explicit Actions(QObject *parent = nullptr);

    // "" on success, otherwise a sentence for the error dialog
    Q_INVOKABLE QString endProcess(int pid, qint64 start, bool force = false);
    // processes as [pid, start, pid, start, ...] (children first is not needed: all get SIGTERM, then SIGKILL)
    Q_INVOKABLE QString endProcesses(const QVariantList &pidStartPairs);
    Q_INVOKABLE QString setPriority(int pid, qint64 start, int level);
    Q_INVOKABLE int priorityOf(int nice, int policy) const;
    // which levels the limits of this session allow (RLIMIT_NICE / RLIMIT_RTPRIO); index = Priority
    Q_INVOKABLE QVariantList allowedPriorities() const;
    Q_INVOKABLE QString setEfficiency(int pid, qint64 start, bool on);
    Q_INVOKABLE QVariantList affinity(int pid) const;        // one bool per logical CPU
    Q_INVOKABLE QString setAffinity(int pid, qint64 start, const QVariantList &cpus);
    Q_INVOKABLE QString runCommand(const QString &command);
    Q_INVOKABLE bool switchTo(const QString &address);
    Q_INVOKABLE void openFileLocation(const QString &path);
    Q_INVOKABLE void searchOnline(const QString &text);
    Q_INVOKABLE void copyText(const QString &text);
    Q_INVOKABLE int cpuCount() const;
    Q_INVOKABLE QVariantMap properties(int pid, qint64 start) const;

    // opens a pidfd for the process only if it is still the one that started at `start`; -1 otherwise
    static int openVerified(int pid, qint64 start);
    // the thread ids of a process
    static QList<int> threads(int pid);

signals:
    void processEnded(int pid);

private:
    QString signalVerified(int pid, qint64 start, int sig);
};
