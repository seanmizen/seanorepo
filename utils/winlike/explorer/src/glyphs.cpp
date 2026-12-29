#include "glyphs.h"
#include <QPainter>
#include <QPainterPath>

static void stroke(QPainter &p, const QColor &col, double w, const QPainterPath &path)
{
    p.save();
    p.setRenderHint(QPainter::Antialiasing);
    p.setPen(QPen(col, w, Qt::SolidLine, Qt::FlatCap, Qt::MiterJoin));
    p.setBrush(Qt::NoBrush);
    p.drawPath(path);
    p.restore();
}
static QPainterPath lines(std::initializer_list<QPointF> pts, QPointF c)
{
    QPainterPath path;
    bool first = true;
    for (const QPointF &q : pts) {
        first ? path.moveTo(q + c) : path.lineTo(q + c);
        first = false;
    }
    return path;
}

// The points and the widths come from the pixels of Windows 10 at 100%.
void Glyphs::chevronRight(QPainter &p, QPointF c, const QColor &col)
{
    stroke(p, col, 1.6, lines({{-1.5, -2.6}, {1.1, 0}, {-1.5, 2.6}}, c));
}
void Glyphs::chevronDown(QPainter &p, QPointF c, const QColor &col)
{
    stroke(p, col, 1.6, lines({{-2.6, -1.5}, {0, 1.1}, {2.6, -1.5}}, c));
}
void Glyphs::chevronDownLarge(QPainter &p, QPointF c, const QColor &col)
{
    stroke(p, col, 1.65, lines({{-4.1, -2.6}, {0, 1.5}, {4.1, -2.6}}, c));
}
void Glyphs::overflow(QPainter &p, QPointF c, const QColor &col)
{
    stroke(p, col, 1.3, lines({{-0.4, -3}, {-3.4, 0}, {-0.4, 3}}, c));
    stroke(p, col, 1.3, lines({{3.4, -3}, {0.4, 0}, {3.4, 3}}, c));
}
void Glyphs::arrowBack(QPainter &p, QPointF c, const QColor &col, bool forward)
{
    const double d = forward ? -1 : 1;
    QPainterPath path = lines({{1.8 * d, -5.3}, {-3.5 * d, 0}, {1.8 * d, 5.3}}, c);
    // In Windows the line of the Forward arrow is 1 px longer.
    path.addPath(lines({{-3.5 * d, 0}, {forward ? -7.5 : 6.5, 0}}, c));
    stroke(p, col, 2, path);
}
void Glyphs::arrowUp(QPainter &p, QPointF c, const QColor &col)
{
    QPainterPath path = lines({{-5.3, 0.8}, {0, -4.5}, {5.3, 0.8}}, c);
    path.addPath(lines({{0, -4.5}, {0, 6.5}}, c));
    stroke(p, col, 2, path);
}
void Glyphs::refresh(QPainter &p, QPointF c, const QColor &col)
{
    QPainterPath arc;
    const QRectF r(c.x() - 3.95, c.y() - 3.45, 7.9, 7.9);
    arc.arcMoveTo(r, 47);
    arc.arcTo(r, 47, -302);
    stroke(p, col, 1.8, arc);
    stroke(p, col, 1.4, lines({{-4, -4.8}, {0.3, -4.8}, {0.3, -0.5}}, c));
}
void Glyphs::magnifier(QPainter &p, QPointF c, const QColor &col)
{
    QPainterPath path;
    path.addEllipse(c + QPointF(2, -2), 3, 3);
    stroke(p, col, 1.8, path);
    stroke(p, col, 1.74, lines({{-0.4, 0.4}, {-4.8, 4.8}}, c));
}
void Glyphs::folder(QPainter &p, const QRect &r)
{
    const QPoint o = r.topLeft();
    const QColor back(0xd9a72e), front(0xffdc7c), light(0xffe9a8);
    p.fillRect(QRect(o + QPoint(1, 2), QSize(6, 2)), back);
    p.fillRect(QRect(o + QPoint(1, 4), QSize(14, 10)), back);
    p.fillRect(QRect(o + QPoint(1, 6), QSize(14, 8)), front);
    p.fillRect(QRect(o + QPoint(1, 6), QSize(14, 1)), light);
}
