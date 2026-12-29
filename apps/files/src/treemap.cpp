#include "treemap.h"

#include <algorithm>
#include <cmath>
#include <limits>

namespace {
// the worst side ratio in a row of areas laid along a side of length `side`
double worst(const QList<double> &row, double side)
{
    if (row.isEmpty() || side <= 0)
        return std::numeric_limits<double>::max();
    double sum = 0, mx = 0, mn = std::numeric_limits<double>::max();
    for (double a : row) {
        sum += a;
        mx = std::max(mx, a);
        mn = std::min(mn, a);
    }
    if (mn <= 0)
        return std::numeric_limits<double>::max();
    const double s2 = side * side, sum2 = sum * sum;
    return std::max(s2 * mx / sum2, sum2 / (s2 * mn));
}
}

QList<QRectF> Treemap::layout(const QList<double> &sizes, const QRectF &area)
{
    QList<QRectF> out(sizes.size(), QRectF(area.topLeft(), QSizeF(0, 0)));
    double total = 0;
    for (double s : sizes)
        total += std::max(0.0, s);
    if (total <= 0 || area.width() <= 0 || area.height() <= 0)
        return out;
    // areas in pixels
    const double scale = area.width() * area.height() / total;
    QRectF free = area;
    qsizetype i = 0;
    const qsizetype n = sizes.size();
    while (i < n && sizes.at(i) > 0) {
        const double side = std::min(free.width(), free.height());
        QList<double> row;
        qsizetype j = i;
        // grow the row while that makes its worst rectangle more square
        while (j < n && sizes.at(j) > 0) {
            QList<double> next = row;
            next.append(sizes.at(j) * scale);
            if (!row.isEmpty() && worst(next, side) > worst(row, side))
                break;
            row = next;
            ++j;
        }
        double rowArea = 0;
        for (double a : row)
            rowArea += a;
        const bool wide = free.width() >= free.height(); // the row stands along the shorter (left or top) side
        const double thick = rowArea / side;
        double pos = 0;
        for (qsizetype k = 0; k < row.size(); ++k) {
            const double len = row.at(k) / thick;
            out[i + k] = wide ? QRectF(free.x(), free.y() + pos, thick, len) : QRectF(free.x() + pos, free.y(), len, thick);
            pos += len;
        }
        if (wide)
            free.setLeft(free.left() + thick);
        else
            free.setTop(free.top() + thick);
        i = j;
    }
    return out;
}
