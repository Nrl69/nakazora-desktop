#pragma once

#include "art.h"
#include "thumbstore.h"

#include <QAbstractItemModel>
#include <QColor>
#include <QFont>
#include <QHash>
#include <QImage>
#include <QPointer>
#include <QQuickItem>
#include <QSet>
#include <QStaticText>
#include <QTimer>
#include <atomic>
#include <memory>

class QPainter;

// What the painted views share: the colours of the theme (qml/Theme.qml) and a few shapes.
namespace Paint {
inline const QColor kText(0xe6, 0xe7, 0xea), kTextDim(0x9a, 0x9c, 0xa3), kTextFaint(0x6f, 0x71, 0x78), kTextOnSelection(0xd2, 0xd3, 0xd8);
inline const QColor kSelection(0x45, 0x46, 0x4c), kSelectionLine(0x66, 0x67, 0x6e), kHover(255, 255, 255, 18), kAccent(0xff, 0xff, 0xff);
inline const QColor kDropFill(255, 255, 255, 46);
inline const QColor kCardBack(0x2a, 0x2b, 0x30), kThumbEdge(255, 255, 255, 56), kBadge(0, 0, 0, 184);

// 3725 -> "1:02:05", 205 -> "3:25" (as Theme.formatDuration)
QString duration(double seconds);
// colour tag dots in a row starting at `at` (its left end, vertical centre), each overlapping the one before a little
void drawTags(QPainter *p, const QPointF &at, const QList<QColor> &colours, qreal size = 9);
qreal tagsWidth(int count, qreal size = 9);

using Art::Card;
using Art::drawFolder;
// the rounded background of a tile or row: selected, hovered, with the keyboard's outline, or lit as a drop target
// the small arrow that marks a link (shortcut), its lower left corner at `at`
void drawLink(QPainter *p, const QPointF &at, qreal size = 14);
enum Back { NoBack, Hover, Selected };
void drawBack(QPainter *p, const QRectF &rect, qreal radius, Back back, bool ring, bool drop);

// the line above a day's items: an arrow (the group folds), the day, how many items, a rule to the right edge
struct Head {
    QRectF rect;
    QString title, count;
    bool folded = false, hover = false;
    bool foldable = true; // false: no arrow (the photos view's month lines)
};
void drawHeads(QPainter *p, const QList<Head> &heads);
}

// A file view drawn with a painter instead of one QML item per file: far less memory and CPU for a folder of
// hundreds of pictures. It has no input handling of its own. To the QML around it (MouseLayer, WheelScroll, the
// scroll bar) it looks like a Flickable: contentY, originY, contentHeight.
//
// Threads: buildFrame() runs on the render thread while the main thread is held (the scene graph's sync step), and
// gathers what is in view into a Frame; the render thread then draws that Frame straight into the window (software
// drawing only) while the main thread runs on. So a frame is never built while one is being drawn: the texts a
// Frame shares with the view's caches (QStaticText is not safe to use from two threads at once) are only ever
// touched by one thread at a time. For the same reason nothing outside buildFrame() may read those cached texts.
// buildFrame() must not start anything that belongs to the main thread (jobs, timers): it notes what it needs and
// afterFrame() does it.
class PaintedView : public QQuickItem
{
    Q_OBJECT
    Q_PROPERTY(QObject *model READ model WRITE setModel NOTIFY modelChanged)
    Q_PROPERTY(qreal contentY READ contentY WRITE setContentY NOTIFY contentYChanged)
    Q_PROPERTY(qreal contentX READ zero CONSTANT)
    Q_PROPERTY(qreal originX READ zero CONSTANT)
    Q_PROPERTY(qreal originY READ zero CONSTANT)
    Q_PROPERTY(qreal contentHeight READ contentHeight NOTIFY contentHeightChanged)
    // the scroll bar shows itself while this is true (a moment after every scroll step)
    Q_PROPERTY(bool moving READ moving NOTIFY movingChanged)
    Q_PROPERTY(int currentRow MEMBER m_current NOTIFY stateChanged)
    Q_PROPERTY(int hoverRow MEMBER m_hover NOTIFY stateChanged)
    // the folder a drag is over right now (-1: none)
    Q_PROPERTY(int dropRow MEMBER m_drop NOTIFY stateChanged)
    // the row being renamed: its name is not drawn (the rename box is there)
    Q_PROPERTY(int renameRow MEMBER m_rename NOTIFY stateChanged)
    // the keyboard is in the view: the current row shows its outline
    Q_PROPERTY(bool focused MEMBER m_focused NOTIFY stateChanged)
    Q_PROPERTY(QStringList cutUrls READ cutUrls WRITE setCutUrls NOTIFY cutUrlsChanged)
    // the date header the mouse is over (-1: none)
    Q_PROPERTY(int hoverHeader MEMBER m_hoverHeader NOTIFY stateChanged)

public:
    explicit PaintedView(QQuickItem *parent = nullptr);

    QObject *model() const { return m_model; }
    void setModel(QObject *m);
    qreal contentY() const { return m_y; }
    void setContentY(qreal y);
    qreal zero() const { return 0; }
    bool moving() const { return m_still.isActive(); }
    QStringList cutUrls() const { return m_cut.values(); }
    void setCutUrls(const QStringList &urls);

