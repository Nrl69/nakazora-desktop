#pragma once

#include <KJob>
#include <QElapsedTimer>
#include <QProcess>
#include <QTimer>

// Changes an archive with 7z (zip, 7z and plain tar): removes entries, renames them, adds files. The changes run one
// after the other. 7z never writes to the archive itself: the first change makes a hidden new file beside it, the
// others are made on that one, and it takes the archive's place only when every one of them worked. So a change that
// fails or is stopped leaves the archive exactly as it was. An archive given as a link is changed where it really is.
// On a network drive everything that asks it runs on a thread; stopping such a job takes effect when the tool has ended.
class ArchiveEditJob : public KJob
{
    Q_OBJECT
public:
    explicit ArchiveEditJob(const QString &archive, QObject *parent = nullptr);
    ~ArchiveEditJob() override;
    void remove(const QStringList &members);
    // pairs old, new, old, new...: done in that order
    void rename(const QStringList &pairs);
    // names: entries of the folder `cwd`, stored under those names (a link is stored as a link)
    void add(const QString &cwd, const QStringList &names);
    bool isEmpty() const { return m_steps.isEmpty(); }
    void start() override;
    static bool available(); // 7z is installed

protected:
    bool doKill() override;

private:
    struct Step {
        QStringList args; // what follows the archive is filled in when the step starts
        QStringList names;
        QString cwd;
    };
    void begin(const QString &real, qint64 size);
    void next();
    void sample();
    void finish(const QString &error, int code = UserDefinedError);
    QString m_archive; // the file itself, once start() has found it
    QString m_new; // the hidden new file, as long as it is ours to remove
    QList<Step> m_steps;
    int m_at = -1;
    QProcess m_proc;
    QTimer m_timer;
    qint64 m_size = 0;
    bool m_done = false;
    bool m_far = false;     // the archive or something that is added is on a network drive
    bool m_stopping = false;
};
