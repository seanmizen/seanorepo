#include "winlikestyle.h"
#include <KWindowShadow>
#include <QEvent>
#include <QMenu>
#include <QPainter>
#include <QStyleOption>
#include <QWindow>

namespace {
// Measured on Windows 10 at 100% (docs/spec.md, "Context menus").
constexpr int RowHeight = 22, SeparatorHeight = 7, TextX = 35, AfterText = 79, IconX = 11, PadX = 2, PadY = 4;

struct Colours {
    QColor back, hover, line, text, off, check;
    // The colour scheme of the desktop tells if the menu is light or dark.
    static Colours of(const QStyleOption *o)
    {
        const bool dark = o->palette.color(QPalette::Window).lightness() < 128;
        return dark ? Colours{0x2b2b2b, 0x414141, 0x808080, 0xffffff, 0x6d6d6d, 0x414141}
                    : Colours{0xeeeeee, 0xffffff, 0x919191, Qt::black, 0x6d6d6d, 0x90c8f6};
    }
};
const QColor Border(0xa0a0a0);

void drawRow(const QStyleOptionMenuItem *m, QPainter *p)
{
    const Colours c = Colours::of(m);
    const QRect r = m->rect;
    p->fillRect(r, c.back);
    const bool on = m->state & QStyle::State_Enabled;
    if (m->menuItemType == QStyleOptionMenuItem::Separator && m->text.isEmpty()) {
        p->fillRect(r.x() + 11 - 1 - PadX, r.y() + 3, r.width() - 2 * (11 - 1 - PadX), 1, c.line);
        return;
    }
    const bool title = m->menuItemType == QStyleOptionMenuItem::Separator;
    if (on && !title && (m->state & QStyle::State_Selected))
        p->fillRect(r, c.hover);

    const int x0 = r.x() - 1 - PadX; // the spec counts from the border
    const QRect icon(x0 + IconX, r.y() + (r.height() - 16) / 2, 16, 16);
    p->save();
    if (m->checkType != QStyleOptionMenuItem::NotCheckable && m->checked) {
        p->fillRect(QRect(r.x(), r.y(), 22, r.height()), c.check);
        p->setRenderHint(QPainter::Antialiasing);
        p->setPen(QPen(on ? c.text : c.off, 1.4));
        const QPointF a = r.topLeft() + QPointF(7, r.height() / 2.0);
        if (m->checkType == QStyleOptionMenuItem::Exclusive) {
            p->setBrush(on ? c.text : c.off);
            p->setPen(Qt::NoPen);
            p->drawEllipse(a + QPointF(4, 0), 3, 3);
        } else {
            p->drawPolyline(QList<QPointF>{a, a + QPointF(3, 3), a + QPointF(8.5, -3.5)});
        }
    } else if (!m->icon.isNull()) {
        m->icon.paint(p, icon, Qt::AlignCenter, on ? QIcon::Normal : QIcon::Disabled);
    }
    p->restore();

    p->save();
    QFont f = m->font;
    f.setBold(title || m->menuItemType == QStyleOptionMenuItem::DefaultItem);
    p->setFont(f);
    p->setPen(on || title ? c.text : c.off);
    const QStringList parts = m->text.split(QLatin1Char('\t'));
    const int flags = Qt::AlignVCenter | Qt::TextSingleLine | (m->state & QStyle::State_KeyboardFocusChange ? Qt::TextShowMnemonic : Qt::TextHideMnemonic);
    const QRect text(x0 + (title ? IconX : TextX), r.y(), r.right() - x0 - TextX, r.height());
    p->drawText(text, flags, parts.first());
    if (parts.size() > 1)
        p->drawText(text.adjusted(0, 0, -16, 0), flags | Qt::AlignRight, parts.last());
    if (m->menuItemType == QStyleOptionMenuItem::SubMenu) { // 7 x 13, its point 11 px from the border
        const bool left = m->direction == Qt::RightToLeft;
        const double tip = left ? r.x() + 9.5 : r.right() - 8.5, y = r.y() + r.height() / 2.0 - 0.5, d = left ? 6 : -6;
        p->setRenderHint(QPainter::Antialiasing);
        p->setPen(QPen(on ? c.text : c.off, 1));
        p->drawPolyline(QList<QPointF>{{tip + d, y - 6}, {tip, y}, {tip + d, y + 6}});
    }
    p->restore();
}

// Windows gives a menu a small shadow, to the right and below.
void addShadow(QWidget *menu)
{
    QWindow *win = menu->windowHandle();
    if (!win || menu->findChild<KWindowShadow *>())
        return;
    constexpr int R = 5;
    static const int alpha[R] = {110, 82, 50, 24, 8};
    QImage im(2 * R + 1, 2 * R + 1, QImage::Format_ARGB32_Premultiplied);
    im.fill(Qt::transparent);
    for (int y = 0; y < im.height(); ++y)
        for (int x = 0; x < im.width(); ++x) {
            const int dx = x - R - 1, dy = y - R - 1, d = qMax(dx, dy); // right and bottom only
            if (d >= 0 && d < R)
                im.setPixelColor(x, y, QColor(0, 0, 0, alpha[d]));
        }
    auto tile = [&](int x, int y, int w, int h) {
        auto t = KWindowShadowTile::Ptr::create();
        t->setImage(im.copy(x, y, w, h));
        return t;
    };
    auto *s = new KWindowShadow(menu);
    s->setTopRightTile(tile(R + 1, 0, R, R));
    s->setRightTile(tile(R + 1, R + 1, R, 1));
    s->setBottomRightTile(tile(R + 1, R + 1, R, R));
    s->setBottomTile(tile(R + 1, R + 1, 1, R));
    s->setBottomLeftTile(tile(0, R + 1, R, R));
    s->setPadding(QMargins(0, 0, R, R));
    s->setWindow(win);
    s->create();
}
}

