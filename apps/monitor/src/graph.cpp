#include "graph.h"

#include <QPainter>
#include <QPainterPath>
#include <cmath>

LineGraph::LineGraph(QQuickItem *parent)
    : QQuickPaintedItem(parent)
{
    setAntialiasing(true);
}

void LineGraph::setValues(const QList<qreal> &v)
{
    m_values = v;
    recomputeScale();
    update();
}

void LineGraph::setValues2(const QList<qreal> &v)
{
    m_values2 = v;
    recomputeScale();
    update();
}

void LineGraph::setPoints(int n)
{
    if (n == m_points || n < 2)
        return;
    m_points = n;
    recomputeScale();
    update();
    emit changed();
}

void LineGraph::setMaxValue(qreal m)
{
    if (qFuzzyCompare(m, m_max))
        return;
    m_max = m;
    recomputeScale();
    update();
    emit changed();
}

void LineGraph::setColor(const QColor &c)
{
    if (c == m_color)
        return;
    m_color = c;
    update();
    emit changed();
}

void LineGraph::setGridColor(const QColor &c)
{
    if (c == m_gridColor)
        return;
    m_gridColor = c;
    update();
    emit changed();
}

void LineGraph::setGrid(bool g)
{
    if (g == m_grid)
        return;
    m_grid = g;
    update();
    emit changed();
}

void LineGraph::setFill(bool f)
{
    if (f == m_fill)
        return;
    m_fill = f;
    update();
    emit changed();
}

void LineGraph::setFillOpacity(qreal o)
{
    if (qFuzzyCompare(o, m_fillOpacity))
        return;
    m_fillOpacity = o;
    update();
    emit changed();
}

void LineGraph::recomputeScale()
{
    qreal top = m_max;
    if (m_max <= 0) {
        // auto scale over the visible part, rounded up to 1, 2 or 5 times a power of ten (Task Manager's network graph does this)
        qreal hi = 0;
        auto scan = [&](const QList<qreal> &v) {
            for (qsizetype i = qMax<qsizetype>(0, v.size() - m_points); i < v.size(); ++i)
                hi = qMax(hi, v[i]);
        };
        scan(m_values);
        scan(m_values2);
        if (hi <= 0)
            hi = 1;
        const qreal p = std::pow(10.0, std::floor(std::log10(hi)));
        const qreal m = hi / p;
        top = (m <= 1 ? 1 : m <= 2 ? 2 : m <= 5 ? 5 : 10) * p;
    }
    if (!qFuzzyCompare(top, m_scaleMax)) {
        m_scaleMax = top;
        emit scaleChanged();
    }
}

void LineGraph::paint(QPainter *p)
{
    const QRectF r(0.5, 0.5, width() - 1, height() - 1);
    if (r.width() < 2 || r.height() < 2)
        return;
    QColor border = m_color;
    p->setRenderHint(QPainter::Antialiasing, false);
    if (m_grid) {
        QColor g = m_gridColor.isValid() ? m_gridColor : m_color;
        if (!m_gridColor.isValid())
            g.setAlphaF(0.18);
        p->setPen(QPen(g, 1));
        const int cols = 10, rows = 10;
        for (int i = 1; i < cols; ++i) {
            const qreal x = std::round(r.left() + r.width() * i / cols) + 0.5;
            p->drawLine(QPointF(x, r.top()), QPointF(x, r.bottom()));
        }
        for (int i = 1; i < rows; ++i) {
            const qreal y = std::round(r.top() + r.height() * i / rows) + 0.5;
            p->drawLine(QPointF(r.left(), y), QPointF(r.right(), y));
        }
    }
    p->setRenderHint(QPainter::Antialiasing, true);
    const qreal top = m_scaleMax > 0 ? m_scaleMax : 1;
    auto pathOf = [&](const QList<qreal> &v, bool closed) {
        QPainterPath path;
        const qsizetype n = v.size();
        const qsizetype first = qMax<qsizetype>(0, n - m_points);
        const qreal step = r.width() / (m_points - 1);
        bool started = false;
        qreal firstX = r.right();
        for (qsizetype i = first; i < n; ++i) {
            // newest point at the right edge, older ones to the left
            const qreal x = r.right() - (n - 1 - i) * step;
            const qreal y = r.bottom() - qBound<qreal>(0, v[i] / top, 1) * r.height();
            if (!started) {
                firstX = x;
                if (closed)
                    path.moveTo(x, r.bottom()), path.lineTo(x, y);
                else
                    path.moveTo(x, y);
                started = true;
            } else {
                path.lineTo(x, y);
            }
        }
        if (closed && started) {
            path.lineTo(r.right(), r.bottom());
            path.lineTo(firstX, r.bottom());
            path.closeSubpath();
        }
        return path;
    };
    if (m_fill && m_values.size() > 1) {
        QColor f = m_color;
        f.setAlphaF(m_fillOpacity);
        p->fillPath(pathOf(m_values, true), f);
    }
    if (m_values.size() > 1) {
        p->setPen(QPen(m_color, 1.2));
        p->drawPath(pathOf(m_values, false));
    }
    if (m_values2.size() > 1) {
        QPen dash(m_color, 1.2, Qt::DashLine);
        p->setPen(dash);
        p->drawPath(pathOf(m_values2, false));
    }
    p->setRenderHint(QPainter::Antialiasing, false);
    p->setPen(QPen(border, 1));
    p->drawRect(r);
}
