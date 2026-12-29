#pragma once

// The line/area graph of the Performance page, drawn with QPainter (no Qt Charts). One or two series; the second is
// drawn as a dashed line (Task Manager does that for disk writes and network sends).

#include <QColor>
#include <QQuickPaintedItem>

class LineGraph : public QQuickPaintedItem
{
    Q_OBJECT
    Q_PROPERTY(QList<qreal> values READ values WRITE setValues NOTIFY changed)
    Q_PROPERTY(QList<qreal> values2 READ values2 WRITE setValues2 NOTIFY changed)
    Q_PROPERTY(int points READ points WRITE setPoints NOTIFY changed)
    Q_PROPERTY(qreal maxValue READ maxValue WRITE setMaxValue NOTIFY changed)        // 0 = scale to the data
    Q_PROPERTY(qreal scaleMax READ scaleMax NOTIFY scaleChanged)                      // the top of the scale actually used
    Q_PROPERTY(QColor color READ color WRITE setColor NOTIFY changed)
    Q_PROPERTY(QColor gridColor READ gridColor WRITE setGridColor NOTIFY changed)
    Q_PROPERTY(bool grid READ grid WRITE setGrid NOTIFY changed)
    Q_PROPERTY(bool fill READ fill WRITE setFill NOTIFY changed)
    Q_PROPERTY(qreal fillOpacity READ fillOpacity WRITE setFillOpacity NOTIFY changed)

public:
    explicit LineGraph(QQuickItem *parent = nullptr);
    void paint(QPainter *p) override;

    QList<qreal> values() const { return m_values; }
    void setValues(const QList<qreal> &v);
    QList<qreal> values2() const { return m_values2; }
    void setValues2(const QList<qreal> &v);
    int points() const { return m_points; }
    void setPoints(int n);
    qreal maxValue() const { return m_max; }
    void setMaxValue(qreal m);
    qreal scaleMax() const { return m_scaleMax; }
    QColor color() const { return m_color; }
    void setColor(const QColor &c);
    QColor gridColor() const { return m_gridColor; }
    void setGridColor(const QColor &c);
    bool grid() const { return m_grid; }
    void setGrid(bool g);
    bool fill() const { return m_fill; }
    void setFill(bool f);
    qreal fillOpacity() const { return m_fillOpacity; }
    void setFillOpacity(qreal o);

signals:
    void changed();
    void scaleChanged();

private:
    void recomputeScale();
    QList<qreal> m_values, m_values2;
    int m_points = 60;
    qreal m_max = 100, m_scaleMax = 100;
    QColor m_color = QColor(0x4c, 0xc2, 0xff), m_gridColor;
    bool m_grid = true, m_fill = true;
    qreal m_fillOpacity = 0.18;
};
