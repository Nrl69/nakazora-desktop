#include "mpvitem.h"
#include "editor.h"
#include "imagenode.h"

#include <QCoreApplication>
#include <QPointer>
#include <QQuickWindow>
#include <QThreadPool>
#include <QTransform>
#include <clocale>
#include <mutex>
#include <mpv/client.h>
#include <mpv/render.h>

namespace {
enum Reply : uint64_t { Pause = 1, TimePos, Duration, Volume, Mute, Metadata, TrackList, VideoParams, VideoTurn, EofReached };
// a frame is drawn at most this big (pixels), whatever the window
constexpr int kMaxW = 3840, kMaxH = 2160;
}

MpvItem::MpvItem(QQuickItem *parent)
    : QQuickItem(parent)
{
    setFlag(ItemHasContents, true);
    // mpv reads numbers with the C locale only
    std::setlocale(LC_NUMERIC, "C");
    m_mpv = mpv_create();
    if (!m_mpv) {
        m_error = tr("The video player could not start.");
        return;
    }
    mpv_set_option_string(m_mpv, "vo", "libmpv");
    mpv_set_option_string(m_mpv, "config", "no");      // the person's own mpv setup must not change this viewer
    mpv_set_option_string(m_mpv, "terminal", "no");
    mpv_set_option_string(m_mpv, "input-default-bindings", "no");
    mpv_set_option_string(m_mpv, "osc", "no");
    mpv_set_option_string(m_mpv, "audio-client-name", "Nakazora View"); // the name the sound mixer shows
    // mpv's own helper scripts (console, stats, menus, web streams) start a thread each and are never used here
    for (const char *opt : {"load-scripts", "ytdl", "load-stats-overlay", "load-console", "load-auto-profiles", "load-select",
                            "load-positioning", "load-commands", "load-context-menu"})
        mpv_set_option_string(m_mpv, opt, "no");
    mpv_set_option_string(m_mpv, "keep-open", "yes");  // the last frame stays at the end instead of the file closing
    mpv_set_option_string(m_mpv, "idle", "yes");
    mpv_set_option_string(m_mpv, "audio-display", "embedded-first"); // a song's cover is shown as its picture
    mpv_set_option_string(m_mpv, "sub-auto", "fuzzy");
    // decoded on the processor: decoding on the graphics chip (auto-copy-safe) takes hundreds of MB of video memory and
    // more RAM to save a little CPU time. STARVIEW_HWDEC=auto-copy-safe turns it on.
    const QByteArray hwdec = qEnvironmentVariableIsSet("STARVIEW_HWDEC") ? qgetenv("STARVIEW_HWDEC") : QByteArray("no");
    mpv_set_option_string(m_mpv, "hwdec", hwdec.constData());
    // the tests play into a private PipeWire or nowhere (STARVIEW_AO=null), never the real sound card
    if (qEnvironmentVariableIsSet("STARVIEW_AO"))
        mpv_set_option_string(m_mpv, "ao", qgetenv("STARVIEW_AO").constData());
    // a stream on a slow drive: read ahead a while, but not hundreds of megabytes
    mpv_set_option_string(m_mpv, "demuxer-max-bytes", "64MiB");
    mpv_set_option_string(m_mpv, "demuxer-max-back-bytes", "16MiB");
    if (mpv_initialize(m_mpv) < 0) {
        m_error = tr("The video player could not start.");
        mpv_destroy(m_mpv);
        m_mpv = nullptr;
        return;
    }
    mpv_observe_property(m_mpv, Pause, "pause", MPV_FORMAT_FLAG);
    mpv_observe_property(m_mpv, TimePos, "time-pos", MPV_FORMAT_DOUBLE);
    mpv_observe_property(m_mpv, Duration, "duration", MPV_FORMAT_DOUBLE);
    mpv_observe_property(m_mpv, Volume, "volume", MPV_FORMAT_DOUBLE);
    mpv_observe_property(m_mpv, Mute, "mute", MPV_FORMAT_FLAG);
    mpv_observe_property(m_mpv, Metadata, "metadata", MPV_FORMAT_NODE);
    mpv_observe_property(m_mpv, TrackList, "track-list/count", MPV_FORMAT_INT64);
    mpv_observe_property(m_mpv, VideoParams, "video-params/w", MPV_FORMAT_INT64);
    mpv_observe_property(m_mpv, VideoTurn, "video-params/rotate", MPV_FORMAT_INT64);
    mpv_observe_property(m_mpv, EofReached, "eof-reached", MPV_FORMAT_FLAG);
    mpv_set_wakeup_callback(m_mpv, [](void *ctx) {
        auto *self = static_cast<MpvItem *>(ctx);
        if (!self->m_eventsQueued.exchange(true))
            QMetaObject::invokeMethod(self, &MpvItem::onEvents, Qt::QueuedConnection);
    }, this);

    mpv_render_param params[] = {{MPV_RENDER_PARAM_API_TYPE, const_cast<char *>(MPV_RENDER_API_TYPE_SW)}, {MPV_RENDER_PARAM_INVALID, nullptr}};
    if (mpv_render_context_create(&m_render, m_mpv, params) < 0) {
        m_render = nullptr;
        m_error = tr("The video player could not draw.");
        return;
    }
    // mpv may wait for a frame to be drawn (a new video size, a song's cover) while the main thread waits for mpv,
    // so frames are drawn on a thread of their own that never calls anything else of mpv (render.h, "Threading")
    mpv_render_context_set_update_callback(m_render, [](void *ctx) {
        auto *self = static_cast<MpvItem *>(ctx);
        std::lock_guard lock(self->m_drawLock);
        self->m_drawWake = true;
        self->m_drawCond.notify_one();
    }, this);
    m_drawThread = std::thread([this] { drawLoop(); });
    double v = m_volume;
    mpv_set_property(m_mpv, "volume", MPV_FORMAT_DOUBLE, &v);
}

