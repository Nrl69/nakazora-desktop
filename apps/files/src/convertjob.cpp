#include "convertjob.h"

#include <QFile>
#include <QFileInfo>
#include <QRegularExpression>
#include <QStandardPaths>

namespace {
bool isPictureFormat(const QString &f)
{
    return f == QLatin1String("png") || f == QLatin1String("jpg") || f == QLatin1String("webp") || f == QLatin1String("avif");
}
}

ConvertJob::ConvertJob(const QStringList &paths, const QString &format, QObject *parent)
    : KJob(parent)
    , m_paths(paths)
    , m_format(format)
{
    setCapabilities(Killable);
    connect(&m_proc, &QProcess::readyReadStandardOutput, this, &ConvertJob::onOutput);
    connect(&m_proc, &QProcess::readyReadStandardError, this, [this] {
        m_errors += m_proc.readAllStandardError();
        if (m_errors.size() > 65536)
            m_errors = m_errors.right(32768);
        // "  Duration: 00:01:05.03, start: …": the length, for the progress
        if (m_duration <= 0) {
            static const QRegularExpression dur(QStringLiteral("Duration: (\\d+):(\\d\\d):(\\d\\d(?:\\.\\d+)?)"));
            if (const auto m = dur.match(QString::fromUtf8(m_errors)); m.hasMatch())
                m_duration = m.captured(1).toDouble() * 3600 + m.captured(2).toDouble() * 60 + m.captured(3).toDouble();
        }
    });
    connect(&m_proc, &QProcess::finished, this, &ConvertJob::onFinished);
}

QList<QPair<QString, QString>> ConvertJob::formatsFor(const QString &kind)
{
    if (kind == QLatin1String("image"))
        return {{QStringLiteral("png"), tr("PNG")}, {QStringLiteral("jpg"), tr("JPG")}, {QStringLiteral("webp"), tr("WEBP")}, {QStringLiteral("avif"), tr("AVIF")}};
    if (kind == QLatin1String("video"))
        return {{QStringLiteral("mp4"), tr("MP4 (H.264)")}, {QStringLiteral("webm"), tr("WEBM")}, {QStringLiteral("mp3"), tr("MP3 (sound only)")}, {QStringLiteral("opus"), tr("OPUS (sound only)")}};
    if (kind == QLatin1String("audio"))
        return {{QStringLiteral("mp3"), tr("MP3")}, {QStringLiteral("opus"), tr("OPUS")}};
    return {};
}

bool ConvertJob::available(const QString &format)
{
    static const bool magick = !QStandardPaths::findExecutable(QStringLiteral("magick")).isEmpty();
    static const bool ffmpeg = !QStandardPaths::findExecutable(QStringLiteral("ffmpeg")).isEmpty();
    return isPictureFormat(format) ? magick : ffmpeg;
}

QString ConvertJob::outputFor(const QString &path, const QString &format)
{
    const QFileInfo fi(path);
    const QString base = fi.absolutePath() + QLatin1Char('/') + fi.completeBaseName();
    for (int n = 1;; ++n) {
        const QString out = base + (n == 1 ? tr(" (converted)") : tr(" (converted %1)").arg(n)) + QLatin1Char('.') + format;
        if (!QFileInfo::exists(out))
            return out;
    }
}

void ConvertJob::start()
{
    setTotalAmount(Files, qulonglong(m_paths.size()));
    next();
}

