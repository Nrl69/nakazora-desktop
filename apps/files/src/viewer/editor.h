#pragma once

#include <QImage>
#include <QImageIOHandler>
#include <QObject>
#include <QProcess>
#include <QQuickPaintedItem>
#include <QRect>
#include <QSize>
#include <QVariantList>
#include <atomic>
#include <functional>
#include <memory>
#include <vector>

// first `turn` quarter turns clockwise, then mirrored left to right
struct Orient {
    int turn = 0;
    bool mirror = false;
    bool operator==(const Orient &) const = default;
    bool none() const { return !turn && !mirror; }
    // this one after `first`
    Orient after(const Orient &first) const { return {((first.mirror ? 4 - turn : turn) + first.turn) % 4, mirror != first.mirror}; }
    // where a part of a picture of this size is found once the picture is turned
    QRect map(const QRect &r, const QSize &size) const;
    // the same backwards: `size` is that of the turned picture
    QRect unmap(const QRect &r, const QSize &size) const;
    // whether an MP4 or MOV asks to be shown mirrored, which mpv doesn't tell. Reads the file: not for the main thread.
    static bool mirroredFile(const QString &path);
};

// What the person picked in the edit bar for the picture or video that is open: the parts that stay, the crop, turning,
// size, frame rate and sound, with undo. Nothing touches the file: saving writes a new one beside it, checks it, and only
// then gives it its name; "replace" also puts the original into the recycle bin. Videos are written by the program
// starview-save, pictures by jpegtran (a JPEG is cropped without decoding it), exiv2 and ImageMagick.
class Editor : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool active READ active NOTIFY activeChanged)
    Q_PROPERTY(QString path READ path NOTIFY activeChanged)
    Q_PROPERTY(bool isVideo READ isVideo NOTIFY activeChanged)
    Q_PROPERTY(QString saveTo READ saveTo NOTIFY activeChanged) // where a new file goes; empty: beside the original
    Q_PROPERTY(bool ready READ ready NOTIFY changed)          // the file has been looked at, edits can start
    Q_PROPERTY(QString error READ error NOTIFY changed)       // why it can't be edited or wasn't saved
    Q_PROPERTY(bool edited READ edited NOTIFY changed)        // something differs from the file
    Q_PROPERTY(bool canUndo READ canUndo NOTIFY changed)
    Q_PROPERTY(bool canRedo READ canRedo NOTIFY changed)
    // the picture as it is shown now (turned, not yet cropped), in its own pixels
    Q_PROPERTY(QSize pictureSize READ pictureSize NOTIFY changed)
    Q_PROPERTY(qreal shape READ shape NOTIFY changed)         // how wide one of its pixels is, seen from its height
    Q_PROPERTY(int turn READ turn NOTIFY changed)
    Q_PROPERTY(bool mirror READ mirror NOTIFY changed)
    Q_PROPERTY(QRect crop READ crop NOTIFY changed)           // all of it when nothing is cropped
    Q_PROPERTY(bool cropped READ cropped NOTIFY changed)
    Q_PROPERTY(qreal aspect READ aspect NOTIFY changed)       // width / height the crop box keeps, 0 = free
    Q_PROPERTY(QSize newSize READ newSize NOTIFY changed)     // of the saved picture
    Q_PROPERTY(bool resized READ resized NOTIFY changed)
    Q_PROPERTY(double rate READ rate NOTIFY changed)          // the file's frames a second
    Q_PROPERTY(double newRate READ newRate NOTIFY changed)    // 0 = as it is
    Q_PROPERTY(bool hasSound READ hasSound NOTIFY changed)
    Q_PROPERTY(bool mute READ mute WRITE setMute NOTIFY changed)
    Q_PROPERTY(double length READ length NOTIFY changed)
    Q_PROPERTY(double newLength READ newLength NOTIFY changed)
    Q_PROPERTY(QVariantList parts READ parts NOTIFY changed)  // {from, to, kept}: all between the two ends
    // the strip: the whole video without its deleted parts, so what lies on both sides of one meets there
    Q_PROPERTY(double stripLength READ stripLength NOTIFY changed)
    Q_PROPERTY(QVariantList strip READ strip NOTIFY changed)   // {from, to}: what is on it, in order
    Q_PROPERTY(QVariantList joints READ joints NOTIFY changed) // {at, length}: where something was deleted, and how much
    Q_PROPERTY(bool canSnap READ canSnap NOTIFY changed)      // cuts in this format are only free of encoding at key frames
    Q_PROPERTY(bool snap READ snap WRITE setSnap NOTIFY changed)
    Q_PROPERTY(QString summary READ summary NOTIFY changed)   // what saving will do to the picture
    Q_PROPERTY(bool saving READ saving NOTIFY savingChanged)
    Q_PROPERTY(double progress READ progress NOTIFY progressChanged)