MpvItem::~MpvItem()
{
    if (m_drawThread.joinable()) {
        {
            std::lock_guard lock(m_drawLock);
            m_drawQuit = true;
            m_drawCond.notify_one();
        }
        m_drawThread.join();
    }
    if (m_render) {
        mpv_render_context_set_update_callback(m_render, nullptr, nullptr);
        mpv_render_context_free(m_render);
    }
    if (m_mpv) {
        mpv_set_wakeup_callback(m_mpv, nullptr, nullptr);
        mpv_terminate_destroy(m_mpv);
    }
}

void MpvItem::command(const QStringList &args)
{
    if (!m_mpv)
        return;
    QList<QByteArray> bytes;
    for (const QString &a : args)
        bytes.append(a.toUtf8());
    std::vector<const char *> argv;
    for (const QByteArray &b : bytes)
        argv.push_back(b.constData());
    argv.push_back(nullptr);
    mpv_command_async(m_mpv, 0, argv.data());
}

void MpvItem::setSource(const QString &path)
{
    if (path == m_source)
        return;
    m_source = path;
    const double start = std::exchange(m_startAt, 0);
    Q_EMIT sourceChanged();
    m_position = m_duration = 0;
    m_hasVideo = m_hasCover = false;
    m_videoSize = QSize();
    m_mirror = false;
    m_tags.clear();
    m_ended = false;
    m_error.clear();
    m_frame = QImage();
    {
        std::lock_guard lock(m_drawLock);
        ++m_drawGen; // a frame of the last file still on its way is dropped
    }
    Q_EMIT positionChanged();
    Q_EMIT durationChanged();
    Q_EMIT tracksChanged();
    Q_EMIT tagsChanged();
    Q_EMIT endedChanged();
    Q_EMIT errorTextChanged();
    update();
    if (path.isEmpty()) {
        command({QStringLiteral("stop")});
        return;
    }
    QThreadPool::globalInstance()->start([self = QPointer<MpvItem>(this), path] {
        if (Orient::mirroredFile(path))
            QMetaObject::invokeMethod(qApp, [self, path] {
                if (self && self->m_source == path) {
                    self->m_mirror = true;
                    self->readTracks();
                }
            }, Qt::QueuedConnection);
    });
    // "file:" is not needed for a path, but a name starting with "-" must not look like an option
    QStringList load{QStringLiteral("loadfile"), path.startsWith(QLatin1Char('-')) ? QStringLiteral("./") + path : path, QStringLiteral("replace")};
    QStringList options; // for this file only
    if (start > 0)
        options << QStringLiteral("start=%1").arg(start, 0, 'f', 3);
    if (m_unnamed)
        options << QStringLiteral("title=Nakazora View");
    if (!options.isEmpty())
        load << QStringLiteral("-1") << options.join(QLatin1Char(','));
    command(load);
    setPlaying(true);
}

