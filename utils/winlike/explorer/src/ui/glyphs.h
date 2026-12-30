// The small symbols of the window. The icon theme gives those with a picture:
// places, commands, the pin, the results, the view buttons. If it has none, we
// draw it. We always draw the lines of the address row and the signs of a drag,
// because their points are measured on Windows. None is a copy of a Microsoft file.
#pragma once
#include <QColor>
#include <QPointF>
#include <QRect>
class QPainter;
class QString;
class QUrl;

namespace Glyphs {
void chevronRight(QPainter &p, QPointF c, const QColor &col);
void chevronDown(QPainter &p, QPointF c, const QColor &col);
void chevronDownLarge(QPainter &p, QPointF c, const QColor &col);
void overflow(QPainter &p, QPointF c, const QColor &col);
void arrowBack(QPainter &p, QPointF c, const QColor &col, bool forward);
void arrowUp(QPainter &p, QPointF c, const QColor &col);
void cross(QPainter &p, QPointF c, const QColor &col, double width = 1.6);
void refresh(QPainter &p, QPointF c, const QColor &col);
void go(QPainter &p, QPointF c, const QColor &col); // in place of Refresh, for a text that is not open
// 16 x 16 at r. Icon themes draw this size in one dark colour, which a dark
// bar hides. Thus we draw our own.
void folder(QPainter &p, const QRect &r);
// 0 Quick access, 1 This PC, 2 Network. 16 x 16 at r.
void place(QPainter &p, const QRect &r, int which);
// The symbol of a command (commands.h). 16 x 16 at r.
void command(QPainter &p, const QRect &r, const QString &id, const QColor &col);
// The symbol of a pinned folder. 11 x 10, from this point.
void pin(QPainter &p, QPoint at);
// The symbol of the search results. 16 x 16 at r.
void results(QPainter &p, const QRect &r);
// The arrow of a link, in the label of a drag. 8 x 11 at the point.
void linkArrow(QPainter &p, QPoint at);
// The other signs of that label, at its corner: a move, a copy, and a drop that is not possible.
void moveArrow(QPainter &p);
void plus(QPainter &p);
void forbidden(QPainter &p);
// The Details button of the status bar. 16 x 13, from this point.
void details(QPainter &p, QPoint at);
// The Large icons button of the status bar. 14 x 11, from this point.
void largeIcons(QPainter &p, QPoint at);
// The symbol of a place: a virtual place has its own, and all others are folders.
void ofPlace(QPainter &p, const QRect &r, const QUrl &place);
void magnifier(QPainter &p, QPointF c, const QColor &col);
}
