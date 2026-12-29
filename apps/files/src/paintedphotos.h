#pragma once

#include "paintedview.h"

#include <QThreadPool>
#include <cmath>

// The photos view: pictures and videos in rows at their real shapes (every full row exactly as wide as the view,
// nothing cut off), under a line per month while the folder is sorted by date; folders and other files follow as
// small tiles. The shapes are read from the files' headers on a thread of its own.
class PaintedPhotos : public PaintedView
{
    Q_OBJECT
    // the zoom (the window's icon size): rows are about 1.6 times as tall
    Q_PROPERTY(int iconSize READ iconSize WRITE setIconSize NOTIFY iconSizeChanged)
    Q_PROPERTY(qreal rowHeight READ rowHeight NOTIFY iconSizeChanged)

public:
    explicit PaintedPhotos(QQuickItem *parent = nullptr);
    ~PaintedPhotos() override;

    int iconSize() const { return m_icon; }
    void setIconSize(int px);
    qreal rowHeight() const { return std::round(m_icon * 1.6); }

    int rowAt(qreal x, qreal y) const override;
    QList<int> rowsInRect(const QRectF &rect) const override;
    QRectF rowRect(int row) const override;
    bool nameIsCut(int row) override;
    // the row this many lines further down (up when negative), the one nearest below/above; `page`: running out of
    // lines ends on the last (first) item
    Q_INVOKABLE int rowBeside(int row, int lines, bool page) const;
    // the row `step` places on in the order the view shows them (-1 or past the end: the first / last)
    Q_INVOKABLE int rowNext(int row, int step) const;
    // the rows from `a` to `b` as shown (what Shift+click selects)
    Q_INVOKABLE QList<int> rowsFromTo(int a, int b) const;

    // Lays out pictures of these shapes (width / height) in rows `width` wide, about `height` tall, `gap` apart:
    // a full row is stretched to the width exactly, the last row keeps `height`, a picture wider than the width
    // (a panorama) gets a row of its own, above the row still being filled. The rectangles start at 0,0; `lines` gets
    // the items of each row, top to bottom.
    static QList<QRectF> justify(const QList<qreal> &aspects, qreal width, qreal height, qreal gap, QList<QList<int>> *lines = nullptr);

Q_SIGNALS:
    void iconSizeChanged();

protected:
    std::unique_ptr<Frame> buildFrame() override;
    bool ownSections(QList<Section> &out) const override;
    qreal bodyHeight(int) const override { return 0; }
    void rowsBetween(const Section &s, qreal from, qreal to, int &first, int &last) const override;
    int sectionOfRow(int row) const override;
    void forget(int first, int last) override;
    void afterFrame() override;

private:
    struct Line {
        qreal top = 0, bottom = 0;
        int section = 0;
        QList<int> rows; // left to right
    };
    enum Kind { Picture, Video, Other };
    int lineAtY(qreal y) const; // the first line whose bottom is below y (lines.size(): none)
    void readShapes();
    void takeShapes(const QHash<QString, float> &shapes);
    static QString shapeKey(const QUrl &url, qint64 mtime) { return url.toString() + QLatin1Char('|') + QString::number(mtime); }

    // the layout, made with the sections (on whichever thread asks for them first, the other one being held)
    mutable QList<QRectF> m_rects;   // by row, in content coordinates
    mutable QList<qint8> m_kind;     // by row
    mutable QList<int> m_lineOf;     // by row
    mutable QList<Line> m_lines;
    mutable QList<int> m_order;      // the rows in the order shown
    mutable QList<int> m_orderPos;   // by row: where it is in m_order
    mutable QList<QPair<QString, QString>> m_missing; // pictures whose shape is not known: key, path

    QHash<QString, float> m_shapes;  // shapeKey -> width / height (0: unreadable)
    QSet<QString> m_asked;
    QHash<int, QStaticText> m_names; // tile names
    QThreadPool m_pool;
    std::atomic_bool m_stop = false;
    int m_icon = 96;
};