void MpvItem::setPlaying(bool on)
{
    if (!m_mpv)
        return;
    if (on && m_ended)
        seek(0, true); // play again from the start
    int pause = on ? 0 : 1;
    mpv_set_property_async(m_mpv, 0, "pause", MPV_FORMAT_FLAG, &pause);
    if (m_playing != on) {
        m_playing = on;
        Q_EMIT playingChanged();
    }
}

void MpvItem::setVolume(int v)
{
    v = qBound(0, v, 130);
    if (v == m_volume || !m_mpv)
        return;
    m_volume = v;
    double d = v;
    mpv_set_property_async(m_mpv, 0, "volume", MPV_FORMAT_DOUBLE, &d);
    Q_EMIT volumeChanged();
}

void MpvItem::setMuted(bool on)
{
    if (on == m_muted || !m_mpv)
        return;
    m_muted = on;
    int f = on ? 1 : 0;
    mpv_set_property_async(m_mpv, 0, "mute", MPV_FORMAT_FLAG, &f);
    Q_EMIT mutedChanged();
}

void MpvItem::seek(double seconds, bool exact)
{
    if (m_duration > 0)
        seconds = qBound(0.0, seconds, m_duration);
    command({QStringLiteral("seek"), QString::number(seconds, 'f', 6), exact ? QStringLiteral("absolute+exact") : QStringLiteral("absolute+keyframes")});
    m_position = seconds;
    Q_EMIT positionChanged();
}

void MpvItem::readTracks()
{
    // a moving picture, or only a still one (a song's cover)
    bool video = false, cover = false;
    mpv_node list;
    if (mpv_get_property(m_mpv, "track-list", MPV_FORMAT_NODE, &list) >= 0) {
        if (list.format == MPV_FORMAT_NODE_ARRAY) {
            for (int i = 0; i < list.u.list->num; ++i) {
                const mpv_node &t = list.u.list->values[i];
                if (t.format != MPV_FORMAT_NODE_MAP)
                    continue;
                QString type;
                bool albumart = false, selected = false;
                for (int k = 0; k < t.u.list->num; ++k) {
                    const char *key = t.u.list->keys[k];
                    const mpv_node &v = t.u.list->values[k];
                    if (!strcmp(key, "type") && v.format == MPV_FORMAT_STRING)
                        type = QString::fromUtf8(v.u.string);
                    else if (!strcmp(key, "albumart") && v.format == MPV_FORMAT_FLAG)
                        albumart = v.u.flag;
                    else if (!strcmp(key, "selected") && v.format == MPV_FORMAT_FLAG)
                        selected = v.u.flag;
                }
                if (type == QLatin1String("video") && selected)
                    (albumart ? cover : video) = true;
            }
        }
        mpv_free_node_contents(&list);
    }
    int64_t w = 0, h = 0, degrees = 0;
    mpv_get_property(m_mpv, "video-params/dw", MPV_FORMAT_INT64, &w);
    mpv_get_property(m_mpv, "video-params/dh", MPV_FORMAT_INT64, &h);
    mpv_get_property(m_mpv, "video-params/rotate", MPV_FORMAT_INT64, &degrees);
    // mpv takes the angle from where the picture's upper edge points to, which mirroring turns around
    const int turn = int(((m_mirror ? 180 - degrees : degrees) / 90 % 4 + 4) % 4);
    const QSize size = turn % 2 ? QSize(int(h), int(w)) : QSize(int(w), int(h));
    {
        std::lock_guard lock(m_drawLock);
        if (turn != m_drawTurn || m_mirror != m_drawMirror) {
            m_drawTurn = turn;
            m_drawMirror = m_mirror;
            m_drawAgain = true;
            m_drawCond.notify_one();
        }
    }
    if (video != m_hasVideo || cover != m_hasCover || size != m_videoSize) {
        m_hasVideo = video;
        m_hasCover = cover;
        m_videoSize = size;
        Q_EMIT tracksChanged();
    }
}

