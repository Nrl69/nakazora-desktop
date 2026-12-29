#include "editor.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QPainter>
#include <QPointer>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QThreadPool>
#include <QtEndian>
#include <algorithm>
#include <cerrno>
#include <cmath>
#include <csignal>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <functional>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

namespace {
constexpr int kMaxSide = 16384;

// helpers never outlive the viewer
void bound(QProcess &p)
{
    p.setChildProcessModifier([] { ::prctl(PR_SET_PDEATHSIG, SIGKILL); });
}

// a program run to its end; false when it failed or `stop` was set
bool run(const QString &program, const QStringList &args, const std::atomic_bool &stop, QString *error, QByteArray *output = nullptr)
{
    QProcess p;
    bound(p);
    p.start(program, args);
    if (!p.waitForStarted()) {
        *error = Editor::tr("%1 is needed for this, but it isn't installed.").arg(program);
        return false;
    }
    while (!p.waitForFinished(100)) {
        if (p.state() == QProcess::NotRunning)
            break;
        if (stop.load()) {
            p.kill();
            p.waitForFinished();
            return false;
        }
    }
    if (output)
        *output = p.readAllStandardOutput();
    if (p.exitStatus() == QProcess::NormalExit && p.exitCode() == 0)
        return true;
    *error = QString::fromUtf8(p.readAllStandardError()).trimmed().section(QLatin1Char('\n'), 0, 0);
    if (error->isEmpty())
        *error = Editor::tr("%1 failed.").arg(program);
    return false;
}

// ------------------------------------------------------------------ JPEG

quint16 word(const uchar *d) { return quint16(d[0] << 8 | d[1]); }

// calls `each` with every segment before the picture itself; answers where that starts (-1: not a sound JPEG)
qsizetype segments(const QByteArray &jpeg, const std::function<void(uchar marker, qsizetype at, qsizetype size)> &each)
{
    const auto *d = reinterpret_cast<const uchar *>(jpeg.constData());
    qsizetype at = 2;
    if (jpeg.size() < 4 || d[0] != 0xff || d[1] != 0xd8)
        return -1;
    while (at + 4 <= jpeg.size()) {
        if (d[at] != 0xff)
            return -1;
        const uchar marker = d[at + 1];
        if (marker == 0xff) { // filling
            ++at;
            continue;
        }
        const qsizetype size = 2 + word(d + at + 2);
        if (size < 4 || at + size > jpeg.size())
            return -1;
        if (marker == 0xda)
            return at;
        each(marker, at, size);
        at += size;
    }
    return -1;
}

// Photoshop's block without the small copy of the picture it may hold
QByteArray withoutPhotoshopThumb(const QByteArray &body)
{
    static const QByteArray name("Photoshop 3.0\0", 14);
    if (!body.startsWith(name))
        return body;
    QByteArray out = name;
    const auto *d = reinterpret_cast<const uchar *>(body.constData());
    qsizetype at = name.size();
    while (at + 12 <= body.size() && !memcmp(d + at, "8BIM", 4)) {
        const quint16 id = word(d + at + 4);
        const qsizetype label = (1 + d[at + 6] + 1) & ~1;
        const qsizetype sizeAt = at + 6 + label;
        if (sizeAt + 4 > body.size())
            return {};
        const qsizetype size = qsizetype(word(d + sizeAt)) << 16 | word(d + sizeAt + 2);
        const qsizetype next = sizeAt + 4 + ((size + 1) & ~qsizetype(1));
        if (next > body.size() + 1)
            return {};
        if (id != 0x0409 && id != 0x040c)
            out += body.mid(at, next - at);
        at = next;
    }
    return out.size() > name.size() ? out : QByteArray();
}

// What still shows the whole picture after a crop, or points to pictures that aren't there any more, is left out.
bool dropOldViews(const QString &path, QString *error)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadWrite)) {
        *error = f.errorString();
        return false;
    }
    const QByteArray old = f.readAll();
    QByteArray head("\xff\xd8", 2);
    const qsizetype picture = segments(old, [&](uchar marker, qsizetype at, qsizetype size) {
        const QByteArray body = old.mid(at + 4, size - 4);
        if ((marker == 0xe0 && body.startsWith("JFXX")) || (marker == 0xe2 && body.startsWith("MPF")))
            return;
        if (marker == 0xed) {
            const QByteArray rest = withoutPhotoshopThumb(body);
            if (rest.isEmpty())
                return;
            const qsizetype n = rest.size() + 2;
            head += "\xff\xed";
            head += char(n >> 8);
            head += char(n & 255);
            head += rest;
            return;
        }
        head += old.mid(at, size);
    });
    if (picture < 0) {
        *error = Editor::tr("The cropped picture is damaged.");
        return false;
    }
    if (picture == head.size())
        return true;
    const QByteArray made = head + old.mid(picture);
    if (!f.seek(0) || f.write(made) != made.size() || !f.resize(made.size()) || !f.flush()) {
        *error = f.errorString();
        return false;
    }
    return true;
}

// the number a JPEG notes for how it has to be turned
int exifNumber(const Orient &o)
{
    static constexpr int plain[] = {1, 6, 3, 8}, mirrored[] = {2, 5, 4, 7};
    return o.mirror ? mirrored[o.turn] : plain[o.turn];
}

// the name ImageMagick has for a format Qt reads; empty: can't be edited
QString magickName(const QByteArray &format)
{
    static const QHash<QByteArray, QString> names{{"jpeg", QStringLiteral("JPEG")}, {"jpg", QStringLiteral("JPEG")}, {"png", QStringLiteral("PNG")},
                                                  {"webp", QStringLiteral("WEBP")}, {"bmp", QStringLiteral("BMP")}, {"tiff", QStringLiteral("TIFF")},
                                                  {"tif", QStringLiteral("TIFF")}, {"gif", QStringLiteral("GIF")}, {"avif", QStringLiteral("AVIF")},
                                                  {"jxl", QStringLiteral("JXL")}};
    return names.value(format);
}
bool isJpeg(const QByteArray &format) { return format == "jpeg" || format == "jpg"; }

// ------------------------------------------------------------------ names

// gives the finished file its name, never over another file; 0 or errno
int putAt(const QString &made, const QString &place)
{
    const QByteArray from = QFile::encodeName(made), to = QFile::encodeName(place);
    if (::renameat2(AT_FDCWD, from.constData(), AT_FDCWD, to.constData(), RENAME_NOREPLACE) == 0)
        return 0;
    if (errno != EINVAL && errno != ENOSYS)
        return errno;
    struct stat st; // a drive that can't do both in one step
    if (::lstat(to.constData(), &st) == 0)
        return EEXIST;
    return ::rename(from.constData(), to.constData()) == 0 ? 0 : errno;
}

QString fitted(QString base, const QString &tail)
{
    while (!base.isEmpty() && QFile::encodeName(base + tail).size() > 255) // the longest name a drive takes
        base.chop(1);
    return base + tail;
}

// "holiday.mp4" → "holiday (edited).mp4", then "holiday (edited 2).mp4"
QString editedName(const QFileInfo &original, const QString &folder, const QString &ending, int number)
{
    static const QRegularExpression before(QStringLiteral(" \\(edited(?: \\d+)?\\)$"));
    QString base = original.completeBaseName().remove(before);
    const QString tail = (number == 1 ? QStringLiteral(" (edited)") : QStringLiteral(" (edited %1)").arg(number)) + (ending.isEmpty() ? QString() : QLatin1Char('.') + ending);
    return folder + QLatin1Char('/') + fitted(base, tail);
}

QString notThere(const QString &folder) { return Editor::tr("The folder “%1” isn't there.").arg(folder); }