void ConvertJob::next()
{
    ++m_at;
    if (m_at >= m_paths.size()) {
        setPercent(100);
        emitResult();
        return;
    }
    const QString in = m_paths.at(m_at);
    m_out = outputFor(in, m_format);
    m_errors.clear();
    m_pending.clear();
    m_duration = 0;
    Q_EMIT description(this, tr("Converting"), qMakePair(tr("Source"), in), qMakePair(tr("Destination"), m_out));
    report(0);
    QStringList args;
    QString program;
    if (isPictureFormat(m_format)) {
        // the first picture of a moving GIF or a many-page TIFF; turned upright as the camera says
        program = QStringLiteral("magick");
        args << in + QStringLiteral("[0]") << QStringLiteral("-auto-orient");
        if (m_format == QLatin1String("jpg"))
            args << QStringLiteral("-quality") << QStringLiteral("92") << QStringLiteral("-background") << QStringLiteral("white")
                 << QStringLiteral("-flatten"); // JPG has no see-through parts: white behind them, not black
        args << m_out;
    } else {
        program = QStringLiteral("ffmpeg");
        // -n: never write over a file (the name was free a moment ago; this keeps it so)
        args << QStringLiteral("-hide_banner") << QStringLiteral("-nostdin") << QStringLiteral("-n") << QStringLiteral("-i") << in;
        if (m_format == QLatin1String("mp4"))
            args << QStringLiteral("-c:v") << QStringLiteral("libx264") << QStringLiteral("-preset") << QStringLiteral("medium") << QStringLiteral("-crf")
                 << QStringLiteral("20") << QStringLiteral("-pix_fmt") << QStringLiteral("yuv420p") << QStringLiteral("-c:a") << QStringLiteral("aac")
                 << QStringLiteral("-b:a") << QStringLiteral("192k") << QStringLiteral("-movflags") << QStringLiteral("+faststart");
        else if (m_format == QLatin1String("webm"))
            args << QStringLiteral("-c:v") << QStringLiteral("libvpx-vp9") << QStringLiteral("-crf") << QStringLiteral("32") << QStringLiteral("-b:v")
                 << QStringLiteral("0") << QStringLiteral("-row-mt") << QStringLiteral("1") << QStringLiteral("-c:a") << QStringLiteral("libopus")
                 << QStringLiteral("-b:a") << QStringLiteral("128k");
        else if (m_format == QLatin1String("mp3"))
            args << QStringLiteral("-vn") << QStringLiteral("-c:a") << QStringLiteral("libmp3lame") << QStringLiteral("-q:a") << QStringLiteral("2");
        else
            args << QStringLiteral("-vn") << QStringLiteral("-c:a") << QStringLiteral("libopus") << QStringLiteral("-b:a") << QStringLiteral("160k");
        args << QStringLiteral("-progress") << QStringLiteral("pipe:1") << QStringLiteral("-nostats") << m_out;
    }
    // a long video keeps every core busy: politely, so the rest of the desktop (or a game) stays smooth
    args.prepend(program);
    args.prepend(QStringLiteral("10"));
    args.prepend(QStringLiteral("-n"));
    m_proc.start(QStringLiteral("nice"), args);
}

void ConvertJob::onOutput()
{
    // ffmpeg -progress: "out_time_us=12345678" lines
    m_pending += m_proc.readAllStandardOutput();
    qsizetype nl;
    while ((nl = m_pending.indexOf('\n')) >= 0) {
        const QByteArray line = m_pending.left(nl).trimmed();
        m_pending.remove(0, nl + 1);
        if (line.startsWith("out_time_us=") && m_duration > 0) {
            const double secs = line.mid(12).toDouble() / 1e6;
            report(qBound(0.0, secs / m_duration, 1.0));
        }
    }
}

void ConvertJob::report(double fraction)
{
    if (m_paths.isEmpty())
        return;
    setProcessedAmount(Files, qulonglong(m_at));
    setPercent(qulonglong(qBound(0.0, (m_at + fraction) * 100.0 / m_paths.size(), 100.0)));
}

void ConvertJob::onFinished(int code, QProcess::ExitStatus status)
{
    if (m_killed)
        return;
    if (status != QProcess::NormalExit || code != 0 || !QFileInfo::exists(m_out)) {
        // the tool's last lines say why ("Invalid data found when processing input")
        QStringList lines = QString::fromUtf8(m_errors).split(QLatin1Char('\n'), Qt::SkipEmptyParts);
        while (lines.size() > 4)
            lines.removeFirst();
        if (m_proc.error() == QProcess::FailedToStart)
            lines = {tr("The converting program could not be started.")};
        // nothing half done stays: the name was free before, so the file is ours (unless ffmpeg refused because
        // another program made a file of that name meanwhile: that one is not ours to remove)
        if (!m_errors.contains("already exists"))
            QFile::remove(m_out);
        setError(UserDefinedError);
        setErrorText(tr("“%1”: %2").arg(QFileInfo(m_paths.at(m_at)).fileName(), lines.join(QLatin1Char('\n')).trimmed()));
        emitResult();
        return;
    }
    m_made.append(m_out);
    next();
}

bool ConvertJob::doKill()
{
    m_killed = true;
    if (m_proc.state() != QProcess::NotRunning) {
        m_proc.kill(); // nice passes the signal on: it became the converting program itself (exec)
        m_proc.waitForFinished(3000);
        if (m_at >= 0 && m_at < m_paths.size())
            QFile::remove(m_out);
    }
    return true;
}
