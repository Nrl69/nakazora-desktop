#pragma once

#include <QList>
#include <QRectF>

// Squarified treemap (Bruls, Huizing, van Wijk 2000): rectangles with areas in proportion to `sizes`, as close to
// squares as the order allows, filling `area` exactly. `sizes` must be sorted biggest first; zero sizes get empty
// rectangles. The result is in the same order as `sizes`.
namespace Treemap {
QList<QRectF> layout(const QList<double> &sizes, const QRectF &area);
}
