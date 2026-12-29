#include "picture.h"
#include "imagenode.h"

#include <QCoreApplication>
#include <QFile>
#include <QImageReader>
#include <QPointer>
#include <QQuickWindow>
#include <QThread>
#include <cmath>

namespace {
// the longest side kept of a decoded picture (a 24 MP photo is ~100 MB of pixels already)
constexpr int kMaxSide = 8192;
// one wheel notch
constexpr qreal kStep = 1.15;
constexpr qreal kMinZoom = 0.02, kMaxZoom = 32;

// the file read in pieces, giving up as soon as `stop` is set
QByteArray readAll(const QString &path, const std::atomic_bool &stop, QString *error)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) {
        *error = f.errorString();
        return {};
    }
    QByteArray all;
    const qint64 size = f.size();
    if (size > 0)
        all.reserve(size);
    QByteArray piece(1 << 20, Qt::Uninitialized);
    while (!stop.load()) {
        const qint64 n = f.read(piece.data(), piece.size());
        if (n < 0) {
            *error = f.errorString();
            return {};
        }
        if (n == 0)
            break;
        all.append(piece.constData(), n);
    }
    return stop.load() ? QByteArray() : all;
}
}

PictureItem::PictureItem(QQuickItem *parent)
    : QQuickItem(parent)
{
    setFlag(ItemHasContents, true);
}

PictureItem::~PictureItem()
{
    if (m_stop)
        m_stop->store(true);
    if (m_aheadStop)
        m_aheadStop->store(true);
}

QSize PictureItem::box() const
{
    const qreal dpr = window() ? window()->effectiveDevicePixelRatio() : 1.0;
    return QSize(qMax(64, int(width() * dpr)), qMax(64, int(height() * dpr)));
}

