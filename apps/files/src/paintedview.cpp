#include "paintedview.h"

#include "dirmodel.h"
#include "iconprovider.h"
#include "tags.h"

#include <QFontMetricsF>
#include <QPainter>
#include <QPen>
#include <QPolygonF>
#include <algorithm>
#include <cmath>
#include <QQuickWindow>
#include <QSGRenderNode>
#include <QSGRendererInterface>

qreal Paint::tagsWidth(int count, qreal size)
{
    return count <= 0 ? 0 : size + (count - 1) * size * 0.6;
}

void Paint::drawTags(QPainter *p, const QPointF &at, const QList<QColor> &colours, qreal size)
{
    if (colours.isEmpty())
        return;
    p->save();
    p->setRenderHint(QPainter::Antialiasing, true);
    // a dark ring keeps each dot apart from the one under it and from a light thumbnail
    p->setPen(QPen(QColor(0x16, 0x18, 0x1c), 1.4));
    for (int i = 0; i < colours.size(); ++i) {
        p->setBrush(colours.at(i));
        p->drawEllipse(QRectF(at.x() + i * size * 0.6, at.y() - size / 2, size, size));
    }
    p->restore();
}

QString Paint::duration(double seconds)
{
    const int t = qRound(seconds), h = t / 3600, m = (t % 3600) / 60, s = t % 60;
    return h > 0 ? QStringLiteral("%1:%2:%3").arg(h).arg(m, 2, 10, QLatin1Char('0')).arg(s, 2, 10, QLatin1Char('0'))
                 : QStringLiteral("%1:%2").arg(m).arg(s, 2, 10, QLatin1Char('0'));
}

void Paint::drawFolder(QPainter *p, const QRectF &f, const QList<Card> &cards)
{
    const qreal w = f.width(), h = f.height();
    if (p->opacity() < 1) {
        // the parts lie over each other and would show through, each faded for itself: painted whole, then faded as one
        const qreal scale = p->device()->devicePixelRatio();
        const QRect area = p->transform().mapRect(f.adjusted(-w * 0.1, -h * 0.1, w * 0.1, h * 0.1)).toAlignedRect();
        QImage whole((QSizeF(area.size()) * scale).toSize(), QImage::Format_ARGB32_Premultiplied);
        whole.setDevicePixelRatio(scale);
        whole.fill(Qt::transparent);
        QPainter in(&whole);
        in.setTransform(p->transform() * QTransform::fromTranslate(-area.x(), -area.y()));
        drawFolder(&in, f, cards);
        in.end();
        p->save();
        p->resetTransform();
        p->drawImage(area.topLeft(), whole);
        p->restore();
        return;
    }
    p->setRenderHint(QPainter::Antialiasing, true);
    p->setPen(Qt::NoPen);
    p->setBrush(kFolderBack);
    p->drawRoundedRect(QRectF(f.x(), f.y(), w * 0.42, h * 0.2), w * 0.06, w * 0.06);
    p->drawRoundedRect(QRectF(f.x(), f.y() + h * 0.1, w, h * 0.9), w * 0.07, w * 0.07);
    for (const Card &c : cards) {
        p->save();
        p->translate(c.rect.center());
        p->rotate(c.rotation);
        const QRectF r(-c.rect.width() / 2, -c.rect.height() / 2, c.rect.width(), c.rect.height());
        p->setBrush(kCardEdge);
        p->drawRoundedRect(r, 3, 3);
        p->setBrush(kCardBack);
        p->drawRect(r.adjusted(2, 2, -2, -2));
        if (!c.image.isNull()) {
            p->setRenderHint(QPainter::SmoothPixmapTransform, c.rotation != 0);
            p->drawImage(r.topLeft() + QPointF(2, 2), c.image);
        }
        p->restore();
    }
    p->setBrush(kFolderFront);
    p->drawRoundedRect(QRectF(f.x(), f.y() + h * 0.62, w, h * 0.38), w * 0.06, w * 0.06);
    p->setRenderHint(QPainter::Antialiasing, false);
}