public:
    explicit Editor(QObject *parent = nullptr);
    ~Editor() override;

    bool active() const { return !m_path.isEmpty(); }
    QString path() const { return m_path; }
    bool isVideo() const { return m_video; }
    QString saveTo() const { return m_saveTo; }
    bool ready() const { return m_ready; }
    QString error() const { return m_error; }
    bool edited() const;
    bool canUndo() const { return !m_undo.empty(); }
    bool canRedo() const { return !m_redo.empty(); }
    QSize pictureSize() const { return m_now.orient.turn % 2 ? m_size.transposed() : m_size; }
    qreal shape() const { return m_now.orient.turn % 2 ? 1 / m_shape : m_shape; }
    int turn() const { return m_now.orient.turn; }
    bool mirror() const { return m_now.orient.mirror; }
    Orient orient() const { return m_now.orient; }
    QRect crop() const { return m_now.crop.isNull() ? QRect(QPoint(), pictureSize()) : m_now.crop; }
    bool cropped() const { return !m_now.crop.isNull(); }
    qreal aspect() const { return m_now.aspect; }
    QSize newSize() const;
    bool resized() const { return !m_now.want.isNull(); }
    double rate() const { return m_rate; }
    double newRate() const { return m_now.rate; }
    bool hasSound() const { return m_sound; }
    bool mute() const { return m_now.mute; }
    void setMute(bool on);
    double length() const { return m_length; }
    double newLength() const;
    QVariantList parts() const;
    double stripLength() const { return toStrip(m_length); }
    QVariantList strip() const;
    QVariantList joints() const;
    bool canSnap() const { return m_video && m_ready && m_copy && !m_splice; }
    bool snap() const { return m_now.snap; }
    void setSnap(bool on);
    QString summary() const;
    bool saving() const { return m_saving; }
    double progress() const { return m_progress; }

    // with `saveTo` the file belongs to another app: a new one goes into that folder, and it can't be replaced
    Q_INVOKABLE void open(const QString &path, bool video, const QString &saveTo = {});
    Q_INVOKABLE void close();
    // everything between these two is one step for undo (a drag)
    Q_INVOKABLE void begin();
    Q_INVOKABLE void end();
    Q_INVOKABLE void undo();
    Q_INVOKABLE void redo();
    Q_INVOKABLE void reset();

    // the parts of a video. A moment is always that of a frame: the one shown then
    Q_INVOKABLE double frameNear(double t) const;
    Q_INVOKABLE double frameStep(double t, int by) const; // deleted frames are passed over
    Q_INVOKABLE int partAt(double t) const;
    Q_INVOKABLE void split(double t);
    Q_INVOKABLE void togglePart(int part);  // deletes it, or brings it back
    Q_INVOKABLE void bringBack(int joint);
    Q_INVOKABLE bool onStrip(double t) const; // the frame shown then isn't deleted
    // a moment as a place on the strip, in seconds from its start, and back. A deleted moment is where its sides meet
    Q_INVOKABLE double toStrip(double t) const;
    Q_INVOKABLE double fromStrip(double s) const;
    Q_INVOKABLE double frameOnStrip(double s) const;
    Q_INVOKABLE double newTime(double t) const; // the same moment in the saved video
    // one of the ends or the line between two parts; answers where it went
    Q_INVOKABLE double moveEdge(int edge, double t);
    // the ends, with `t` as the first frame or the last one that stays
    Q_INVOKABLE void startHere(double t);
    Q_INVOKABLE void endHere(double t);
    // while playing: where to go on from here, -1 = just go on, -2 = the end
    Q_INVOKABLE double playFrom(double t) const;
    Q_INVOKABLE double firstKept() const;

    // the crop box: a side or corner (-1, 0, 1 each way) dragged to a point of the picture, or all of it moved (0, 0)
    Q_INVOKABLE void dragCrop(int sideX, int sideY, qreal x, qreal y);
    Q_INVOKABLE void setAspect(qreal widthToHeight);
    Q_INVOKABLE void clearCrop();
    Q_INVOKABLE void rotate(int quarterTurns);
    Q_INVOKABLE void flip(bool upsideDown);
    // the size it is saved with: one side given, the other follows; 0, 0 = as it is
    Q_INVOKABLE void setNewSize(int width, int height);
    Q_INVOKABLE void setNewRate(double framesPerSecond);

    Q_INVOKABLE void save(bool replace);
    Q_INVOKABLE void cancelSave();

    static QString helper(); // the program that writes videos
    // a copy of what a file (or link) holds, under its own name, never over another file. Takes its time: not for the
    // main thread. Answers where it is, or nothing and the error
    static QString copyInto(const QString &file, const QString &folder, QString *error);
    static Orient orientOf(QImageIOHandler::Transformations t);