// tags, comments and the like stay with a file that is replaced
void copyNotes(const QString &from, const QString &to)
{
    const QByteArray a = QFile::encodeName(from), b = QFile::encodeName(to);
    struct stat st;
    if (::stat(a.constData(), &st) == 0)
        ::chmod(b.constData(), st.st_mode & 07777);
    QByteArray names(65536, Qt::Uninitialized), value(65536, Qt::Uninitialized);
    const ssize_t n = ::listxattr(a.constData(), names.data(), size_t(names.size()));
    for (const char *k = names.constData(); n > 0 && k < names.constData() + n; k += strlen(k) + 1) {
        if (strncmp(k, "user.", 5) != 0 || !strncmp(k, "user.DOSATTRIB", 14))
            continue;
        const ssize_t v = ::getxattr(a.constData(), k, value.data(), size_t(value.size()));
        if (v >= 0)
            ::setxattr(b.constData(), k, value.constData(), size_t(v), 0);
    }
}

QString number(double v) { return QString::number(v, 'f', 6); }
}

bool Orient::mirroredFile(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return false;
    // the next box called `name` between here and `end`; the file is left at its contents, its end is returned (0: none)
    const auto find = [&f](const char *name, qint64 end) -> qint64 {
        for (int n = 0; n < 10000 && f.pos() + 8 <= end; ++n) {
            const qint64 at = f.pos();
            const QByteArray head = f.read(8);
            if (head.size() < 8)
                return 0;
            qint64 size = qFromBigEndian<quint32>(head.constData());
            if (size == 1) { // the real size follows, as 8 bytes
                const QByteArray big = f.read(8);
                if (big.size() < 8)
                    return 0;
                size = qFromBigEndian<qint64>(big.constData());
            } else if (size == 0) { // up to the end
                size = end - at;
            }
            if (size < 8 || size > end - at)
                return 0;
            if (head.endsWith(name))
                return at + size;
            if (!f.seek(at + size))
                return 0;
        }
        return 0;
    };
    const qint64 moov = find("moov", f.size());
    while (moov) {
        const qint64 trak = find("trak", moov);
        if (!trak)
            return false;
        if (const qint64 tkhd = find("tkhd", trak)) {
            // it ends with the matrix (9 numbers), the width and the height; a track without a picture has no width
            const QByteArray tail = f.seek(tkhd - 44) ? f.read(44) : QByteArray();
            const auto at = [&tail](int i) { return double(qFromBigEndian<qint32>(tail.constData() + 4 * i)); };
            if (tail.size() == 44 && at(9) != 0)
                return at(0) * at(4) - at(1) * at(3) < 0;
        }
        if (!f.seek(trak))
            return false;
    }
    return false;
}

QRect Orient::map(const QRect &r, const QSize &size) const
{
    QRect q = r;
    QSize s = size;
    for (int i = 0; i < turn; ++i) {
        q = QRect(s.height() - q.y() - q.height(), q.x(), q.height(), q.width());
        s.transpose();
    }
    return mirror ? QRect(s.width() - q.x() - q.width(), q.y(), q.width(), q.height()) : q;
}

QRect Orient::unmap(const QRect &r, const QSize &size) const
{
    QRect q = mirror ? QRect(size.width() - r.x() - r.width(), r.y(), r.width(), r.height()) : r;
    QSize s = size;
    for (int i = 0; i < turn; ++i) {
        q = QRect(q.y(), s.width() - q.x() - q.width(), q.height(), q.width());
        s.transpose();
    }
    return q;
}

Orient Editor::orientOf(QImageIOHandler::Transformations t)
{
    switch (int(t)) {
    case QImageIOHandler::TransformationMirror: return {0, true};
    case QImageIOHandler::TransformationFlip: return {2, true};
    case QImageIOHandler::TransformationRotate180: return {2, false};
    case QImageIOHandler::TransformationRotate90: return {1, false};
    case QImageIOHandler::TransformationMirrorAndRotate90: return {3, true};
    case QImageIOHandler::TransformationFlipAndRotate90: return {1, true};
    case QImageIOHandler::TransformationRotate270: return {3, false};
    default: return {};
    }
}

// ------------------------------------------------------------------ opening

Editor::Editor(QObject *parent)
    : QObject(parent)
{
}

Editor::~Editor()
{
    if (m_stop)
        m_stop->store(true);
    m_saver.reset(); // stops it
    if (!m_making.isEmpty())
        QFile::remove(m_making);
}

QString Editor::helper()
{
    const QString beside = QCoreApplication::applicationDirPath() + QStringLiteral("/starview-save");
    return QFileInfo::exists(beside) ? beside : QStandardPaths::findExecutable(QStringLiteral("starview-save"));
}

QString Editor::copyInto(const QString &file, const QString &folder, QString *error)
{
    const QFileInfo own(file);
    const QString made = folder + QStringLiteral("/.%1.saving-%2").arg(own.completeBaseName().left(40)).arg(QCoreApplication::applicationPid());
    if (!QFileInfo(folder).isDir()) {
        *error = notThere(folder);
        return {};
    }
    QFile from(file), to(made);
    if (!from.open(QIODevice::ReadOnly)) {
        *error = from.errorString();
        return {};
    }
    QFile::remove(made);
    if (!to.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
        *error = to.errorString();
        return {};
    }
    QByteArray part(1 << 20, Qt::Uninitialized);
    qint64 n = 0;
    bool good = true;
    while (good && (n = from.read(part.data(), part.size())) > 0)
        good = to.write(part.constData(), n) == n;
    if (n < 0 || !good || !to.flush() || ::fsync(to.handle()) != 0) {
        *error = n < 0 ? from.errorString() : to.error() != QFile::NoError ? to.errorString() : QString::fromLocal8Bit(strerror(errno));
        to.remove();
        return {};
    }
    to.close();
    const QString ending = own.suffix().isEmpty() ? QString() : QLatin1Char('.') + own.suffix();
    int e = EEXIST;
    for (int i = 0; e == EEXIST && i < 10000; ++i) {
        const QString place = folder + QLatin1Char('/') + (i ? fitted(own.completeBaseName(), QStringLiteral(" (%1)").arg(i) + ending) : own.fileName());
        e = putAt(made, place);
        if (e == 0)
            return place;
    }
    *error = QString::fromLocal8Bit(strerror(e));
    QFile::remove(made);
    return {};
}

void Editor::open(const QString &path, bool video, const QString &saveTo)
{
    if (m_saving || path.isEmpty())
        return;
    ++m_gen;
    m_path = path;
    m_saveTo = saveTo;
    m_video = video;
    m_ready = false;
    m_error.clear();
    m_original = m_now = State();
    m_undo.clear();
    m_redo.clear();
    m_depth = 0;
    m_size = QSize();
    m_shape = 1;
    m_even = 1;
    m_picture = Picture();
    m_times.clear();
    m_starts.clear();
    m_length = m_rate = 0;
    m_splice = m_copy = m_turns = m_sound = false;
    Q_EMIT activeChanged();
    Q_EMIT changed();
    if (video) {
        const QString program = helper();
        if (program.isEmpty()) {
            setError(tr("The program that saves videos (starview-save) isn't installed."));
            return;
        }
        m_probe = std::make_unique<QProcess>();
        bound(*m_probe);
        connect(m_probe.get(), &QProcess::finished, this, [this](int code) { probed(code); });
        connect(m_probe.get(), &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
            if (e == QProcess::FailedToStart)
                setError(tr("The program that saves videos (starview-save) couldn't start."));
        });
        m_probe->start(program, {QStringLiteral("--probe"), path});
        return;
    }
    QPointer<Editor> self(this);
    QThreadPool::globalInstance()->start([self, path, gen = m_gen] {
        const Picture p = look(path);
        QMetaObject::invokeMethod(qApp, [self, p, gen] {
            if (!self || gen != self->m_gen)
                return;
            if (!p.error.isEmpty()) {
                self->setError(p.error);
                return;
            }
            self->m_picture = p;
            self->m_size = p.size;
            self->m_ready = true;
            Q_EMIT self->changed();
        }, Qt::QueuedConnection);
    });
}