    qreal contentHeight() const;
    // the date header at this place (content coordinates), -1 when there is none; toggleHeader folds or opens it
    Q_INVOKABLE int headerAt(qreal x, qreal y) const;
    Q_INVOKABLE void toggleHeader(int header);
    // all in content coordinates (the view's own, plus contentY)
    Q_INVOKABLE virtual int rowAt(qreal x, qreal y) const = 0;
    Q_INVOKABLE virtual QList<int> rowsInRect(const QRectF &rect) const = 0;
    // true on the part of a row that can be dragged away (its icon and name)
    Q_INVOKABLE virtual bool onContent(qreal x, qreal y) const { return rowAt(x, y) >= 0; }
    Q_INVOKABLE virtual QRectF rowRect(int row) const = 0;
    // scrolls just far enough for the row to be in view
    Q_INVOKABLE void showRow(int row);
    // the name doesn't fit where it is drawn (it ends in "…"): hovering shows it whole
    Q_INVOKABLE virtual bool nameIsCut(int row) = 0;
    Q_INVOKABLE QString nameAt(int row) { return row >= 0 && row < count() ? item(row).name : QString(); }

    // what one frame shows; made on the main thread, drawn on the render thread
    struct Frame {
        virtual ~Frame() = default;
        virtual void draw(QPainter *p) const = 0;
    };

Q_SIGNALS:
    void modelChanged();
    void contentYChanged();
    void contentHeightChanged();
    void movingChanged();
    void stateChanged();
    void cutUrlsChanged();

protected:
    // what the model says about a row, read once and kept until the row changes
    struct Item {
        QString name, iconName, origin, type, deleted;
        QList<QColor> tags; // its colour tags, as dots
        QUrl url;
        qint64 mtime = 0, size = -1;
        double length = -1;
        bool isDir = false, selected = false, hidden = false, thumbable = false, cut = false, link = false;
    };
    const Item &item(int row);
    int count() const { return m_model ? m_model->rowCount() : 0; }
    int currentRow() const { return m_current; }
    int hoverRow() const { return m_hover; }
    int dropRow() const { return m_drop; }
    int renameRow() const { return m_rename; }
    bool focused() const { return m_focused; }
    ThumbStore &thumbs() { return m_thumbs; }
    // the sheet for a file's kind, with its ending on it; kept per kind, ending and size
    const QImage &icon(const Item &item, int px);
    // a folder with these cards (their places counted from its top left corner), painted once and kept while it is
    // in view. It is drawn with its margin: at Art::folderMargin() above and left of the folder's place.
    QImage folder(const QSizeF &size, const QList<Paint::Card> &cards = {});
    qreal scale() const;
    static QFont textFont(int px);
    static QStaticText staticText(const QString &text, const QFont &font);

    // The rows are laid out in sections, one below the other: one per date group of the model, each under its
    // header, or a single one without a header while the model doesn't group. A folded group is a header alone.
    struct Section {
        int first = 0, count = 0;   // its rows
        qreal top = 0, head = 0;    // where it starts, and how much of that is its header (0: none)
        qreal bottom = 0;           // where the next one starts
        QString title;
        int total = 0;
        bool folded = false;
        bool foldable = true; // a date group of the model; false: a header only the view draws
    };
    static constexpr int kHeadH = 36;
    const QList<Section> &sections() const;
    // the section a row is in, or the one at a height of the content (-1: none)
    virtual int sectionOfRow(int row) const;
    int sectionAtY(qreal y) const;
    // a view that lays out its own sections fills `out` (in order, each with top/head/bottom set) and returns true
    virtual bool ownSections(QList<Section> &out) const { Q_UNUSED(out); return false; }
    // how much room this many rows take below their header
    virtual qreal bodyHeight(int rows) const = 0;
    // the rows of a section (counted from its first) that reach into the stretch from..to below its header
    virtual void rowsBetween(const Section &s, qreal from, qreal to, int &first, int &last) const = 0;
    // what is in view: the rows (first > last: none) and the headers, placed for drawing
    void inView(int &first, int &last, QList<Paint::Head> &heads) const;

    virtual std::unique_ptr<Frame> buildFrame() = 0;
    // rows changed or went: drop what was worked out for them (all of them when first < 0)
    virtual void forget(int first, int last);
    // the size of the content may have changed: keeps contentY inside it and tells the scroll bar
    void contentResized();
    // on the main thread, after a frame was built: starts what the frame found missing
    virtual void afterFrame();

    void geometryChange(const QRectF &now, const QRectF &before) override;
    QSGNode *updatePaintNode(QSGNode *old, UpdatePaintNodeData *) override;

private:
    QPointer<QAbstractItemModel> m_model;
    QHash<int, Item> m_items;
    QHash<QString, QImage> m_icons;
    QSet<QString> m_cut;
    ThumbStore m_thumbs;
    struct Folder {
        QImage image;
        quint64 frame = 0; // the last one it was in
    };
    QHash<QString, Folder> m_folders;
    quint64 m_frameNumber = 0;
    std::atomic_bool m_afterFrameQueued = false;
    QTimer m_still;
    qreal m_y = 0;
    mutable QList<Section> m_sections;
    mutable bool m_sectionsValid = false;
    bool m_resizeQueued = false;
    int m_current = -1, m_hover = -1, m_drop = -1, m_rename = -1, m_hoverHeader = -1;
    bool m_focused = false;
};