WinlikeStyle::WinlikeStyle()
    : QProxyStyle(QStringLiteral("breeze")) // Without Breeze, Qt uses its default style.
{
}
// Breeze makes menus transparent and round. We keep it away from them.
void WinlikeStyle::polish(QWidget *w)
{
    if (qobject_cast<QMenu *>(w))
        w->installEventFilter(this);
    else
        QProxyStyle::polish(w);
}
void WinlikeStyle::unpolish(QWidget *w)
{
    if (qobject_cast<QMenu *>(w))
        w->removeEventFilter(this);
    else
        QProxyStyle::unpolish(w);
}
bool WinlikeStyle::eventFilter(QObject *o, QEvent *e)
{
    if (e->type() == QEvent::Show)
        if (auto *menu = qobject_cast<QMenu *>(o))
            addShadow(menu);
    return QProxyStyle::eventFilter(o, e);
}
int WinlikeStyle::pixelMetric(PixelMetric m, const QStyleOption *o, const QWidget *w) const
{
    switch (m) {
    case PM_MenuPanelWidth: return 1;
    case PM_MenuHMargin: return PadX;
    case PM_MenuVMargin: return PadY;
    case PM_SmallIconSize: return qobject_cast<const QMenu *>(w) ? 16 : QProxyStyle::pixelMetric(m, o, w);
    default: return QProxyStyle::pixelMetric(m, o, w);
    }
}
int WinlikeStyle::styleHint(StyleHint h, const QStyleOption *o, const QWidget *w, QStyleHintReturn *r) const
{
    switch (h) {
    case SH_Menu_SupportsSections: return 1;
    case SH_Menu_Scrollable: return 1;
    case SH_Menu_SubMenuPopupDelay: return 400; // the default of Windows
    default: return QProxyStyle::styleHint(h, o, w, r);
    }
}
QSize WinlikeStyle::sizeFromContents(ContentsType t, const QStyleOption *o, const QSize &s, const QWidget *w) const
{
    const auto *m = qstyleoption_cast<const QStyleOptionMenuItem *>(o);
    if (t != CT_MenuItem || !m)
        return QProxyStyle::sizeFromContents(t, o, s, w);
    if (m->menuItemType == QStyleOptionMenuItem::Separator && m->text.isEmpty())
        return {10, SeparatorHeight};
    QFont f = m->font;
    f.setBold(m->menuItemType == QStyleOptionMenuItem::Separator || m->menuItemType == QStyleOptionMenuItem::DefaultItem);
    const int text = QFontMetrics(f).size(Qt::TextSingleLine | Qt::TextHideMnemonic, m->text.section(QLatin1Char('\t'), 0, 0)).width();
    // QMenu adds the border and the padding.
    return {TextX + text + AfterText - 2 * (1 + PadX), qMax(RowHeight, QFontMetrics(f).height() + 4)};
}
void WinlikeStyle::drawControl(ControlElement e, const QStyleOption *o, QPainter *p, const QWidget *w) const
{
    const auto *m = qstyleoption_cast<const QStyleOptionMenuItem *>(o);
    if (e == CE_MenuItem && m)
        drawRow(m, p);
    else if (e == CE_MenuEmptyArea)
        p->fillRect(o->rect, Colours::of(o).back);
    else
        QProxyStyle::drawControl(e, o, p, w);
}
void WinlikeStyle::drawPrimitive(PrimitiveElement e, const QStyleOption *o, QPainter *p, const QWidget *w) const
{
    if (e == PE_PanelMenu || e == PE_FrameMenu) {
        if (e == PE_PanelMenu)
            p->fillRect(o->rect, Colours::of(o).back);
        p->save();
        p->setPen(Border);
        p->setBrush(Qt::NoBrush);
        p->drawRect(o->rect.adjusted(0, 0, -1, -1));
        p->restore();
        return;
    }
    QProxyStyle::drawPrimitive(e, o, p, w);
}

QStyle *WinlikeStylePlugin::create(const QString &key)
{
    return key.compare(QLatin1String("winlike"), Qt::CaseInsensitive) == 0 ? new WinlikeStyle : nullptr;
}
