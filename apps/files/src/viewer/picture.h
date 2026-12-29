#pragma once

#include <QBuffer>
#include <QImage>
#include <QMovie>
#include <QQuickItem>
#include <atomic>
#include <memory>

// A picture, fitted to the item or zoomed and dragged.
//
// Opening is quick even for big photos: the file is read off the main thread in pieces (stopping as soon as another file
// is asked for, which matters on a network drive), a JPEG is first decoded at the size it is shown at (the decoder can
// skip most of the work), then the whole picture (at most 8192 px a side) follows for zooming in. The neighbour in the
// direction of travel is decoded ahead at the shown size, so stepping through a folder shows the next picture at once.
class PictureItem : public QQuickItem
{
    Q_OBJECT
    Q_PROPERTY(QString source READ source WRITE setSource NOTIFY sourceChanged)
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)       // "", "loading", "ready", "error"
    Q_PROPERTY(QString errorText READ errorText NOTIFY statusChanged)
    Q_PROPERTY(QSize imageSize READ imageSize NOTIFY imageSizeChanged) // the picture's own size (turned upright)
    Q_PROPERTY(qreal zoom READ zoom NOTIFY zoomChanged)                // 1 = one picture pixel per screen pixel
    Q_PROPERTY(bool fitted READ fitted NOTIFY zoomChanged)
    Q_PROPERTY(bool animated READ animated NOTIFY imageSizeChanged)
public:
    explicit PictureItem(QQuickItem *parent = nullptr);
    ~PictureItem() override;

    QString source() const { return m_source; }
    void setSource(const QString &path);
    QString status() const { return m_status; }
    QString errorText() const { return m_error; }
    QSize imageSize() const { return m_size; }
    qreal zoom() const { return m_zoom; }
    bool fitted() const { return m_fitMode; }
    bool animated() const { return m_movie != nullptr; }

    // one wheel notch in (steps > 0) or out at a point of the item; stops at "fit" and at 100 % on the way
    Q_INVOKABLE void zoomAt(int steps, qreal x, qreal y);
    Q_INVOKABLE void fit();
    // 100 % at a point (double-click), or back to fit when already there
    Q_INVOKABLE void toggleActual(qreal x, qreal y);
    Q_INVOKABLE void panBy(qreal dx, qreal dy);
    // decode this file ahead (the next one in the direction the person is going)
    Q_INVOKABLE void prefetch(const QString &path);

Q_SIGNALS:
    void sourceChanged();
    void statusChanged();
    void imageSizeChanged();
    void zoomChanged();

protected:
    QSGNode *updatePaintNode(QSGNode *old, UpdatePaintNodeData *) override;
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;

private:
    struct Decoded {
        QImage shown;      // at (about) the size it is shown at
        QImage full;       // the whole picture, or null when `shown` is already all of it
        QSize size;        // upright size
        QByteArray bytes;  // kept only for an animation
        bool animated = false;
        QString error;
    };
    static Decoded decode(const QString &path, QSize box, const std::atomic_bool &stop, bool alsoFull);
    void start();
    void accept(const Decoded &d, bool partial);
    qreal fitZoom() const;
    void setZoom(qreal z, QPointF anchorItem);
    void clampCenter();
    QSize box() const;

    QString m_source;
    QString m_status;
    QString m_error;
    QSize m_size;
    QImage m_shown, m_full;
    qreal m_zoom = 1;
    bool m_fitMode = true;
    QPointF m_center; // the picture point (in its own pixels) at the item's middle
    int m_gen = 0;
    std::shared_ptr<std::atomic_bool> m_stop;
    QMovie *m_movie = nullptr;
    QBuffer *m_movieBuf = nullptr;
    QByteArray m_movieBytes;
    // the decoded neighbour
    QString m_aheadPath;
    Decoded m_ahead;
    std::shared_ptr<std::atomic_bool> m_aheadStop;
};
