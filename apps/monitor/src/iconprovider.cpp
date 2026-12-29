#include "iconprovider.h"

#include <QFile>
#include <QIcon>
#include <QPainter>
#include <QSvgRenderer>

IconProvider::IconProvider()
    : QQuickImageProvider(QQuickImageProvider::Image)
{
}

QImage IconProvider::requestImage(const QString &id, QSize *size, const QSize &requestedSize)
{
    const int px = requestedSize.width() > 0 ? requestedSize.width() : 20;
    QImage img(px, px, QImage::Format_ARGB32_Premultiplied);
    img.fill(Qt::transparent);
    if (size)
        *size = img.size();

    if (id.startsWith(QLatin1String("fluent/"))) {
        const int q = id.indexOf(QLatin1Char('?'));
        const QString name = id.mid(7, q < 0 ? -1 : q - 7);
        const QColor color(q < 0 ? QStringLiteral("#ffffff") : QLatin1Char('#') + id.mid(q + 1));
        QSvgRenderer svg(QStringLiteral(":/icons/%1.svg").arg(name));
        if (!svg.isValid())
            return img;
        QPainter p(&img);
        p.setRenderHint(QPainter::Antialiasing);
        svg.render(&p, QRectF(0, 0, px, px));
        // the icons are single-colour shapes: keep their alpha, paint the colour over them
        p.setCompositionMode(QPainter::CompositionMode_SourceIn);
        p.fillRect(img.rect(), color);
        return img;
    }

    QString name = id.startsWith(QLatin1String("app/")) ? id.mid(4) : id;
    QIcon icon;
    if (name.startsWith(QLatin1Char('/')))
        icon = QIcon(name);
    else if (!name.isEmpty())
        icon = QIcon::fromTheme(name);
    if (icon.isNull())
        icon = QIcon::fromTheme(name.toLower());
    if (icon.isNull())
        icon = QIcon::fromTheme(QStringLiteral("application-x-executable"));
    if (icon.isNull())
        return img;
    QPainter p(&img);
    icon.paint(&p, img.rect());
    return img;
}
