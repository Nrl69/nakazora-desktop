#pragma once

#include "paintedview.h"

// The details view: one row per item, its name first and then the columns the QML header names.
class PaintedList : public PaintedView
{
    Q_OBJECT
    // [key, title, width, sortKey] per column after the name (as FileList.qml lays its header out)
    Q_PROPERTY(QVariantList columns READ columns WRITE setColumns NOTIFY columnsChanged)
    // how wide the name column is
    Q_PROPERTY(qreal nameWidth READ nameWidth WRITE setNameWidth NOTIFY nameWidthChanged)
    Q_PROPERTY(int rowHeight READ rowHeight CONSTANT)

public:
    explicit PaintedList(QQuickItem *parent = nullptr);

    QVariantList columns() const { return m_columnsIn; }
    void setColumns(const QVariantList &columns);
    qreal nameWidth() const { return m_nameW; }
    void setNameWidth(qreal w);
    int rowHeight() const { return kRowH; }

    int rowAt(qreal x, qreal y) const override;
    QList<int> rowsInRect(const QRectF &rect) const override;
    bool onContent(qreal x, qreal y) const override;
    bool nameIsCut(int row) override;
    QRectF rowRect(int row) const override;

Q_SIGNALS:
    void columnsChanged();
    void nameWidthChanged();

protected:
    std::unique_ptr<Frame> buildFrame() override;
    void forget(int first, int last) override;
    qreal bodyHeight(int rows) const override { return rows * qreal(kRowH); }
    void rowsBetween(const Section &s, qreal from, qreal to, int &first, int &last) const override;

private:
    static constexpr int kRowH = 30;
    enum Key { Modified, Type, Size, Length, Origin, Deleted, Unknown };
    struct Column {
        Key key = Unknown;
        int width = 0;
    };
    // the texts of a row, laid out once
    struct Texts {
        QStaticText name;
        qreal nameWidth = 0;    // kept apart: the texts themselves belong to the frames
        QList<QStaticText> cells;
    };
    const Texts &textsFor(int row);
    QString cellText(Key key, const Item &d) const;

    QVariantList m_columnsIn;
    QList<Column> m_columns;
    QHash<int, Texts> m_texts;
    qreal m_nameW = 160;
};
