// The small symbols of the address row. We draw them. They are not copies of
// Microsoft files. Each function takes the centre of the symbol.
#pragma once
#include <QColor>
#include <QPointF>
#include <QRect>
class QPainter;

namespace Glyphs {
void chevronRight(QPainter &p, QPointF c, const QColor &col);
void chevronDown(QPainter &p, QPointF c, const QColor &col);
void chevronDownLarge(QPainter &p, QPointF c, const QColor &col);
void overflow(QPainter &p, QPointF c, const QColor &col);
void arrowBack(QPainter &p, QPointF c, const QColor &col, bool forward);
void arrowUp(QPainter &p, QPointF c, const QColor &col);
void refresh(QPainter &p, QPointF c, const QColor &col);
// 16 x 16 at r. Icon themes draw this size in one dark colour, which a dark
// bar hides. Thus we draw our own.
void folder(QPainter &p, const QRect &r);
void magnifier(QPainter &p, QPointF c, const QColor &col);
}
