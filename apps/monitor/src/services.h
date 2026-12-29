#pragma once

// Services: systemd system and user services over D-Bus, view only (services are not started or stopped from here).

#include <QObject>
#include <QVariantList>

class Services : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList items READ items NOTIFY changed)

public:
    explicit Services(QObject *parent = nullptr);
    QVariantList items() const { return m_items; }
    Q_INVOKABLE void refresh();

signals:
    void changed();

private:
    QVariantList m_items;
};