void Editor::close()
{
    if (m_path.isEmpty() || m_saving)
        return;
    ++m_gen;
    m_probe.reset();
    m_path.clear();
    m_ready = false;
    m_error.clear();
    m_now = State();
    m_undo.clear();
    m_redo.clear();
    Q_EMIT activeChanged();
    Q_EMIT changed();
}

void Editor::setError(const QString &text)
{
    m_error = text;
    Q_EMIT changed();
}

void Editor::probed(int code)
{
    const QByteArray out = m_probe->readAllStandardOutput();
    const QString why = QString::fromUtf8(m_probe->readAllStandardError()).trimmed();
    QHash<QByteArray, QByteArray> v;
    qsizetype at = 0;
    while (at < out.size() && !v.contains("frames")) {
        const qsizetype end = out.indexOf('\n', at);
        if (end < 0)
            break;
        const QByteArray line = out.mid(at, end - at);
        const qsizetype space = line.indexOf(' ');
        v.insert(line.left(space), line.mid(space + 1));
        at = end + 1;
    }
    const qsizetype n = v.value("frames").toLongLong();
    if (code != 0 || n < 1 || out.size() != at + n * qsizetype(sizeof(double) + 1)) {
        setError(why.isEmpty() ? tr("This video couldn't be read.") : why.section(QLatin1Char('\n'), -1));
        return;
    }
    m_times.resize(size_t(n));
    m_starts.resize(size_t(n));
    memcpy(m_times.data(), out.constData() + at, size_t(n) * sizeof(double));
    memcpy(m_starts.data(), out.constData() + at + n * qsizetype(sizeof(double)), size_t(n));
    m_size = QSize(v.value("width").toInt(), v.value("height").toInt());
    m_shape = v.value("shape").toDouble();
    m_even = v.value("even").toInt() ? 2 : 1;
    m_rate = v.value("rate").toDouble();
    m_splice = v.value("splice").toInt();
    m_copy = v.value("copy").toInt();
    m_turns = v.value("turns").toInt();
    m_sound = v.value("sound").toInt();
    m_ending = QString::fromLatin1(v.value("ending"));
    m_endingEncoded = QString::fromLatin1(v.value("ending-encoded"));
    const double usual = n > 1 ? (m_times.back() - m_times.front()) / double(n - 1) : m_rate > 0 ? 1 / m_rate : 0.04;
    m_length = m_times.back() + usual;
    m_original.to = m_length;
    m_now = m_original;
    m_ready = true;
    Q_EMIT changed();
}

Editor::Picture Editor::look(const QString &path)
{
    Picture p;
    QImageReader r(path);
    r.setDecideFormatFromContent(true);
    p.format = r.format();
    if (magickName(p.format).isEmpty()) {
        p.error = r.canRead() ? tr("This kind of picture can't be edited.") : r.errorString();
        return p;
    }
    p.orient = orientOf(r.transformation());
    QSize raw = r.size();
    p.animated = r.supportsAnimation() && r.imageCount() > 1;
    if (!raw.isValid())
        raw = r.read().size();
    if (raw.isEmpty()) {
        p.error = r.errorString();
        return p;
    }
    p.size = p.orient.turn % 2 ? raw.transposed() : raw;
    QFile f(path);
    if (p.format == "png" && f.open(QIODevice::ReadOnly)) {
        const QByteArray head = f.read(1 << 16);
        const qsizetype moving = head.indexOf("acTL"), picture = head.indexOf("IDAT");
        if (moving > 0 && (picture < 0 || moving < picture))
            p.error = tr("A moving PNG can't be edited.");
    } else if (isJpeg(p.format) && f.open(QIODevice::ReadOnly)) {
        const QByteArray all = f.readAll();
        const auto *d = reinterpret_cast<const uchar *>(all.constData());
        const qsizetype start = segments(all, [&](uchar marker, qsizetype at, qsizetype size) {
            if (marker < 0xc0 || marker > 0xcf || marker == 0xc4 || marker == 0xc8 || marker == 0xcc || size < 10)
                return;
            p.progressive = marker == 0xc2;
            const int parts = d[at + 9];
            int w = 1, h = 1;
            for (int i = 0; i < parts && 12 + 3 * i <= size; ++i) {
                w = std::max(w, d[at + 11 + 3 * i] >> 4);
                h = std::max(h, d[at + 11 + 3 * i] & 15);
            }
            p.grid = parts == 1 ? QSize(8, 8) : QSize(8 * w, 8 * h);
        });
        if (start < 0)
            p.error = tr("This picture is damaged.");
    }
    return p;
}

// ------------------------------------------------------------------ changes and undo

void Editor::apply(const State &s)
{
    m_now = s;
    m_error.clear();
    Q_EMIT changed();
}

void Editor::change(const std::function<void(State &)> &how)
{
    if (!m_ready || m_saving)
        return;
    State s = m_now;
    how(s);
    if (s == m_now)
        return;
    if (!m_depth) {
        m_undo.push_back(m_now);
        m_redo.clear();
    }
    apply(s);
}

void Editor::begin()
{
    if (m_depth++ == 0)
        m_before = m_now;
    m_dragFrom = crop();
}

void Editor::end()
{
    if (m_depth == 0 || --m_depth > 0 || m_now == m_before)
        return;
    m_undo.push_back(m_before);
    m_redo.clear();
    Q_EMIT changed();
}

void Editor::undo()
{
    if (m_undo.empty() || m_saving || m_depth)
        return;
    m_redo.push_back(m_now);
    const State s = m_undo.back();
    m_undo.pop_back();
    apply(s);
}

void Editor::redo()
{
    if (m_redo.empty() || m_saving || m_depth)
        return;
    m_undo.push_back(m_now);
    const State s = m_redo.back();
    m_redo.pop_back();
    apply(s);
}

void Editor::reset()
{
    change([this](State &s) { s = m_original; });
}

bool Editor::cut() const
{
    return m_video && (m_now.from > 0 || m_now.to < m_length || !m_now.gone.empty());
}

bool Editor::edited() const
{
    return m_ready && (cut() || !m_now.orient.none() || cropped() || resized() || m_now.rate > 0 || m_now.mute);
}

// ------------------------------------------------------------------ the parts of a video

size_t Editor::indexOf(double t) const // of the frame shown at this moment
{
    const auto i = std::upper_bound(m_times.begin(), m_times.end(), t + 0.001);
    return i == m_times.begin() ? 0 : size_t(i - m_times.begin()) - 1;
}

size_t Editor::frameAfter(double t) const // the first one of what starts at this cut
{
    return t <= 0 ? 0 : size_t(std::lower_bound(m_times.begin(), m_times.end(), t - 0.0005) - m_times.begin());
}

double Editor::frameNear(double t) const
{
    return m_times.empty() ? t : m_times[indexOf(t)];
}

double Editor::frameStep(double t, int by) const
{
    const auto all = runs();
    if (all.empty())
        return t;
    // the frame's number among those on the strip
    const size_t i = indexOf(t);
    qint64 n = 0, count = 0;
    for (const auto &[first, end] : all) {
        n += qint64(std::clamp(i, first, end) - first);
        count += qint64(end - first);
    }
    n = std::clamp<qint64>(std::min(n, count - 1) + by, 0, count - 1);
    for (const auto &[first, end] : all) {
        if (n < qint64(end - first))
            return m_times[first + size_t(n)];
        n -= qint64(end - first);
    }
    return t;
}