void Paint::drawBack(QPainter *p, const QRectF &rect, qreal radius, Back back, bool ring, bool drop)
{
    if (back == NoBack && !ring && !drop)
        return;
    p->setRenderHint(QPainter::Antialiasing, true);
    if (back != NoBack || ring) {
        p->setPen(back == Selected ? QPen(kSelectionLine, 1) : (ring ? QPen(kTextFaint, 1) : Qt::NoPen));
        p->setBrush(back == Selected ? QBrush(kSelection) : (back == Hover ? QBrush(kHover) : Qt::NoBrush));
        p->drawRoundedRect(rect.adjusted(0.5, 0.5, -0.5, -0.5), radius, radius);
    }
    if (drop) {
        p->setPen(QPen(kAccent, 2));
        p->setBrush(kDropFill);
        p->drawRoundedRect(rect.adjusted(1, 1, -1, -1), radius, radius);
    }
    p->setRenderHint(QPainter::Antialiasing, false);
}

namespace {
// Paints a Frame straight into the window's buffer, the way a classic widget paints: no picture in between.
class FrameNode : public QSGRenderNode
{
public:
    explicit FrameNode(QQuickWindow *w) : m_window(w) {}
    std::unique_ptr<PaintedView::Frame> frame;
    QSizeF size;

    void render(const RenderState *state) override
    {
        auto *p = static_cast<QPainter *>(m_window->rendererInterface()->getResource(m_window, QSGRendererInterface::PainterResource));
        if (!p || !frame)
            return;
        p->save();
        if (const QRegion *clip = state->clipRegion(); clip && !clip->isEmpty())
            p->setClipRegion(*clip);
        p->setTransform(matrix()->toTransform());
        p->setClipRect(QRectF(QPointF(0, 0), size), Qt::IntersectClip);
        p->setOpacity(inheritedOpacity());
        frame->draw(p);
        p->restore();
    }
    StateFlags changedStates() const override { return {}; }
    RenderingFlags flags() const override { return BoundedRectRendering; }
    QRectF rect() const override { return QRectF(QPointF(0, 0), size); }

private:
    QQuickWindow *m_window;
};
}

PaintedView::PaintedView(QQuickItem *parent)
    : QQuickItem(parent)
{
    setFlag(ItemHasContents, true);
    m_still.setSingleShot(true);
    m_still.setInterval(700);
    connect(&m_still, &QTimer::timeout, this, &PaintedView::movingChanged);
    connect(this, &PaintedView::stateChanged, this, &QQuickItem::update);
    connect(&m_thumbs, &ThumbStore::ready, this, &QQuickItem::update);
}

void PaintedView::setModel(QObject *m)
{
    auto *model = qobject_cast<QAbstractItemModel *>(m);
    if (model == m_model)
        return;
    if (m_model)
        m_model->disconnect(this);
    m_model = model;
    if (m_model) {
        auto all = [this] { forget(-1, -1); };
        connect(m_model, &QAbstractItemModel::modelReset, this, all);
        connect(m_model, &QAbstractItemModel::rowsInserted, this, all);
        connect(m_model, &QAbstractItemModel::rowsRemoved, this, all);
        connect(m_model, &QAbstractItemModel::rowsMoved, this, all);
        connect(m_model, &QAbstractItemModel::layoutChanged, this, all);
        connect(m_model, &QAbstractItemModel::dataChanged, this, [this](const QModelIndex &a, const QModelIndex &b) { forget(a.row(), b.row()); });
        if (auto *dir = qobject_cast<DirModel *>(m_model.data()))
            connect(dir, &DirModel::groupsChanged, this, &PaintedView::contentResized); // the rows keep their numbers
    }
    forget(-1, -1);
    Q_EMIT modelChanged();
}

void PaintedView::forget(int first, int last)
{
    if (first < 0) {
        m_items.clear();
        contentResized();
    } else {
        for (int row = first; row <= last; ++row)
            m_items.remove(row);
    }
    update();
}

