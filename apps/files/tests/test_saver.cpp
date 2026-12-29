// The edit mode of Nakazora View: what was picked (Editor) and what is written (starview-save, jpegtran, ImageMagick), and its player.
// Runs through tests/run.sh like the other tests: replacing a file uses the recycle bin.
#include "../src/viewer/editor.h"
#include "../src/viewer/mpvitem.h"

#include <QCryptographicHash>
#include <QDir>
#include <QDirIterator>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QImageReader>
#include <QImageWriter>
#include <QProcess>
#include <QRandomGenerator>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>
#include <cerrno>
#include <cstring>
#include <sys/syscall.h>
#include <sys/xattr.h>
#include <unistd.h>

namespace {
int g_refuse = 0; // how many times the drive refuses to give a finished file its name

QByteArray out(const QString &program, const QStringList &args)
{
    QProcess p;
    p.start(program, args);
    if (!p.waitForFinished(120000) || p.exitStatus() != QProcess::NormalExit || p.exitCode() != 0)
        qWarning("%s %s: %s", qPrintable(program), qPrintable(args.join(QLatin1Char(' '))), p.readAllStandardError().constData());
    return p.readAllStandardOutput();
}
void ffmpeg(const QStringList &args)
{
    out(QStringLiteral("ffmpeg"), QStringList{QStringLiteral("-v"), QStringLiteral("error"), QStringLiteral("-nostdin"), QStringLiteral("-y")} + args);
}
// one line a frame: its time and a sum of its pixels
QList<QByteArray> frames(const QString &file, const QString &filter = {})
{
    QStringList a{QStringLiteral("-v"), QStringLiteral("error"), QStringLiteral("-i"), file, QStringLiteral("-map"), QStringLiteral("0:v:0")};
    if (!filter.isEmpty())
        a << QStringLiteral("-vf") << filter;
    a << QStringLiteral("-fps_mode") << QStringLiteral("passthrough") << QStringLiteral("-enc_time_base") << QStringLiteral("demux") << QStringLiteral("-f") << QStringLiteral("framemd5") << QStringLiteral("-");
    QList<QByteArray> l;
    for (const QByteArray &line : out(QStringLiteral("ffmpeg"), a).split('\n'))
        if (!line.isEmpty() && !line.startsWith('#'))
            l.append(line.split(',').last().trimmed());
    return l;
}
QByteArray asked(const QString &file, const QString &what)
{
    return out(QStringLiteral("ffprobe"), {QStringLiteral("-v"), QStringLiteral("error"), QStringLiteral("-show_entries"), what, QStringLiteral("-of"), QStringLiteral("csv=p=0"), file}).trimmed();
}
QImage shownOf(const QString &file, const QByteArray &format = {})
{
    QImageReader r(file);
    r.setDecideFormatFromContent(true);
    r.setAutoTransform(true);
    if (!format.isEmpty() && r.format() != format)
        return {};
    return r.read().convertToFormat(QImage::Format_ARGB32);
}
// a picture in which every place looks different
QImage pattern(int w, int h)
{
    QImage i(w, h, QImage::Format_RGB32);
    for (int y = 0; y < h; ++y)
        for (int x = 0; x < w; ++x)
            i.setPixel(x, y, qRgb(x * 255 / w, y * 255 / h, ((x / 7 + y / 5) % 2) * 200));
    return i;
}
QImage turned(const QImage &i, const Orient &o)
{
    QTransform t;
    t.rotate(90 * o.turn);
    const QImage r = i.transformed(t);
    return o.mirror ? r.transformed(QTransform::fromScale(-1, 1)) : r;
}
}

// stands in for the C library's own, so that a test can have a drive refuse
extern "C" int renameat2(int fromDir, const char *from, int toDir, const char *to, unsigned flags) noexcept
{
    if (g_refuse > 0 && strstr(from, ".saving-")) {
        --g_refuse;
        errno = EIO;
        return -1;
    }
    return int(::syscall(SYS_renameat2, fromDir, from, toDir, to, flags));
}

class TestSaver : public QObject
{
    Q_OBJECT
    QTemporaryDir m_dir;
    QString m_film; // 4 s, 30 a second, a key frame every second, reordered frames, sound

