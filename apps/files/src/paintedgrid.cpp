#include "paintedgrid.h"

#include "thumbs.h"

#include <QFontMetrics>
#include <QPainter>
#include <QTextLayout>
#include <cmath>

using namespace Paint;

namespace {
struct Tile {
    QRectF cell;
    Back back = NoBack;
    bool ring = false, drop = false;
    qreal opacity = 1;          // of the art: a cut or hidden item is faded
    // the art is one of: a thumbnail, a folder (with cards), a theme icon
    QImage picture;
    QPointF pictureAt;
    qreal pictureOpacity = 1;
    bool outlined = false;
    bool link = false;
    QPointF linkAt;
    QStaticText badge;          // a video's or song's length, on its thumbnail
    QStaticText name[2], origin;
    QPointF nameAt[2], originAt;
    QList<QColor> tags;
    QPointF tagsAt;
    int nameLines = 0;
    QColor nameColor;
};

class GridFrame : public PaintedView::Frame
{
public:
    QList<Tile> tiles;
    QList<Head> heads;
    QFont nameFont, smallFont, badgeFont;

    void draw(QPainter *p) const override
    {
        drawHeads(p, heads);
        for (const Tile &t : tiles) {
            drawBack(p, t.cell.adjusted(3, 3, -3, -3), 9, t.back, t.ring, t.drop);
            const qreal base = p->opacity();
            p->setOpacity(base * t.opacity);
            if (!t.picture.isNull()) {
                p->setOpacity(base * t.opacity * t.pictureOpacity);
                p->drawImage(t.pictureAt, t.picture);
                p->setOpacity(base * t.opacity);
                if (t.outlined) {
                    p->setPen(kThumbEdge);
                    p->setBrush(Qt::NoBrush);
                    p->drawRect(QRectF(t.pictureAt.x() - 0.5, t.pictureAt.y() - 0.5, t.picture.width() + 1, t.picture.height() + 1));
                }
                if (!t.badge.text().isEmpty()) {
                    const QSizeF ts = t.badge.size();
                    const QRectF box(t.pictureAt.x() + t.picture.width() - ts.width() - 14, t.pictureAt.y() + t.picture.height() - 22, ts.width() + 10, 18);
                    p->setRenderHint(QPainter::Antialiasing, true);
                    p->setPen(Qt::NoPen);
                    p->setBrush(kBadge);
                    p->drawRoundedRect(box, 4, 4);
                    p->setRenderHint(QPainter::Antialiasing, false);
                    p->setFont(badgeFont);
                    p->setPen(Qt::white);
                    p->drawStaticText(QPointF(box.x() + 5, std::round(box.y() + (18 - ts.height()) / 2)), t.badge);
                }
            }
            if (t.link)
                drawLink(p, t.linkAt);
            p->setOpacity(base);
            drawTags(p, t.tagsAt, t.tags, 10);
            if (t.nameLines > 0) {
                p->setFont(nameFont);
                p->setPen(t.nameColor);
                for (int i = 0; i < t.nameLines; ++i)
                    p->drawStaticText(t.nameAt[i], t.name[i]);
            }
            if (!t.origin.text().isEmpty()) {
                p->setFont(smallFont);
                p->setPen(kTextFaint);
                p->drawStaticText(t.originAt, t.origin);
            }
        }
    }

};
}

PaintedGrid::PaintedGrid(QQuickItem *parent)
    : PaintedView(parent)
{
    m_clock.start();
    m_fadeTick.setSingleShot(true);
    m_fadeTick.setInterval(16);
    connect(&m_fadeTick, &QTimer::timeout, this, [this] { update(); });
}

void PaintedGrid::setIconSize(int px)
{
    if (px == m_icon)
        return;
    m_icon = px;
    forget(-1, -1);
    Q_EMIT iconSizeChanged();
}

QObject *PaintedGrid::previews() const { return m_previews; }

