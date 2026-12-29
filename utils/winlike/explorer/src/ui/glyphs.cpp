#include "glyphs.h"
#include <QIcon>
#include <QHash>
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
void Glyphs::cross(QPainter &p, QPointF c, const QColor &col)
{
    QPainterPath path;
    path.moveTo(c + QPointF(-3.5, -3.5));
    path.lineTo(c + QPointF(3.5, 3.5));
    path.moveTo(c + QPointF(3.5, -3.5));
    path.lineTo(c + QPointF(-3.5, 3.5));
    stroke(p, col, 1.6, path);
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

void Glyphs::place(QPainter &p, const QRect &r, int which)
{
    const QPoint o = r.topLeft();
    const QColor blue(0x2e87cf), sky(0x7cc4f4), grey(0x9aa4ad);
    p.save();
    if (which == 0) { // a star
        p.setRenderHint(QPainter::Antialiasing);
        p.setPen(Qt::NoPen);
        p.setBrush(blue);
        p.translate(o);
        const QPointF star[] = {{8, 1}, {10.1, 5.8}, {15.2, 6.3}, {11.3, 9.7}, {12.5, 14.8}, {8, 12.1}, {3.5, 14.8}, {4.7, 9.7}, {0.8, 6.3}, {5.9, 5.8}};
        p.drawPolygon(star, 10);
    } else { // a screen, and a cable below it for the network
        p.fillRect(QRect(o + QPoint(1, 2), QSize(14, 9)), grey);
        p.fillRect(QRect(o + QPoint(2, 3), QSize(12, 7)), which == 1 ? sky : blue);
        p.fillRect(QRect(o + QPoint(7, 11), QSize(2, 2)), grey);
        p.fillRect(QRect(o + QPoint(which == 1 ? 4 : 0, 13), QSize(which == 1 ? 8 : 16, 1)), which == 1 ? grey : blue);
    }
    p.restore();
}
void Glyphs::command(QPainter &p, const QRect &r, const QString &id, const QColor &col)
{
    const QPoint o = r.topLeft();
    if (id == QLatin1String("properties")) { // a page with a red tick
        p.fillRect(QRect(o + QPoint(2, 1), QSize(12, 14)), QColor(0x8f9296));
        p.fillRect(QRect(o + QPoint(3, 2), QSize(10, 12)), QColor(0xf8f9fa));
        p.save();
        p.setRenderHint(QPainter::Antialiasing);
        p.setPen(QPen(QColor(0xe8590c), 1.8));
        p.drawPolyline(QList<QPointF>{o + QPointF(5, 8), o + QPointF(7.2, 10.5), o + QPointF(11, 5)});
        p.restore();
        return;
    }
    if (id == QLatin1String("newFolder")) {
        folder(p, r);
        return;
    }
    // The icon theme gives the others. The user can thus change them.
    static const QHash<QString, QString> theme{
        {QStringLiteral("undo"), QStringLiteral("edit-undo")}, {QStringLiteral("copy"), QStringLiteral("edit-copy")},
        {QStringLiteral("cut"), QStringLiteral("edit-cut")}, {QStringLiteral("paste"), QStringLiteral("edit-paste")},
        {QStringLiteral("delete"), QStringLiteral("edit-delete")}, {QStringLiteral("rename"), QStringLiteral("edit-rename")},
        {QStringLiteral("refresh"), QStringLiteral("view-refresh")}, {QStringLiteral("open"), QStringLiteral("document-open")}};
    const QIcon icon = QIcon::fromTheme(theme.value(id));
    if (!icon.isNull()) {
        icon.paint(&p, r);
        return;
    }
    p.setPen(col); // no symbol yet: the first letter
    p.drawText(r, Qt::AlignCenter, id.left(1).toUpper());
}