PictureItem::Decoded PictureItem::decode(const QString &path, QSize box, const std::atomic_bool &stop, bool alsoFull)
{
    Decoded d;
    const QByteArray bytes = readAll(path, stop, &d.error);
    if (bytes.isEmpty()) {
        if (d.error.isEmpty() && !stop.load())
            d.error = QCoreApplication::translate("Viewer", "The file is empty.");
        return d;
    }
    auto reader = [&bytes](QBuffer &buf) {
        buf.setData(bytes);
        buf.open(QIODevice::ReadOnly);
        auto r = std::make_unique<QImageReader>(&buf);
        r->setAutoTransform(true);
        return r;
    };
    QBuffer probeBuf;
    auto probe = reader(probeBuf);
    QSize raw = probe->size();
    const bool turned = probe->transformation() & QImageIOHandler::TransformationRotate90;
    d.size = turned ? raw.transposed() : raw;
    if (probe->supportsAnimation() && probe->imageCount() != 1) {
        d.animated = true;
        d.bytes = bytes;
    }
    const QByteArray format = probe->format();
    if (stop.load())
        return d;

    // a JPEG much bigger than the screen: decoded small first (the decoder scales by 1/2, 1/4, 1/8 for free)
    const bool big = raw.isValid() && (d.size.width() > box.width() * 1.3 || d.size.height() > box.height() * 1.3);
    if (!d.animated && big && (format == "jpeg" || format == "jpg")) {
        QBuffer buf;
        auto r = reader(buf);
        const QSize shown = d.size.scaled(box, Qt::KeepAspectRatio);
        r->setScaledSize(turned ? shown.transposed() : shown);
        d.shown = r->read();
        if (!alsoFull || stop.load())
            return d;
    }
    QBuffer buf;
    auto r = reader(buf);
    if (raw.isValid() && qMax(raw.width(), raw.height()) > kMaxSide)
        r->setScaledSize(raw.scaled(kMaxSide, kMaxSide, Qt::KeepAspectRatio));
    QImage full = r->read();
    if (full.isNull()) {
        if (d.shown.isNull())
            d.error = r->errorString();
        return d;
    }
    if (!d.size.isValid())
        d.size = full.size();
    // a smoothly shrunk copy for the fitted view: shrinking a big picture again at every frame is slow without a GPU
    if (d.shown.isNull() && big && !stop.load())
        d.shown = full.scaled(d.size.scaled(box, Qt::KeepAspectRatio), Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    if (d.shown.isNull())
        d.shown = full;
    else
        d.full = full;
    return d;
}

void PictureItem::setSource(const QString &path)
{
    if (path == m_source)
        return;
    m_source = path;
    Q_EMIT sourceChanged();
    start();
}

void PictureItem::start()
{
    ++m_gen;
    if (m_stop)
        m_stop->store(true);
    m_stop.reset();
    delete m_movie;
    m_movie = nullptr;
    delete m_movieBuf;
    m_movieBuf = nullptr;
    m_movieBytes.clear();
    m_shown = QImage();
    m_full = QImage();
    m_error.clear();
    m_fitMode = true;
    if (m_source.isEmpty()) {
        m_size = QSize();
        m_status.clear();
        Q_EMIT statusChanged();
        Q_EMIT imageSizeChanged();
        update();
        return;
    }
    // decoded ahead already: shown at once, the whole picture follows
    const bool ahead = m_aheadPath == m_source && !m_ahead.shown.isNull();
    if (ahead) {
        accept(m_ahead, true);
    } else {
        m_status = QStringLiteral("loading");
        Q_EMIT statusChanged();
    }
    if (m_aheadPath == m_source) {
        m_aheadPath.clear();
        m_ahead = Decoded();
    }
    auto stop = std::make_shared<std::atomic_bool>(false);
    m_stop = stop;
    const int gen = m_gen;
    const QString path = m_source;
    const QSize b = box();
    QPointer<PictureItem> self(this);
    QThread *t = QThread::create([self, path, b, stop, gen] {
        const Decoded d = decode(path, b, *stop, true);
        if (stop->load())
            return;
        QMetaObject::invokeMethod(qApp, [self, d, gen] {
            if (self && gen == self->m_gen)
                self->accept(d, false);
        }, Qt::QueuedConnection);
    });
    connect(t, &QThread::finished, t, &QObject::deleteLater);
    t->start();
}

void PictureItem::accept(const Decoded &d, bool partial)
{
    if (!d.error.isEmpty() && d.shown.isNull()) {
        m_error = d.error;
        m_status = QStringLiteral("error");
        Q_EMIT statusChanged();
        update();
        return;
    }
    const bool sizeChanged = d.size != m_size;
    m_size = d.size;
    m_shown = d.shown;
    m_full = d.full;
    if (!partial && d.animated && !d.bytes.isEmpty() && !m_movie) {
        m_movieBytes = d.bytes;
        m_movieBuf = new QBuffer(&m_movieBytes, this);
        m_movieBuf->open(QIODevice::ReadOnly);
        m_movie = new QMovie(m_movieBuf, QByteArray(), this);
        m_movie->setCacheMode(QMovie::CacheNone);
        connect(m_movie, &QMovie::frameChanged, this, [this] {
            m_shown = m_movie->currentImage();
            m_full = QImage();
            update();
        });
        m_movie->start();
        Q_EMIT imageSizeChanged();
    }
    if (m_fitMode)
        setZoom(fitZoom(), QPointF());
    if (sizeChanged)
        Q_EMIT imageSizeChanged();
    if (!partial) {
        m_status = QStringLiteral("ready");
        Q_EMIT statusChanged();
    } else if (m_status != QLatin1String("ready")) {
        m_status = QStringLiteral("ready");
        Q_EMIT statusChanged();
    }
    update();
}

void PictureItem::prefetch(const QString &path)
{
    if (path.isEmpty() || path == m_aheadPath || path == m_source)
        return;
    if (m_aheadStop)
        m_aheadStop->store(true);
    m_aheadPath = path;
    m_ahead = Decoded();
    auto stop = std::make_shared<std::atomic_bool>(false);
    m_aheadStop = stop;
    const QSize b = box();
    QPointer<PictureItem> self(this);
    QThread *t = QThread::create([self, path, b, stop] {
        Decoded d = decode(path, b, *stop, false);
        if (stop->load())
            return;
        d.full = QImage(); // only what is shown first is kept ahead; the whole picture is decoded when it is opened
        d.bytes.clear();
        QMetaObject::invokeMethod(qApp, [self, d, path] {
            if (self && self->m_aheadPath == path)
                self->m_ahead = d;
        }, Qt::QueuedConnection);
    });
    connect(t, &QThread::finished, t, &QObject::deleteLater);
    t->start(QThread::LowPriority);
}

qreal PictureItem::fitZoom() const
{
    if (!m_size.isValid() || width() <= 0 || height() <= 0)
        return 1;
    const qreal dpr = window() ? window()->effectiveDevicePixelRatio() : 1.0;
    // a small picture stays at its own size rather than being blown up
    return qMin<qreal>(1.0 / dpr, qMin(width() / m_size.width(), height() / m_size.height()));
}

void PictureItem::setZoom(qreal z, QPointF anchorItem)
{
    z = qBound(kMinZoom, z, kMaxZoom);
    if (!m_size.isValid())
        return;
    const QPointF mid(width() / 2, height() / 2);
    if (m_fitMode || m_center.isNull())
        m_center = QPointF(m_size.width() / 2.0, m_size.height() / 2.0);
    if (!anchorItem.isNull()) {
        // the picture point under the anchor stays under it
        const QPointF pic = m_center + (anchorItem - mid) / m_zoom;
        m_center = pic - (anchorItem - mid) / z;
    }
    m_zoom = z;
    clampCenter();
    Q_EMIT zoomChanged();
    update();
}

void PictureItem::clampCenter()
{
    // a picture smaller than the view sits in the middle; a bigger one can't be dragged past its edges
    const qreal halfW = width() / 2 / m_zoom, halfH = height() / 2 / m_zoom;
    const qreal w = m_size.width(), h = m_size.height();
    m_center.setX(w <= 2 * halfW ? w / 2 : qBound(halfW, m_center.x(), w - halfW));
    m_center.setY(h <= 2 * halfH ? h / 2 : qBound(halfH, m_center.y(), h - halfH));
}

void PictureItem::zoomAt(int steps, qreal x, qreal y)
{
    if (!m_size.isValid() || steps == 0)
        return;
    const qreal from = m_zoom;
    qreal to = from * std::pow(kStep, steps);
    const qreal fz = fitZoom();
    const qreal dpr = window() ? window()->effectiveDevicePixelRatio() : 1.0;
    const qreal actual = 1.0 / dpr;
    // stop at fit and at 100 % on the way
    for (qreal snap : {fz, actual})
        if ((from < snap - 1e-6 && to > snap + 1e-6) || (from > snap + 1e-6 && to < snap - 1e-6))
            to = snap;
    m_fitMode = std::abs(to - fz) < 1e-6;
    setZoom(to, QPointF(x, y));
}

void PictureItem::fit()
{
    m_fitMode = true;
    setZoom(fitZoom(), QPointF());
}

void PictureItem::toggleActual(qreal x, qreal y)
{
    const qreal dpr = window() ? window()->effectiveDevicePixelRatio() : 1.0;
    if (std::abs(m_zoom - 1.0 / dpr) < 1e-6) {
        fit();
        return;
    }
    m_fitMode = false;
    setZoom(1.0 / dpr, QPointF(x, y));
}

void PictureItem::panBy(qreal dx, qreal dy)
{
    if (m_fitMode && m_zoom <= fitZoom() + 1e-6)
        return;
    m_center -= QPointF(dx, dy) / m_zoom;
    clampCenter();
    update();
}

void PictureItem::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry)
{
    QQuickItem::geometryChange(newGeometry, oldGeometry);
    if (newGeometry.size() == oldGeometry.size())
        return;
    if (m_fitMode)
        setZoom(fitZoom(), QPointF());
    else {
        clampCenter();
        update();
    }
}