Q_SIGNALS:
    void activeChanged();
    void changed();
    void savingChanged();
    void progressChanged();
    void saved(const QString &path, bool replaced);

private:
    using Span = std::pair<double, double>;
    struct State {
        double from = 0, to = 0;   // the two ends
        std::vector<double> lines; // where it is split, in order
        std::vector<Span> gone;    // the deleted parts, in order; also what lies outside the ends
        Orient orient;
        QRect crop;                // null: all of it
        qreal aspect = 0;
        QSize want{0, 0};          // one side of the new size, the other 0
        double rate = 0;
        bool mute = false;
        bool snap = false;
        bool operator==(const State &) const = default;
    };
    struct Part {
        double from, to;
        bool kept;
    };
    struct Picture { // what a picture file is, read off the main thread
        QByteArray format;
        QSize size; // upright
        Orient orient; // how it has to be turned to be upright
        QSize grid{1, 1}; // JPEG: a crop starts at a multiple of this
        bool progressive = false;
        bool animated = false;
        QString error;
    };
    struct Made { // the result of a save, from the thread it ran on
        QString path, error;
        bool replaced = false;
    };
    static Picture look(const QString &path);
    static QString writePicture(const QString &from, const QString &to, const Picture &p, const State &s, QSize size, const std::atomic_bool &stop);
    static Made settle(const QString &made, const QString &original, const QString &ending, const QString &folder, bool replace);
    void probed(int code);
    void change(const std::function<void(State &)> &how);
    void apply(const State &s);
    double snapped(double t) const;
    size_t indexOf(double t) const;
    size_t frameAfter(double t) const;
    static std::vector<Part> partsOf(const State &s);
    static bool anyKept(const State &s);
    double startAt(double at) const;
    double endAt(double at) const;
    std::vector<Span> spans() const; // what is on the strip
    std::vector<std::pair<size_t, size_t>> runs() const;
    QRect fit(const QRectF &r, bool keepSize) const;
    std::vector<Span> keeps() const;
    bool cut() const;
    void startSaving();
    void finished(const Made &m);
    void setError(const QString &text);
    QStringList saverArguments(const QString &out) const;

    QString m_path, m_saveTo;
    bool m_video = false;
    bool m_ready = false;
    QString m_error;
    int m_gen = 0;
    State m_original, m_now, m_before;
    std::vector<State> m_undo, m_redo;
    int m_depth = 0; // inside begin/end
    QRect m_dragFrom;

    QSize m_size; // upright
    qreal m_shape = 1;
    int m_even = 1;
    Picture m_picture;
    std::vector<double> m_times;
    std::vector<char> m_starts;
    double m_length = 0, m_rate = 0;
    bool m_splice = false, m_copy = false, m_turns = false, m_sound = false;
    QString m_ending, m_endingEncoded;

    std::unique_ptr<QProcess> m_probe, m_saver;
    QString m_making; // the unfinished file
    QByteArray m_saverErrors;
    bool m_saving = false;
    bool m_replace = false;
    double m_progress = 0;
    std::shared_ptr<std::atomic_bool> m_stop;
};

// The strip of small pictures behind the parts of a video: of all of it, or only of its `spans`.
class StripView : public QQuickPaintedItem
{
    Q_OBJECT
    Q_PROPERTY(QString source READ source WRITE setSource NOTIFY sourceChanged)
    Q_PROPERTY(int turn MEMBER m_turn WRITE setTurn)
    Q_PROPERTY(bool mirror MEMBER m_mirror WRITE setMirror)
    Q_PROPERTY(double length MEMBER m_length WRITE setLength)
    Q_PROPERTY(QVariantList spans MEMBER m_spans WRITE setSpans)
public:
    explicit StripView(QQuickItem *parent = nullptr);
    ~StripView() override;
    QString source() const { return m_source; }
    void setSource(const QString &path);
    void setTurn(int turn);
    void setMirror(bool on);
    void setLength(double seconds);
    void setSpans(const QVariantList &spans);
    void paint(QPainter *p) override;

Q_SIGNALS:
    void sourceChanged();

protected:
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;

private:
    struct Small {
        double at; // where in the video, 0 to 1
        bool old;  // of what was on the strip before; shown until the new ones are there
        QImage stored, shown;
    };
    void start();
    void stop();
    void ask();
    void read();
    void orient(Small &p) const;
    void orientAll();
    std::vector<std::pair<double, double>> pieces() const;
    QString m_source;
    int m_turn = 0;
    bool m_mirror = false;
    double m_length = 0;
    QVariantList m_spans;
    std::vector<std::pair<double, double>> m_asked; // the pieces of the video the pictures are of, each 0 to 1
    std::vector<double> m_places;                   // where those that were asked for are
    std::vector<Small> m_small;
    QByteArray m_buffer;
    std::unique_ptr<QProcess> m_proc;
};