// where a cut can be: at a frame, or with `snap` at one a copy can start with
double Editor::snapped(double t) const
{
    if (m_times.empty() || t <= m_times.front())
        return 0;
    if (t >= m_length)
        return m_length;
    size_t i = indexOf(t);
    double before = i == 0 ? 0 : m_times[i], after = i + 1 < m_times.size() ? m_times[i + 1] : m_length;
    if (m_now.snap) {
        size_t k = i;
        while (k > 0 && !m_starts[k])
            --k;
        before = k == 0 ? 0 : m_times[k];
        k = i + 1;
        while (k < m_starts.size() && !m_starts[k])
            ++k;
        after = k < m_times.size() ? m_times[k] : m_length;
    }
    return t - before <= after - t ? before : after;
}

std::vector<Editor::Part> Editor::partsOf(const State &s)
{
    std::vector<double> at{s.from, s.to};
    const auto add = [&](double t) {
        if (t > s.from && t < s.to)
            at.push_back(t);
    };
    for (const double t : s.lines)
        add(t);
    for (const auto &[from, to] : s.gone) {
        add(from);
        add(to);
    }
    std::sort(at.begin(), at.end());
    at.erase(std::unique(at.begin(), at.end()), at.end());
    std::vector<Part> out;
    for (size_t i = 0; i + 1 < at.size(); ++i)
        out.push_back({at[i], at[i + 1], std::none_of(s.gone.begin(), s.gone.end(), [&](const Span &g) { return g.first <= at[i] && at[i + 1] <= g.second; })});
    return out;
}

bool Editor::anyKept(const State &s)
{
    const auto all = partsOf(s);
    return std::any_of(all.begin(), all.end(), [](const Part &p) { return p.kept; });
}

int Editor::partAt(double t) const
{
    const auto all = partsOf(m_now);
    for (size_t i = 0; i < all.size(); ++i)
        if (t + 0.001 >= all[i].from && t + 0.001 < all[i].to)
            return int(i);
    return -1;
}

void Editor::split(double t)
{
    if (m_depth)
        return;
    change([&](State &s) {
        const double at = snapped(t);
        for (const Part &p : partsOf(s))
            if (p.kept && at > p.from && at < p.to)
                s.lines.insert(std::lower_bound(s.lines.begin(), s.lines.end(), at), at);
    });
}

void Editor::togglePart(int part)
{
    const auto all = partsOf(m_now);
    if (m_depth || part < 0 || size_t(part) >= all.size())
        return;
    const Part &p = all[size_t(part)];
    if (!p.kept) {
        change([&p](State &s) { std::erase_if(s.gone, [&p](const Span &g) { return g.first <= p.from && p.to <= g.second; }); });
        return;
    }
    const auto kept = [](const Part &q) { return q.kept; };
    const bool first = std::none_of(all.begin(), all.begin() + part, kept), last = std::none_of(all.begin() + part + 1, all.end(), kept);
    if (first && last) {
        setError(all.size() == 1 ? tr("Split the video first: then a part of it can be deleted.") : tr("One part has to stay."));
        return;
    }
    // what was trimmed off beyond the first or last part goes with it: nothing of the video is left there to go back to
    const Span g(first ? 0 : p.from, last ? m_length : p.to);
    change([&g](State &s) {
        std::erase_if(s.gone, [&g](const Span &o) { return g.first <= o.first && o.second <= g.second; });
        s.gone.insert(std::lower_bound(s.gone.begin(), s.gone.end(), g), g);
    });
}

// where an end goes. With nothing left of the video beyond it but deleted parts, nothing is trimmed there
double Editor::startAt(double at) const
{
    return toStrip(at) > 0 ? at : toStrip(m_now.from) > 0 ? 0 : m_now.from;
}

double Editor::endAt(double at) const
{
    return toStrip(at) < stripLength() ? at : toStrip(m_now.to) < stripLength() ? m_length : m_now.to;
}

double Editor::moveEdge(int edge, double t)
{
    const auto all = partsOf(m_now);
    if (edge < 0 || size_t(edge) > all.size() || all.empty())
        return t;
    const size_t e = size_t(edge);
    const double was = e < all.size() ? all[e].from : all.back().to, at = snapped(t);
    double now = was;
    // a part keeps at least one frame. An end stops at a line between two parts, but goes on where one was deleted: the
    // strip has no gap there
    if (e == 0) {
        size_t i = 0;
        while (i + 1 < all.size() && !(all[i].kept && all[i + 1].kept))
            ++i;
        while (i > 0 && !all[i].kept)
            --i;
        if (at < all[i].to)
            now = startAt(at);
    } else if (e == all.size()) {
        size_t i = all.size() - 1;
        while (i > 0 && !(all[i].kept && all[i - 1].kept))
            --i;
        while (i + 1 < all.size() && !all[i].kept)
            ++i;
        if (at > all[i].from)
            now = endAt(at);
    } else if (all[e - 1].kept && all[e].kept && at > all[e - 1].from && at < all[e].to) {
        now = at;
    }
    change([&](State &s) {
        if (e == 0)
            s.from = now;
        else if (e == all.size())
            s.to = now;
        else
            std::replace(s.lines.begin(), s.lines.end(), was, now);
    });
    return now;
}

void Editor::startHere(double t)
{
    if (m_depth)
        return;
    change([&](State &s) {
        State n = s;
        n.from = startAt(snapped(frameNear(t)));
        if (n.from >= n.to || !anyKept(n))
            return;
        std::erase_if(n.lines, [&n](double l) { return l <= n.from; });
        s = n;
    });
}

void Editor::endHere(double t)
{
    if (m_depth)
        return;
    change([&](State &s) {
        const size_t next = m_times.empty() ? 0 : indexOf(t) + 1;
        State n = s;
        n.to = endAt(snapped(next < m_times.size() ? m_times[next] : m_length));
        if (n.to <= n.from || !anyKept(n))
            return;
        std::erase_if(n.lines, [&n](double l) { return l >= n.to; });
        s = n;
    });
}

void Editor::setSnap(bool on)
{
    if (on == m_now.snap || !canSnap())
        return;
    const State before = m_now;
    m_now.snap = on; // snapped() goes by it
    State s = m_now;
    if (on) {
        s.from = snapped(s.from);
        s.to = snapped(s.to);
        for (double &l : s.lines)
            l = snapped(l);
        for (auto &[from, to] : s.gone) {
            from = snapped(from);
            to = snapped(to);
        }
        // parts without a key frame of their own are no parts any more
        s.lines.erase(std::unique(s.lines.begin(), s.lines.end()), s.lines.end());
        std::erase_if(s.lines, [&s](double l) { return l <= s.from || l >= s.to; });
        std::erase_if(s.gone, [](const Span &g) { return g.first >= g.second; });
        if (!anyKept(s)) {
            s.from = 0;
            s.to = m_length;
            s.lines.clear();
            s.gone.clear();
        }
    }
    m_now = before;
    change([&s](State &now) { now = s; });
}

// ------------------------------------------------------------------ the strip: the video without its deleted parts

std::vector<Editor::Span> Editor::spans() const
{
    std::vector<Span> out;
    double from = 0;
    for (const auto &[a, b] : m_now.gone) {
        if (a > from)
            out.push_back({from, a});
        from = std::max(from, b);
    }
    if (m_length > from)
        out.push_back({from, m_length});
    return out;
}

// the same as numbers of frames: the first one, and the one after the last
std::vector<std::pair<size_t, size_t>> Editor::runs() const
{
    std::vector<std::pair<size_t, size_t>> out;
    for (const auto &[from, to] : spans())
        if (const size_t a = frameAfter(from), b = to >= m_length ? m_times.size() : frameAfter(to); a < b)
            out.push_back({a, b});
    return out;
}

bool Editor::onStrip(double t) const
{
    const size_t i = indexOf(t);
    const auto all = runs();
    return std::any_of(all.begin(), all.end(), [i](const auto &r) { return i >= r.first && i < r.second; });
}

