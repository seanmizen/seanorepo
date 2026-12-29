#include "selectionbox.h"
#include <QApplication>
#include <QPainter>
#include <QStyle>
#include <QRubberBand>
#include <QStyleOption>

void drawSelectionBox(QPainter &p, const QRect &r)
{
    if (QStyle *s = QApplication::style(); s->objectName() == QLatin1String("winlike")) {
        QStyleOptionRubberBand o;
        o.rect = r;
        o.shape = QRubberBand::Rectangle;
        o.palette = QApplication::palette();
        s->drawControl(QStyle::CE_RubberBand, &o, &p);
        return;
    }
    const QColor edge(0x0078d7), fill(0, 102, 204, 85);
    p.fillRect(r.adjusted(1, 1, -1, -1), fill);
    p.fillRect(QRect(r.x(), r.y(), r.width(), 1), edge);
    p.fillRect(QRect(r.x(), r.bottom(), r.width(), 1), edge);
    p.fillRect(QRect(r.x(), r.y(), 1, r.height()), edge);
    p.fillRect(QRect(r.right(), r.y(), 1, r.height()), edge);
}
