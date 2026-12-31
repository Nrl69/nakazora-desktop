#include "paintedlist.h"

#include "clockstyle.h"

#include <QDateTime>
#include <QFontMetricsF>
#include <QLocale>
#include <QPainter>
#include <cmath>

using namespace Paint;

namespace {
// where things sit in a row (as the header in FileList.qml)
constexpr qreal kLeft = 12, kGlyphX = kLeft + 8, kGlyph = 24, kNameX = kLeft + 40, kNamePad = 48, kCellLeft = 10, kCellRight = 8;

struct Row {
    QRectF rect;
    Back back = NoBack;
    bool ring = false, drop = false, selected = false, link = false;
    qreal opacity = 1;
    QImage picture;
    QPointF pictureAt;
    QStaticText name;
    QList<QStaticText> cells;
    QList<QColor> tags;
    qreal tagsX = 0;
};

class ListFrame : public PaintedView::Frame
{
public:
    QList<Row> rows;
    QList<Head> heads;
    QList<qreal> cellX;         // per column: where its text starts, or (right-aligned) ends
    QList<bool> cellRight;
    QFont nameFont, cellFont;
    qreal nameBase = 0, cellBase = 0; // text top inside a row

    void draw(QPainter *p) const override
    {
        const qreal base = p->opacity();
        drawHeads(p, heads);
        for (const Row &r : rows) {
            drawBack(p, r.rect.adjusted(6, 1, -6, -1), 7, r.back, r.ring, r.drop);
            p->setOpacity(base * r.opacity);
            const qreal y = r.rect.y();
            if (!r.picture.isNull())
                p->drawImage(r.pictureAt, r.picture);
            if (r.link)
                drawLink(p, QPointF(kGlyphX - 2, y + r.rect.height() - 3), 11);
            if (!r.name.text().isEmpty()) {
                p->setFont(nameFont);
                p->setPen(kText);
                p->drawStaticText(QPointF(kNameX, y + nameBase), r.name);
            }
            drawTags(p, QPointF(r.tagsX, y + r.rect.height() / 2), r.tags);
            p->setFont(cellFont);
            p->setPen(r.selected ? kTextOnSelection : kTextDim);
            for (int i = 0; i < r.cells.size(); ++i) {
                const QStaticText &t = r.cells.at(i);
                if (!t.text().isEmpty())
                    p->drawStaticText(QPointF(std::round(cellRight.at(i) ? cellX.at(i) - t.size().width() : cellX.at(i)), y + cellBase), t);
            }
            p->setOpacity(base);
        }
    }
};
}

PaintedList::PaintedList(QQuickItem *parent)
    : PaintedView(parent)
{
    connect(ClockStyle::instance(), &ClockStyle::changed, this, [this] {
        forget(-1, -1);
        update();
    });
}

void PaintedList::setColumns(const QVariantList &columns)
{
    if (columns == m_columnsIn)
        return;
    m_columnsIn = columns;
    static const QHash<QString, Key> keys = {{QStringLiteral("modified"), Modified}, {QStringLiteral("type"), Type}, {QStringLiteral("size"), Size},
                                             {QStringLiteral("length"), Length}, {QStringLiteral("origin"), Origin}, {QStringLiteral("deleted"), Deleted}};
    m_columns.clear();
    for (const QVariant &c : columns) {
        const QVariantList parts = c.toList();
        if (parts.size() >= 3)
            m_columns.append({keys.value(parts.at(0).toString(), Unknown), parts.at(2).toInt()});
    }
    forget(-1, -1);
    Q_EMIT columnsChanged();
}

void PaintedList::setNameWidth(qreal w)
{
    if (w == m_nameW)
        return;
    m_nameW = w;
    forget(-1, -1);
    Q_EMIT nameWidthChanged();
}

void PaintedList::forget(int first, int last)
{
    if (first < 0)
        m_texts.clear();
    else
        for (int row = first; row <= last; ++row)
            m_texts.remove(row);
    PaintedView::forget(first, last);
}

void PaintedList::rowsBetween(const Section &, qreal from, qreal to, int &first, int &last) const
{
    first = qMax(0, int(std::floor(from / kRowH)));
    last = int(std::floor(to / kRowH));
}

QRectF PaintedList::rowRect(int row) const
{
    const int si = sectionOfRow(row);
    if (si < 0)
        return {};
    const Section &s = sections().at(si);
    return QRectF(0, s.top + s.head + (row - s.first) * qreal(kRowH), width(), kRowH);
}

int PaintedList::rowAt(qreal, qreal y) const
{
    const int si = sectionAtY(y);
    if (si < 0)
        return -1;
    const Section &s = sections().at(si);
    const int i = int(std::floor((y - s.top - s.head) / kRowH));
    return i >= 0 && i < s.count ? s.first + i : -1;
}

QList<int> PaintedList::rowsInRect(const QRectF &rc) const
{
    QList<int> out;
    const QList<Section> &all = sections();
    for (int si = qMax(0, sectionAtY(rc.top())); si < all.size() && all.at(si).top <= rc.bottom(); ++si) {
        const Section &s = all.at(si);
        const qreal body = s.top + s.head;
        const int r0 = qMax(0, int(std::floor((rc.top() - body) / kRowH))), r1 = qMin(s.count - 1, int(std::floor((rc.bottom() - body) / kRowH)));
        for (int r = r0; r <= r1; ++r)
            out.append(s.first + r);
    }
    return out;
}

