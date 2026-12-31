#include "iconprovider.h"

#include "art.h"

#include <QIcon>
#include <QImage>
#include <QPainter>

IconProvider::IconProvider()
    : QQuickImageProvider(QQuickImageProvider::Pixmap)
{
}

namespace {
// Papirus (and Breeze) draw their toolbar icons with a CSS colour that Qt's SVG renderer ignores, so they come out
// black. A black-ish icon is useless on a dark window: recolour it to the text colour, keeping its shape (alpha).
// Only a plain dark glyph is recoloured: an icon that is dark overall but has light parts (a terminal with its
// prompt) would turn into a flat white shape, so it is left as it is.
bool isDark(const QImage &img)
{
    qint64 sum = 0, sumSq = 0;
    int n = 0;
    for (int y = 0; y < img.height(); ++y) {
        const QRgb *line = reinterpret_cast<const QRgb *>(img.constScanLine(y));
        for (int x = 0; x < img.width(); ++x) {
            if (qAlpha(line[x]) > 160) {
                const int g = qGray(line[x]);
                sum += g;
                sumSq += qint64(g) * g;
                ++n;
            }
        }
    }
    if (n == 0)
        return false;
    const double mean = double(sum) / n;
    const double variance = double(sumSq) / n - mean * mean;
    return mean < 80 && variance < 600; // 600 ≈ a spread of 25 grey levels
}
}

QPixmap IconProvider::requestPixmap(const QString &id, QSize *size, const QSize &requestedSize)
{
    // <name>?<size>  or  <name>?<size>&<hex tint>
    const int q = id.indexOf(QLatin1Char('?'));
    QString name = q < 0 ? id : id.left(q);
    QString rest = q < 0 ? QString() : id.mid(q + 1);
    QString tint;
    bool force = false;
    const int amp = rest.indexOf(QLatin1Char('&'));
    if (amp >= 0) {
        tint = rest.mid(amp + 1);
        rest = rest.left(amp);
        if (tint.startsWith(QLatin1Char('!'))) { // "!hex": recolour whatever the icon looks like (toolbar glyphs)
            force = true;
            tint.remove(0, 1);
        }
    }
    int px = rest.toInt();
    if (requestedSize.width() > 0)
        px = requestedSize.width();
    if (px <= 0)
        px = 32;
    // our own icons first: <type>@<ending> is the picture for a file or folder, a plain name with a colour a line icon
    const auto give = [&](const QImage &img) {
        if (size)
            *size = img.size();
        return QPixmap::fromImage(img);
    };
    if (const int at = name.indexOf(QLatin1Char('@')); at >= 0) {
        const QString type = name.left(at);
        // Icon.qml asks for twice the size it shows, and on a scaled screen Qt for more than that: drawn for the size
        // it is seen at, or a small one gets details (a label) nobody can read
        const int seen = qMax(1, (rest.toInt() > 0 ? rest.toInt() : px) / 2);
        const qreal scale = qreal(px) / seen;
        if (Art::isPlace(type) || Art::isTypeName(type) || !QIcon::hasThemeIcon(type)) {
            QImage img = Art::isPlace(type) ? Art::place(type, seen, scale) : Art::file(type, Art::label(QStringLiteral("x.") + name.mid(at + 1)), seen, scale);
            img.setDevicePixelRatio(1);
            return give(img);
        }
        name = type; // a program's file carries the program's own icon
    }
    if (const char32_t glyph = tint.isEmpty() ? 0 : Art::glyph(name))
        return give(Art::line(glyph, px, QColor(QStringLiteral("#") + tint)));
    QIcon icon = QIcon::fromTheme(name);
    if (icon.isNull())
        icon = QIcon::fromTheme(QStringLiteral("application-x-generic"));
    if (icon.isNull())
        icon = QIcon::fromTheme(QStringLiteral("unknown"));
    QPixmap pm = icon.pixmap(QSize(px, px));
    if (!tint.isEmpty() && !pm.isNull()) {
        QImage img = pm.toImage().convertToFormat(QImage::Format_ARGB32);
        if (force || isDark(img)) {
            QPainter p(&img);
            p.setCompositionMode(QPainter::CompositionMode_SourceIn);
            p.fillRect(img.rect(), QColor(QStringLiteral("#") + tint));
            p.end();
            pm = QPixmap::fromImage(img);
        }
    }
    if (size)
        *size = pm.size();
    return pm;
}