void PaintedGrid::setPreviews(QObject *p)
{
    auto *previews = qobject_cast<FolderPreviews *>(p);
    if (previews == m_previews)
        return;
    if (m_previews)
        m_previews->disconnect(this);
    m_previews = previews;
    if (m_previews)
        connect(m_previews, &FolderPreviews::ready, this, [this] { update(); });
    Q_EMIT previewsChanged();
}

void PaintedGrid::forget(int first, int last)
{
    if (first < 0) {
        m_names.clear();
        m_waiting.clear();
        m_arrived.clear();
    } else
        for (int row = first; row <= last; ++row)
            m_names.remove(row);
    PaintedView::forget(first, last);
}

qreal PaintedGrid::bodyHeight(int rows) const
{
    return std::ceil(rows / qreal(columns())) * cellH();
}

void PaintedGrid::rowsBetween(const Section &, qreal from, qreal to, int &first, int &last) const
{
    const qreal ch = cellH();
    const int nc = columns();
    first = qMax(0, int(std::floor(from / ch))) * nc;
    last = (int(std::floor(to / ch)) + 1) * nc - 1;
}

QRectF PaintedGrid::rowRect(int row) const
{
    const int si = sectionOfRow(row);
    if (si < 0)
        return {};
    const Section &s = sections().at(si);
    const int nc = columns(), i = row - s.first;
    return QRectF((i % nc) * cellW(), s.top + s.head + (i / nc) * cellH(), cellW(), cellH());
}

int PaintedGrid::rowAt(qreal x, qreal y) const
{
    const int si = sectionAtY(y);
    if (si < 0)
        return -1;
    const Section &s = sections().at(si);
    const qreal cw = cellW(), ch = cellH(), by = y - s.top - s.head;
    const int c = int(std::floor(x / cw)), r = int(std::floor(by / ch));
    if (c < 0 || c >= columns() || r < 0)
        return -1;
    const int i = r * columns() + c;
    if (i >= s.count)
        return -1;
    // the gaps between the tiles belong to nobody
    const qreal lx = x - c * cw, ly = by - r * ch;
    return lx > 6 && lx < cw - 6 && ly > 4 && ly < ch - 4 ? s.first + i : -1;
}

QList<int> PaintedGrid::rowsInRect(const QRectF &rc) const
{
    QList<int> out;
    const qreal cw = cellW(), ch = cellH();
    const int nc = columns();
    const int c0 = qMax(0, int(std::floor(rc.left() / cw))), c1 = qMin(nc - 1, int(std::floor(rc.right() / cw)));
    const QList<Section> &all = sections();
    for (int si = qMax(0, sectionAtY(rc.top())); si < all.size() && all.at(si).top <= rc.bottom(); ++si) {
        const Section &s = all.at(si);
        const qreal body = s.top + s.head;
        const int r0 = qMax(0, int(std::floor((rc.top() - body) / ch))), r1 = int(std::floor((rc.bottom() - body) / ch));
        for (int r = r0; r <= r1; ++r) {
            for (int c = c0; c <= c1; ++c) {
                const int i = r * nc + c;
                if (i < s.count && rc.intersects(QRectF(c * cw + 8, body + r * ch + 4, cw - 16, ch - 8)))
                    out.append(s.first + i);
            }
            if (r * nc >= s.count)
                break;
        }
    }
    return out;
}

// one line of tiles up or down, staying in the column; the row itself when there is no such line
int PaintedGrid::lineStep(int row, bool down) const
{
    const QList<Section> &all = sections();
    const int si = sectionOfRow(row);
    if (si < 0)
        return row;
    const Section &s = all.at(si);
    const int nc = columns(), i = row - s.first, col = i % nc;
    if (down) {
        if (i + nc < s.count)
            return row + nc;
        if ((s.count - 1) / nc > i / nc)
            return s.first + s.count - 1; // a shorter last line: its last tile
        for (int n = si + 1; n < all.size(); ++n)
            if (all.at(n).count > 0)
                return all.at(n).first + qMin(col, all.at(n).count - 1);
        return row;
    }
    if (i >= nc)
        return row - nc;
    for (int n = si - 1; n >= 0; --n) {
        const Section &t = all.at(n);
        if (t.count > 0)
            return t.first + qMin(((t.count - 1) / nc) * nc + col, t.count - 1);
    }
    return row;
}