double Editor::toStrip(double t) const
{
    double sum = 0;
    for (const auto &[from, to] : spans())
        sum += std::clamp(t, from, to) - from;
    return sum;
}

double Editor::fromStrip(double s) const
{
    double end = 0;
    for (const auto &[from, to] : spans()) {
        if (s < to - from)
            return from + std::max(0.0, s);
        s -= to - from;
        end = to;
    }
    return end;
}

double Editor::frameOnStrip(double s) const
{
    // a hair before a joint is still the frame on its left, which indexOf() alone would take for the deleted one after it
    double left = s;
    for (const auto &[from, to] : spans()) {
        if (left < to - from) {
            const size_t a = frameAfter(from), b = to >= m_length ? m_times.size() : frameAfter(to);
            if (a < b)
                return m_times[std::clamp(indexOf(from + std::max(0.0, left)), a, b - 1)];
        }
        left -= to - from;
    }
    return frameStep(m_length, 0);
}

double Editor::newTime(double t) const
{
    double sum = 0;
    for (const auto &[from, to] : keeps())
        sum += std::clamp(t, from, to) - from;
    return sum;
}

QVariantList Editor::strip() const
{
    QVariantList l;
    for (const auto &[from, to] : spans())
        l.append(QVariantMap{{QStringLiteral("from"), from}, {QStringLiteral("to"), to}});
    return l;
}

QVariantList Editor::joints() const
{
    QVariantList l;
    double from = 0, to = -1;
    const auto add = [&] {
        if (to > from)
            l.append(QVariantMap{{QStringLiteral("at"), from}, {QStringLiteral("length"), to - from}});
    };
    for (const auto &[a, b] : m_now.gone) {
        if (a <= to) { // deleted next to each other: one joint
            to = std::max(to, b);
            continue;
        }
        add();
        from = a;
        to = b;
    }
    add();
    return l;
}

void Editor::bringBack(int joint)
{
    const QVariantList all = joints();
    if (m_depth || joint < 0 || joint >= all.size())
        return;
    const QVariantMap j = all.at(joint).toMap();
    const double from = j.value(QStringLiteral("at")).toDouble(), to = from + j.value(QStringLiteral("length")).toDouble();
    change([&](State &s) { std::erase_if(s.gone, [&](const Span &g) { return g.first >= from && g.first < to; }); });
}

std::vector<Editor::Span> Editor::keeps() const
{
    std::vector<Span> out;
    for (const Part &p : partsOf(m_now)) {
        if (!p.kept)
            continue;
        if (!out.empty() && out.back().second == p.from)
            out.back().second = p.to;
        else
            out.push_back({p.from, p.to});
    }
    return out;
}

double Editor::playFrom(double t) const
{
    const auto all = keeps();
    if (all.empty() || m_times.empty())
        return -1;
    const size_t next = indexOf(t) + 1;
    const double then = next < m_times.size() ? m_times[next] : m_length;
    for (const auto &[from, to] : all) {
        if (t + 0.001 < from)
            return from <= 0 ? m_times.front() : from;
        if (then < to - 0.0001)
            return -1; // this frame and the next one are in it
    }
    return -2;
}

double Editor::firstKept() const
{
    const auto all = keeps();
    return all.empty() || m_times.empty() ? 0 : std::max(all.front().first, m_times.front());
}

double Editor::newLength() const
{
    double sum = 0;
    for (const auto &[from, to] : keeps())
        sum += to - from;
    return sum;
}

QVariantList Editor::parts() const
{
    QVariantList l;
    for (const Part &p : partsOf(m_now))
        l.append(QVariantMap{{QStringLiteral("from"), p.from}, {QStringLiteral("to"), p.to}, {QStringLiteral("kept"), p.kept}});
    return l;
}

void Editor::setMute(bool on)
{
    change([on](State &s) { s.mute = on; });
}

// ------------------------------------------------------------------ crop, turning, size, frame rate

// A crop the format can hold: whole pixels, even ones for a video, and for a JPEG a start on its grid of blocks.
QRect Editor::fit(const QRectF &r, bool keepSize) const
{
    const QSize all = pictureSize();
    const int left = std::clamp(int(std::lround(r.left())), 0, all.width() - 1), top = std::clamp(int(std::lround(r.top())), 0, all.height() - 1);
    QRect q(left, top, std::clamp(int(std::lround(r.width())), 1, all.width() - left), std::clamp(int(std::lround(r.height())), 1, all.height() - top));
    if (m_video) {
        const int mask = ~(m_even - 1);
        const QPoint start(q.x() & mask, q.y() & mask);
        const QSize size = keepSize ? q.size() : QSize(q.x() + q.width() - start.x(), q.y() + q.height() - start.y()); // the far sides stay
        return QRect(start, QSize(std::max(m_even, size.width() & mask), std::max(m_even, size.height() & mask)));
    }
    if (m_picture.grid != QSize(1, 1)) {
        const Orient whole = m_now.orient.after(m_picture.orient);
        QRect stored = whole.unmap(q, all);
        const QPoint start(stored.x() / m_picture.grid.width() * m_picture.grid.width(), stored.y() / m_picture.grid.height() * m_picture.grid.height());
        if (keepSize)
            stored.moveTopLeft(start);
        else
            stored.setTopLeft(start);
        q = whole.map(stored, whole.turn % 2 ? all.transposed() : all);
    }
    return q;
}

void Editor::dragCrop(int sideX, int sideY, qreal x, qreal y)
{
    if (!m_ready || m_saving)
        return;
    const QSizeF all = pictureSize();
    const QRectF from = m_dragFrom;
    const qreal leastW = std::min<qreal>(m_video ? 64 : 16, all.width()), leastH = std::min<qreal>(m_video ? 64 : 16, all.height());
    if (!sideX && !sideY) {
        const QRectF to(std::clamp<qreal>(x, 0, all.width() - from.width()), std::clamp<qreal>(y, 0, all.height() - from.height()), from.width(), from.height());
        change([&](State &s) {
            if (!s.crop.isNull())
                s.crop = fit(to, true);
        });
        return;
    }
    QRectF to = from;
    if (sideX < 0)
        to.setLeft(std::clamp<qreal>(x, 0, from.right() - leastW));
    if (sideX > 0)
        to.setRight(std::clamp<qreal>(x, from.left() + leastW, all.width()));
    if (sideY < 0)
        to.setTop(std::clamp<qreal>(y, 0, from.bottom() - leastH));
    if (sideY > 0)
        to.setBottom(std::clamp<qreal>(y, from.top() + leastH, all.height()));
    if (m_now.aspect > 0) {
        const qreal ratio = m_now.aspect / shape();
        qreal w = to.width(), h = to.height();
        if (!sideY || (sideX && w / ratio > h))
            h = w / ratio;
        else
            w = h * ratio;
        // the opposite side or corner stays; a side dragged alone grows the other way from the middle
        const QPointF mid = from.center();
        const qreal roomW = sideX < 0 ? from.right() : sideX > 0 ? all.width() - from.left() : 2 * std::min(mid.x(), all.width() - mid.x());
        const qreal roomH = sideY < 0 ? from.bottom() : sideY > 0 ? all.height() - from.top() : 2 * std::min(mid.y(), all.height() - mid.y());
        const qreal k = std::min({1.0, roomW / w, roomH / h});
        w *= k;
        h *= k;
        to = QRectF(sideX < 0 ? from.right() - w : sideX > 0 ? from.left() : mid.x() - w / 2, sideY < 0 ? from.bottom() - h : sideY > 0 ? from.top() : mid.y() - h / 2, w, h);
    }
    change([&](State &s) {
        const QRect q = fit(to, s.aspect > 0);
        s.crop = q.width() > all.width() - m_even && q.height() > all.height() - m_even ? QRect() : q;
    });
}

