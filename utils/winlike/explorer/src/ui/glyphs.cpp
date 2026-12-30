#include "glyphs.h"
#include "location.h"
#include <QIcon>
#include <QHash>
#include <QPainter>
#include <QPainterPath>
#include <QUrl>

static void stroke(QPainter &p, const QColor &col, double w, const QPainterPath &path)
{
    p.save();
    p.setRenderHint(QPainter::Antialiasing);
    p.setPen(QPen(col, w, Qt::SolidLine, Qt::FlatCap, Qt::MiterJoin));
    p.setBrush(Qt::NoBrush);
    p.drawPath(path);
    p.restore();
}
static QPainterPath lines(std::initializer_list<QPointF> pts, QPointF c = {})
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
void Glyphs::go(QPainter &p, QPointF c, const QColor &col)
{
    QPainterPath path = lines({{1, -4.2}, {5.2, 0}, {1, 4.2}}, c);
    path.addPath(lines({{-5.5, 0}, {5.2, 0}}, c));
    stroke(p, col, 1.7, path);
}
void Glyphs::arrowUp(QPainter &p, QPointF c, const QColor &col)
{
    QPainterPath path = lines({{-5.3, 0.8}, {0, -4.5}, {5.3, 0.8}}, c);
    path.addPath(lines({{0, -4.5}, {0, 6.5}}, c));
    stroke(p, col, 2, path);
}
void Glyphs::cross(QPainter &p, QPointF c, const QColor &col, double width)
{
    QPainterPath path;
    path.moveTo(c + QPointF(-3.5, -3.5));
    path.lineTo(c + QPointF(3.5, 3.5));
    path.moveTo(c + QPointF(3.5, -3.5));
    path.lineTo(c + QPointF(-3.5, 3.5));
    stroke(p, col, width, path);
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
// The picture of the icon set. False: the set does not have it, so we draw ours.
static bool themed(QPainter &p, const QRect &r, const QString &name)
{
    const QIcon icon = QIcon::fromTheme(name);
    if (icon.isNull())
        return false;
    icon.paint(&p, r);
    return true;
}
void Glyphs::folder(QPainter &p, const QRect &r)
{
    if (themed(p, r, QStringLiteral("folder")))
        return;
    p.save(); // a system without icon themes
    p.translate(r.topLeft());
    p.scale(r.width() / 16.0, r.height() / 16.0);
    p.fillRect(QRect(1, 2, 6, 2), QColor(0xd9a72e));
    p.fillRect(QRect(1, 4, 14, 2), QColor(0xd9a72e));
    p.fillRect(QRect(1, 6, 14, 8), QColor(0xffdc7c));
    p.restore();
}

void Glyphs::place(QPainter &p, const QRect &r, int which)
{
    static const QString Names[] = {QStringLiteral("favorites"), QStringLiteral("computer"), QStringLiteral("network-workgroup")};
    if (themed(p, r, Names[which]))
        return;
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
    if (id == QLatin1String("newFolder")) {
        folder(p, r);
        return;
    }
    // The icon theme gives the others. The user can thus change them.
    static const QHash<QString, QString> theme{
        {QStringLiteral("undo"), QStringLiteral("edit-undo")}, {QStringLiteral("copy"), QStringLiteral("edit-copy")},
        {QStringLiteral("cut"), QStringLiteral("edit-cut")}, {QStringLiteral("paste"), QStringLiteral("edit-paste")},
        {QStringLiteral("delete"), QStringLiteral("edit-delete")}, {QStringLiteral("rename"), QStringLiteral("edit-rename")},
        {QStringLiteral("refresh"), QStringLiteral("view-refresh")}, {QStringLiteral("open"), QStringLiteral("document-open")},
        {QStringLiteral("properties"), QStringLiteral("document-properties")}};
    if (themed(p, r, theme.value(id)))
        return;
    if (id == QLatin1String("properties")) { // a page with a red tick
        const QPoint o = r.topLeft();
        p.fillRect(QRect(o + QPoint(2, 1), QSize(12, 14)), QColor(0x8f9296));
        p.fillRect(QRect(o + QPoint(3, 2), QSize(10, 12)), QColor(0xf8f9fa));
        p.save();
        p.setRenderHint(QPainter::Antialiasing);
        p.setPen(QPen(QColor(0xe8590c), 1.8));
        p.drawPolyline(QList<QPointF>{o + QPointF(5, 8), o + QPointF(7.2, 10.5), o + QPointF(11, 5)});
        p.restore();
        return;
    }
    p.setPen(col); // no symbol yet: the first letter
    p.drawText(r, Qt::AlignCenter, id.left(1).toUpper());
}

void Glyphs::pin(QPainter &p, QPoint at)
{
    if (themed(p, QRect(at - QPoint(2, 3), QSize(16, 16)), QStringLiteral("window-pin")))
        return;
    p.save();
    p.setRenderHint(QPainter::Antialiasing);
    p.translate(at);
    p.setPen(Qt::NoPen);
    p.setBrush(QColor(0x95a0a6));
    const QPointF head[] = {{7.2, 0}, {11, 3.8}, {7.6, 6.2}, {7.4, 8.4}, {6.2, 9.4}, {4.3, 7.4}, {0.8, 10}, {0, 9.2}, {3, 6}, {0.6, 4}, {2, 3}, {5, 2.9}};
    p.drawPolygon(head, 12);
    p.restore();
}
void Glyphs::results(QPainter &p, const QRect &r)
{
    if (themed(p, r, QStringLiteral("folder-saved-search")))
        return;
    const QColor edge(0x7ed3fc), low(0x39a0e7), fill(0x7dd5ff), light(0xb7e6f9);
    p.save();
    p.translate(r.topLeft());
    for (const QPoint &o : {QPoint(4, 0), QPoint(2, 1), QPoint(0, 2)}) { // three pages, the first in front
        const QRect page(o, QSize(10, 12));
        QLinearGradient g(page.topLeft(), page.bottomRight());
        g.setColorAt(0, QColor(0x94dfff));
        g.setColorAt(1, QColor(0x6bcdff));
        p.fillRect(page, low);
        p.fillRect(page.adjusted(0, 0, -1, -1), edge);
        p.fillRect(page.adjusted(1, 1, -1, -1), o.x() ? QBrush(fill) : QBrush(g));
    }
    p.fillRect(QRect(1, 3, 1, 10), light);
    p.fillRect(QRect(1, 3, 8, 1), light);
    p.restore();
}
void Glyphs::linkArrow(QPainter &p, QPoint at)
{
    const QColor col(0x1141cf);
    QPainterPath hook;
    hook.moveTo(5.4, 1.4);
    hook.cubicTo(-0.4, 5, -0.6, 10.3, 3.4, 10);
    hook.quadTo(5.4, 10, 6.4, 8.4);
    stroke(p, col, 1.3, hook.translated(at));
    stroke(p, col, 1.3, lines({{0.8, 0.6}, {5.4, 0.6}, {5.4, 5}}, at));
}
void Glyphs::moveArrow(QPainter &p)
{
    const QColor col(0x0033cc);
    stroke(p, col, 1.2, lines({{2.5, 9.5}, {14, 9.5}}));
    stroke(p, col, 1.4, lines({{8.6, 4.4}, {14, 9.5}, {8.6, 14.8}}));
}
void Glyphs::plus(QPainter &p)
{
    p.fillRect(QRect(9, 5, 2, 10), QColor(0x0033cc));
    p.fillRect(QRect(5, 9, 10, 2), QColor(0x0033cc));
}
void Glyphs::forbidden(QPainter &p)
{
    QPainterPath ring;
    ring.addEllipse(QPointF(10, 9.5), 5.5, 5.5);
    stroke(p, QColor(0xcc0000), 1.3, ring);
    stroke(p, QColor(0xcc0000), 1.3, lines({{6.2, 5.7}, {13.8, 13.3}}));
}
void Glyphs::details(QPainter &p, QPoint at)
{
    if (themed(p, QRect(at - QPoint(0, 1), QSize(16, 16)), QStringLiteral("view-list-details")))
        return;
    const uint dots[] = {0x5f8a7a, 0x6da5fe, 0xd32f2f};
    for (int i = 0; i < 3; ++i) {
        const QPoint o = at + QPoint(0, 4 * i);
        p.fillRect(QRect(o, QSize(5, 5)), QColor(0xa5a5a5));
        p.fillRect(QRect(o + QPoint(1, 1), QSize(3, 3)), Qt::white);
        p.fillRect(QRect(o + QPoint(2, 2), QSize(1, 1)), QColor(dots[i]));
        p.fillRect(QRect(o + QPoint(6, 2), QSize(4, 1)), QColor(0x767676));
        p.fillRect(QRect(o + QPoint(12, 2), QSize(4, 1)), QColor(0x767676));
    }
}
void Glyphs::largeIcons(QPainter &p, QPoint at)
{
    if (themed(p, QRect(at - QPoint(1, 2), QSize(16, 16)), QStringLiteral("view-list-icons")))
        return;
    p.fillRect(QRect(at, QSize(14, 11)), QColor(0xa5a5a5));
    p.fillRect(QRect(at + QPoint(1, 1), QSize(12, 9)), Qt::white);
    // Our own small picture: the sky, a hill and the water.
    const QPoint o = at + QPoint(2, 2);
    p.fillRect(QRect(o, QSize(10, 2)), QColor(0x6da5fe));
    p.fillRect(QRect(o + QPoint(0, 2), QSize(10, 2)), QColor(0xcfe6fd));
    p.fillRect(QRect(o + QPoint(0, 3), QSize(6, 2)), QColor(0x5f8a7a));
    p.fillRect(QRect(o + QPoint(6, 4), QSize(4, 1)), QColor(0x8fb0a6));
    p.fillRect(QRect(o + QPoint(0, 5), QSize(10, 2)), QColor(0x5584b4));
}
void Glyphs::ofPlace(QPainter &p, const QRect &r, const QUrl &url)
{
    static const QString Bin = QStringLiteral("user-trash");
    if (url == Location::recycleBin() && QIcon::hasThemeIcon(Bin))
        QIcon::fromTheme(Bin).paint(&p, r);
    else if (!Location::isVirtual(url))
        folder(p, r);
    else
        place(p, r, url == Location::quickAccess() ? 0 : url == Location::thisPc() ? 1 : 2);
}