    QString at(const QString &name) const { return m_dir.filePath(name); }
    QString copyOf(const QString &file, const QString &name)
    {
        QFile::remove(at(name));
        QFile::copy(file, at(name));
        return at(name);
    }
    void open(Editor &e, const QString &path, bool video, const QString &saveTo = {})
    {
        e.open(path, video, saveTo);
        QTRY_VERIFY_WITH_TIMEOUT(e.ready() || !e.error().isEmpty(), 20000);
        QCOMPARE(e.error(), QString());
    }
    // the new file, or "" with the reason in the editor
    QString save(Editor &e, bool replace = false)
    {
        QSignalSpy done(&e, &Editor::saved), state(&e, &Editor::savingChanged);
        e.save(replace);
        if (!e.saving())
            return {};
        if (!QTest::qWaitFor([&] { return !e.saving(); }, 120000))
            return {};
        return done.isEmpty() ? QString() : done.first().first().toString();
    }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY2(qEnvironmentVariableIsSet("STARFILES_TEST_OK"), "start it with tests/run.sh");
        QVERIFY(m_dir.isValid());
        QVERIFY(QDir().mkpath(qEnvironmentVariable("XDG_DATA_HOME") + QStringLiteral("/Trash/files"))); // Qt wants the home bin to be there, whichever it uses
        qputenv("PATH", QByteArray(SAVER_DIR) + ':' + qgetenv("PATH"));
        QVERIFY(!Editor::helper().isEmpty());
        m_film = at(QStringLiteral("film.mp4"));
        ffmpeg({"-f", "lavfi", "-i", "testsrc2=s=320x180:r=30:d=4", "-f", "lavfi", "-t", "4", "-i", "anoisesrc=r=48000:a=0.2:d=4:seed=3", "-c:v", "libx264", "-g", "30", "-pix_fmt", "yuv420p",
                "-c:a", "aac", "-metadata", "title=Hello", "-shortest", m_film});
        QCOMPARE(frames(m_film).size(), 120);
    }

    void turnsAgreeWithPictures()
    {
        const QImage p = pattern(30, 20);
        for (int t = 0; t < 4; ++t)
            for (const bool m : {false, true}) {
                const Orient o{t, m};
                const QImage whole = turned(p, o);
                const QRect r(3, 5, 11, 7);
                QCOMPARE(whole.copy(o.map(r, p.size())), turned(p.copy(r), o));
                QCOMPARE(o.unmap(o.map(r, p.size()), whole.size()), r);
                for (int t2 = 0; t2 < 4; ++t2)
                    for (const bool m2 : {false, true})
                        QCOMPARE(turned(whole, {t2, m2}), turned(p, Orient{t2, m2}.after(o)));
            }
    }

    void mirroredFiles()
    {
        QVERIFY(!Orient::mirroredFile(m_film));
        const auto noted = [this](const QString &name, const QStringList &how) {
            ffmpeg(how + QStringList{QStringLiteral("-i"), m_film, QStringLiteral("-c"), QStringLiteral("copy"), at(name)});
            return at(name);
        };
        QVERIFY(Orient::mirroredFile(noted(QStringLiteral("h.mp4"), {QStringLiteral("-display_hflip")})));
        QVERIFY(Orient::mirroredFile(noted(QStringLiteral("v.mov"), {QStringLiteral("-display_vflip")})));
        QVERIFY(Orient::mirroredFile(noted(QStringLiteral("hr.mp4"), {QStringLiteral("-display_rotation"), QStringLiteral("90"), QStringLiteral("-display_hflip")})));
        QVERIFY(!Orient::mirroredFile(noted(QStringLiteral("r.mp4"), {QStringLiteral("-display_rotation"), QStringLiteral("90")})));
        // cut short anywhere, or something else: no answer, no crash
        QFile whole(at(QStringLiteral("h.mp4")));
        QVERIFY(whole.open(QIODevice::ReadOnly));
        const QByteArray all = whole.readAll();
        for (qsizetype n = 0; n < all.size(); n += 997) {
            QFile part(at(QStringLiteral("part.mp4")));
            QVERIFY(part.open(QIODevice::WriteOnly));
            part.write(all.last(n));
            part.close();
            Orient::mirroredFile(part.fileName());
        }
        QVERIFY(!Orient::mirroredFile(at(QStringLiteral("not there"))));
    }

    void partsOfAVideo()
    {
        Editor e;
        open(e, m_film, true);
        QCOMPARE(e.pictureSize(), QSize(320, 180));
        QVERIFY(qAbs(e.length() - 4) < 0.001);
        QVERIFY(!e.edited());
        e.split(1.51); // between two frames: the one that is shown then starts the new part
        QVERIFY(!e.edited()); // splitting alone changes nothing
        e.split(2.5);
        e.split(2.5);
        QCOMPARE(e.parts().size(), 3);
        QCOMPARE(e.partAt(1.49), 0);
        QCOMPARE(e.partAt(1.5), 1);
        e.togglePart(1);
        QVERIFY(e.edited());
        QVERIFY(qAbs(e.newLength() - 3) < 0.001);
        QVERIFY(e.playFrom(1.4) == -1);
        QVERIFY(qAbs(e.playFrom(1.4667) - 2.5) < 0.001); // the last frame that stays: on to the next part
        QVERIFY(qAbs(e.playFrom(2.0) - 2.5) < 0.001);
        QVERIFY(e.playFrom(3.9667) == -2);
        e.togglePart(0);
        e.togglePart(2);
        QVERIFY(!e.error().isEmpty()); // one part has to stay
        QVERIFY(e.parts().at(2).toMap().value(QStringLiteral("kept")).toBool());
        e.undo();
        QVERIFY(qAbs(e.newLength() - 3) < 0.001);
        e.startHere(1.0);
        e.endHere(3.0); // this frame stays
        QVERIFY(qAbs(e.newLength() - (3 + 1 / 30.0 - 1 - 1)) < 0.001);
        QCOMPARE(e.moveEdge(0, 5), 1.0); // never past the next line
        while (e.canUndo())
            e.undo();
        QVERIFY(!e.edited());
        e.begin();
        e.moveEdge(0, 0.5);
        e.moveEdge(0, 0.7);
        e.end();
        e.undo(); // a drag is one step
        QVERIFY(!e.edited());
        QVERIFY(!e.canUndo());
    }

    // a deleted part leaves the strip: what lies on both sides of it meets, and all is as long as the saved video will be
    void deletedPartsLeaveTheStrip()
    {
        const auto near = [](double a, double b) { return qAbs(a - b) < 0.001; };
        const double frame = 1 / 30.0;
        Editor e;
        open(e, m_film, true);
        QVERIFY(near(e.stripLength(), 4));
        QVERIFY(near(e.newTime(2.2), 2.2));
        e.split(1);
        e.split(2.5);
        e.togglePart(1);
        QVERIFY(near(e.stripLength(), 2.5));
        QVERIFY(near(e.newLength(), 2.5));
        QCOMPARE(e.strip().size(), 2);
        QCOMPARE(e.joints().size(), 1);
        QVERIFY(near(e.joints().at(0).toMap().value(QStringLiteral("length")).toDouble(), 1.5));
        // moments and places
        QVERIFY(near(e.toStrip(0.5), 0.5));
        QVERIFY(near(e.toStrip(3), 1.5));
        for (const double gone : {1.0, 1.7, 2.4999})
            QVERIFY(near(e.toStrip(gone), 1) && near(e.newTime(gone), 1));
        QVERIFY(near(e.fromStrip(1.5), 3));
        QVERIFY(near(e.frameOnStrip(1), 2.5));
        QVERIFY(near(e.frameOnStrip(1 - 1e-9), 1 - frame)); // a hair before the joint: the last frame on its left
        QVERIFY(near(e.frameOnStrip(-3), 0));
        QVERIFY(near(e.frameOnStrip(99), 4 - frame));
        QVERIFY(e.onStrip(1 - frame));
        QVERIFY(!e.onStrip(1));
        QVERIFY(!e.onStrip(2.5 - frame));
        QVERIFY(e.onStrip(2.5));
        // frame by frame over the joint; from a deleted frame to the first one after it
        QVERIFY(near(e.frameStep(1 - frame, 1), 2.5));
        QVERIFY(near(e.frameStep(2.5, -1), 1 - frame));
        QVERIFY(near(e.frameStep(1.7, 0), 2.5));
        QVERIFY(near(e.frameStep(4, 0), 4 - frame));
        // the part beside it, then all of it back
        e.split(3);
        QCOMPARE(e.parts().size(), 4);
        e.togglePart(2);
        QCOMPARE(e.joints().size(), 1);
        QVERIFY(near(e.stripLength(), 2));
        e.bringBack(0);
        QVERIFY(near(e.stripLength(), 4));
        QCOMPARE(e.parts().size(), 4); // still split there, so it can be adjusted
        QVERIFY(!e.edited());
        e.undo();
        QVERIFY(near(e.stripLength(), 2));
        e.undo();
        QVERIFY(near(e.stripLength(), 2.5));
    }

    void deletedFirstAndLastPart()
    {
        const auto near = [](double a, double b) { return qAbs(a - b) < 0.001; };
        const double frame = 1 / 30.0;
        Editor e;
        open(e, m_film, true);
        e.startHere(0.5);
        QVERIFY(near(e.stripLength(), 4)); // what is trimmed stays, to go back to
        QVERIFY(near(e.newTime(1.5), 1));
        e.split(1);
        e.togglePart(0); // takes what was trimmed before it along
        QVERIFY(near(e.stripLength(), 3));
        QVERIFY(near(e.toStrip(e.parts().first().toMap().value(QStringLiteral("from")).toDouble()), 0));
        QVERIFY(near(e.firstKept(), 1));
        QVERIFY(near(e.frameOnStrip(0), 1));
        e.split(3);
        e.togglePart(int(e.parts().size()) - 1);
        QVERIFY(near(e.stripLength(), 2));
        QVERIFY(near(e.frameStep(4, 0), 3 - frame));
        const auto now = e.parts();
        // the ends at the ends: nothing to trim, nothing to undo
        e.startHere(1);
        e.endHere(3 - frame);
        e.begin();
        e.moveEdge(0, e.fromStrip(-1));
        e.moveEdge(int(now.size()), e.fromStrip(9));
        e.end();
        QCOMPARE(e.parts(), now);
        // trimmed and let go all the way out again
        e.begin();
        e.moveEdge(0, e.fromStrip(0.5));
        QVERIFY(near(e.newLength(), 1.5));
        QVERIFY(near(e.stripLength(), 2));
        e.moveEdge(0, e.fromStrip(-1));
        e.moveEdge(int(e.parts().size()), e.fromStrip(1.5));
        QVERIFY(near(e.newLength(), 1.5));
        e.moveEdge(int(e.parts().size()), e.fromStrip(9));
        e.end();
        QVERIFY(near(e.newLength(), 2));
        e.bringBack(1);
        e.bringBack(0);
        QVERIFY(near(e.stripLength(), 4));
        QVERIFY(!e.edited());
    }

    // trimming past a deleted part, and dragging the end back out over it: it stays deleted
    void trimmedPastADeletedPart()
    {
        const auto near = [](double a, double b) { return qAbs(a - b) < 0.001; };
        Editor e;
        open(e, copyOf(m_film, QStringLiteral("past.mp4")), true);
        e.split(1);
        e.split(2);
        e.togglePart(1);
        e.startHere(3);
        QVERIFY(near(e.newLength(), 1));
        QVERIFY(near(e.stripLength(), 3));
        e.begin();
        e.moveEdge(0, e.fromStrip(0.5));
        e.split(0.7); // not while an end is held
        e.togglePart(0);
        e.end();
        QVERIFY(near(e.newLength(), 2.5));
        QCOMPARE(e.joints().size(), 1);
        const QString made = save(e);
        const QList<QByteArray> was = frames(m_film), is = frames(made);
        QCOMPARE(is.size(), 75);
        QCOMPARE(is.mid(15), was.mid(60));
    }

    // whatever is done in whatever order: strip, parts and saved length agree, and undo leads back through every step
    void editsInAnyOrder()
    {
        Editor e;
        open(e, m_film, true);
        QRandomGenerator dice(7);
        const auto value = [](const QVariant &v, const char *key) { return v.toMap().value(QLatin1String(key)).toDouble(); };
        const auto all = [&e] { return QVariantList{e.parts(), e.strip(), e.joints()}; };
        for (int round = 0; round < 60; ++round) {
            QList<QVariantList> steps;
            for (int i = 0; i < 25; ++i) {
                const QVariantList before = all();
                const double t = e.frameOnStrip(dice.bounded(e.stripLength()));
                switch (dice.bounded(7)) {
                case 0: case 1: e.split(t); break;
                case 2: e.togglePart(e.partAt(t)); break;
                case 3: e.startHere(t); break;
                case 4: e.endHere(t); break;
                case 5: e.bringBack(int(dice.bounded(3))); break;
                default:
                    e.begin();
                    const int edge = int(dice.bounded(int(e.parts().size()) + 1));
                    const bool last = edge == e.parts().size(); // its number changes when it is moved over deleted parts
                    for (int k = 0; k < 3; ++k)
                        e.moveEdge(last ? int(e.parts().size()) : edge, e.fromStrip(dice.bounded(e.stripLength())));
                    e.end();
                }
                if (all() != before)
                    steps.append(before);
                double strip = 0, gone = 0, kept = 0, last = -1;
                for (const QVariant &v : e.strip()) {
                    QVERIFY(value(v, "from") > last && value(v, "to") > value(v, "from"));
                    last = value(v, "to");
                    strip += value(v, "to") - value(v, "from");
                }
                for (const QVariant &v : e.joints())
                    gone += value(v, "length");
                const QVariantList parts = e.parts();
                for (int k = 0; k < parts.size(); ++k) {
                    QVERIFY(value(parts.at(k), "to") > value(parts.at(k), "from"));
                    QVERIFY(k == 0 || value(parts.at(k), "from") == value(parts.at(k - 1), "to"));
                    if (parts.at(k).toMap().value(QStringLiteral("kept")).toBool())
                        kept += value(parts.at(k), "to") - value(parts.at(k), "from");
                }
                QVERIFY(kept > 0.03);
                QVERIFY(qAbs(strip - e.stripLength()) < 1e-6 && qAbs(strip + gone - e.length()) < 1e-6);
                QVERIFY(qAbs(kept - e.newLength()) < 1e-6 && kept < strip + 1e-6);
                double place = -1;
                for (int f = 0; f < 120; ++f) {
                    const double at = e.frameNear(f / 30.0);
                    QVERIFY(e.toStrip(at) >= place);
                    place = e.toStrip(at);
                    if (e.onStrip(at))
                        QCOMPARE(e.frameOnStrip(place + 1e-9), at);
                    else
                        QVERIFY(e.onStrip(e.frameStep(at, 0)));
                }
            }
            while (e.canUndo()) {
                e.undo();
                QVERIFY(!steps.isEmpty()); // no step without anything to see
                QCOMPARE(all(), steps.takeLast());
            }
            QVERIFY(steps.isEmpty());
            QVERIFY(!e.edited());
        }
    }

    void picturesOfWhatIsLeft()
    {
        QString film = m_film;
        const auto pictures = [&film](const QStringList &parts, const QString &count, int *code = nullptr) {
            QProcess p;
            p.start(Editor::helper(), QStringList{QStringLiteral("--strip"), film, count, QStringLiteral("36")} + parts);
            p.waitForFinished(20000);
            if (code)
                *code = p.exitCode();
            QList<QByteArray> out;
            QByteArray all = p.readAllStandardOutput();
            while (!all.isEmpty()) {
                const qsizetype line = all.indexOf('\n') + 1;
                const QList<QByteArray> head = all.first(line).split(' ');
                const qsizetype size = head.value(2).toInt() * head.value(3).toInt() * 4;
                out.append(all.mid(line, size));
                all.remove(0, line + size);
            }
            return out;
        };
        const QList<QByteArray> whole = pictures({}, QStringLiteral("4")); // at 0.5, 1.5, 2.5 and 3.5
        const QList<QByteArray> left = pictures({QStringLiteral("1"), QStringLiteral("2"), QStringLiteral("3"), QStringLiteral("4")}, QStringLiteral("2"));
        QCOMPARE(whole.size(), 4);
        QCOMPARE(left.size(), 2);
        QCOMPARE(left.at(1), whole.at(3));
        int code = 0;
        pictures({QStringLiteral("2"), QStringLiteral("1")}, QStringLiteral("2"), &code);
        QCOMPARE(code, 2);
        // few frames a second: the picture is that of the frame shown at the moment, never of the deleted one after it
        film = at(QStringLiteral("slow.mp4"));
        ffmpeg({"-f", "lavfi", "-i", "testsrc2=s=320x180:r=1:d=10", "-c:v", "libx264", "-g", "4", "-pix_fmt", "yuv420p", film});
        const QList<QByteArray> each = pictures({}, QStringLiteral("10"));
        QCOMPARE(QSet<QByteArray>(each.begin(), each.end()).size(), 10);
        const QList<QByteArray> some = pictures({QStringLiteral("0"), QStringLiteral("3"), QStringLiteral("6"), QStringLiteral("10")}, QStringLiteral("14"));
        QCOMPARE(some.size(), 14);
        for (int i = 0; i < 14; ++i) {
            const double moment = (i + 0.5) / 2;
            QCOMPARE(each.indexOf(some.at(i)), int(moment < 3 ? moment : moment + 3));
        }
    }

    void deletedPartsAtKeyFrames()
    {
        const QString film = at(QStringLiteral("parts.webm"));
        ffmpeg({"-i", m_film, "-an", "-c:v", "libvpx", "-g", "30", "-deadline", "realtime", film});
        Editor e;
        open(e, film, true);
        e.split(1.2);
        e.split(2.7);
        e.togglePart(1);
        e.setSnap(true);
        QVERIFY(qAbs(e.stripLength() - 2) < 0.05); // from the second key frame to the fourth
        QVERIFY(qAbs(e.newLength() - e.stripLength()) < 0.001);
        e.undo();
        QVERIFY(qAbs(e.stripLength() - 2.5) < 0.05);
        e.undo();
        e.bringBack(0);
        e.split(1.4);
        e.togglePart(1); // too short to have a key frame near both its ends
        e.setSnap(true);
        QVERIFY(qAbs(e.stripLength() - e.length()) < 0.001);
        QVERIFY(e.joints().isEmpty());
    }

    // one drag out over a joint and back again, at both ends; a line between two parts still stops it
    void endsMoveOverJoints()
    {
        const auto near = [](double a, double b) { return qAbs(a - b) < 0.02; };
        Editor e;
        open(e, m_film, true);
        e.split(1);
        e.split(2);
        e.togglePart(1); // 3 s are left, the joint is at 1 s
        e.begin();
        for (const double at : {0.5, 2.2, 0.4, 1.5})
            QVERIFY(near(e.toStrip(e.moveEdge(0, e.fromStrip(at))), at));
        QVERIFY(near(e.newLength(), 1.5));
        e.moveEdge(0, 0);
        for (const double at : {2.5, 0.7, 2.0, 0.6})
            QVERIFY(near(e.toStrip(e.moveEdge(int(e.parts().size()), e.fromStrip(at))), at));
        QVERIFY(near(e.newLength(), 0.6));
        e.moveEdge(int(e.parts().size()), 4);
        e.end();
        QVERIFY(near(e.newLength(), 3));
        e.split(3); // at 2 s on the strip
        e.begin();
        QVERIFY(near(e.toStrip(e.moveEdge(0, e.fromStrip(1.8))), 1.8));
        QVERIFY(near(e.toStrip(e.moveEdge(0, e.fromStrip(2.5))), 1.8));
        e.end();
    }

    void cropBox()
    {
        Editor e;
        open(e, m_film, true);
        e.begin();
        e.dragCrop(-1, -1, 41, 21);
        e.end();
        QCOMPARE(e.crop(), QRect(40, 20, 280, 160)); // whole pairs of pixels
        e.begin();
        e.dragCrop(0, 0, 500, -50); // moved: stops at the edges
        e.end();
        QCOMPARE(e.crop(), QRect(40, 0, 280, 160));
        e.setAspect(1);
        QCOMPARE(e.crop().size(), QSize(180, 180));
        e.begin();
        e.dragCrop(1, 1, 0, 0); // never smaller than it can be saved
        e.end();
        QCOMPARE(e.crop().size(), QSize(64, 64));
        const QRect before = e.crop();
        e.rotate(1);
        QCOMPARE(e.pictureSize(), QSize(180, 320));
        e.flip(false);
        e.flip(true);
        e.rotate(1);
        QCOMPARE(e.crop(), before);
        QCOMPARE(e.turn(), 0);
        e.clearCrop();
        QVERIFY(!e.edited());
        e.setNewSize(0, 90);
        QCOMPARE(e.newSize(), QSize(160, 90));
        e.setNewSize(320, 0);
        QVERIFY(!e.edited());
    }

    void cutIsExactAndCopied()
    {
        Editor e;
        open(e, copyOf(m_film, QStringLiteral("cut.mp4")), true);
        e.startHere(0.5);
        e.split(1.5);
        e.split(2.2);
        e.togglePart(1);
        const QString made = save(e);
        QCOMPARE(made, at(QStringLiteral("cut (edited).mp4")));
        const QList<QByteArray> was = frames(m_film), is = frames(made);
        QCOMPARE(is.size(), 30 + 54);
        // from the first key frame after a cut on the frames are the very same
        QCOMPARE(is.mid(15, 13), was.mid(30, 13));
        QCOMPARE(is.mid(30 + 24), was.mid(90));
        QCOMPARE(asked(made, QStringLiteral("stream=codec_name,avg_frame_rate")).split('\n').first(), QByteArray("h264,30/1"));
        QVERIFY(qAbs(asked(made, QStringLiteral("format=duration")).toDouble() - 84 / 30.0) < 0.03);
        QCOMPARE(asked(made, QStringLiteral("format_tags=title")), QByteArray("Hello"));
        QCOMPARE(frames(at(QStringLiteral("cut.mp4"))), was);
    }

    // a simple player that takes only the Baseline profile must be able to play the encoded frames as well, and the file's
    // header has to announce what the most demanding of them needs
    void cutKeepsTheProfile()
    {
        const QString file = at(QStringLiteral("base.mp4"));
        ffmpeg({"-i", m_film, "-an", "-c:v", "libx264", "-profile:v", "baseline", "-level", "1.3", "-g", "30", file});
        Editor e;
        open(e, file, true);
        e.startHere(0.5);
        const QString made = save(e);
        QVERIFY(!made.isEmpty());
        QFile f(made);
        QVERIFY(f.open(QIODevice::ReadOnly));
        const QByteArray all = f.readAll();
        const int head = int(all.indexOf("avcC")) + 4;
        QVERIFY(head > 4);
        const auto byte = [&](int i) { return uchar(all.at(head + i)); };
        const int sets = byte(5) & 31;
        QCOMPARE(sets, 2); // the source's and the encoder's
        for (int i = 0, a = 6; i < sets; ++i) {
            QCOMPARE(int(byte(a + 3)), 66);
            QVERIFY(byte(a + 5) <= byte(3));
            a += 2 + (byte(a) << 8 | byte(a + 1));
        }
    }

    void untouchedIsUntouched()
    {
        Editor e;
        open(e, copyOf(m_film, QStringLiteral("turn.mp4")), true);
        e.rotate(1);
        QVERIFY(e.summary().contains(QStringLiteral("Nothing is encoded")));
        QString made = save(e);
        QCOMPARE(frames(made), frames(m_film, QStringLiteral("transpose=clock")));
        // a second turn of the turned one, and back
        open(e, made, true);
        QCOMPARE(e.pictureSize(), QSize(180, 320));
        e.rotate(-1);
        made = save(e);
        QCOMPARE(made, at(QStringLiteral("turn (edited 2).mp4")));
        QCOMPARE(frames(made), frames(m_film));
        open(e, at(QStringLiteral("turn.mp4")), true);
        e.setMute(true);
        made = save(e);
        QCOMPARE(frames(made), frames(m_film));
        QCOMPARE(asked(made, QStringLiteral("stream=codec_type")), QByteArray("video"));
    }

    void cropSizeAndRate()
    {
        Editor e;
        open(e, copyOf(m_film, QStringLiteral("crop.mp4")), true);
        e.setAspect(1);
        QString made = save(e);
        QCOMPARE(asked(made, QStringLiteral("stream=width,height,nb_frames,avg_frame_rate")).split('\n').first(), QByteArray("180,180,30/1,120"));
        open(e, at(QStringLiteral("crop.mp4")), true);
        e.setNewSize(0, 90);
        e.setNewRate(15);
        made = save(e);
        QCOMPARE(asked(made, QStringLiteral("stream=width,height,nb_frames,avg_frame_rate")).split('\n').first(), QByteArray("160,90,15/1,60"));
    }

    void keyFrameCutsInOtherFormats()
    {
        const QString film = at(QStringLiteral("other.webm"));
        ffmpeg({"-i", m_film, "-c:v", "libvpx", "-g", "30", "-deadline", "realtime", "-c:a", "libopus", film});
        Editor e;
        open(e, film, true);
        QVERIFY(e.canSnap());
        e.startHere(1.2);
        QVERIFY(e.summary().contains(QStringLiteral("whole video is encoded")));
        e.setSnap(true);
        QVERIFY(e.summary().contains(QStringLiteral("Nothing is encoded")));
        const double from = e.parts().first().toMap().value(QStringLiteral("from")).toDouble();
        const QString made = save(e);
        const QList<QByteArray> was = frames(film), is = frames(made);
        QCOMPARE(is, was.mid(int(qRound(from * 30))));
        QVERIFY(is.size() < was.size());
    }

    void replaceKeepsTheOriginalInTheBin()
    {
        const QString film = QDir(qEnvironmentVariable("STARFILES_TEST_DRIVE")).filePath(QStringLiteral("mine.mp4"));
        QVERIFY(QFile::copy(m_film, film));
        const QByteArray name = QFile::encodeName(film);
        QCOMPARE(::setxattr(name.constData(), "user.xdg.tags", "Red", 3, 0), 0);
        QVERIFY(QFile::setPermissions(film, QFile::ReadOwner | QFile::WriteOwner));
        Editor e;
        open(e, film, true);
        e.startHere(1);
        QSignalSpy done(&e, &Editor::saved);
        const QString made = save(e, true);
        QCOMPARE(e.error(), QString());
        QCOMPARE(made, film);
        QVERIFY(done.first().at(1).toBool());
        QCOMPARE(frames(film).size(), 90);
        char tags[16] = {};
        QCOMPARE(::getxattr(name.constData(), "user.xdg.tags", tags, sizeof tags), 3);
        QCOMPARE(QFile::permissions(film) & (QFile::ReadGroup | QFile::ReadOther), QFile::Permissions());
        const QDir folder = QFileInfo(film).dir();
        const QStringList bins = folder.entryList({QStringLiteral(".Trash-*")}, QDir::Dirs | QDir::Hidden);
        QCOMPARE(bins.size(), 1);
        QFile old(folder.filePath(bins.first() + QStringLiteral("/files/mine.mp4"))), was(m_film);
        QVERIFY(old.open(QIODevice::ReadOnly) && was.open(QIODevice::ReadOnly));
        QCOMPARE(old.readAll(), was.readAll());
        // nothing half-done is left
        QCOMPARE(folder.entryList(QDir::Files | QDir::Hidden), QStringList{QStringLiteral("mine.mp4")});
    }

    // the original is in the bin already when the drive refuses the new file's name
    void replaceRefusedAtTheLastStep_data()
    {
        QTest::addColumn<int>("times");
        QTest::newRow("once") << 1;
        QTest::newRow("always") << 1000000;
    }
    void replaceRefusedAtTheLastStep()
    {
        QFETCH(int, times);
        QDir drive(qEnvironmentVariable("STARFILES_TEST_DRIVE"));
        QVERIFY(drive.mkpath(QStringLiteral("refused")) && drive.cd(QStringLiteral("refused")));
        const QString film = drive.filePath(QStringLiteral("keep.mp4"));
        QVERIFY(QFile::exists(film) || QFile::copy(m_film, film));
        const QList<QByteArray> was = frames(film);
        Editor e;
        open(e, film, true);
        e.startHere(1);
        g_refuse = times;
        const QString made = save(e, true);
        g_refuse = 0;
        QVERIFY(!e.error().isEmpty());
        QCOMPARE(frames(film), was); // back at its place
        if (times == 1) {
            QCOMPARE(made, drive.filePath(QStringLiteral("keep (edited).mp4")));
            QCOMPARE(frames(made).size(), 90);
            QVERIFY(QFile::remove(made));
        } else {
            QCOMPARE(made, QString());
            QVERIFY(e.edited()); // to try again
        }
        QCOMPARE(drive.entryList(QDir::Files | QDir::Hidden), QStringList{QStringLiteral("keep.mp4")});
        const QDir bin(qEnvironmentVariable("STARFILES_TEST_DRIVE") + QStringLiteral("/.Trash-%1").arg(::getuid()));
        QCOMPARE(QDir(bin.filePath(QStringLiteral("files"))).entryList({QStringLiteral("keep*")}), QStringList());
        QCOMPARE(QDir(bin.filePath(QStringLiteral("info"))).entryList({QStringLiteral("keep*")}), QStringList());
    }

    // files of another app, given as links: an edited copy goes into the folder it named, and nothing of the app's changes
    void savesIntoAnotherFolder()
    {
        QDir().mkpath(at(QStringLiteral("app/stored")));
        QDir().mkpath(at(QStringLiteral("loads")));
        QImage(64, 48, QImage::Format_RGB32).save(at(QStringLiteral("app/stored/2")), "PNG");
        QVERIFY(QFile::copy(m_film, at(QStringLiteral("app/stored/1"))));
        QVERIFY(QFile::link(at(QStringLiteral("app/stored/1")), at(QStringLiteral("app/trip.mp4"))));
        QVERIFY(QFile::link(at(QStringLiteral("app/stored/2")), at(QStringLiteral("app/cat.png"))));
        const auto app = [this] {
            QStringList all;
            QDirIterator it(at(QStringLiteral("app")), QDir::Files | QDir::Hidden | QDir::System, QDirIterator::Subdirectories);
            while (it.hasNext()) {
                const QFileInfo i(it.next());
                QFile f(i.filePath());
                all.append(i.filePath() + (i.isSymLink() ? QStringLiteral(" -> ") + i.symLinkTarget() : QString()) + QLatin1Char(' ')
                           + (f.open(QIODevice::ReadOnly) ? QString::fromLatin1(QCryptographicHash::hash(f.readAll(), QCryptographicHash::Md5).toHex()) : QStringLiteral("gone")));
            }
            all.sort();
            return all;
        };
        const QStringList before = app();
        QCOMPARE(before.size(), 4);
        for (const bool video : {true, false}) {
            const QString link = at(video ? QStringLiteral("app/trip.mp4") : QStringLiteral("app/cat.png"));
            for (const char *number : {"", " 2"}) {
                Editor e;
                open(e, link, video, at(QStringLiteral("loads")));
                e.rotate(1);
                e.save(true); // never in place of the original
                QVERIFY(!e.saving());
                QVERIFY(e.edited());
                QCOMPARE(save(e), at(QStringLiteral("loads/%1 (edited%2).%3").arg(video ? QStringLiteral("trip") : QStringLiteral("cat"), QLatin1String(number), video ? QStringLiteral("mp4") : QStringLiteral("png"))));
                QCOMPARE(app(), before);
            }
            Editor e;
            open(e, link, video, at(QStringLiteral("not there")));
            e.rotate(1);
            QCOMPARE(save(e), QString());
            QVERIFY2(e.error().contains(QStringLiteral("not there")), qPrintable(e.error()));
            QCOMPARE(app(), before);
        }
        QCOMPARE(QDir(at(QStringLiteral("loads"))).entryList(QDir::Files | QDir::Hidden).size(), 4);
        QVERIFY(!QFileInfo(at(QStringLiteral("loads/cat (edited).png"))).isSymLink());
    }

    void copiesIntoAnotherFolder()
    {
        QDir().mkpath(at(QStringLiteral("own")));
        QDir().mkpath(at(QStringLiteral("copies")));
        QFile f(at(QStringLiteral("own/stored")));
        QVERIFY(f.open(QIODevice::WriteOnly));
        QByteArray all(3'000'017, 'x');
        all[2'999'999] = 'y';
        f.write(all);
        f.close();
        QVERIFY(QFile::setPermissions(f.fileName(), QFile::ReadOwner)); // the copy is an ordinary file all the same
        const QString link = at(QStringLiteral("own/pic.of.us.jpg"));
        QVERIFY(QFile::link(f.fileName(), link));
        QString error;
        for (const char *name : {"pic.of.us.jpg", "pic.of.us (1).jpg", "pic.of.us (2).jpg"}) {
            const QString made = Editor::copyInto(link, at(QStringLiteral("copies")), &error);
            QCOMPARE(made, at(QStringLiteral("copies/") + QLatin1String(name)));
            QVERIFY(!QFileInfo(made).isSymLink());
            QVERIFY(QFileInfo(made).isWritable());
            QFile c(made);
            QVERIFY(c.open(QIODevice::ReadOnly));
            QCOMPARE(c.readAll(), all);
        }
        QCOMPARE(error, QString());
        QCOMPARE(QFileInfo(link).symLinkTarget(), f.fileName());
        QCOMPARE(Editor::copyInto(link, at(QStringLiteral("nowhere")), &error), QString());
        QVERIFY(error.contains(QStringLiteral("nowhere")));
        QVERIFY(QFile::remove(f.fileName()));
        QCOMPARE(Editor::copyInto(link, at(QStringLiteral("copies")), &error), QString()); // the link leads nowhere now
        QVERIFY(!error.isEmpty());
        QCOMPARE(QDir(at(QStringLiteral("copies"))).entryList(QDir::Files | QDir::Hidden).size(), 3);
    }

    void nothingIsLeftWhenItFails()
    {
        QDir(m_dir.path()).mkdir(QStringLiteral("shut"));
        const QString film = copyOf(m_film, QStringLiteral("shut/a.mp4"));
        Editor e;
        open(e, film, true);
        e.setAspect(1);
        QVERIFY(QFile::setPermissions(at(QStringLiteral("shut")), QFile::ReadOwner | QFile::ExeOwner));
        QCOMPARE(save(e, true), QString());
        QVERIFY(QFile::setPermissions(at(QStringLiteral("shut")), QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));
        QVERIFY(!e.error().isEmpty());
        QVERIFY(e.edited()); // what was picked is still there
        QCOMPARE(QDir(at(QStringLiteral("shut"))).entryList(QDir::Files | QDir::Hidden), QStringList{QStringLiteral("a.mp4")});
        // stopped by the person
        QSignalSpy progress(&e, &Editor::progressChanged);
        e.save(false);
        QTRY_VERIFY(progress.size() > 1);
        e.cancelSave();
        QTRY_VERIFY(!e.saving());
        QCOMPARE(e.error(), QString());
        QCOMPARE(QDir(at(QStringLiteral("shut"))).entryList(QDir::Files | QDir::Hidden), QStringList{QStringLiteral("a.mp4")});
    }

    void jpegCropsWithoutLoss_data()
    {
        QTest::addColumn<int>("exif");
        for (int i = 1; i <= 8; ++i)
            QTest::addRow("%d", i) << i;
    }
    void jpegCropsWithoutLoss()
    {
        QFETCH(int, exif);
        const QString photo = at(QStringLiteral("photo%1.jpg").arg(exif));
        QVERIFY(pattern(333, 222).save(at(QStringLiteral("plain.png"))));
        out(QStringLiteral("magick"), {at(QStringLiteral("plain.png")), QStringLiteral("-sampling-factor"), QStringLiteral("1x1"), QStringLiteral("-quality"), QStringLiteral("92"), photo});
        out(QStringLiteral("exiv2"), {QStringLiteral("-M"), QStringLiteral("set Exif.Image.Orientation Short %1").arg(exif), QStringLiteral("-M"), QStringLiteral("set Exif.Photo.DateTimeOriginal Ascii 2020:01:02 03:04:05"), photo});
        const QImage was = shownOf(photo);
        Editor e;
        open(e, photo, false);
        QCOMPARE(e.pictureSize(), was.size());
        e.begin();
        e.dragCrop(-1, -1, 50, 30);
        e.end();
        e.begin();
        e.dragCrop(1, 1, 150, 121);
        e.end();
        const QRect box = e.crop();
        QVERIFY(box.contains(QRect(50, 30, 100, 91)));
        QVERIFY(box.width() < 100 + 9 && box.height() < 91 + 9);
        QCOMPARE(shownOf(save(e)), was.copy(box));
        // turned and mirrored too
        open(e, photo, false);
        e.rotate(1);
        e.flip(false);
        e.begin();
        e.dragCrop(1, 0, 101, 0);
        e.end();
        const QRect side = e.crop();
        QVERIFY(side.height() == was.width() && side.width() >= 101 - 8 && side.width() < 101 + 9);
        const QString made = save(e);
        QCOMPARE(shownOf(made), turned(was, {1, true}).copy(side));
        QVERIFY(out(QStringLiteral("exiv2"), {QStringLiteral("-K"), QStringLiteral("Exif.Photo.DateTimeOriginal"), QStringLiteral("-Pv"), made}).startsWith("2020:01:02"));
        // turned alone: the picture's data isn't touched
        open(e, photo, false);
        e.rotate(-1);
        const QString round = save(e);
        QCOMPARE(shownOf(round), turned(was, {3, false}));
        QFile a(photo), b(round);
        QVERIFY(a.open(QIODevice::ReadOnly) && b.open(QIODevice::ReadOnly));
        const QByteArray x = a.readAll(), y = b.readAll();
        QCOMPARE(y.mid(y.indexOf("\xff\xda")), x.mid(x.indexOf("\xff\xda")));
    }

    void jpegCropLeavesNoOldView()
    {
        const QString photo = at(QStringLiteral("views.jpg")), small = at(QStringLiteral("views-thumb.jpg"));
        QVERIFY(pattern(320, 240).save(photo, "JPG", 90));
        QVERIFY(pattern(80, 60).save(small, "JPG", 60));
        out(QStringLiteral("exiv2"), {QStringLiteral("-M"), QStringLiteral("set Exif.Image.Make Ascii Me"), photo});
        out(QStringLiteral("exiv2"), {QStringLiteral("-it"), QStringLiteral("-S"), QStringLiteral("-thumb.jpg"), photo});
        QFile t(small), f(photo);
        QVERIFY(t.open(QIODevice::ReadOnly) && f.open(QIODevice::ReadWrite));
        const QByteArray thumb = t.readAll();
        QByteArray all = f.readAll();
        QVERIFY(all.count("\xff\xd8\xff") >= 2);
        // Photoshop's block: a resource to keep, and a small picture; then the index of a second big picture
        QByteArray shop = QByteArray("Photoshop 3.0\0", 14) + QByteArray("8BIM\x03\xed\0\0\0\0\0\x04" "KEEP", 16);
        QByteArray view = QByteArray("8BIM\x04\x0c\0\0", 8);
        const quint32 n = quint32(28 + thumb.size());
        view += QByteArray(1, char(n >> 24)) + char(n >> 16) + char(n >> 8) + char(n) + QByteArray(28, '\1') + thumb;
        if (n % 2)
            view += '\0';
        shop += view;
        const auto segment = [](char marker, const QByteArray &body) { return QByteArray("\xff") + marker + char((body.size() + 2) >> 8) + char((body.size() + 2) & 255) + body; };
        all.insert(2, segment('\xed', shop) + segment('\xe2', QByteArray("MPF\0rest", 8)));
        QVERIFY(f.seek(0) && f.write(all) == all.size());
        f.close();
        Editor e;
        open(e, photo, false);
        e.setAspect(1);
        QFile m(save(e));
        QVERIFY(m.open(QIODevice::ReadOnly));
        const QByteArray made = m.readAll();
        QCOMPARE(made.count("\xff\xd8\xff"), 1); // the picture itself and no other
        QVERIFY(!made.contains(QByteArray("MPF\0", 4)));
        QVERIFY(made.contains("KEEP"));
        QCOMPARE(shownOf(m.fileName()).size(), QSize(240, 240));
        QCOMPARE(out(QStringLiteral("exiv2"), {QStringLiteral("-K"), QStringLiteral("Exif.Image.Make"), QStringLiteral("-Pv"), m.fileName()}).trimmed(), QByteArray("Me"));
    }

    void otherPicturesPixelForPixel_data()
    {
        QTest::addColumn<QString>("ending");
        QTest::addColumn<QByteArray>("format");
        QTest::newRow("png") << "png" << QByteArray("png");
        QTest::newRow("bmp") << "bmp" << QByteArray("bmp");
        QTest::newRow("tiff") << "tiff" << QByteArray("tiff");
        QTest::newRow("webp") << "webp" << QByteArray("webp");
        QTest::newRow("png named jpg") << "jpg" << QByteArray("png");
    }
    void otherPicturesPixelForPixel()
    {
        QFETCH(QString, ending);
        QFETCH(QByteArray, format);
        QImage p = pattern(101, 77);
        if (format != "bmp") {
            p = p.convertToFormat(QImage::Format_ARGB32);
            for (int x = 0; x < 50; ++x)
                p.setPixel(x, 40, qRgba(10, 20, 30, x * 5));
        }
        const QString file = at(QStringLiteral("p-%1.%2").arg(QString::fromLatin1(format), ending));
        QImageWriter w(file, format);
        if (format == "webp")
            w.setQuality(100);
        QVERIFY2(w.write(p), qPrintable(w.errorString()));
        const QImage was = shownOf(file, format);
        QVERIFY(!was.isNull());
        Editor e;
        open(e, file, false);
        e.rotate(1);
        e.begin();
        e.dragCrop(-1, 1, 21, 60);
        e.end();
        const QRect box = e.crop();
        QCOMPARE(box, QRect(21, 0, 77 - 21, 60));
        const QString made = save(e);
        QCOMPARE(QFileInfo(made).suffix(), ending);
        QCOMPARE(shownOf(made, format), turned(was, {1, false}).copy(box));
        // a smaller size
        open(e, file, false);
        e.setNewSize(50, 0);
        QCOMPARE(shownOf(save(e), format).size(), QSize(50, 38));
    }

    void pictureOnABiggerPage()
    {
        const QString file = at(QStringLiteral("page.png"));
        QVERIFY(pattern(90, 60).save(at(QStringLiteral("page0.png"))));
        out(QStringLiteral("magick"), {at(QStringLiteral("page0.png")), QStringLiteral("-repage"), QStringLiteral("90x40+0+5"), file});
        const QImage was = shownOf(file);
        Editor e;
        open(e, file, false);
        e.begin();
        e.dragCrop(-1, -1, 20, 30);
        e.end();
        QCOMPARE(shownOf(save(e)), was.copy(20, 30, 70, 30));
    }

    void movingGif()
    {
        // three frames, the later ones only the part that changes; together they have more colours than one frame can hold
        const QString gif = at(QStringLiteral("moving.gif"));
        out(QStringLiteral("magick"), {"-size", "60x40", "gradient:red-yellow", "(", "+clone", "(", "-size", "25x25", "plasma:blue-lime", "-colors", "200", ")", "-geometry", "+10+10", "-composite", ")", "(", "-clone", "0",
                                      "(", "-size", "20x18", "plasma:white-black", "-colors", "200", ")", "-geometry", "+35+15", "-composite", ")",
                                      "-set", "delay", "12", "-loop", "0", "-layers", "optimize", gif});
        const auto all = [](const QString &file) {
            QImageReader r(file);
            QList<QImage> l;
            for (QImage i = r.read(); !i.isNull(); i = r.read())
                l.append(i.convertToFormat(QImage::Format_ARGB32));
            return l;
        };
        const QList<QImage> was = all(gif);
        QCOMPARE(was.size(), 3);
        for (const bool alsoTurn : {false, true}) {
            Editor e;
            open(e, gif, false);
            if (alsoTurn)
                e.rotate(1);
            e.begin();
            e.dragCrop(-1, -1, 15, 12);
            e.end();
            const QRect box = e.crop();
            const QList<QImage> is = all(save(e));
            QCOMPARE(is.size(), 3);
            for (int i = 0; i < 3; ++i)
                QCOMPARE(is.at(i), (alsoTurn ? turned(was.at(i), {1, false}) : was.at(i)).copy(box));
        }
        QCOMPARE(out(QStringLiteral("magick"), {QStringLiteral("identify"), QStringLiteral("-format"), QStringLiteral("%T,"), at(QStringLiteral("moving (edited).gif"))}), QByteArray("12,12,12,"));
    }

    // The window waits for the video's size before it has one itself. mpv holds everything up for 200 ms for each picture
    // nobody takes, which would delay the size by that much.
    void theSizeOfAVideoComesAtOnce()
    {
        qputenv("STARVIEW_AO", "null");
        QStringList files;
        for (const char *name : {"one.mp4", "two.mp4"}) {
            files << at(QLatin1String(name));
            ffmpeg({"-f", "lavfi", "-i", "testsrc2=size=320x180:rate=30:duration=2", "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", files.last()});
        }
        MpvItem player; // no window, no size
        QList<qint64> took;
        for (int i = 0; i < 11; ++i) {
            QElapsedTimer t;
            t.start();
            player.setSource(files.at(i % 2));
            QTRY_VERIFY_WITH_TIMEOUT(player.videoSize() == QSize(320, 180) && player.position() > 0, 10000);
            took << t.elapsed();
        }
        std::sort(took.begin(), took.end());
        QVERIFY2(took.at(5) < 150, qPrintable(QStringLiteral("half of them took %1 ms or more").arg(took.at(5))));
    }
};

QTEST_GUILESS_MAIN(TestSaver)
#include "test_saver.moc"
