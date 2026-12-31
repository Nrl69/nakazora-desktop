#include "paintedphotos.h"

#include "dirmodel.h"

#include <QElapsedTimer>
#include <QFontMetrics>
#include <QImageReader>
#include <QLocale>
#include <QPainter>
#include <algorithm>
#include <cmath>

using namespace Paint;

namespace {
constexpr qreal kGap = 4, kMargin = 4, kTileW = 112, kTileH = 104;
constexpr qreal kPlaceholder = 1.5; // a picture whose shape is not known yet (3:2)

struct Cell {
    QRectF rect;
    bool picture = false;
    Back back = NoBack;
    bool ring = false, drop = false;
    qreal opacity = 1;
    QImage image;
    QPointF imageAt;
    bool link = false;
    QPointF linkAt;
    QStaticText badge, name;
    QPointF nameAt;
    QColor nameColor;
    QList<QColor> tags;
};

class PhotoFrame : public PaintedView::Frame
{
public:
    QList<Cell> cells;
    QList<Head> heads;
    QFont nameFont, badgeFont;

    void draw(QPainter *p) const override
    {
        drawHeads(p, heads);
        for (const Cell &c : cells) {
            const qreal base = p->opacity();
            if (c.picture) {
                p->setOpacity(base * c.opacity);
                if (c.image.isNull())
                    p->fillRect(c.rect, kCardBack);
                else {
                    if (c.image.deviceIndependentSize().width() < c.rect.width() - 1 || c.image.deviceIndependentSize().height() < c.rect.height() - 1)
                        p->fillRect(c.rect, QColor(0x12, 0x13, 0x16)); // a video of another shape: bars, not a crop
                    p->drawImage(c.imageAt, c.image);
                }
                if (!c.badge.text().isEmpty()) {
                    const QSizeF ts = c.badge.size();
                    const QRectF box(c.rect.right() - ts.width() - 16, c.rect.bottom() - 24, ts.width() + 10, 18);
                    p->setRenderHint(QPainter::Antialiasing, true);
                    p->setPen(Qt::NoPen);
                    p->setBrush(kBadge);
                    p->drawRoundedRect(box, 4, 4);
                    p->setRenderHint(QPainter::Antialiasing, false);
                    p->setFont(badgeFont);
                    p->setPen(Qt::white);
                    p->drawStaticText(QPointF(box.x() + 5, std::round(box.y() + (18 - ts.height()) / 2)), c.badge);
                }
                if (c.link)
                    drawLink(p, c.linkAt);
                p->setOpacity(base);
                if (c.back == Hover)
                    p->fillRect(c.rect, QColor(255, 255, 255, 30));
                if (c.back == Selected) {
                    p->fillRect(c.rect, QColor(0x45, 0x46, 0x4c, 110));
                    p->setPen(QPen(kAccent, 3));
                    p->setBrush(Qt::NoBrush);
                    p->drawRect(c.rect.adjusted(1.5, 1.5, -1.5, -1.5));
                } else if (c.ring) {
                    p->setPen(QPen(kTextDim, 2));
                    p->setBrush(Qt::NoBrush);
                    p->drawRect(c.rect.adjusted(1, 1, -1, -1));
                }
                drawTags(p, QPointF(c.rect.x() + 8, c.rect.y() + 11), c.tags, 10);
                continue;
            }
            drawBack(p, c.rect.adjusted(2, 2, -2, -2), 8, c.back, c.ring, c.drop);
            p->setOpacity(base * c.opacity);
            if (!c.image.isNull())
                p->drawImage(c.imageAt, c.image);
            if (c.link)
                drawLink(p, c.linkAt);
            p->setOpacity(base);
            drawTags(p, QPointF(c.rect.x() + 9, c.rect.y() + 11), c.tags, 10);
            p->setFont(nameFont);
            p->setPen(c.nameColor);
            p->drawStaticText(c.nameAt, c.name);
        }
    }
};
}

PaintedPhotos::PaintedPhotos(QQuickItem *parent)
    : PaintedView(parent)
{
    m_pool.setMaxThreadCount(1);
}

PaintedPhotos::~PaintedPhotos()
{
    m_stop = true;
    m_pool.waitForDone();
}

