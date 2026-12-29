#pragma once

#include <QList>
#include <QRegularExpression>
#include <QString>
#include <algorithm>
#include <cmath>

// Timed lyrics (.lrc): lines like "[01:02.50]words", several time stamps on one line ("[00:10][01:10]chorus"),
// and an optional "[offset:+250]" (milliseconds; positive = the words come earlier). Other tags ([ar:], [ti:] …)
// and untimed lines are left out. The result is sorted by time.
namespace Lrc {

struct Line {
    double time; // seconds
    QString text;
};

inline QList<Line> parse(const QString &content)
{
    static const QRegularExpression stamp(QStringLiteral(R"(\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\])"));
    static const QRegularExpression offsetTag(QStringLiteral(R"(\[offset:\s*([+-]?\d+)\s*\])"), QRegularExpression::CaseInsensitiveOption);
    double offset = 0;
    if (const auto m = offsetTag.match(content); m.hasMatch())
        offset = m.captured(1).toDouble() / 1000.0;
    QList<Line> out;
    const QStringList lines = content.split(QLatin1Char('\n'));
    for (QString line : lines) {
        line = line.trimmed();
        QList<double> times;
        qsizetype pos = 0;
        // the stamps stand at the front of the line, one after the other
        while (true) {
            const auto m = stamp.match(line, pos, QRegularExpression::NormalMatch, QRegularExpression::AnchorAtOffsetMatchOption);
            if (!m.hasMatch())
                break;
            const QString frac = m.captured(3);
            double secs = m.captured(1).toDouble() * 60 + m.captured(2).toDouble();
            if (!frac.isEmpty())
                secs += frac.toDouble() / std::pow(10.0, frac.size());
            times.append(secs);
            pos = m.capturedEnd();
        }
        if (times.isEmpty())
            continue;
        const QString text = line.mid(pos).trimmed();
        for (double t : times)
            out.append({qMax(0.0, t - offset), text});
    }
    std::stable_sort(out.begin(), out.end(), [](const Line &a, const Line &b) { return a.time < b.time; });
    return out;
}

// the line being sung at `time` (-1 before the first)
inline int lineAt(const QList<Line> &lines, double time)
{
    const auto it = std::upper_bound(lines.cbegin(), lines.cend(), time, [](double t, const Line &l) { return t < l.time; });
    return int(it - lines.cbegin()) - 1;
}

} // namespace Lrc
