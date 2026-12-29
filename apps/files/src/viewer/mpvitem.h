#pragma once

#include <QImage>
#include <QQuickItem>
#include <QVariantMap>
#include <atomic>
#include <condition_variable>
#include <mutex>
#include <thread>

struct mpv_handle;
struct mpv_render_context;

// A video or song played by libmpv. mpv decodes on its own threads and draws each frame, already scaled to the item,
// into a picture in memory (its software renderer) on a thread of its own; the item paints that picture, so no graphics card memory is used.
// For a song mpv shows the embedded cover the same way.
class MpvItem : public QQuickItem
{
    Q_OBJECT
    Q_PROPERTY(QString source READ source WRITE setSource NOTIFY sourceChanged)
    Q_PROPERTY(double startAt MEMBER m_startAt)                      // seconds; only for the next source
    Q_PROPERTY(bool unnamed MEMBER m_unnamed)                        // the sound server isn't told the names of the next sources
    Q_PROPERTY(bool playing READ playing WRITE setPlaying NOTIFY playingChanged)
    Q_PROPERTY(double position READ position NOTIFY positionChanged)
    Q_PROPERTY(double duration READ duration NOTIFY durationChanged)
    Q_PROPERTY(int volume READ volume WRITE setVolume NOTIFY volumeChanged)
    Q_PROPERTY(bool muted READ muted WRITE setMuted NOTIFY mutedChanged)
    Q_PROPERTY(bool hasVideo READ hasVideo NOTIFY tracksChanged)     // a real moving picture
    Q_PROPERTY(bool hasCover READ hasCover NOTIFY tracksChanged)     // a still picture inside a song
    Q_PROPERTY(QSize videoSize READ videoSize NOTIFY tracksChanged)  // as it is shown: upright, with square pixels
    Q_PROPERTY(QVariantMap tags READ tags NOTIFY tagsChanged)        // title, artist, album (lower-case keys)
    Q_PROPERTY(bool ended READ ended NOTIFY endedChanged)
    Q_PROPERTY(QString errorText READ errorText NOTIFY errorTextChanged)
public:
    explicit MpvItem(QQuickItem *parent = nullptr);
    ~MpvItem() override;

    QString source() const { return m_source; }
    void setSource(const QString &path);
    bool playing() const { return m_playing; }
    void setPlaying(bool on);
    double position() const { return m_position; }
    double duration() const { return m_duration; }
    int volume() const { return m_volume; }
    void setVolume(int v);
    bool muted() const { return m_muted; }
    void setMuted(bool on);
    bool hasVideo() const { return m_hasVideo; }
    bool hasCover() const { return m_hasCover; }
    QSize videoSize() const { return m_videoSize; }
    QVariantMap tags() const { return m_tags; }
    bool ended() const { return m_ended; }
    QString errorText() const { return m_error; }

    // a jump; `exact` decodes up to the very frame (slower), else to the nearest key frame (dragging the bar)
    Q_INVOKABLE void seek(double seconds, bool exact);

Q_SIGNALS:
    void sourceChanged();
    void playingChanged();
    void positionChanged();
    void durationChanged();
    void volumeChanged();
    void mutedChanged();
    void tracksChanged();
    void tagsChanged();
    void endedChanged();
    void errorTextChanged();

protected:
    QSGNode *updatePaintNode(QSGNode *old, UpdatePaintNodeData *) override;
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;
    void itemChange(ItemChange change, const ItemChangeData &value) override;

private:
    void onEvents();
    // the draw thread: waits for mpv's "new frame" call or a new size, draws, hands the picture to the main thread
    void drawLoop();
    void setDrawSize();
    void command(const QStringList &args);
    void readTracks();

    mpv_handle *m_mpv = nullptr;
    mpv_render_context *m_render = nullptr;
    QImage m_frame;
    QString m_source;
    double m_startAt = 0;
    bool m_unnamed = false;
    bool m_playing = false;
    double m_position = 0;
    double m_duration = 0;
    int m_volume = 80;
    bool m_muted = false;
    bool m_hasVideo = false;
    bool m_hasCover = false;
    QSize m_videoSize;
    bool m_mirror = false; // found by reading the file: mpv only knows about turns
    QVariantMap m_tags;
    bool m_ended = false;
    QString m_error;
    // set from mpv's threads (its wakeup call), cleared on the main thread
    std::atomic_bool m_eventsQueued{false};
    // shared with the draw thread, behind m_drawLock
    std::thread m_drawThread;
    std::mutex m_drawLock;
    std::condition_variable m_drawCond;
    bool m_drawWake = false;
    bool m_drawAgain = false;
    bool m_drawQuit = false;
    QSize m_drawSize;
    // what the file asks for: quarter turns clockwise (a phone held upright), then mirrored (some front cameras)
    int m_drawTurn = 0;
    bool m_drawMirror = false;
    quint64 m_drawGen = 0;
};