void PaintedPhotos::setIconSize(int px)
{
    if (px == m_icon)
        return;
    m_icon = px;
    forget(-1, -1);
    Q_EMIT iconSizeChanged();
}

QList<QRectF> PaintedPhotos::justify(const QList<qreal> &aspects, qreal width, qreal height, qreal gap, QList<QList<int>> *lines)
{
    QList<QRectF> out(aspects.size());
    if (lines)
        lines->clear();
    qreal y = 0;
    // puts these items on one line `h` tall; `fill`: stretched to the width exactly
    auto place = [&](const QList<int> &items, qreal h, bool fill) {
        if (items.isEmpty())
            return;
        if (lines)
            lines->append(items);
        h = std::round(h);
        qreal sum = 0;
        for (int k : items)
            sum += aspects.at(k);
        const int n = int(items.size());
        const qreal room = width - gap * (n - 1);
        qreal cum = 0, x = 0;
        for (int j = 0; j < n; ++j) {
            const int k = items.at(j);
            const qreal left = fill ? std::round(cum / sum * room) + j * gap : x;
            cum += aspects.at(k);
            const qreal right = fill ? (j == n - 1 ? width : std::round(cum / sum * room) + j * gap) : left + std::round(aspects.at(k) * h);
            out[k] = QRectF(left, y, right - left, h);
            x = right + gap;
        }
        y += h + gap;
    };
    QList<int> open; // the line being filled
    qreal sum = 0;
    for (int i = 0; i < aspects.size(); ++i) {
        const qreal a = aspects.at(i);
        if (a * height > width) {
            // a panorama gets a line of its own, put in before the line still being filled (which goes on filling), so
            // every line but the last still reaches the right edge
            place({i}, width / a, true);
            continue;
        }
        open.append(i);
        sum += a;
        const int n = int(open.size());
        if (sum * height + gap * (n - 1) >= width) {
            place(open, (width - gap * (n - 1)) / sum, true);
            open.clear();
            sum = 0;
        }
    }
    place(open, height, false); // the last line is not stretched
    return out;
}