const QList<PaintedView::Section> &PaintedView::sections() const
{
    if (m_sectionsValid)
        return m_sections;
    m_sections.clear();
    const int n = count();
    const auto *dir = qobject_cast<const DirModel *>(m_model.data());
    if (ownSections(m_sections)) {
        // laid out by the view itself
    } else if (dir && dir->groupByDate() && !dir->groups().isEmpty()) {
        qreal y = 0;
        for (const DirModel::Group &g : dir->groups()) {
            Section s;
            // the model sets its groups before it moves the rows: until it is done, stay inside the rows there are
            s.first = qMin(g.first, n);
            s.count = qBound(0, g.count, n - s.first);
            s.top = y;
            s.head = kHeadH;
            s.title = g.title;
            s.total = g.total;
            s.folded = g.folded;
            y += s.head + bodyHeight(s.count) + (s.count > 0 ? 6 : 0);
            s.bottom = y;
            m_sections.append(s);
        }
    } else {
        Section s;
        s.count = n;
        s.bottom = bodyHeight(n);
        m_sections.append(s);
    }
    m_sectionsValid = true;
    return m_sections;
}

int PaintedView::sectionOfRow(int row) const
{
    const QList<Section> &all = sections();
    // the last one that starts at or before the row (a folded one starts where the next begins, and comes before it)
    auto it = std::upper_bound(all.cbegin(), all.cend(), row, [](int r, const Section &s) { return r < s.first; });
    if (it == all.cbegin())
        return -1;
    --it;
    return row >= it->first && row < it->first + it->count ? int(it - all.cbegin()) : -1;
}

int PaintedView::sectionAtY(qreal y) const
{
    const QList<Section> &all = sections();
    if (y < 0)
        return -1;
    const auto it = std::upper_bound(all.cbegin(), all.cend(), y, [](qreal at, const Section &s) { return at < s.bottom; });
    return it == all.cend() ? -1 : int(it - all.cbegin());
}

qreal PaintedView::contentHeight() const
{
    const QList<Section> &all = sections();
    return all.isEmpty() ? 0 : all.last().bottom;
}

int PaintedView::headerAt(qreal, qreal y) const
{
    const int i = sectionAtY(y);
    if (i < 0)
        return -1;
    const Section &s = sections().at(i);
    return s.head > 0 && s.foldable && y < s.top + s.head ? i : -1;
}

void PaintedView::toggleHeader(int header)
{
    if (auto *dir = qobject_cast<DirModel *>(m_model.data()); dir && header >= 0 && header < sections().size() && sections().at(header).head > 0
        && sections().at(header).foldable)
        dir->toggleGroup(header);
}

void PaintedView::inView(int &first, int &last, QList<Paint::Head> &heads) const
{
    first = count();
    last = -1;
    const QList<Section> &all = sections();
    const qreal y0 = contentY(), y1 = y0 + height();
    for (int i = qMax(0, sectionAtY(y0)); i < all.size() && all.at(i).top < y1; ++i) {
        const Section &s = all.at(i);
        if (s.head > 0 && s.top + s.head > y0) {
            Paint::Head h;
            h.rect = QRectF(0, s.top - y0, width(), s.head);
            h.title = s.title;
            h.count = QString::number(s.total);
            h.folded = s.folded;
            h.foldable = s.foldable;
            h.hover = i == m_hoverHeader && s.foldable;
            heads.append(h);
        }
        if (s.count == 0)
            continue;
        int a = 0, b = -1;
        rowsBetween(s, y0 - s.top - s.head, y1 - s.top - s.head, a, b);
        a = qMax(a, 0);
        b = qMin(b, s.count - 1);
        if (a > b)
            continue;
        first = qMin(first, s.first + a);
        last = qMax(last, s.first + b);
    }
}

void PaintedView::contentResized()
{
    m_sectionsValid = false;
    update();
    // told once the changes of this moment are all in: a row inserted or removed calls this, and whoever listens asks
    // for the new height at once, which lays out every row (a burst of a hundred changes would lay out all of them a
    // hundred times)
    if (m_resizeQueued)
        return;
    m_resizeQueued = true;
    QMetaObject::invokeMethod(this, [this] {
        m_resizeQueued = false;
        Q_EMIT contentHeightChanged();
        setContentY(m_y);
    }, Qt::QueuedConnection);
}