void MpvItem::onEvents()
{
    m_eventsQueued = false;
    if (!m_mpv)
        return;
    while (true) {
        mpv_event *e = mpv_wait_event(m_mpv, 0);
        if (e->event_id == MPV_EVENT_NONE)
            break;
        switch (e->event_id) {
        case MPV_EVENT_PROPERTY_CHANGE: {
            auto *p = static_cast<mpv_event_property *>(e->data);
            switch (e->reply_userdata) {
            case Pause:
                if (p->format == MPV_FORMAT_FLAG && m_playing == bool(*static_cast<int *>(p->data))) {
                    m_playing = !*static_cast<int *>(p->data);
                    Q_EMIT playingChanged();
                }
                break;
            case TimePos:
                if (p->format == MPV_FORMAT_DOUBLE) {
                    m_position = *static_cast<double *>(p->data);
                    Q_EMIT positionChanged();
                }
                break;
            case Duration:
                if (p->format == MPV_FORMAT_DOUBLE) {
                    m_duration = *static_cast<double *>(p->data);
                    Q_EMIT durationChanged();
                }
                break;
            case Volume:
                if (p->format == MPV_FORMAT_DOUBLE && int(*static_cast<double *>(p->data)) != m_volume) {
                    m_volume = int(*static_cast<double *>(p->data));
                    Q_EMIT volumeChanged();
                }
                break;
            case Mute:
                if (p->format == MPV_FORMAT_FLAG && m_muted != bool(*static_cast<int *>(p->data))) {
                    m_muted = *static_cast<int *>(p->data);
                    Q_EMIT mutedChanged();
                }
                break;
            case Metadata:
                if (p->format == MPV_FORMAT_NODE) {
                    const mpv_node *n = static_cast<mpv_node *>(p->data);
                    QVariantMap tags;
                    if (n->format == MPV_FORMAT_NODE_MAP)
                        for (int i = 0; i < n->u.list->num; ++i)
                            if (n->u.list->values[i].format == MPV_FORMAT_STRING)
                                tags.insert(QString::fromUtf8(n->u.list->keys[i]).toLower(), QString::fromUtf8(n->u.list->values[i].u.string));
                    m_tags = tags;
                    Q_EMIT tagsChanged();
                }
                break;
            case TrackList:
            case VideoParams:
            case VideoTurn:
                readTracks();
                break;
            case EofReached:
                if (p->format == MPV_FORMAT_FLAG && m_ended != bool(*static_cast<int *>(p->data))) {
                    m_ended = *static_cast<int *>(p->data);
                    Q_EMIT endedChanged();
                }
                break;
            }
            break;
        }
        case MPV_EVENT_FILE_LOADED:
            readTracks();
            break;
        case MPV_EVENT_END_FILE: {
            auto *end = static_cast<mpv_event_end_file *>(e->data);
            if (end->reason == MPV_END_FILE_REASON_ERROR) {
                m_error = QString::fromUtf8(mpv_error_string(end->error));
                Q_EMIT errorTextChanged();
            }
            break;
        }
        default:
            break;
        }
    }
}

void MpvItem::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry)
{
    QQuickItem::geometryChange(newGeometry, oldGeometry);
    if (newGeometry.size() != oldGeometry.size())
        setDrawSize();
}

void MpvItem::itemChange(ItemChange change, const ItemChangeData &value)
{
    QQuickItem::itemChange(change, value);
    if (change == ItemSceneChange || change == ItemDevicePixelRatioHasChanged)
        setDrawSize();
    // a song's cover comes as one frame, often while the item is still hidden: draw it once it shows
    if (change == ItemVisibleHasChanged && value.boolValue && !m_frame.isNull())
        update();
}