bool PaintedPhotos::ownSections(QList<Section> &out) const
{
    const auto *dir = qobject_cast<const DirModel *>(model());
    const int n = count();
    m_rects = QList<QRectF>(n);
    m_kind = QList<qint8>(n, Other);
    m_lineOf = QList<int>(n, -1);
    m_orderPos = QList<int>(n, -1);
    m_lines.clear();
    m_order.clear();
    m_order.reserve(n);
    out.clear();
    if (!dir)
        return true;
    const qreal width = qMax<qreal>(kTileW, this->width() - 2 * kMargin), height = rowHeight();
    const bool byMonth = dir->sortKey() == DirModel::SortDate;
    QList<qreal> aspects;
    QList<QList<int>> lineItems;
    QList<QDate> dates(n);
    QList<qint64> mtimes(n);
    m_missing.clear();
    for (int row = 0; row < n; ++row) {
        const int kind = dir->kindAt(row);
        m_kind[row] = kind == DirModel::KindPicture ? Picture : (kind == DirModel::KindVideo ? Video : Other);
        mtimes[row] = dir->mtimeAt(row);
        if (byMonth && mtimes[row] != 0) {
            // the C library's local time: a QDateTime per row is too slow for a layout of 100 000 rows
            const time_t secs = time_t(mtimes[row] / 1000);
            struct tm local;
            if (localtime_r(&secs, &local))
                dates[row] = QDate(local.tm_year + 1900, local.tm_mon + 1, 1);
        }
    }
    // the sections: the pictures of each month (in the order the months first come) while sorted by date, else all
    // of them; then the folders and other files. Each covers every row (first 0, count n): its own are in m_lines.
    QList<QList<int>> groups;
    QList<QString> titles;
    QHash<int, int> groupOfMonth;
    QList<int> others;
    for (int r = 0; r < n; ++r) {
        if (m_kind.at(r) == Other) {
            others.append(r);
            continue;
        }
        const QDate d = dates.at(r);
        const int key = !byMonth ? 0 : (d.isValid() ? d.year() * 12 + d.month() : -1);
        auto it = groupOfMonth.constFind(key);
        if (it == groupOfMonth.constEnd()) {
            it = groupOfMonth.insert(key, int(groups.size()));
            groups.append(QList<int>());
            titles.append(!byMonth ? QString() : (d.isValid() ? QLocale().toString(d, QStringLiteral("MMMM yyyy")) : tr("No date")));
        }
        groups[*it].append(r);
    }
    const bool heads = byMonth && !groups.isEmpty();
    if (!others.isEmpty() || groups.isEmpty()) {
        groups.append(others);
        titles.append(heads ? tr("Folders and other files") : QString());
    }
    qreal y = 0;
    const int cols = qMax(1, int((width + kGap) / (kTileW + kGap)));
    for (int gi = 0; gi < groups.size(); ++gi) {
        const QList<int> &rows = groups.at(gi);
        const bool tiles = !rows.isEmpty() && m_kind.at(rows.first()) == Other;
        Section s;
        s.first = 0;
        s.count = n;
        s.total = int(rows.size());
        s.top = y;
        s.foldable = false;
        s.title = titles.at(gi);
        if (heads)
            s.head = kHeadH;
        const int si = int(out.size());
        const qreal body = y + s.head + kMargin;
        qreal bottom = body;
        if (!tiles) {
            aspects.clear();
            for (int r : rows) {
                qreal a = kPlaceholder;
                if (m_kind.at(r) == Video)
                    a = 16.0 / 9.0;
                else {
                    const QUrl url = dir->urlAt(r);
                    if (url.isLocalFile()) {
                        const QString key = shapeKey(url, mtimes.at(r));
                        const auto it = m_shapes.constFind(key);
                        if (it == m_shapes.constEnd()) {
                            if (!m_asked.contains(key))
                                m_missing.append({key, url.toLocalFile()});
                        } else if (*it > 0)
                            a = *it;
                    }
                }
                aspects.append(qBound<qreal>(0.2, a, 12));
            }
            const QList<QRectF> rects = justify(aspects, width, height, kGap, &lineItems);
            for (const QList<int> &items : std::as_const(lineItems)) {
                Line line;
                line.section = si;
                line.top = body + rects.at(items.first()).y();
                line.bottom = line.top + rects.at(items.first()).height();
                for (int k : items) {
                    const int r = rows.at(k);
                    m_rects[r] = rects.at(k).translated(kMargin, body);
                    m_lineOf[r] = int(m_lines.size());
                    m_orderPos[r] = int(m_order.size());
                    m_order.append(r);
                    line.rows.append(r);
                }
                bottom = line.bottom;
                m_lines.append(line);
            }
        } else {
            for (int k = 0; k < rows.size(); ++k) {
                const int r = rows.at(k);
                if (k % cols == 0) {
                    Line line;
                    line.section = si;
                    line.top = body + (k / cols) * (kTileH + kGap);
                    line.bottom = line.top + kTileH;
                    m_lines.append(line);
                }
                m_rects[r] = QRectF(kMargin + (k % cols) * (kTileW + kGap), m_lines.last().top, kTileW, kTileH);
                m_lineOf[r] = int(m_lines.size()) - 1;
                m_orderPos[r] = int(m_order.size());
                m_order.append(r);
                m_lines.last().rows.append(r);
                bottom = m_lines.last().bottom;
            }
        }
        y = bottom + (heads ? 14 : kMargin);
        s.bottom = y;
        out.append(s);
    }
    return true;
}

int PaintedPhotos::sectionOfRow(int row) const
{
    sections();
    const int li = m_lineOf.value(row, -1);
    return li >= 0 ? m_lines.at(li).section : -1;
}

int PaintedPhotos::lineAtY(qreal y) const
{
    sections();
    const auto it = std::upper_bound(m_lines.cbegin(), m_lines.cend(), y, [](qreal at, const Line &l) { return at < l.bottom; });
    return int(it - m_lines.cbegin());
}

void PaintedPhotos::rowsBetween(const Section &s, qreal from, qreal to, int &first, int &last) const
{
    first = s.count;
    last = -1;
    const qreal y0 = s.top + s.head + from, y1 = s.top + s.head + to;
    for (int li = lineAtY(y0); li < m_lines.size() && m_lines.at(li).top < y1; ++li)
        for (int r : m_lines.at(li).rows)
            if (r >= s.first && r < s.first + s.count) {
                first = qMin(first, r - s.first);
                last = qMax(last, r - s.first);
            }
}

