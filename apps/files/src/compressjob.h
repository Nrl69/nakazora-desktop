#pragma once

#include <KJob>
#include <QElapsedTimer>
#include <QProcess>
#include <QTimer>

// Packs files and folders into a new archive: zip and 7z with 7z (password and split into parts possible), the tar
// kinds with bsdtar. Never writes over a file that is there (the caller picks a free name). Progress is how much of
// the items has been read by the tool; a run that is stopped or fails leaves no half archive behind.
class CompressJob : public KJob
{
    Q_OBJECT
public:
    enum Format { Zip, SevenZ, TarGz, TarXz, TarZst };
    // inputs: absolute paths in one folder. archive: the full path of the archive to make.
    CompressJob(const QStringList &inputs, const QString &archive, Format format, QObject *parent = nullptr);
    ~CompressJob() override;
    void setLevel(int level) { m_level = qBound(0, level, 3); } // 0 none (zip and 7z only: stored as it is), 1 fast, 2 normal, 3 smallest
    void setPassword(const QString &password) { m_password = password; } // zip and 7z only; never on the command line
    void setSplitMb(int mb) { m_splitMb = qMax(0, mb); }                  // zip and 7z only; 0 = one file
    void start() override;

    static bool available(Format format); // its tool is installed
    static QString suffix(Format format); // ".zip", ".tar.zst"...
    QString errorDetail() const { return m_errors; }
    // the files made: the archive, or its parts when split. Known once the job has ended.
    QStringList made() const { return m_made; }

protected:
    bool doKill() override;

private:
    void launch();
    void fail(const QString &text);
    bool split() const;
    void sample();
    void ended(int code, QProcess::ExitStatus st);
    QStringList m_inputs;
    QString m_archive;
    Format m_format;
    int m_level = 2;
    QString m_password;
    int m_splitMb = 0;
    QProcess m_proc;
    QTimer m_timer;
    QElapsedTimer m_clock;
    qint64 m_total = 0, m_last = 0, m_lastMs = 0;
    double m_speed = 0;
    QString m_errors;
    QStringList m_made;
    bool m_far = false; // any of it is on a network drive: what asks it runs on a thread
    bool m_killed = false;
    bool m_reserved = false; // this run holds the archive's name
    bool m_launched = false; // the tool was started: from here on files with the archive's name are this run's
};
