#include "partbutton.h"
#include <QKeyEvent>
#include <QPainter>

PartButton::PartButton(const QString &name, QWidget *parent)
    : QAbstractButton(parent)
{
    setAccessibleName(name);
    setFocusPolicy(Qt::TabFocus);
    setAttribute(Qt::WA_TransparentForMouseEvents);
}
void PartButton::paintEvent(QPaintEvent *)
{
    if (!hasFocus()) // only the keys give the focus
        return;
    QPainter p(this);
    p.setPen(m_frame);
    p.drawRect(rect().adjusted(0, 0, -1, -1));
}
void PartButton::keyPressEvent(QKeyEvent *e)
{
    switch (e->key()) {
    case Qt::Key_Return:
    case Qt::Key_Enter: click(); return;
    // Qt moves the focus with these. Tab does that here.
    case Qt::Key_Left:
    case Qt::Key_Right:
    case Qt::Key_Up:
    case Qt::Key_Down: e->ignore(); return;
    default: QAbstractButton::keyPressEvent(e);
    }
}