bool PaintedList::nameIsCut(int row)
{
    if (row < 0 || row >= count())
        return false;
    return QFontMetrics(textFont(13)).horizontalAdvance(item(row).name) > m_nameW - kNamePad;
}

// the icon and the name as far as it is written; the empty rest of a row starts a selection rectangle instead
bool PaintedList::onContent(qreal x, qreal y) const
{
    const int row = rowAt(x, y);
    if (row < 0)
        return false;
    const auto it = m_texts.constFind(row);
    const qreal nameW = it != m_texts.constEnd() ? it->nameWidth : m_nameW - kNamePad;
    return x < kNameX + qMin(nameW, m_nameW - kNamePad);
}

QString PaintedList::cellText(Key key, const Item &d) const
{
    switch (key) {
    case Modified: return d.mtime > 0 ? QDateTime::fromMSecsSinceEpoch(d.mtime).toString(ClockStyle::instance()->dateTime()) : QString();
    case Type: return d.type;
    case Size: return d.size < 0 ? QString() : QLocale().formattedDataSize(d.size, 1, QLocale::DataSizeTraditionalFormat);
    case Length: return d.length >= 0 ? duration(d.length) : QString();
    case Origin: return d.origin;
    case Deleted: {
        const QDateTime when = QDateTime::fromString(d.deleted, Qt::ISODate);
        return when.isValid() ? when.toString(ClockStyle::instance()->dateTime()) : d.deleted;
    }
    case Unknown: break;
    }
    return {};
}

const PaintedList::Texts &PaintedList::textsFor(int row)
{
    if (auto it = m_texts.constFind(row); it != m_texts.constEnd())
        return *it;
    const Item &d = item(row);
    const QFont nameFont = textFont(13), cellFont = textFont(12);
    const QFontMetricsF nameMetrics(nameFont), cellMetrics(cellFont);
    Texts t;
    t.name = staticText(nameMetrics.elidedText(d.name, Qt::ElideRight, m_nameW - kNamePad), nameFont);
    t.nameWidth = t.name.size().width();
    t.cells.reserve(m_columns.size());
    for (const Column &c : std::as_const(m_columns))
        t.cells.append(staticText(cellMetrics.elidedText(cellText(c.key, d), Qt::ElideRight, c.width - kCellLeft - kCellRight), cellFont));
    return *m_texts.insert(row, t);
}

std::unique_ptr<PaintedView::Frame> PaintedList::buildFrame()
{
    auto frame = std::make_unique<ListFrame>();
    frame->nameFont = textFont(13);
    frame->cellFont = textFont(12);
    frame->nameBase = std::round((kRowH - QFontMetricsF(frame->nameFont).height()) / 2);
    frame->cellBase = std::round((kRowH - QFontMetricsF(frame->cellFont).height()) / 2);
    qreal x = kLeft + m_nameW;
    for (const Column &c : std::as_const(m_columns)) {
        const bool right = c.key == Size || c.key == Length;
        frame->cellRight.append(right);
        frame->cellX.append(right ? x + c.width - kCellRight : x + kCellLeft);
        x += c.width;
    }

    const qreal y0 = contentY();
    int first = 0, last = -1;
    inView(first, last, frame->heads);
    frame->rows.reserve(qMax(0, last - first + 1));
    const QSize thumbBox{int(kGlyph), int(kGlyph)};
    for (int row = first; row <= last; ++row) {
        const Item &d = item(row);
        const Texts &texts = textsFor(row);
        Row r;
        r.rect = rowRect(row).translated(0, -y0);
        r.selected = d.selected;
        r.back = d.selected ? Selected : (row == hoverRow() ? Hover : NoBack);
        r.ring = !d.selected && row == currentRow() && focused();
        r.drop = row == dropRow();
        r.opacity = d.cut ? 0.4 : (d.hidden ? 0.55 : 1);
        r.link = d.link;
        if (d.isDir) {
            const QSizeF size(kGlyph, std::round(kGlyph * 0.78));
            const qreal margin = Art::folderMargin(size.width());
            r.picture = folder(size);
            r.pictureAt = QPointF(kGlyphX - margin, std::round(r.rect.y() + (kRowH - size.height()) / 2) - margin);
        } else {
            // pictures show themselves; everything else its kind's icon
            const QImage *thumb = d.thumbable && d.iconName.startsWith(QLatin1String("image")) ? thumbs().get({d.url, d.mtime, thumbBox, true}) : nullptr;
            r.picture = thumb ? *thumb : icon(d, 24);
            const QSizeF size = r.picture.deviceIndependentSize();
            r.pictureAt = QPointF(std::round(kGlyphX + (kGlyph - size.width()) / 2), std::round(r.rect.y() + (kRowH - size.height()) / 2));
        }
        if (row != renameRow())
            r.name = texts.name;
        r.cells = texts.cells;
        if (!d.tags.isEmpty()) {
            // after the name; a name cut short leaves them at the column's end
            r.tags = d.tags;
            r.tagsX = std::round(kNameX + qMin(texts.nameWidth + 8, m_nameW - kNamePad + 4));
        }
        frame->rows.append(std::move(r));
    }
    return frame;
}
