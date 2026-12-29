#pragma once

#include <QImage>
#include <QPainter>
#include <QQuickWindow>
#include <QSGRenderNode>
#include <QSGRendererInterface>

// A picture drawn straight into the window's painter (the viewer draws without the graphics card, as Nakazora Files does):
// no texture copy per frame. The image is shared with the item that set it (QImage copies on write), so the item must
// render a new frame into a new or unshared QImage while this one may still be drawn.
class ImageNode : public QSGRenderNode
{
public:
    explicit ImageNode(QQuickWindow *w) : m_window(w) {}
    QImage image;
    QRectF target; // where in the item
    QRectF source; // which part of the image
    QSizeF size;   // the item
    bool smooth = true;

    void render(const RenderState *state) override
    {
        auto *p = static_cast<QPainter *>(m_window->rendererInterface()->getResource(m_window, QSGRendererInterface::PainterResource));
        if (!p || image.isNull())
            return;
        p->save();
        if (const QRegion *clip = state->clipRegion(); clip && !clip->isEmpty())
            p->setClipRegion(*clip);
        p->setTransform(matrix()->toTransform());
        p->setClipRect(QRectF(QPointF(0, 0), size), Qt::IntersectClip);
        p->setOpacity(inheritedOpacity());
        p->setRenderHint(QPainter::SmoothPixmapTransform, smooth);
        p->drawImage(target, image, source);
        p->restore();
    }
    StateFlags changedStates() const override { return {}; }
    RenderingFlags flags() const override { return BoundedRectRendering; }
    QRectF rect() const override { return QRectF(QPointF(0, 0), size); }

private:
    QQuickWindow *m_window;
};