int PaintedGrid::rowBeside(int row, int lines, bool page) const
{
    const int n = count();
    if (row < 0 || row >= n)
        return row;
    const bool down = lines > 0;
    for (int i = qAbs(lines); i > 0; --i) {
        const int next = lineStep(row, down);
        if (next == row)
            return page ? (down ? n - 1 : 0) : row;
        row = next;
    }
    return row;
}

// two lines of the tile's text width hold the name, or it is cut (close enough: the lines break between letters)
bool PaintedGrid::nameIsCut(int row)
{
    if (row < 0 || row >= count() || m_textW <= 0)
        return false;
    return QFontMetrics(textFont(12)).horizontalAdvance(item(row).name) > 2 * m_textW - 8;
}

// up to two lines, broken anywhere; the second ends in "…" when the name is longer
const PaintedGrid::Name &PaintedGrid::nameFor(int row, int width)
{
    if (auto it = m_names.constFind(row); it != m_names.constEnd())
        return *it;
    const QFont font = textFont(12);
    const QString name = item(row).name;
    QTextLayout layout(name, font);
    QTextOption opt;
    opt.setWrapMode(QTextOption::WrapAnywhere);
    layout.setTextOption(opt);
    layout.beginLayout();
    QTextLine line = layout.createLine();
    int firstLen = name.size();
    if (line.isValid()) {
        line.setLineWidth(width);
        firstLen = line.textLength();
    }
    layout.endLayout();
    Name n;
    n.lines[0] = staticText(name.left(firstLen).trimmed(), font);
    n.count = 1;
    if (firstLen < name.size()) {
        n.lines[1] = staticText(QFontMetrics(font).elidedText(name.mid(firstLen), Qt::ElideRight, width), font);
        n.count = 2;
    }
    return *m_names.insert(row, n);
}

void PaintedGrid::afterFrame()
{
    PaintedView::afterFrame();
    // folders not looked into yet are scanned; cached() also looks again at one that may have changed
    if (m_previews)
        for (const QUrl &dir : std::as_const(m_foldersShown))
            if (!m_previews->cached(dir).isValid())
                m_previews->request(dir);
    if (!m_arrived.isEmpty())
        m_fadeTick.start();
}