void PaintedView::setContentY(qreal y)
{
    y = qBound(0.0, y, qMax(0.0, contentHeight() - height()));
    if (y == m_y)
        return;
    m_y = y;
    const bool wasStill = !m_still.isActive();
    m_still.start();
    if (wasStill)
        Q_EMIT movingChanged();
    Q_EMIT contentYChanged();
    update();
}

void PaintedView::showRow(int row)
{
    if (row < 0 || row >= count())
        return;
    QRectF r = rowRect(row);
    // a row right under its date header brings the header along (going to the first item shows "Today" too)
    if (const int si = sectionOfRow(row); si >= 0) {
        const Section &s = sections().at(si);
        if (s.head > 0 && r.top() <= s.top + s.head)
            r.setTop(s.top);
    }
    if (r.top() < m_y)
        setContentY(r.top());
    else if (r.bottom() > m_y + height())
        setContentY(r.bottom() - height());
}

void PaintedView::setCutUrls(const QStringList &urls)
{
    const QSet<QString> cut(urls.begin(), urls.end());
    if (cut == m_cut)
        return;
    m_cut = cut;
    forget(0, count() - 1);
    Q_EMIT cutUrlsChanged();
}

const PaintedView::Item &PaintedView::item(int row)
{
    if (auto it = m_items.constFind(row); it != m_items.constEnd())
        return *it;
    const QModelIndex i = m_model->index(row, 0);
    Item d;
    d.name = i.data(DirModel::NameRole).toString();
    d.url = i.data(DirModel::UrlRole).toUrl();
    d.iconName = i.data(DirModel::IconNameRole).toString();
    d.link = i.data(DirModel::IsLinkRole).toBool();
    d.origin = i.data(DirModel::OriginRole).toString();
    d.type = i.data(DirModel::TypeRole).toString();
    d.deleted = i.data(DirModel::DeletedRole).toString();
    d.mtime = i.data(DirModel::ModifiedRole).toDateTime().toMSecsSinceEpoch();
    d.size = i.data(DirModel::SizeRole).toLongLong();
    d.length = i.data(DirModel::LengthRole).toDouble();
    for (const QString &t : i.data(DirModel::TagsRole).toStringList())
        if (const QColor c = Tags::colourOf(t); c.isValid())
            d.tags.append(c);
    d.isDir = i.data(DirModel::IsDirRole).toBool();
    d.selected = i.data(DirModel::SelectedRole).toBool();
    d.hidden = i.data(DirModel::HiddenRole).toBool();
    d.thumbable = i.data(DirModel::ThumbableRole).toBool();
    d.cut = !m_cut.isEmpty() && m_cut.contains(d.url.toString());
    return *m_items.insert(row, d);
}

const QImage &PaintedView::icon(const QString &name, int px)
{
    const QString key = name + QLatin1Char('?') + QString::number(px);
    if (auto it = m_icons.constFind(key); it != m_icons.constEnd())
        return *it;
    m_iconsWanted.insert(key);
    static const QImage none;
    return none;
}

void PaintedView::afterFrame()
{
    m_afterFrameQueued = false;
    if (m_iconsWanted.isEmpty())
        return;
    static IconProvider provider;
    for (const QString &key : std::as_const(m_iconsWanted))
        m_icons.insert(key, provider.requestPixmap(key + QLatin1String("&e6e7ea"), nullptr, QSize()).toImage().convertToFormat(QImage::Format_ARGB32_Premultiplied));
    m_iconsWanted.clear();
    update();
}

QFont PaintedView::textFont(int px)
{
    QFont f(QStringLiteral("Adwaita Sans"));
    f.setPixelSize(px);
    return f;
}

QStaticText PaintedView::staticText(const QString &text, const QFont &font)
{
    QStaticText t(text);
    t.setTextFormat(Qt::PlainText);
    t.prepare(QTransform(), font);
    return t;
}

