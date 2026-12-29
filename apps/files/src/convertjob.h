#pragma once

#include <KJob>
#include <QProcess>
#include <QStringList>

// Converts files one after another into a new copy beside each: pictures with ImageMagick (PNG, JPG, WEBP, AVIF),
// videos and songs with ffmpeg (MP4 H.264, WEBM VP9, or only the sound as MP3 / OPUS). The copy is named
// "name (converted).ext" ("name (converted 2).ext" when that is taken): nothing is ever written over. A copy that
// failed or was cancelled half way is removed again. Progress: files done plus how far ffmpeg is in the current one.
class ConvertJob : public KJob
{
    Q_OBJECT
public:
    ConvertJob(const QStringList &paths, const QString &format, QObject *parent = nullptr);
    void start() override;

    // the formats offered for a kind of file ("image", "video", "audio"): [{id, text}]
    static QList<QPair<QString, QString>> formatsFor(const QString &kind);
    // a free name beside `path` for the converted copy ("…/clip (converted).webm")
    static QString outputFor(const QString &path, const QString &format);
    static bool available(const QString &format); // the tool for it is installed
    QStringList made() const { return m_made; }

protected:
    bool doKill() override;

private:
    void next();
    void onOutput();
    void onFinished(int code, QProcess::ExitStatus status);
    void report(double fraction);

    QStringList m_paths;
    QString m_format;
    int m_at = -1;
    QString m_out;
    QProcess m_proc;
    QByteArray m_pending;
    QByteArray m_errors; // the tool's own words, for the error shown when it fails
    double m_duration = 0; // seconds of the current video/song (ffmpeg says so on stderr)
    bool m_killed = false;
    QStringList m_made;
};
