#pragma once

#include <QColor>
#include <QImage>
#include <QList>
#include <QRectF>
#include <QString>

class QPainter;

// The program's own icons, all drawn here: the frosted folder, a sheet for every kind of file, and the white line
// icons of the toolbars, menus and the sidebar (glyphs of Tabler Icons, assets/line-icons.ttf). Names are those of
// the freedesktop icon themes, so the rest of the program asks for an icon as it would ask a theme.
// Everything here only paints into what it is given: it may be called from any thread.
namespace Art {
// one picture card inside a folder
struct Card {
    QRectF rect;
    qreal rotation = 0;
    QImage image; // null: not loaded yet, a dark card
};
// a folder; with cards it stands open and they show, sharp above its frosted front and blurred through it
void drawFolder(QPainter *p, const QRectF &rect, const QList<Card> &cards = {});
// the folder as an image `size` large (without its margin), sharp on a screen of that scale. It is painted with a
// margin of folderMargin() on every side, for its shadow.
QImage folder(const QSizeF &size, const QList<Card> &cards, qreal scale);
qreal folderMargin(qreal width);

// a sheet for a kind of file, in a box of px × px. The label is the short name on it ("MP3", "" = none).
QImage file(const QString &iconName, const QString &label, int px, qreal scale = 1);
// where the sheet lies in that box: it is narrower than the box and ends above its foot
QRectF sheetRect(qreal px);
// whether an icon's name stands for a type of file (an app's doesn't)
bool isTypeName(const QString &iconName);
// what a file's sheet says: its ending in capitals, "" for one that is no word ("so.1", a very long one)
QString label(const QString &fileName);

// a place at a large size (the tiles of "Your PC"): a folder with its symbol on the front, a drive, the bin, a device
bool isPlace(const QString &iconName);
QImage place(const QString &iconName, int px, qreal scale = 1);

// the glyph for a theme icon's name, 0 when there is none of our own (an app's icon)
char32_t glyph(const QString &iconName);
QImage line(char32_t glyph, int px, const QColor &colour, qreal scale = 1);
}