QSGNode *PictureItem::updatePaintNode(QSGNode *old, UpdatePaintNodeData *)
{
    if (m_shown.isNull() || !m_size.isValid()) {
        delete old;
        return nullptr;
    }
    auto *node = static_cast<ImageNode *>(old);
    if (!node)
        node = new ImageNode(window());
    node->size = size();
    // the picture's rectangle in the item
    const QSizeF shown(m_size.width() * m_zoom, m_size.height() * m_zoom);
    const QPointF topLeft(width() / 2 - m_center.x() * m_zoom, height() / 2 - m_center.y() * m_zoom);
    const QRectF target(topLeft, shown);
    // the small copy while it holds enough pixels for this zoom, else the whole picture
    const qreal dpr = window()->effectiveDevicePixelRatio();
    const bool smallEnough = m_full.isNull() || shown.width() * dpr <= m_shown.width() * 1.02;
    const QImage &img = smallEnough ? m_shown : m_full;
    node->image = img;
    node->target = target;
    node->source = QRectF(QPointF(0, 0), QSizeF(img.size()));
    // past 2x the pixels stay sharp squares (like other viewers), so a closer look shows them as they are
    node->smooth = shown.width() * dpr < img.width() * 2;
    node->markDirty(QSGNode::DirtyMaterial);
    return node;
}
