// The small symbols of the address row. We draw them. They are not copies of
// Microsoft files. Each function takes the centre of the symbol.
#pragma once
#include <QColor>
#include <QPointF>
#include <QRect>
class QPainter;
class QString;

namespace Glyphs {
void chevronRight(QPainter &p, QPointF c, const QColor &col);
void chevronDown(QPainter &p, QPointF c, const QColor &col);
void chevronDownLarge(QPainter &p, QPointF c, const QColor &col);
void overflow(QPainter &p, QPointF c, const QColor &col);
void arrowBack(QPainter &p, QPointF c, const QColor &col, bool forward);
void arrowUp(QPainter &p, QPointF c, const QColor &col);
void cross(QPainter &p, QPointF c, const QColor &col);
void refresh(QPainter &p, QPointF c, const QColor &col);
// 16 x 16 at r. Icon themes draw this size in one dark colour, which a dark
// bar hides. Thus we draw our own.
void folder(QPainter &p, const QRect &r);
// 0 Quick access, 1 This PC, 2 Network. 16 x 16 at r.
void place(QPainter &p, const QRect &r, int which);
// The symbol of a command (commands.h). 16 x 16 at r.
void command(QPainter &p, const QRect &r, const QString &id, const QColor &col);
void magnifier(QPainter &p, QPointF c, const QColor &col);
}