void Editor::setAspect(qreal a)
{
    change([&](State &s) {
        s.aspect = a;
        if (a <= 0)
            return;
        // the biggest box of this shape, around the middle of the last one
        const QSizeF all = pictureSize();
        const qreal ratio = a / shape();
        const qreal w = std::min(all.width(), all.height() * ratio), h = w / ratio;
        const QPointF mid = QRectF(crop()).center();
        const QRect q = fit(QRectF(std::clamp(mid.x() - w / 2, 0.0, all.width() - w), std::clamp(mid.y() - h / 2, 0.0, all.height() - h), w, h), true);
        s.crop = q.width() > all.width() - m_even && q.height() > all.height() - m_even ? QRect() : q;
    });
}

void Editor::clearCrop()
{
    change([](State &s) {
        s.crop = QRect();
        s.aspect = 0;
    });
}

void Editor::rotate(int quarterTurns)
{
    const Orient by{((quarterTurns % 4) + 4) % 4, false};
    change([&](State &s) {
        if (!s.crop.isNull())
            s.crop = by.map(s.crop, pictureSize());
        s.orient = by.after(s.orient);
        if (by.turn % 2) {
            s.want.transpose();
            if (s.aspect > 0)
                s.aspect = 1 / s.aspect;
        }
    });
}

void Editor::flip(bool upsideDown)
{
    const Orient by{upsideDown ? 2 : 0, true};
    change([&](State &s) {
        if (!s.crop.isNull())
            s.crop = by.map(s.crop, pictureSize());
        s.orient = by.after(s.orient);
    });
}

QSize Editor::newSize() const
{
    const QSize c = crop().size();
    if (m_now.want.isNull() || c.isEmpty())
        return c;
    const qreal ratio = c.width() * shape() / c.height();
    const qreal w = m_now.want.width() ? m_now.want.width() : m_now.want.height() * ratio;
    const qreal h = m_now.want.width() ? w / ratio : m_now.want.height();
    const int least = m_video ? 16 : 1;
    const auto whole = [&](qreal v) { return std::clamp(int(std::lround(v / m_even)) * m_even, least, kMaxSide); };
    return {whole(w), whole(h)};
}

void Editor::setNewSize(int width, int height)
{
    change([&](State &s) {
        const QSize c = crop().size();
        const bool same = std::abs(shape() - 1) < 0.001 && (width > 0 ? width == c.width() : height == c.height());
        if (same || (width <= 0 && height <= 0))
            s.want = QSize(0, 0);
        else
            s.want = width > 0 ? QSize(std::min(width, kMaxSide), 0) : QSize(0, std::min(height, kMaxSide));
    });
}

void Editor::setNewRate(double r)
{
    change([&](State &s) { s.rate = r <= 0 || std::abs(r - m_rate) < 0.005 ? 0 : std::clamp(r, 1.0, 240.0); });
}

QString Editor::summary() const
{
    if (!edited())
        return {};
    if (!m_video) {
        if (isJpeg(m_picture.format))
            return resized() ? tr("Saved as a JPG of high quality.") : tr("Saved without any loss of quality.");
        if (m_picture.format == "avif")
            return tr("Encoded again at high quality.");
        return resized() ? tr("Only the size changes; no further quality is lost.") : tr("Saved without any loss of quality.");
    }
    const auto all = keeps();
    if (cropped() || resized() || m_now.rate > 0 || m_now.orient.mirror || (m_now.orient.turn && !m_turns) || !m_copy || (cut() && !m_splice && !m_now.snap))
        return tr("The whole video is encoded again, at a quality very close to the original.") + (m_sound && !m_now.mute ? tr(" The sound is copied.") : QString());
    size_t encoded = 0;
    bool tail = false;
    for (const auto &[from, to] : all) {
        const size_t a = from <= 0 ? 0 : indexOf(from), b = to >= m_length ? m_times.size() : indexOf(to);
        size_t k = a;
        while (k < b && !m_starts[k])
            ++k;
        encoded += k - a;
        tail |= b < m_times.size();
    }
    if (encoded && !m_now.snap)
        return tr("%1 of %2 frames, right after a cut, are encoded again. All the rest is copied untouched.").arg(encoded).arg(m_times.size());
    if (tail && !m_now.snap)
        return tr("At most a few frames at a cut are encoded again. All the rest is copied untouched.");
    return m_sound && !m_now.mute ? tr("Nothing is encoded again: picture and sound are copied untouched.") : tr("Nothing is encoded again: the picture is copied untouched.");
}

// ------------------------------------------------------------------ saving

QStringList Editor::saverArguments(const QString &out) const
{
    QStringList a{m_path, out};
    if (cut())
        for (const auto &[from, to] : keeps())
            a << QStringLiteral("--keep") << number(from) << (to >= m_length ? QStringLiteral("inf") : number(to));
    if (m_now.orient.turn)
        a << QStringLiteral("--turn") << QString::number(m_now.orient.turn);
    if (m_now.orient.mirror)
        a << QStringLiteral("--mirror");
    if (cropped())
        a << QStringLiteral("--crop") << QString::number(m_now.crop.x()) << QString::number(m_now.crop.y()) << QString::number(m_now.crop.width()) << QString::number(m_now.crop.height());
    if (resized())
        a << QStringLiteral("--size") << QString::number(newSize().width()) << QString::number(newSize().height());
    if (m_now.rate > 0) {
        int n = int(std::lround(m_now.rate * 1000)), d = 1000;
        for (const int whole : {24, 30, 48, 60, 120}) // 29.97 stands for 30000/1001
            if (std::abs(m_now.rate - whole * 1000 / 1001.0) < 0.006) {
                n = whole * 1000;
                d = 1001;
            }
        a << QStringLiteral("--fps") << QString::number(n) << QString::number(d);
    }
    if (m_now.mute)
        a << QStringLiteral("--mute");
    if (m_now.snap)
        a << QStringLiteral("--snap");
    return a;
}