QRectF PaintedPhotos::rowRect(int row) const
{
    sections();
    return row >= 0 && row < m_rects.size() ? m_rects.at(row) : QRectF();
}

int PaintedPhotos::rowAt(qreal x, qreal y) const
{
    const int li = lineAtY(y);
    if (li >= m_lines.size() || m_lines.at(li).top > y)
        return -1;
    for (int r : m_lines.at(li).rows)
        if (m_rects.at(r).contains(x, y))
            return r;
    return -1;
}

QList<int> PaintedPhotos::rowsInRect(const QRectF &rc) const
{
    QList<int> out;
    for (int li = lineAtY(rc.top()); li < m_lines.size() && m_lines.at(li).top <= rc.bottom(); ++li)
        for (int r : m_lines.at(li).rows)
            if (rc.intersects(m_rects.at(r)))
                out.append(r);
    return out;
}

int PaintedPhotos::rowNext(int row, int step) const
{
    sections();
    if (m_order.isEmpty())
        return -1;
    if (row < 0 || row >= m_orderPos.size())
        return step < 0 ? m_order.last() : m_order.first();
    return m_order.at(qBound(0, m_orderPos.at(row) + step, int(m_order.size()) - 1));
}

QList<int> PaintedPhotos::rowsFromTo(int a, int b) const
{
    sections();
    if (a < 0 || b < 0 || a >= m_orderPos.size() || b >= m_orderPos.size())
        return {};
    int from = m_orderPos.at(a), to = m_orderPos.at(b);
    if (from > to)
        std::swap(from, to);
    return m_order.mid(from, to - from + 1);
}

int PaintedPhotos::rowBeside(int row, int lines, bool page) const
{
    sections();
    if (row < 0 || row >= m_lineOf.size() || m_lineOf.at(row) < 0)
        return row;
    const qreal cx = m_rects.at(row).center().x();
    int li = m_lineOf.at(row) + lines;
    if (li < 0 || li >= m_lines.size()) {
        if (!page && qAbs(lines) == 1)
            return row;
        li = qBound(0, li, int(m_lines.size()) - 1);
        if (page && li == m_lineOf.at(row))
            return lines > 0 ? m_order.last() : m_order.first();
    }
    int best = row;
    qreal dist = 1e18;
    for (int r : m_lines.at(li).rows) {
        const qreal d = qAbs(m_rects.at(r).center().x() - cx);
        if (d < dist) {
            dist = d;
            best = r;
        }
    }
    return best;
}

bool PaintedPhotos::nameIsCut(int row)
{
    if (row < 0 || row >= count())
        return false;
    sections();
    if (m_kind.value(row, Other) != Other)
        return true; // a picture shows no name: hovering it does
    return QFontMetrics(textFont(12)).horizontalAdvance(item(row).name) > kTileW - 12;
}

void PaintedPhotos::forget(int first, int last)
{
    if (first < 0)
        m_names.clear();
    else
        for (int row = first; row <= last; ++row)
            m_names.remove(row);
    PaintedView::forget(first, last);
}

void PaintedPhotos::afterFrame()
{
    PaintedView::afterFrame();
    if (!m_missing.isEmpty())
        readShapes();
}

// the shapes of the folder's pictures not known yet: read from the file headers (fast, no decoding) on the thread
void PaintedPhotos::readShapes()
{
    // the layout noted them (key, path)
    QList<QPair<QString, QString>> todo;
    for (const auto &m : std::as_const(m_missing))
        if (!m_shapes.contains(m.first) && !m_asked.contains(m.first)) {
            m_asked.insert(m.first);
            todo.append(m);
        }
    m_missing.clear();
    if (todo.isEmpty())
        return;
    m_pool.start([this, todo] {
        QHash<QString, float> done;
        QElapsedTimer sent;
        sent.start();
        for (const auto &[key, path] : todo) {
            if (m_stop)
                return;
            QImageReader reader(path);
            QSize size = reader.size();
            if (reader.transformation() & QImageIOHandler::TransformationRotate90)
                size.transpose();
            done.insert(key, size.isValid() && size.height() > 0 ? float(size.width()) / size.height() : 0.f);
            // in batches: the rows settle a few times while a big folder is read, not once per picture
            if (sent.elapsed() > 150 && !done.isEmpty()) {
                QMetaObject::invokeMethod(this, [this, done] { takeShapes(done); }, Qt::QueuedConnection);
                done.clear();
                sent.restart();
            }
        }
        if (!done.isEmpty())
            QMetaObject::invokeMethod(this, [this, done] { takeShapes(done); }, Qt::QueuedConnection);
    });
}

