#pragma once

#include <KJob>
#include <QDateTime>
#include <QElapsedTimer>
#include <QProcess>
#include <QTimer>
#include <functional>

// Unpacks an archive with bsdtar (RAR archives with unrar, when it is installed: bsdtar can't follow a RAR split
// over several files) and reports progress like a copy: the file being unpacked, how much of the archive has been
// read, how fast and how long is left. The tools can't say how big the unpacked archive is without reading all of
// it first (slow for a .tar.gz), so the archive file itself (all its parts) is the measure.
// When the tool is done the files are not all on the drive yet: the system still holds part of them in memory and
// writes them out afterwards (minutes on a slow USB drive). That is the second stage, "Writing files to the drive":
// it ends when the drive has everything, so the folder is complete and the drive safe to unplug.
class ExtractJob : public KJob
{
    Q_OBJECT
public:
    ExtractJob(const QString &archive, const QString &destDir, QObject *parent = nullptr);
    void start() override;
    // Only these items of the archive (files, or folders with all they hold), written over what is there.
    // `bytes`: their unpacked size, the measure for the progress. Call before start().
    void setMembers(const QStringList &members, qint64 bytes) { m_members = members; m_memberBytes = bytes; }

    static bool available();
    QString errorDetail() const { return m_errors; }
    // set after a successful run that left something out (files that begin in a missing part of a split archive)
    QString warning() const { return m_warning; }
    // A locked archive is unpacked by 7z, which takes the password on its input (never on the command line,
    // where other programs could read it). Call before start().
    void setPassword(const QString &password) { m_password = password; }
    // unpack with 7z even without a password: the second try for a format bsdtar couldn't read
    void setSevenZ(bool on) { m_forceSevenZ = on; }
    static bool canUnlock(); // 7z is installed
    // the archive wants a password (or the one given was wrong)
    bool needsPassword() const { return m_needsPassword; }
    // true when 7z may manage what this job could not: a format or a zip method bsdtar can't read
    bool worthRetrying() const { return !m_rar && !m_sevenZ && !m_needsPassword; }
    // After a failed run, before another tool tries: removes the files this run made (bsdtar leaves a file it
    // couldn't unpack behind, filled with nothing but as long as the real one, and the next try keeps what is
    // there). Only files born after this run began go. False when it can't be sure it got them all: then no
    // second try may follow. `then` gets the answer, on a network drive from a thread and so later.
    void removeWritten(QObject *context, const std::function<void(bool)> &then);
    // files of a split RAR that were left out because the part they begin in is missing
    QStringList skipped() const { return m_skipped; }

protected:
    bool doKill() override;

private:
    struct Look {
        QString archive;
        bool rar = false;
        qint64 size = 0;
    };
    static Look lookAt(const QString &archive);
    void launch(const Look &found);
    void ended(int code, QProcess::ExitStatus st);
    void stopped();
    void onOutput();
    void takeLines(QByteArray &pending, bool names);
    static qint64 rarSetSize(const QString &archive);
    void sample();
    void startFlush();
    void sampleFlush();

    QString m_archive;
    QString m_dest;
    bool m_far = false; // the archive or the folder is on a network drive: what asks it runs on a thread
    bool m_stopping = false;
    QProcess m_proc;
    QTimer m_timer;
    QElapsedTimer m_clock;
    QByteArray m_pending, m_pendingOut;
    bool m_rar = false;
    bool m_sevenZ = false;
    bool m_forceSevenZ = false;
    QString m_password;
    QStringList m_skipped;
    QStringList m_touched; // names this run began to write (for removing the empty stubs a locked archive leaves)
    QDateTime m_startedAt;
    QStringList m_members;
    qint64 m_memberBytes = 0;
    QString m_errors;
    QString m_warning;
    bool m_needsPassword = false;
    qint64 m_archiveSize = 0;
    qint64 m_lastRead = 0;
    qint64 m_lastMs = 0;
    qulonglong m_files = 0;
    double m_speed = 0;
    bool m_flushing = false;
    QString m_devStat; // the drive's counters in /sys (sectors written), empty when it has none
    qint64 m_flushTotal = 0;
    qint64 m_flushDone = 0;
    qint64 m_lastWritten = -1;
};