void Editor::save(bool replace)
{
    if (!m_ready || m_saving || !edited() || (replace && !m_saveTo.isEmpty()))
        return;
    m_replace = replace;
    m_error.clear();
    m_progress = 0;
    m_saving = true;
    Q_EMIT changed();
    Q_EMIT progressChanged();
    Q_EMIT savingChanged();

    const QFileInfo original(replace ? QFileInfo(m_path).canonicalFilePath() : m_path); // a link stays, what it leads to is replaced
    const bool same = !m_video || (m_copy && !(cropped() || resized() || m_now.rate > 0 || m_now.orient.mirror || (m_now.orient.turn && !m_turns) || (cut() && !m_splice && !m_now.snap)));
    const QString own = original.suffix(), ending = !m_video || own.compare(same ? m_ending : m_endingEncoded, Qt::CaseInsensitive) == 0 ? own : same ? m_ending : m_endingEncoded;
    const QString folder = m_saveTo.isEmpty() ? original.absolutePath() : m_saveTo;
    // written under a hidden name in the same folder, so that giving it its name is one step
    m_making = folder + QStringLiteral("/.%1.saving-%2%3").arg(original.completeBaseName().left(40)).arg(QCoreApplication::applicationPid()).arg(ending.isEmpty() ? QString() : QLatin1Char('.') + ending);
    m_stop = std::make_shared<std::atomic_bool>(false);
    QPointer<Editor> self(this);
    const auto settleLater = [self, original = original.absoluteFilePath(), ending, folder, replace, making = m_making, stop = m_stop](const std::function<QString()> &make) {
        QThreadPool::globalInstance()->start([=] {
            Made m;
            m.error = make();
            if (stop->load())
                m.error.clear(); // stopped by the person: nothing to tell
            else if (m.error.isEmpty())
                m = settle(making, original, ending, folder, replace);
            else if (!QFileInfo(folder).isDir())
                m.error = notThere(folder);
            if (m.path.isEmpty())
                QFile::remove(making);
            QMetaObject::invokeMethod(qApp, [self, m] {
                if (self)
                    self->finished(m);
            }, Qt::QueuedConnection);
        });
    };
    if (!m_video) {
        settleLater([from = m_path, making = m_making, p = m_picture, s = m_now, size = newSize(), stop = m_stop] { return writePicture(from, making, p, s, size, *stop); });
        return;
    }
    m_saver = std::make_unique<QProcess>();
    bound(*m_saver);
    m_saverErrors.clear();
    connect(m_saver.get(), &QProcess::readyReadStandardError, this, [this] { m_saverErrors = (m_saverErrors + m_saver->readAllStandardError()).right(4096); });
    connect(m_saver.get(), &QProcess::readyReadStandardOutput, this, [this] {
        while (m_saver->canReadLine()) {
            const QByteArray line = m_saver->readLine();
            if (line.startsWith("progress "))
                m_progress = line.mid(9).trimmed().toDouble();
        }
        Q_EMIT progressChanged();
    });
    const auto over = [this, settleLater] {
        QString error;
        if (m_saver->error() == QProcess::FailedToStart)
            error = tr("The program that saves videos (starview-save) couldn't start.");
        else if (m_saver->exitStatus() != QProcess::NormalExit || m_saver->exitCode() != 0)
            error = m_saverErrors.trimmed().isEmpty() ? tr("The video couldn't be saved.") : QString::fromUtf8(m_saverErrors.trimmed()).section(QLatin1Char('\n'), -1);
        settleLater([error] { return error; });
    };
    connect(m_saver.get(), &QProcess::finished, this, over);
    connect(m_saver.get(), &QProcess::errorOccurred, this, [over](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart)
            over();
    });
    m_saver->start(helper(), saverArguments(m_making));
}

void Editor::cancelSave()
{
    if (!m_saving || !m_stop)
        return;
    m_stop->store(true);
    if (m_saver)
        m_saver->kill();
}

void Editor::finished(const Made &m)
{
    if (m_saver)
        m_saver.release()->deleteLater(); // it may be the one calling
    m_making.clear();
    m_saving = false;
    m_error = m.error;
    if (!m.path.isEmpty()) {
        m_undo.clear();
        m_redo.clear();
        m_now = m_original;
    }
    Q_EMIT savingChanged();
    Q_EMIT changed();
    if (!m.path.isEmpty())
        Q_EMIT saved(m.path, m.replaced);
}

// The checked new file gets its name. With `replace` the original goes to the recycle bin right before; if it can't, the
// new file is put beside it instead.
Editor::Made Editor::settle(const QString &made, const QString &original, const QString &ending, const QString &folder, bool replace)
{
    Made m;
    const QFileInfo old(original);
    if (const int fd = ::open(QFile::encodeName(made).constData(), O_RDONLY | O_CLOEXEC); fd >= 0) {
        ::fsync(fd); // on the drive before anything happens to the original
        ::close(fd);
    }
    if (replace) {
        copyNotes(original, made);
        const QString place = old.suffix() == ending ? original : old.absolutePath() + QLatin1Char('/') + old.completeBaseName() + QLatin1Char('.') + ending;
        if (place != original && QFileInfo::exists(place)) {
            m.error = tr("“%1” is there already, so the original was kept.").arg(QFileInfo(place).fileName());
        } else if (QString inBin; !QFile::moveToTrash(original, &inBin)) {
            m.error = tr("The original couldn't be moved to the recycle bin, so it was kept.");
        } else if (const int e = putAt(made, place)) {
            const QString why = QString::fromLocal8Bit(strerror(e));
            if (QFile::rename(inBin, original)) { // never over another file
                const QFileInfo bin(inBin);
                QFile::remove(bin.absolutePath() + QStringLiteral("/../info/") + bin.fileName() + QStringLiteral(".trashinfo"));
                m.error = tr("The original couldn't be replaced, so it was kept: %1").arg(why);
            } else {
                m.error = tr("The original is in the recycle bin, but the new file couldn't take its place: %1").arg(why);
            }
        } else {
            m.path = place;
            m.replaced = true;
            return m;
        }
    }
    for (int n = 1; n < 10000; ++n) {
        const QString place = editedName(old, folder, ending, n);
        const int e = putAt(made, place);
        if (e == EEXIST)
            continue;
        if (e == 0)
            m.path = place;
        else if (m.error.isEmpty())
            m.error = QString::fromLocal8Bit(strerror(e));
        break;
    }
    return m;
}

QString Editor::writePicture(const QString &from, const QString &to, const Picture &p, const State &s, QSize size, const std::atomic_bool &stop)
{
    QString error;
    const QString file = QFileInfo(from).absoluteFilePath(); // never looks like an option
    const bool crop = !s.crop.isNull(), smaller = !s.want.isNull(), jpeg = isJpeg(p.format);
    const QSize upright = s.orient.turn % 2 ? p.size.transposed() : p.size;
    if (jpeg && !smaller) {
        const Orient whole = s.orient.after(p.orient);
        if (crop) {
            const QRect r = whole.unmap(s.crop, upright);
            QStringList a{QStringLiteral("-copy"), QStringLiteral("all"), QStringLiteral("-optimize")};
            if (p.progressive)
                a << QStringLiteral("-progressive");
            a << QStringLiteral("-crop") << QStringLiteral("%1x%2+%3+%4").arg(r.width()).arg(r.height()).arg(r.x()).arg(r.y()) << QStringLiteral("-outfile") << to << file;
            if (!run(QStringLiteral("jpegtran"), a, stop, &error))
                return error;
        } else {
            QFile::remove(to);
            QFile f(file);
            if (!f.copy(to))
                return f.errorString();
            QFile::setPermissions(to, QFile::permissions(to) | QFile::WriteOwner);
        }
        if (!s.orient.none() && !run(QStringLiteral("exiv2"), {QStringLiteral("-M"), QStringLiteral("set Exif.Image.Orientation Short %1").arg(exifNumber(whole)), to}, stop, &error))
            return error;
    } else {
        const QString name = magickName(p.format);
        QStringList a{name + QLatin1Char(':') + file};
        // A moving picture's frames hold only what changes, each with its own colours. Turned and cropped as they are, they
        // keep them; whole frames, which a new size needs, have to share out 256 colours again.
        if (!p.animated)
            a << QStringLiteral("+repage"); // a place on a bigger page, left by some programs, would shift the crop
        else if (smaller)
            a << QStringLiteral("-coalesce");
        a << QStringLiteral("-auto-orient");
        if (s.orient.turn)
            a << QStringLiteral("-rotate") << QString::number(90 * s.orient.turn);
        if (s.orient.mirror)
            a << QStringLiteral("-flop");
        if (crop)
            a << QStringLiteral("-crop") << QStringLiteral("%1x%2+%3+%4").arg(s.crop.width()).arg(s.crop.height()).arg(s.crop.x()).arg(s.crop.y()) + (p.animated ? QStringLiteral("!") : QString());
        if (!p.animated)
            a << QStringLiteral("+repage");
        if (smaller)
            a << QStringLiteral("-filter") << QStringLiteral("Lanczos") << QStringLiteral("-resize") << QStringLiteral("%1x%2!").arg(size.width()).arg(size.height());
        if (p.animated && smaller)
            a << QStringLiteral("-layers") << QStringLiteral("optimize");
        if (jpeg || p.format == "avif")
            a << QStringLiteral("-quality") << QStringLiteral("95");
        if (p.format == "webp")
            a << QStringLiteral("-define") << QStringLiteral("webp:lossless=true") << QStringLiteral("-define") << QStringLiteral("webp:exact=true");
        if (p.format == "jxl")
            a << QStringLiteral("-quality") << QStringLiteral("100");
        if (crop && (p.format == "avif" || p.format == "jxl"))
            a << QStringLiteral("+profile") << QStringLiteral("exif"); // may hold a small copy of the whole picture, which can't be taken out here
        a << QStringLiteral("-define") << QStringLiteral("png:exclude-chunks=date,time") << name + QLatin1Char(':') + to;
        if (!run(QStringLiteral("magick"), a, stop, &error))
            return error;
    }
    if (crop && (jpeg || p.format == "png" || p.format == "webp")) {
        if (jpeg && !dropOldViews(to, &error))
            return error;
        QString none; // most pictures have nothing of this
        run(QStringLiteral("exiv2"), {QStringLiteral("-d"), QStringLiteral("t"), QStringLiteral("rm"), to}, stop, &none);
        run(QStringLiteral("exiv2"), {QStringLiteral("-M"), QStringLiteral("del Xmp.xmp.Thumbnails"), to}, stop, &none);
    }
    if (stop.load())
        return {};
    // read back before anyone relies on it
    QImageReader r(to);
    r.setDecideFormatFromContent(true);
    r.setAutoTransform(true);
    const QImage made = r.read();
    if (made.isNull() || made.size() != (smaller ? size : crop ? s.crop.size() : upright))
        return tr("The new picture isn't what it should be, so nothing was saved.");
    return {};
}

