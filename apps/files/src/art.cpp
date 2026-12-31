#include "art.h"

#include <QFile>
#include <QFont>
#include <QFontMetricsF>
#include <QHash>
#include <QMimeDatabase>
#include <QMutex>
#include <QPainter>
#include <QPainterPath>
#include <QRawFont>
#include <QTransform>
#include <algorithm>
#include <cmath>

namespace {
QLinearGradient shade(qreal from, qreal to, std::initializer_list<std::pair<qreal, QColor>> stops)
{
    QLinearGradient g(0, from, 0, to);
    for (const auto &[at, colour] : stops)
        g.setColorAt(at, colour);
    return g;
}

QColor white(int alpha) { return QColor(255, 255, 255, alpha); }

QImage emptyImage(const QSizeF &size, qreal scale)
{
    QImage i(QSize(qMax(1, int(std::ceil(size.width() * scale))), qMax(1, int(std::ceil(size.height() * scale)))), QImage::Format_ARGB32_Premultiplied);
    i.setDevicePixelRatio(scale);
    i.fill(Qt::transparent);
    return i;
}

// soft, by shrinking and growing again; `radius` in the image's own pixels
QImage blurred(const QImage &in, qreal radius)
{
    const qreal k = qMax<qreal>(1, radius);
    const auto part = [&](qreal f) { return QSize(qMax(1, qRound(in.width() * f)), qMax(1, qRound(in.height() * f))); };
    QImage i = in.scaled(part(1 / k), Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    i = i.scaled(part(2 / k), Qt::IgnoreAspectRatio, Qt::SmoothTransformation).scaled(part(1 / k), Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    i = i.scaled(in.size(), Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    i.setDevicePixelRatio(in.devicePixelRatio());
    return i;
}

void dropShadow(QPainter *p, const QPainterPath &shape, qreal down, qreal radius, int alpha, qreal scale)
{
    const QRectF area = shape.boundingRect().adjusted(-3 * radius, -3 * radius, 3 * radius, 3 * radius);
    QImage i = emptyImage(area.size(), scale);
    QPainter in(&i);
    in.setRenderHint(QPainter::Antialiasing);
    in.translate(-area.topLeft());
    in.fillPath(shape, QColor(0, 0, 0, alpha));
    in.end();
    p->drawImage(area.topLeft() + QPointF(0, down), blurred(i, radius * scale));
}

QPainterPath rounded(const QRectF &rect, qreal radius)
{
    QPainterPath path;
    path.addRoundedRect(rect, radius, radius);
    return path;
}

// a light line along the inside of a shape's edge
void rim(QPainter *p, const QPainterPath &shape, const QColor &colour, qreal width)
{
    p->save();
    p->setClipPath(shape, Qt::IntersectClip);
    p->setBrush(Qt::NoBrush);
    p->setPen(QPen(colour, width));
    p->drawPath(shape.translated(0, qMax<qreal>(0.5, width / 2)));
    p->restore();
}

QPainterPath folderBack(const QRectF &f, qreal r)
{
    const qreal x = f.x(), y = f.y(), w = f.width(), h = f.height(), step = y + h * 0.115, tab = x + w * 0.36, slope = w * 0.09;
    QPainterPath path(QPointF(x, y + r));
    path.quadTo(x, y, x + r, y);
    path.lineTo(tab - slope * 0.2, y);
    path.cubicTo(tab + slope * 0.35, y, tab + slope * 0.45, step, tab + slope, step);
    path.lineTo(x + w - r, step);
    path.quadTo(x + w, step, x + w, step + r);
    path.lineTo(x + w, y + h - r);
    path.quadTo(x + w, y + h, x + w - r, y + h);
    path.lineTo(x + r, y + h);
    path.quadTo(x, y + h, x, y + h - r);
    path.closeSubpath();
    return path;
}

void drawCard(QPainter *p, const Art::Card &c, qreal w, qreal scale, bool shadow)
{
    p->save();
    p->translate(c.rect.center());
    p->rotate(c.rotation);
    const QRectF r(-c.rect.width() / 2, -c.rect.height() / 2, c.rect.width(), c.rect.height());
    const qreal radius = qMax<qreal>(1.5, w * 0.028), frame = qMin<qreal>(2, qMax<qreal>(1, w * 0.018));
    const QPainterPath edge = rounded(r, radius);
    if (shadow)
        dropShadow(p, edge, w * 0.012, qMax<qreal>(1, w * 0.018), 120, scale);
    p->fillPath(edge, QColor(0xfb, 0xfb, 0xf9));
    const QRectF inner = r.adjusted(frame, frame, -frame, -frame);
    p->setClipPath(rounded(inner, qMax<qreal>(1, radius - frame)), Qt::IntersectClip);
    p->fillRect(inner, QColor(0x2a, 0x2b, 0x30));
    if (!c.image.isNull()) {
        // the picture fills the card; what sticks out is cut off
        const QSizeF have = c.image.size();
        const qreal by = qMax(inner.width() / have.width(), inner.height() / have.height());
        const QSizeF part(inner.width() / by, inner.height() / by);
        p->drawImage(inner, c.image, QRectF(QPointF((have.width() - part.width()) / 2, (have.height() - part.height()) / 2), part));
    }
    p->restore();
}

// a folder is tinted with the colour its pictures have on average, toned down (left as it is while none is loaded)
void tint(const QList<Art::Card> &cards, QColor &top, QColor &bottom)
{
    int r = 0, g = 0, b = 0, n = 0;
    for (const Art::Card &c : cards) {
        if (c.image.isNull())
            continue;
        const QColor one = c.image.scaled(1, 1, Qt::IgnoreAspectRatio, Qt::SmoothTransformation).pixelColor(0, 0);
        r += one.red(), g += one.green(), b += one.blue(), ++n;
    }
    if (n == 0)
        return;
    const QColor average(r / n, g / n, b / n);
    const int hue = qMax(0, average.hsvHue()), saturation = qMin(150, qRound(average.hsvSaturation() * 0.8));
    top = QColor::fromHsv(hue, saturation, 140);
    bottom = QColor::fromHsv(hue, saturation, 92);
}

void paintFolder(QPainter *p, const QRectF &f, const QList<Art::Card> &cards, qreal scale)
{
    const qreal x = f.x(), y = f.y(), w = f.width(), h = f.height(), r = w * 0.075;
    const bool small = w < 40, open = !cards.isEmpty() && !small;
    p->setRenderHints(QPainter::Antialiasing | QPainter::SmoothPixmapTransform);
    p->setPen(Qt::NoPen);

    const qreal top = small ? y : y + h * 0.07;
    const QPainterPath back = folderBack(QRectF(x, top, w, y + h - top), r);
    QColor backTop(0x8d, 0x93, 0xa1), backBottom(0x5a, 0x5f, 0x6c);
    if (open)
        tint(cards, backTop, backBottom);
    const QLinearGradient backShade = shade(top, y + h, {{0, backTop}, {0.75, backBottom}, {1, backBottom}});
    if (!small)
        dropShadow(p, back, w * 0.02, w * 0.03, 90, scale);
    p->fillPath(back, backShade);
    if (!small)
        rim(p, back, white(60), 1);

    const qreal flapTop = y + h * (open ? 0.5 : 0.29);
    const QPainterPath flap = rounded(QRectF(x, flapTop, w, y + h - flapTop), r);
    if (open) {
        for (const Art::Card &c : cards)
            drawCard(p, c, w, scale, true);
    } else if (!small) { // a sheet of paper that just shows
        const QRectF sheet(x + w * 0.07, y + h * 0.225, w * 0.86, h * 0.3);
        p->fillPath(rounded(sheet, w * 0.03), shade(sheet.top(), sheet.top() + h * 0.1, {{0, QColor(Qt::white)}, {1, QColor(0xe4, 0xe4, 0xe6)}}));
    }
    if (!small) { // the front's shadow falls on what is behind it, not beside the folder
        p->save();
        p->setClipRect(QRectF(x, y - h * 0.1, w, h * 1.1), Qt::IntersectClip);
        dropShadow(p, flap, -w * 0.014, w * 0.022, 130, scale);
        p->restore();
    }

    if (open) {
        // through the frosted front: everything behind it, blurred
        QImage behind = emptyImage(f.size(), scale);
        QPainter in(&behind);
        in.setRenderHints(QPainter::Antialiasing | QPainter::SmoothPixmapTransform);
        in.translate(-f.topLeft());
        in.fillRect(f, backShade);
        for (Art::Card c : cards) {
            c.rect.translate(0, h * 0.16); // a little lower: enough of each picture lies behind the front
            drawCard(&in, c, w, scale, false);
        }
        in.end();
        behind = blurred(behind, qMax<qreal>(3, w * 0.11 * scale));
        p->save();
        p->setClipPath(flap, Qt::IntersectClip);
        p->drawImage(f.topLeft(), behind);
        p->restore();
        p->fillPath(flap, shade(flapTop, y + h, {{0, white(96)}, {0.5, white(52)}, {1, white(34)}}));
    } else {
        p->fillPath(flap, shade(flapTop, y + h, {{0, QColor(0xb9, 0xbf, 0xcc)}, {1, QColor(0x7f, 0x85, 0x93)}}));
    }
    rim(p, flap, white(150), qMax<qreal>(1, w * 0.011));
}

// ---------------------------------------------------------------- line icons

// The outline of a glyph, one unit = one em. Kept, because opening the font takes longer than painting a whole icon;
// a path is plain data, unlike the font, which belongs to the thread that opened it.
QPainterPath outline(char32_t code)
{
    static QMutex lock;
    static QHash<char32_t, QPainterPath> known; // no larger than the font
    const QMutexLocker held(&lock);
    if (const auto it = known.constFind(code); it != known.constEnd())
        return *it;
    constexpr qreal size = 256; // large, so that rounding inside the font code doesn't show
    QFile f(QStringLiteral(":/art/line-icons.ttf"));
    const QRawFont font(f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray(), size, QFont::PreferNoHinting);
    const QList<quint32> index = font.glyphIndexesForString(QString::fromUcs4(&code, 1));
    const QPainterPath path = index.isEmpty() || index.constFirst() == 0 ? QPainterPath() : QTransform::fromScale(1 / size, 1 / size).map(font.pathForGlyph(index.constFirst()));
    known.insert(code, path);
    return path;
}

void drawGlyph(QPainter *p, char32_t code, const QRectF &box, const QColor &colour)
{
    p->save();
    p->setRenderHint(QPainter::Antialiasing);
    // the design box of the font is one em wide and reaches from 0.9 em above the baseline to 0.1 em below
    p->translate(box.x() + (box.width() - box.height()) / 2, box.y() + box.height() * 0.9);
    p->scale(box.height(), box.height());
    p->fillPath(outline(code), colour);
    p->restore();
}

constexpr char32_t kTrash = 0xeb41, kFullTrash = 0x10eb41; // the second is no glyph: line() fills the first

// what each theme name shows, with the glyph's own name in Tabler Icons
const QHash<QString, char32_t> &glyphs()
{
    static const QHash<QString, char32_t> all = {
        {QStringLiteral("edit-delete"), kTrash},
        {QStringLiteral("user-trash"), kTrash},
        {QStringLiteral("user-trash-full"), kFullTrash},
        {QStringLiteral("edit-copy"), 0xea7a},            // copy
        {QStringLiteral("edit-cut"), 0xeb1b},             // scissors
        {QStringLiteral("edit-paste"), 0xea6f},           // clipboard
        {QStringLiteral("edit-rename"), 0xeb04},          // pencil
        {QStringLiteral("edit-duplicate"), 0xfdae},       // copy-plus
        {QStringLiteral("edit-find"), 0xfdaa},            // search
        {QStringLiteral("edit-undo"), 0xeb77},            // arrow-back-up
        {QStringLiteral("edit-redo"), 0xeb78},            // arrow-forward-up
        {QStringLiteral("insert-link"), 0xeade},          // link
        {QStringLiteral("document-properties"), 0xeac5},  // info-circle
        {QStringLiteral("document-open"), 0xea99},        // external-link
        {QStringLiteral("document-export"), 0xede9},      // file-export
        {QStringLiteral("document-multiple"), 0xedef},    // files
        {QStringLiteral("utilities-terminal"), 0xebef},   // terminal-2
        {QStringLiteral("system-run"), 0xefe6},           // app-window
        {QStringLiteral("go-up"), 0xea25},                // arrow-up
        {QStringLiteral("go-down"), 0xea16},              // arrow-down
        {QStringLiteral("go-previous"), 0xea19},          // arrow-left
        {QStringLiteral("go-next"), 0xea1f},              // arrow-right
        {QStringLiteral("go-jump"), 0xf2bc},              // arrow-move-right
        {QStringLiteral("arrow-down"), 0xea5f},           // chevron-down
        {QStringLiteral("folder-new"), 0xeaab},           // folder-plus
        {QStringLiteral("folder-open"), 0xfaf7},          // folder-open
        {QStringLiteral("folder"), 0xeaad},               // folder
        {QStringLiteral("inode-directory"), 0xeaad},      // folder
        {QStringLiteral("folder-documents"), 0xeaa2},     // file-text
        {QStringLiteral("folder-download"), 0xea96},      // download
        {QStringLiteral("folder-music"), 0xeafc},         // music
        {QStringLiteral("folder-pictures"), 0xeb0a},      // photo
        {QStringLiteral("folder-videos"), 0xeafa},        // movie
        {QStringLiteral("user-home"), 0xeac1},            // home
        {QStringLiteral("user-desktop"), 0xea89},         // device-desktop
        {QStringLiteral("computer"), 0xef8e},             // cpu
        {QStringLiteral("view-preview"), 0xea9a},         // eye
        {QStringLiteral("view-list-icons"), 0xedba},      // layout-grid
        {QStringLiteral("view-list-details"), 0xef40},    // list-details
        {QStringLiteral("view-sort"), 0xeb5a},            // arrows-sort
        {QStringLiteral("view-more-horizontal"), 0xea95}, // dots
        {QStringLiteral("view-refresh"), 0xeb13},         // refresh
        {QStringLiteral("tab-new"), 0xefd7},              // browser-plus
        {QStringLiteral("window-new"), 0xefe6},           // app-window
        {QStringLiteral("window-close"), 0xeb55},         // x
        {QStringLiteral("window-pin"), 0xec9c},           // pin
        {QStringLiteral("window-unpin"), 0xed5f},         // pinned-off
        {QStringLiteral("tag"), 0xeb34},                  // tag
        {QStringLiteral("list-add"), 0xeb0b},             // plus
        {QStringLiteral("dialog-ok-apply"), 0xea5e},      // check
        {QStringLiteral("application-menu"), 0xec42},     // menu-2
        {QStringLiteral("archive-extract"), 0xf07a},      // package-export
        {QStringLiteral("archive-insert"), 0xf07b},       // package-import
        {QStringLiteral("media-eject"), 0xefbc},          // player-eject
        {QStringLiteral("drive-harddisk"), 0xea88},       // database
        {QStringLiteral("drive-harddisk-root"), 0xea88},  // database
        {QStringLiteral("drive-removable-media"), 0xfc59}, // device-usb
        {QStringLiteral("drive-removable-media-usb"), 0xfc59}, // device-usb
        {QStringLiteral("drive-removable-media-usb-pendrive"), 0xfc59}, // device-usb
        {QStringLiteral("media-optical"), 0xea90},        // disc
        {QStringLiteral("phone"), 0xea8a},                // device-mobile
        {QStringLiteral("phone-apple-iphone"), 0xea8a},   // device-mobile
        {QStringLiteral("network-server"), 0xeb1f},       // server
        {QStringLiteral("network-workgroup"), 0xeb54},    // world
        {QStringLiteral("folder-remote"), 0xeb1f},        // server
        {QStringLiteral("rotate"), 0xeb16},               // rotate
        {QStringLiteral("document-print"), 0xeb0e},       // printer
        {QStringLiteral("text-plain"), 0xeaa2},           // file-text
        {QStringLiteral("text-x-generic"), 0xeaa2},       // file-text
    };
    return all;
}

// ---------------------------------------------------------------- files

struct Kind {
    char32_t glyph;  // 0: none (see drawSheet)
    QColor colour;
};
enum KindId { Plain, Text, Code, Data, Pdf, Archive, Song, Video, Picture, Vector, Program, Library, Package, Script, Table, Slides, Document, Book, Disc, Font, Key, Certificate, Torrent, Model, Android, KindCount };

const Kind &kind(KindId id)
{
    static const Kind all[KindCount] = {
        {0, QColor(0x84, 0x8b, 0x99)},      // Plain
        {0, QColor(0x8f, 0x97, 0xa6)},      // Text: lines
        {0xea77, QColor(0x5b, 0x9d, 0xf0)}, // Code: code
        {0xebcc, QColor(0x7c, 0x90, 0xc4)}, // Data: braces
        {0, QColor(0xe5, 0x53, 0x4b)},      // Pdf: the word
        {0, QColor(0xd9, 0xa4, 0x41)},      // Archive: a zip
        {0xeafc, QColor(0xe0, 0x6a, 0xa5)}, // Song: music
        {0xeafa, QColor(0x8a, 0x80, 0xdc)}, // Video: movie
        {0xeb0a, QColor(0x45, 0xae, 0xa4)}, // Picture: photo
        {0xeca9, QColor(0x45, 0xae, 0xa4)}, // Vector: vector
        {0xefe6, QColor(0x58, 0xa7, 0xd8)}, // Program: app-window
        {0xeb10, QColor(0x7f, 0x95, 0xad)}, // Library: puzzle
        {0xeaff, QColor(0xbf, 0x8f, 0x5e)}, // Package: package
        {0xebef, QColor(0x6f, 0xb5, 0x8a)}, // Script: terminal-2
        {0xeba1, QColor(0x46, 0xa8, 0x6b)}, // Table: table
        {0xeb70, QColor(0xe0, 0x82, 0x4a)}, // Slides: presentation
        {0xeaa2, QColor(0x4d, 0x86, 0xde)}, // Document: file-text
        {0xea39, QColor(0xb3, 0x7f, 0x62)}, // Book: book
        {0xea90, QColor(0x9a, 0x8b, 0xe0)}, // Disc: disc
        {0xebc5, QColor(0xc9, 0x8a, 0x5a)}, // Font: typography
        {0xeac7, QColor(0xc9, 0xae, 0x55)}, // Key: key
        {0xed76, QColor(0xc9, 0xae, 0x55)}, // Certificate: certificate
        {0xeae3, QColor(0xd4, 0x62, 0x62)}, // Torrent: magnet
        {0xfa97, QColor(0x62, 0xa9, 0xb8)}, // Model: cube
        {0xec16, QColor(0x79, 0xb8, 0x5c)}, // Android: brand-android
    };
    return all[id];
}

// Which kind a type's icon stands for. The first rule that fits counts, so what looks like something else by its
// name (a comic book is "…+zip") comes before that.
KindId kindOf(const QString &icon)
{
    const auto has = [&](std::initializer_list<const char *> words) {
        return std::any_of(words.begin(), words.end(), [&](const char *w) { return icon.contains(QLatin1String(w)); });
    };
    const auto starts = [&](const char *w) { return icon.startsWith(QLatin1String(w)); };
    if (starts("image-") || has({"x-krita", "x-xcf"}))
        return has({"svg", "eps", "wmf", "emf"}) ? Vector : Picture;
    if (starts("video-") || has({"vnd.rn-realmedia", "x-matroska"}))
        return Video;
    if (starts("audio-") || has({"mpegurl", "x-cue"}))
        return Song;
    if (starts("font-") || has({"x-font"}))
        return Font;
    if (has({"pdf"}))
        return Pdf;
    if (has({"epub", "mobipocket", "comicbook", "x-cb", "fictionbook", "x-kindle"}))
        return Book;
    if (has({"android.package"}))
        return Android;
    if (has({"bittorrent"}))
        return Torrent;
    if (has({"cd-image", "iso9660", "efi.iso", "efi.img", "disk-image", "raw-disk", "qemu-disk", "x-vdi", "x-vmdk", "x-vhd", "virtualbox", "apple-diskimage"}))
        return Disc;
    if (has({"debian.binary-package", "x-deb", "x-rpm", "alpm-package", "flatpak", "vnd.snap"}))
        return Package;
    if (has({"x-sharedlib", "x-object", "x-archive-library"}))
        return Library;
    if (has({"executable", "msdownload", "x-msi", "java-archive", "appimage", "x-desktop", "ms-shortcut"}))
        return Program;
    if (has({"spreadsheet", "excel", "csv", "tab-separated"}))
        return Table;
    if (has({"presentation", "powerpoint"}))
        return Slides;
    if (has({"word", "opendocument.text", "office-document", "rtf", "abiword", "x-tex", "postscript"}))
        return Document;
    if (has({"zip", "-tar", "compress", "rar", "x-7z", "x-xz", "zstd", "lzma", "lz4", "lzip", "x-archive", "x-cpio", "package-x-generic", "x-lha", "x-arj"}))
        return Archive;
    if (has({"pgp", "x-ssh", "x-keepass"}))
        return Key;
    if (has({"x-x509", "pkcs", "pkix", "pem"}))
        return Certificate;
    if (starts("model-") || has({"x-blender", "x-3ds"}))
        return Model;
    if (has({"shellscript", "x-bat", "powershell"}))
        return Script;
    if (has({"json", "xml", "yaml", "toml", "sqlite", "x-sql", "dbase"}) && !has({"xhtml"}))
        return Data;
    if (starts("text-html") || has({"xhtml", "javascript", "typescript", "x-php", "x-ruby", "x-perl", "x-python", "text-css", "x-java", "ecmascript"})
        || (starts("text-x-") && !has({"generic", "log", "readme", "changelog", "authors", "install", "copying", "credits", "subrip", "ssa", "lrc", "microdvd", "nfo"})))
        return Code;
    if (starts("text-") || has({"subrip", "x-ssa", "x-ass"}))
        return Text;
    return Plain;
}

QFont labelFont(qreal px)
{
    QFont f(QStringLiteral("Adwaita Sans"));
    f.setPixelSize(qMax(6, qRound(px)));
    f.setWeight(QFont::DemiBold);
    return f;
}

void drawSheet(QPainter *p, KindId id, const QString &label, qreal w, qreal scale)
{
    const Kind &k = kind(id);
    const bool small = w < 30;
    const QRectF at = Art::sheetRect(w);
    const qreal sw = at.width(), sh = at.height(), x = at.x(), y = at.y(), r = w * 0.075, fold = w * 0.21, middle = x + sw / 2;
    p->setRenderHints(QPainter::Antialiasing | QPainter::TextAntialiasing);

    QPainterPath sheet(QPointF(x + r, y));
    sheet.lineTo(x + sw - fold, y);
    sheet.lineTo(x + sw, y + fold);
    sheet.lineTo(x + sw, y + sh - r);
    sheet.quadTo(x + sw, y + sh, x + sw - r, y + sh);
    sheet.lineTo(x + r, y + sh);
    sheet.quadTo(x, y + sh, x, y + sh - r);
    sheet.lineTo(x, y + r);
    sheet.quadTo(x, y, x + r, y);
    QPainterPath corner(QPointF(x + sw - fold, y));
    corner.lineTo(x + sw - fold, y + fold - r * 0.7);
    corner.quadTo(x + sw - fold, y + fold, x + sw - fold + r * 0.7, y + fold);
    corner.lineTo(x + sw, y + fold);
    corner.closeSubpath();

    if (!small)
        dropShadow(p, sheet, w * 0.015, w * 0.025, 90, scale);
    p->fillPath(sheet, shade(y, y + sh, {{0, k.colour}, {1, k.colour.darker(170)}}));
    p->fillPath(sheet, shade(y, y + sh, {{0, white(80)}, {0.5, white(30)}, {1, white(10)}}));
    rim(p, sheet, white(130), 1);
    p->fillPath(corner, shade(y, y + fold, {{0, white(170)}, {1, white(90)}}));

    // the label sits at the foot of the sheet; a long one is set smaller until it fits
    const bool labelled = !label.isEmpty() && !small && id != Pdf;
    if (labelled) {
        qreal px = w * 0.13;
        QFont font = labelFont(px);
        while (px > 6 && QFontMetricsF(font).horizontalAdvance(label) > sw * 0.84)
            font = labelFont(px -= 1);
        p->setFont(font);
        p->setPen(Qt::white);
        p->drawText(QRectF(x, y + sh * 0.735, sw, w * 0.18), Qt::AlignCenter, label);
    }

    if (id == Pdf && !small) {
        p->setFont(labelFont(w * 0.23));
        p->setPen(Qt::white);
        p->drawText(QRectF(x, y + sh * 0.36, sw, w * 0.3), Qt::AlignCenter, QStringLiteral("PDF"));
    } else if (id == Archive) {
        p->save();
        p->setClipPath(sheet, Qt::IntersectClip);
        p->setPen(Qt::NoPen);
        const qreal tooth = small ? w * 0.08 : w * 0.052, slider = small ? w * 0.2 : w * 0.12;
        const int teeth = small ? 5 : 8;
        p->setBrush(white(210));
        for (int i = 0; i < teeth; ++i)
            p->drawRect(QRectF(middle - (i % 2 ? tooth : 0), y + i * tooth, tooth, tooth));
        p->setBrush(Qt::white);
        const QRectF pull(middle - slider / 2, y + teeth * tooth, slider, slider * 1.25);
        p->drawRoundedRect(pull, slider * 0.2, slider * 0.2);
        p->setBrush(k.colour.darker(140));
        p->drawRoundedRect(QRectF(pull.center().x() - slider * 0.18, pull.y() + slider * 0.6, slider * 0.36, slider * 0.42), 1, 1);
        p->restore();
    } else if (id == Text || (id == Pdf && small)) {
        const qreal lengths[] = {0.36, 0.56, 0.5, 0.56, 0.3};
        const int lines = small || labelled ? 3 : 5;
        const qreal step = small ? 0.17 : 0.115, first = small ? 0.38 : (labelled ? 0.34 : 0.36);
        p->setPen(QPen(white(200), qMax<qreal>(1.3, w * 0.03), Qt::SolidLine, Qt::RoundCap));
        for (int i = 0; i < lines; ++i)
            p->drawLine(QPointF(x + sw * 0.22, y + sh * (first + i * step)), QPointF(x + sw * (0.22 + lengths[i]), y + sh * (first + i * step)));
    } else if (k.glyph != 0) {
        const qreal size = w * (small ? 0.46 : 0.4);
        drawGlyph(p, k.glyph, QRectF(middle - size / 2, y + sh * (small ? 0.33 : (labelled ? 0.27 : 0.34)), size, size), Qt::white);
    }
}

// the names files get for their types, as far as they aren't in the table above
// Devices and folders a system names in more ways than the table has: what to show for the rest of them.
char32_t familyGlyph(const QString &name)
{
    static constexpr struct { const char *start; char32_t glyph; } families[] = {
        {"media-optical", 0xea90}, {"drive-optical", 0xea90},      // disc
        {"media-flash", 0xfc59}, {"drive-removable-media", 0xfc59}, // device-usb
        {"drive-", 0xea88},                                        // database
        {"camera-photo", 0xeb0a}, {"camera-video", 0xeafa},        // photo, movie
        {"multimedia-player", 0xeafc},                             // music
        {"phone-", 0xea8a},                                        // device-mobile
        {"network-", 0xeb54},                                      // world
        {"folder-", 0xeaad},                                       // folder
    };
    for (const auto &f : families)
        if (name.startsWith(QLatin1String(f.start)))
            return f.glyph;
    return 0;
}
}

bool Art::isTypeName(const QString &name)
{
    if (name.endsWith(QLatin1String("-x-generic")) || name.startsWith(QLatin1String("x-office-")))
        return true;
    const qsizetype dash = name.indexOf(QLatin1Char('-'));
    if (dash <= 0)
        return false;
    static const QMimeDatabase types;
    return types.mimeTypeForName(name.left(dash) + QLatin1Char('/') + name.mid(dash + 1)).isValid();
}

namespace {
// a drive lying flat, seen from the front: its lid, and the front with a lamp and a slot. One that can be
// unplugged is smaller and has its cable.
void drawDrive(QPainter *p, qreal w, bool plugged, qreal scale)
{
    const qreal left = w * (plugged ? 0.12 : 0.04), right = w - left, back = w * (plugged ? 0.36 : 0.26), edge = w * 0.53, foot = w * 0.79, r = w * 0.05;
    if (plugged) {
        QPainterPath cable(QPointF(w * 0.5, back + w * 0.02));
        cable.cubicTo(w * 0.5, w * 0.12, w * 0.78, w * 0.3, w * 0.8, w * 0.12);
        p->setBrush(Qt::NoBrush);
        p->setPen(QPen(QColor(0x7f, 0x85, 0x93), w * 0.045, Qt::SolidLine, Qt::RoundCap));
        p->drawPath(cable);
        p->fillPath(rounded(QRectF(w * 0.745, w * 0.03, w * 0.11, w * 0.13), w * 0.02), QColor(0xc4, 0xc8, 0xd2));
        p->setPen(Qt::NoPen);
    }
    const QPainterPath front = rounded(QRectF(left, edge - r, right - left, foot - edge + r), r);
    QPainterPath lid(QPointF(left + w * 0.13, back));
    lid.lineTo(right - w * 0.13, back);
    lid.quadTo(right - w * 0.09, back, right - w * 0.07, back + w * 0.04);
    lid.lineTo(right, edge);
    lid.lineTo(left, edge);
    lid.lineTo(left + w * 0.07, back + w * 0.04);
    lid.quadTo(left + w * 0.09, back, left + w * 0.13, back);
    dropShadow(p, front, w * 0.03, w * 0.035, 100, scale);
    p->fillPath(front, shade(edge, foot, {{0, QColor(0x86, 0x8c, 0x9a)}, {1, QColor(0x55, 0x5a, 0x66)}}));
    p->fillPath(lid, shade(back, edge, {{0, QColor(0xa2, 0xa8, 0xb6)}, {1, QColor(0xc9, 0xce, 0xd9)}}));
    p->fillRect(QRectF(left + r * 0.4, edge - qMax<qreal>(0.5, w * 0.008), right - left - r * 0.8, qMax<qreal>(1, w * 0.018)), white(190));
    const qreal middle = (edge + foot) / 2;
    p->fillPath(rounded(QRectF(left + w * 0.08, middle - w * 0.016, w * 0.3, w * 0.032), w * 0.016), QColor(0, 0, 0, 95));
    p->setBrush(QColor(0xf4, 0xf6, 0xfa));
    p->drawEllipse(QPointF(right - w * 0.1, middle), w * 0.03, w * 0.03);
}

void drawBin(QPainter *p, qreal w, bool full, qreal scale)
{
    const qreal top = w * 0.3, foot = w * 0.92;
    if (full) { // paper sticks out of it
        for (const auto &[x, y, turn] : {std::tuple{0.38, 0.27, -14.0}, std::tuple{0.6, 0.25, 11.0}}) {
            p->save();
            p->translate(w * x, w * y);
            p->rotate(turn);
            p->fillPath(rounded(QRectF(-w * 0.13, -w * 0.15, w * 0.26, w * 0.3), w * 0.025), QColor(0xf3, 0xf4, 0xf7));
            p->restore();
        }
    }
    QPainterPath body(QPointF(w * 0.2, top));
    body.lineTo(w * 0.8, top);
    body.lineTo(w * 0.735, foot - w * 0.05);
    body.quadTo(w * 0.725, foot, w * 0.675, foot);
    body.lineTo(w * 0.325, foot);
    body.quadTo(w * 0.275, foot, w * 0.265, foot - w * 0.05);
    body.closeSubpath();
    dropShadow(p, body, w * 0.02, w * 0.03, 90, scale);
    p->fillPath(body, shade(top, foot, {{0, QColor(0xb9, 0xbf, 0xcc)}, {1, QColor(0x72, 0x78, 0x86)}}));
    rim(p, body, white(120), qMax<qreal>(1, w * 0.014));
    p->setPen(QPen(white(120), qMax<qreal>(1, w * 0.032), Qt::SolidLine, Qt::RoundCap));
    for (const qreal x : {0.385, 0.5, 0.615})
        p->drawLine(QPointF(w * x, top + w * 0.15), QPointF(w * (0.5 + (x - 0.5) * 0.86), foot - w * 0.13));
    p->setPen(Qt::NoPen);
    p->fillPath(rounded(QRectF(w * 0.14, top - w * 0.045, w * 0.72, w * 0.09), w * 0.045), shade(top - w * 0.045, top + w * 0.045, {{0, QColor(0xdd, 0xe0, 0xe8)}, {1, QColor(0xa4, 0xaa, 0xb8)}}));
}
}

bool Art::isPlace(const QString &iconName)
{
    return iconName == QLatin1String("folder") || iconName == QLatin1String("inode-directory") || iconName == QLatin1String("phone") || iconName.startsWith(QLatin1String("user-"))
        || familyGlyph(iconName) != 0;
}

QImage Art::place(const QString &iconName, int px, qreal scale)
{
    QImage i = emptyImage(QSizeF(px, px), scale);
    QPainter p(&i);
    p.setRenderHints(QPainter::Antialiasing | QPainter::SmoothPixmapTransform);
    p.setPen(Qt::NoPen);
    const auto starts = [&](const char *w) { return iconName.startsWith(QLatin1String(w)); };
    const char32_t symbol = Art::glyph(iconName);
    if ((starts("drive-") && !starts("drive-optical")) || starts("media-flash")) {
        drawDrive(&p, px, starts("drive-removable"), scale);
    } else if (starts("user-trash")) {
        drawBin(&p, px, symbol == kFullTrash, scale);
    } else if (iconName == QLatin1String("folder-remote") || (!starts("folder") && !starts("user-") && !starts("inode-"))) {
        const QRectF tile(px * 0.09, px * 0.09, px * 0.82, px * 0.82);
        const QPainterPath shape = rounded(tile, px * 0.2);
        dropShadow(&p, shape, px * 0.02, px * 0.03, 90, scale);
        p.fillPath(shape, shade(tile.top(), tile.bottom(), {{0, QColor(0xb9, 0xbf, 0xcc)}, {1, QColor(0x72, 0x78, 0x86)}}));
        rim(&p, shape, white(150), qMax<qreal>(1, px * 0.014));
        drawGlyph(&p, symbol, QRectF(px * 0.25, px * 0.25, px * 0.5, px * 0.5), Qt::white);
    } else {
        // the folder and its margin fill the square
        const qreal w = px / 1.2, h = w * 0.78, x = (px - w) / 2, y = (px - h) / 2;
        paintFolder(&p, QRectF(x, y, w, h), {}, scale);
        if (symbol != 0 && symbol != glyphs().value(QStringLiteral("folder"))) {
            const qreal s = h * 0.5;
            drawGlyph(&p, symbol, QRectF(px / 2.0 - s / 2, y + h * 0.645 - s / 2, s, s), Qt::white);
        }
    }
    return i;
}

qreal Art::folderMargin(qreal width) { return std::ceil(width * 0.1); }

void Art::drawFolder(QPainter *p, const QRectF &f, const QList<Card> &cards)
{
    // its parts lie over each other and would show through when faded: painted whole, then drawn as one picture
    const qreal scale = p->device()->devicePixelRatio(), m = folderMargin(f.width());
    p->drawImage(f.topLeft() - QPointF(m, m), [&] {
        QList<Card> inside = cards;
        for (Card &c : inside)
            c.rect.translate(-f.topLeft());
        return folder(f.size(), inside, scale);
    }());
}

QImage Art::folder(const QSizeF &size, const QList<Card> &cards, qreal scale)
{
    const qreal m = folderMargin(size.width());
    QImage i = emptyImage(QSizeF(size.width() + 2 * m, size.height() + 2 * m), scale);
    QPainter p(&i);
    p.translate(m, m);
    paintFolder(&p, QRectF(QPointF(0, 0), size), cards, scale);
    return i;
}

QImage Art::file(const QString &iconName, const QString &label, int px, qreal scale)
{
    QImage i = emptyImage(QSizeF(px, px), scale);
    QPainter p(&i);
    drawSheet(&p, kindOf(iconName), label, px, scale);
    return i;
}

QRectF Art::sheetRect(qreal px) { return {px * 0.14, px * 0.03, px * 0.72, px * 0.9}; }

QString Art::label(const QString &fileName)
{
    const qsizetype dot = fileName.lastIndexOf(QLatin1Char('.'));
    if (dot <= 0)
        return {};
    const QString end = fileName.mid(dot + 1);
    if (end.isEmpty() || end.size() > 5 || end.compare(QLatin1String("txt"), Qt::CaseInsensitive) == 0)
        return {};
    bool letters = false;
    for (const QChar c : end) {
        if (!c.isLetterOrNumber())
            return {};
        letters = letters || c.isLetter();
    }
    return letters ? end.toUpper() : QString();
}

char32_t Art::glyph(const QString &iconName)
{
    if (const auto it = glyphs().constFind(iconName); it != glyphs().constEnd())
        return *it;
    if (const char32_t family = familyGlyph(iconName))
        return family;
    if (!isTypeName(iconName))
        return 0;
    const KindId id = kindOf(iconName);
    if (id == Archive)
        return 0xed4e; // file-zip
    return kind(id).glyph != 0 ? kind(id).glyph : 0xeaa2; // file-text
}

QImage Art::line(char32_t glyph, int px, const QColor &colour, qreal scale)
{
    QImage i = emptyImage(QSizeF(px, px), scale);
    QPainter p(&i);
    if (glyph == kFullTrash) { // the bin's body, half see-through: there is something in it
        QColor inside = colour;
        inside.setAlphaF(colour.alphaF() * 0.45f);
        p.setRenderHint(QPainter::Antialiasing);
        const qreal u = px / 24.0;
        p.fillPath(QPainterPath([&] {
            QPainterPath body(QPointF(5 * u, 7 * u));
            body.lineTo(19 * u, 7 * u);
            body.lineTo(18 * u, 21 * u);
            body.lineTo(6 * u, 21 * u);
            body.closeSubpath();
            return body;
        }()), inside);
        glyph = kTrash;
    }
    drawGlyph(&p, glyph, QRectF(0, 0, px, px), colour);
    return i;
}
