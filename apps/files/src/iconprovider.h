#pragma once

#include <QQuickImageProvider>

// image://icon/<theme icon name>?<size>: icons from the system icon theme, so file types look like they do in other apps.
class IconProvider : public QQuickImageProvider
{
public:
    IconProvider();
    QPixmap requestPixmap(const QString &id, QSize *size, const QSize &requestedSize) override;
};