// ------------------------------------------------------------------ the strip of small pictures

StripView::StripView(QQuickItem *parent)
    : QQuickPaintedItem(parent)
{
}

StripView::~StripView()
{
    stop();
}

void StripView::stop()
{
    if (m_proc)
        m_proc->disconnect(this); // ending it still brings its last signals
    m_proc.reset();
}

void StripView::setSource(const QString &path)
{
    if (path == m_source)
        return;
    m_source = path;
    stop();
    m_small.clear();
    m_buffer.clear();
    Q_EMIT sourceChanged();
    update();
    start();
}

void StripView::start()
{
    if (!m_proc)
        ask();
}

// how the strip is put together, in parts of the video's length; all of it as long as nothing else is known
std::vector<std::pair<double, double>> StripView::pieces() const
{
    std::vector<std::pair<double, double>> out;
    if (m_length > 0)
        for (const QVariant &v : m_spans) {
            const QVariantMap m = v.toMap();
            out.push_back({m.value(QStringLiteral("from")).toDouble() / m_length, m.value(QStringLiteral("to")).toDouble() / m_length});
        }
    if (out.empty())
        out.push_back({0, 1});
    return out;
}

void StripView::ask()
{
    if (m_source.isEmpty() || width() < 50 || height() < 8 || Editor::helper().isEmpty())
        return;
    const qreal dpr = window() ? window()->effectiveDevicePixelRatio() : 1.0;
    const int count = std::clamp(int(std::ceil(width() / (height() * 1.3))), 4, 40);
    m_asked = pieces();
    QStringList args{QStringLiteral("--strip"), m_source, QString::number(count), QString::number(int(height() * dpr))};
    double all = 0;
    for (const auto &[from, to] : m_asked) {
        all += to - from;
        if (from > 0 || to < 1 || m_asked.size() > 1)
            args << number(from * m_length) << number(to * m_length);
    }
    m_places.clear();
    for (int i = 0; i < count; ++i) {
        double in = all * (i + 0.5) / count;
        for (const auto &[from, to] : m_asked) {
            if (in < to - from || &to == &m_asked.back().second) {
                m_places.push_back(std::min(from + in, to));
                break;
            }
            in -= to - from;
        }
    }
    for (Small &p : m_small)
        p.old = true;
    m_buffer.clear();
    stop();
    m_proc = std::make_unique<QProcess>();
    bound(*m_proc);
    connect(m_proc.get(), &QProcess::readyReadStandardOutput, this, &StripView::read);
    connect(m_proc.get(), &QProcess::finished, this, [this] {
        read();
        if (std::any_of(m_small.begin(), m_small.end(), [](const Small &p) { return !p.old; }))
            std::erase_if(m_small, [](const Small &p) { return p.old; });
        update();
    });
    m_proc->start(Editor::helper(), args);
}

void StripView::read()
{
    m_buffer += m_proc->readAllStandardOutput();
    qsizetype at = 0;
    while (true) {
        const qsizetype end = m_buffer.indexOf('\n', at);
        if (end < 0)
            break;
        const QList<QByteArray> head = m_buffer.mid(at, end - at).split(' ');
        const int i = head.value(1).toInt(), w = head.value(2).toInt(), h = head.value(3).toInt();
        const qsizetype size = qsizetype(w) * h * 4;
        if (head.size() != 6 || i < 0 || size_t(i) >= m_places.size() || w < 1 || h < 1) {
            m_buffer.clear();
            return;
        }
        if (m_buffer.size() < end + 1 + size)
            break;
        const QImage stored(reinterpret_cast<const uchar *>(m_buffer.constData() + end + 1), w, h, w * 4, QImage::Format_RGB32);
        QTransform t;
        t.rotate(90 * head.at(4).toInt());
        Small p{m_places[size_t(i)], false, stored.transformed(t).copy(), {}};
        if (head.at(5).toInt())
            p.stored = p.stored.transformed(QTransform::fromScale(-1, 1));
        orient(p);
        m_small.push_back(p);
        at = end + 1 + size;
    }
    m_buffer.remove(0, at);
    update();
}

void StripView::orient(Small &p) const
{
    p.shown = p.stored;
    if (m_turn) {
        QTransform t;
        t.rotate(90 * m_turn);
        p.shown = p.shown.transformed(t);
    }
    if (m_mirror)
        p.shown = p.shown.transformed(QTransform::fromScale(-1, 1));
}

void StripView::orientAll()
{
    for (Small &p : m_small)
        orient(p);
    update();
}

void StripView::setTurn(int turn)
{
    if (turn == m_turn)
        return;
    m_turn = turn;
    orientAll();
}

void StripView::setMirror(bool on)
{
    if (on == m_mirror)
        return;
    m_mirror = on;
    orientAll();
}

void StripView::setLength(double seconds)
{
    if (seconds == m_length)
        return;
    m_length = seconds;
    update();
}

void StripView::setSpans(const QVariantList &spans)
{
    if (spans == m_spans)
        return;
    m_spans = spans;
    update();
    if (m_proc && !m_spans.isEmpty() && pieces() != m_asked)
        ask();
}

void StripView::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry)
{
    QQuickPaintedItem::geometryChange(newGeometry, oldGeometry);
    start();
}

void StripView::paint(QPainter *p)
{
    p->fillRect(QRectF(0, 0, width(), height()), QColor(0x26, 0x27, 0x2c));
    if (m_small.empty())
        return;
    p->setRenderHint(QPainter::SmoothPixmapTransform);
    const qreal cell = std::max(8.0, height() * m_small.front().shown.width() / m_small.front().shown.height());
    const auto all = pieces();
    double sum = 0, before = 0;
    for (const auto &[from, to] : all)
        sum += to - from;
    // every piece starts with a picture of its own, and its last one is cut off where the next piece begins
    for (const auto &[from, to] : all) {
        const qreal left = before / sum * width(), right = (before + to - from) / sum * width();
        before += to - from;
        p->setClipRect(QRectF(left, 0, right - left, height()));
        for (qreal x = left; x < right; x += cell) {
            const double at = from + (std::min(x + cell / 2, right) - left) / width() * sum;
            const auto best = std::min_element(m_small.begin(), m_small.end(), [at](const Small &a, const Small &b) { return std::abs(a.at - at) < std::abs(b.at - at); });
            p->drawImage(QRectF(x, 0, cell, height()), best->shown, QRectF(best->shown.rect()));
        }
    }
}