void MpvItem::setDrawSize()
{
    const qreal dpr = window() ? window()->effectiveDevicePixelRatio() : 1.0;
    const QSize size(qMin(kMaxW, int(width() * dpr)), qMin(kMaxH, int(height() * dpr)));
    std::lock_guard lock(m_drawLock);
    if (size == m_drawSize)
        return;
    m_drawSize = size;
    m_drawAgain = true; // the last frame drawn anew at the new size (it may be paused, or a still cover)
    m_drawCond.notify_one();
}

void MpvItem::drawLoop()
{
    QImage buffer;
    bool drawnOnce = false;
    while (true) {
        QSize size;
        int turn;
        bool mirror, again;
        quint64 gen;
        {
            std::unique_lock lock(m_drawLock);
            m_drawCond.wait(lock, [this] { return m_drawQuit || m_drawWake || m_drawAgain; });
            if (m_drawQuit)
                return;
            again = m_drawAgain && drawnOnce;
            m_drawWake = m_drawAgain = false;
            turn = m_drawTurn;
            mirror = m_drawMirror;
            size = turn % 2 ? m_drawSize.transposed() : m_drawSize;
            gen = m_drawGen;
        }
        // asked every time it wakes: mpv waits for this before it goes on
        const bool fresh = mpv_render_context_update(m_render) & MPV_RENDER_UPDATE_FRAME;
        if (size.width() < 2 || size.height() < 2) {
            if (fresh) {
                // Nowhere to draw it yet: the window waits for the video's size. The frame is taken all the same, because
                // mpv stops for 200 ms for one nobody takes, and tells no size meanwhile. Drawn once there is room.
                int skip = 1;
                mpv_render_param params[] = {{MPV_RENDER_PARAM_SKIP_RENDERING, &skip}, {MPV_RENDER_PARAM_INVALID, nullptr}};
                mpv_render_context_render(m_render, params);
                drawnOnce = true;
            }
            continue;
        }
        if (!fresh && !again)
            continue;
        // the main thread or the window may still hold the last picture: a new one then, else the same memory again
        if (buffer.size() != size || !buffer.isDetached())
            buffer = QImage(size, QImage::Format_RGB32);
        int sz[2] = {size.width(), size.height()};
        size_t stride = size_t(buffer.bytesPerLine());
        // QImage::Format_RGB32 is B, G, R, 0 in memory on this (little-endian) machine
        mpv_render_param params[] = {{MPV_RENDER_PARAM_SW_SIZE, sz},
                                     {MPV_RENDER_PARAM_SW_FORMAT, const_cast<char *>("bgr0")},
                                     {MPV_RENDER_PARAM_SW_STRIDE, &stride},
                                     {MPV_RENDER_PARAM_SW_POINTER, buffer.bits()},
                                     {MPV_RENDER_PARAM_INVALID, nullptr}};
        mpv_render_context_render(m_render, params);
        drawnOnce = true;
        // mpv's software renderer leaves the turning to whoever shows the picture
        QImage frame = turn ? buffer.transformed(QTransform().rotate(90 * turn)) : buffer;
        if (mirror)
            frame = frame.flipped(Qt::Horizontal);
        // dropped by Qt when the item is gone (the destructor joins this thread first anyway)
        QMetaObject::invokeMethod(this, [this, frame, gen] {
            {
                std::lock_guard lock(m_drawLock);
                if (gen != m_drawGen)
                    return;
            }
            m_frame = frame;
            update();
        }, Qt::QueuedConnection);
    }
}

QSGNode *MpvItem::updatePaintNode(QSGNode *old, UpdatePaintNodeData *)
{
    if (m_frame.isNull()) {
        delete old;
        return nullptr;
    }
    auto *node = static_cast<ImageNode *>(old);
    if (!node)
        node = new ImageNode(window());
    node->size = size();
    node->image = m_frame;
    node->source = QRectF(QPointF(0, 0), QSizeF(m_frame.size()));
    node->target = QRectF(QPointF(0, 0), size()); // the frame is the item's size in device pixels
    node->smooth = false;
    node->markDirty(QSGNode::DirtyMaterial);
    return node;
}