void PaintedView::geometryChange(const QRectF &now, const QRectF &before)
{
    QQuickItem::geometryChange(now, before);
    if (now.size() != before.size()) {
        forget(-1, -1);
    }
}

QSGNode *PaintedView::updatePaintNode(QSGNode *old, UpdatePaintNodeData *)
{
    auto *node = static_cast<FrameNode *>(old);
    if (!node)
        node = new FrameNode(window());
    m_thumbs.newFrame();
    node->frame = m_model ? buildFrame() : nullptr;
    node->size = size();
    node->markDirty(QSGNode::DirtyMaterial);
    if (!m_afterFrameQueued.exchange(true))
        QMetaObject::invokeMethod(this, &PaintedView::afterFrame, Qt::QueuedConnection);
    return node;
}

void Paint::drawHeads(QPainter *p, const QList<Head> &heads)
{
    if (heads.isEmpty())
        return;
    p->save();
    QFont font(QStringLiteral("Adwaita Sans"));
    font.setPixelSize(13);
    font.setWeight(QFont::DemiBold);
    QFont small(QStringLiteral("Adwaita Sans"));
    small.setPixelSize(12);
    const QFontMetricsF fm(font), sm(small);
    for (const Head &h : heads) {
        const qreal mid = h.rect.top() + h.rect.height() / 2 + 3; // the header's own line sits a little low: nearer to its items
        if (h.hover) {
            p->setRenderHint(QPainter::Antialiasing, true);
            p->setPen(Qt::NoPen);
            p->setBrush(kHover);
            p->drawRoundedRect(QRectF(6, mid - 13, h.rect.width() - 12, 26), 7, 7);
        }
        // the arrow: down while the group is open, to the right while it is folded
        qreal x = 14;
        if (h.foldable) {
            x = 34;
            p->setRenderHint(QPainter::Antialiasing, true);
            p->setPen(QPen(h.hover ? kText : kTextDim, 1.6, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
            p->setBrush(Qt::NoBrush);
            const QPointF c(20, mid);
            if (h.folded)
                p->drawPolyline(QPolygonF({c + QPointF(-2, -4), c + QPointF(2, 0), c + QPointF(-2, 4)}));
            else
                p->drawPolyline(QPolygonF({c + QPointF(-4, -2), c + QPointF(0, 2), c + QPointF(4, -2)}));
            p->setRenderHint(QPainter::Antialiasing, false);
        }

        p->setFont(font);
        p->setPen(kText);
        p->drawText(QPointF(x, std::round(mid - fm.height() / 2 + fm.ascent())), h.title);
        x += fm.horizontalAdvance(h.title) + 8;
        p->setFont(small);
        p->setPen(kTextFaint);
        p->drawText(QPointF(x, std::round(mid - sm.height() / 2 + sm.ascent())), h.count);
        x += sm.horizontalAdvance(h.count) + 12;
        if (x < h.rect.width() - 14)
            p->fillRect(QRectF(x, std::round(mid), h.rect.width() - 14 - x, 1), QColor(255, 255, 255, 26));
    }
    p->restore();
}

void Paint::drawLink(QPainter *p, const QPointF &at, qreal size)
{
    const QRectF box(at.x(), at.y() - size, size, size);
    p->save();
    p->setRenderHint(QPainter::Antialiasing, true);
    p->setPen(Qt::NoPen);
    p->setBrush(QColor(0xf2, 0xf3, 0xf5));
    p->drawRoundedRect(box, 3, 3);
    // an arrow pointing up and to the right
    p->setPen(QPen(QColor(0x1f, 0x20, 0x23), size / 9, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
    p->drawLine(QPointF(box.left() + size * 0.29, box.bottom() - size * 0.29), QPointF(box.right() - size * 0.29, box.top() + size * 0.29));
    p->drawLine(QPointF(box.right() - size * 0.29, box.top() + size * 0.29), QPointF(box.right() - size * 0.6, box.top() + size * 0.29));
    p->drawLine(QPointF(box.right() - size * 0.29, box.top() + size * 0.29), QPointF(box.right() - size * 0.29, box.top() + size * 0.6));
    p->restore();
}
