#include "statusbar.h"
#include "glyphs.h"
#include <QPainter>

ViewButton::ViewButton(Picture picture, const QString &name, const QString &tip, QWidget *parent)
    : QRadioButton(parent)
    , m_picture(picture)
{
    setAccessibleName(name);
    setToolTip(tip);
    setFocusPolicy(Qt::TabFocus); // a click keeps the focus in the files
    setAttribute(Qt::WA_Hover);
}
// Qt keeps one button of a group on, but in the other views both are off.
void ViewButton::setOn(bool on)
{
    setAutoExclusive(false);
    setChecked(on);
    setAutoExclusive(true); // so that a screen reader says "radio button"
    setFocusPolicy(Qt::TabFocus);
}
// Qt takes the focus away from a button that is off. Then the keys could reach
// none of them in the other views.
void ViewButton::focusInEvent(QFocusEvent *e)
{
    QRadioButton::focusInEvent(e);
    for (auto *b : parentWidget()->findChildren<ViewButton *>())
        b->setFocusPolicy(Qt::TabFocus);
}
void ViewButton::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    p.fillRect(rect(), pal->status);
    const bool on = isChecked() || isDown();
    if (on || underMouse()) {
        p.fillRect(rect(), on ? pal->viewOnEdge : pal->viewHotEdge);
        p.fillRect(rect().adjusted(1, 1, -1, -1), on ? pal->viewOn : pal->viewHot);
    }
    if (hasFocus()) { // the pointer cannot give the focus, so the user works with keys
        p.setPen(pal->statusText);
        p.drawRect(rect().adjusted(0, 0, -1, -1));
    }
    const QPoint pressed = on ? QPoint(1, 1) : QPoint(0, 0);
    if (m_picture == Picture::Details)
        Glyphs::details(p, QPoint(3, 4) + pressed);
    else
        Glyphs::largeIcons(p, QPoint(4, 5) + pressed);
}

StatusBar::StatusBar(QWidget *parent)
    : QWidget(parent)
    , m_details(new ViewButton(ViewButton::Picture::Details, QStringLiteral("Details"),
                               QStringLiteral("Displays information about each item in the window. (Ctrl+Shift+6)"), this))
    , m_large(new ViewButton(ViewButton::Picture::LargeIcons, QStringLiteral("Large Icons"),
                             QStringLiteral("Display items by using large thumbnails. (Ctrl+Shift+2)"), this))
{
    setFixedHeight(23);
}
void StatusBar::setPalette10(const WindowPalette &p)
{
    m_pal = m_details->pal = m_large->pal = &p;
    update();
}
void StatusBar::setParts(const QStringList &parts)
{
    m_parts = parts;
    if (const QString name = parts.join(QStringLiteral(", ")); name != accessibleName())
        setAccessibleName(name);
    update();
}
StatusBar::Layout StatusBar::layoutFor(int width) const
{
    constexpr int Button = 22, RightSpace = 4, First = 14, BeforeLine = 9, AfterLine = 10;
    Layout l;
    l.largeIcons = QRect(width - RightSpace - Button, 0, Button, height());
    l.details = l.largeIcons.translated(-Button, 0);
    int x = First;
    for (const QString &t : m_parts) {
        const int space = l.details.left() - BeforeLine - 1 - x;
        if (space <= 0)
            break;
        const QString shown = fontMetrics().elidedText(t, Qt::ElideRight, space);
        const int w = qMin(space, fontMetrics().horizontalAdvance(shown));
        l.texts.append({QRect(x, 0, w, height()), shown});
        x += w + BeforeLine + AfterLine;
    }
    return l;
}
void StatusBar::resizeEvent(QResizeEvent *)
{
    const Layout l = layoutFor(width());
    m_details->setGeometry(l.details);
    m_large->setGeometry(l.largeIcons);
}
void StatusBar::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    p.fillRect(rect(), m_pal->status);
    for (const Text &t : layoutFor(width()).texts) {
        p.setPen(m_pal->statusText);
        p.drawText(t.place.adjusted(0, 0, 1, 0), Qt::AlignVCenter | Qt::TextSingleLine, t.shown);
        p.fillRect(t.place.right() + 1 + 9, 6, 1, 11, QColor(0xf7f7f7));
    }
}