void PaintedPhotos::takeShapes(const QHash<QString, float> &shapes)
{
    m_shapes.insert(shapes);
    contentResized();
}

std::unique_ptr<PaintedView::Frame> PaintedPhotos::buildFrame()
{
    auto frame = std::make_unique<PhotoFrame>();
    frame->nameFont = textFont(12);
    frame->badgeFont = textFont(11);
    const QFontMetrics nameMetrics(frame->nameFont);
    int first = 0, last = -1;
    inView(first, last, frame->heads);
    const qreal y0 = contentY(), y1 = y0 + height();
    for (int row = first; row <= last; ++row) {
        const QRectF place = m_rects.value(row);
        if (place.bottom() < y0 || place.top() > y1 || place.isEmpty())
            continue;
        const Item &d = item(row);
        Cell c;
        c.rect = place.translated(0, -y0);
        c.back = d.selected ? Selected : (row == hoverRow() ? Hover : NoBack);
        c.ring = !d.selected && row == currentRow() && focused();
        c.drop = row == dropRow();
        c.opacity = d.cut ? 0.38 : (d.hidden ? 0.5 : 1);
        c.tags = d.tags;
        if (m_kind.at(row) != Other) {
            c.picture = true;
            // asked for only once the shape is known, so the picture is made at the size it stays at
            bool settled = m_kind.at(row) == Video || !d.url.isLocalFile();
            if (!settled) {
                const auto it = m_shapes.constFind(shapeKey(d.url, d.mtime));
                settled = it != m_shapes.constEnd();
            }
            if (settled && d.thumbable)
                if (const QImage *img = thumbs().get({d.url, d.mtime, QSize(qRound(c.rect.width()), qRound(c.rect.height())), false}))
                    c.image = *img;
            if (c.image.isNull() && !d.thumbable)
                c.image = icon(d, qMin(64, qRound(c.rect.height() * 0.5)));
            if (!c.image.isNull()) {
                const QSizeF size = c.image.deviceIndependentSize();
                c.imageAt = QPointF(std::round(c.rect.center().x() - size.width() / 2), std::round(c.rect.center().y() - size.height() / 2));
            }
            if (d.length >= 0)
                c.badge = staticText(duration(d.length), frame->badgeFont);
            c.link = d.link;
            c.linkAt = QPointF(c.rect.left() + 6, c.rect.bottom() - 6);
        } else {
            const QRectF art(c.rect.x() + (c.rect.width() - 64) / 2, c.rect.y() + 10, 64, 52);
            if (d.isDir) {
                const qreal margin = Art::folderMargin(art.width());
                c.image = folder(art.size());
                c.imageAt = QPointF(std::round(art.x() - margin), std::round(art.y() - margin));
            } else {
                c.image = icon(d, 52);
                const QSizeF size = c.image.deviceIndependentSize();
                c.imageAt = QPointF(std::round(art.center().x() - size.width() / 2), std::round(art.center().y() - size.height() / 2));
            }
            c.link = d.link;
            c.linkAt = QPointF(art.left(), art.bottom());
            if (row != renameRow()) {
                auto it = m_names.constFind(row);
                if (it == m_names.constEnd())
                    it = m_names.insert(row, staticText(nameMetrics.elidedText(d.name, Qt::ElideMiddle, int(kTileW) - 12), frame->nameFont));
                c.name = *it;
                c.nameAt = QPointF(std::round(c.rect.x() + (c.rect.width() - it->size().width()) / 2), std::round(c.rect.y() + 72));
                c.nameColor = d.hidden || d.cut ? kTextDim : kText;
            }
        }
        frame->cells.append(std::move(c));
    }
    return frame;
}
