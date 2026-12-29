#pragma once

#include <QQuickImageProvider>

// image://icon/fluent/<name>?<hex colour>  - one of the bundled Fluent UI System Icons, recoloured (they are drawn in one colour)
// image://icon/app/<theme icon name or absolute path> - an application icon from the icon theme
class IconProvider : public QQuickImageProvider
{
public:
    IconProvider();
    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override;
};