std::unique_ptr<PaintedView::Frame> PaintedGrid::buildFrame()
{
    m_foldersShown.clear();
    auto frame = std::make_unique<GridFrame>();
    frame->nameFont = textFont(12);
    frame->smallFont = textFont(10);
    frame->badgeFont = textFont(11);
    const qreal cw = cellW(), ch = cellH(), ah = artH(), y0 = contentY();
    int first = 0, last = -1;
    inView(first, last, frame->heads);
    const int textW = int(cw) - 12;
    const QFontMetrics nameMetrics(frame->nameFont), smallMetrics(frame->smallFont);
    const int lineH = qRound(nameMetrics.height() * 1.05);
    const QSize thumbBox(m_icon, qRound(ah));
    frame->tiles.reserve(qMax(0, last - first + 1));
    const qint64 now = m_clock.elapsed();

    for (int row = first; row <= last; ++row) {
        const Item &d = item(row);
        const QRectF place = rowRect(row);
        const qreal x = place.x(), y = place.y() - y0;
        Tile t;
        t.cell = QRectF(x, y, cw, ch);
        t.back = d.selected ? Selected : (row == hoverRow() ? Hover : NoBack);
        t.ring = !d.selected && row == currentRow() && focused();
        t.drop = row == dropRow();
        t.opacity = d.cut ? 0.38 : (d.hidden ? 0.5 : 1);
        const QRectF art(x + (cw - m_icon) / 2, y + 10, m_icon, ah);

        if (d.isDir) {
            const QVariant known = m_previews ? m_previews->peek(d.url) : QVariant(QVariantList());
            m_foldersShown.append(d.url);
            const QVariantList urls = known.toList();
            const int cards = qMin(3, int(urls.size()));
            // one card sits in the middle, two fan out, three fan out with the middle one in front (drawn last)
            static const qreal turn[4][3] = {{}, {0}, {-6, 5}, {-7, 7, 0}};
            static const QPointF middle[4][3] = {{}, {{0.5, 0.3}}, {{0.35, 0.32}, {0.64, 0.3}}, {{0.32, 0.34}, {0.68, 0.34}, {0.5, 0.285}}};
            const qreal w = art.width(), h = art.height();
            const QSize card(qRound(w * (cards == 1 ? 0.72 : 0.58)), qRound(w * (cards == 1 ? 0.47 : 0.42)));
            QList<Paint::Card> inside;
            for (int i = 0; i < cards; ++i) {
                Paint::Card c;
                c.rect = QRectF(std::round(w * middle[cards][i].x() - card.width() / 2.0), std::round(h * middle[cards][i].y() - card.height() / 2.0), card.width(), card.height());
                c.rotation = turn[cards][i];
                if (const QImage *img = thumbs().get({urls.at(i).toUrl(), 0, card, true}))
                    c.image = *img;
                inside.append(c);
            }
            t.picture = folder(art.size(), inside);
            const qreal margin = Art::folderMargin(w);
            t.pictureAt = QPointF(std::round(art.x() - margin), std::round(art.y() - margin));
        } else {
            const QImage *thumb = d.thumbable ? thumbs().get({d.url, d.mtime, thumbBox, false}) : nullptr;
            if (thumb) {
                t.picture = *thumb;
                t.outlined = true;
                if (d.length >= 0)
                    t.badge = staticText(duration(d.length), frame->badgeFont);
                // it fades in when the tile was first shown without it
                if (m_waiting.remove(row) && m_fadeMs > 0)
                    m_arrived.insert(row, now);
                if (const auto since = m_arrived.constFind(row); since != m_arrived.constEnd()) {
                    if (now - *since < m_fadeMs)
                        t.pictureOpacity = qreal(now - *since) / m_fadeMs;
                    else
                        m_arrived.erase(since);
                }
            } else {
                t.picture = icon(d, qRound(ah));
                if (d.thumbable && !thumbs().hasNone({d.url, d.mtime, thumbBox, false})) {
                    t.pictureOpacity = 0.55; // its picture is still on the way
                    m_waiting.insert(row);
                }
            }
            const QSizeF size = t.picture.deviceIndependentSize();
            t.pictureAt = QPointF(std::round(art.center().x() - size.width() / 2), std::round(art.center().y() - size.height() / 2));
        }

        if (d.link) {
            t.link = true;
            const QSizeF size = t.picture.deviceIndependentSize();
            t.linkAt = d.isDir ? art.bottomLeft() : t.pictureAt + (t.outlined ? QRectF(QPointF(0, 0), size) : Art::sheetRect(size.width())).bottomLeft();
        }
        m_textW = textW;
        if (!d.tags.isEmpty()) {
            // in the tile's top left corner, clear of the art's middle
            t.tags = d.tags;
            t.tagsAt = QPointF(x + 10, y + 13);
        }

        const qreal nameY = y + 10 + ah + 6;
        if (row != renameRow()) {
            const Name &name = nameFor(row, textW);
            t.nameLines = name.count;
            t.nameColor = d.hidden || d.cut ? kTextDim : kText;
            for (int i = 0; i < name.count; ++i) {
                t.name[i] = name.lines[i];
                t.nameAt[i] = QPointF(std::round(x + (cw - name.lines[i].size().width()) / 2), std::round(nameY + i * lineH));
            }
            if (m_showOrigin && !d.origin.isEmpty()) {
                t.origin = staticText(smallMetrics.elidedText(d.origin, Qt::ElideMiddle, textW), frame->smallFont);
                t.originAt = QPointF(std::round(x + (cw - t.origin.size().width()) / 2), std::round(nameY + name.count * lineH + 1));
            }
        }
        frame->tiles.append(std::move(t));
    }
    return frame;
}
