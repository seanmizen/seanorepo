#include "crumbmenu.h"
#include "glyphs.h"
#include <QAccessible>
#include <QDateTime>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPainter>
#include <QScreen>

// Measured on Windows 10 at 100% (docs/spec.md).
static constexpr int RowHeight = 21, Edge = 3, Gutter = 33, IconX = 11, TextX = 39, RightPad = 35;

CrumbMenu::CrumbMenu(QWidget *parent)
    : QWidget(parent, Qt::Popup | Qt::FramelessWindowHint)
{
    setMouseTracking(true);
    setFocusPolicy(Qt::StrongFocus);
    setAccessibleName(QStringLiteral("Folders"));
}

void CrumbMenu::setItems(const QList<Crumb> &items, const QUrl &current)
{
    m_items = items;
    for (Crumb &c : m_items)
        c.name = Location::shownName(c.name);
    m_current = current;
    m_message = items.isEmpty() ? QStringLiteral("(Empty)") : QString();
    m_hot = -1;
    m_top = 0;
    fit();
}
void CrumbMenu::setMessage(const QString &text)
{
    m_items.clear();
    m_message = text;
    m_hot = -1;
    m_top = 0;
    fit();
}
void CrumbMenu::fit()
{
    QFont bold = font();
    bold.setBold(true);
    const QFontMetrics fm(bold);
    int w = fm.horizontalAdvance(m_message);
    for (const Crumb &c : m_items)
        w = qMax(w, fm.horizontalAdvance(c.name));
    resize(qBound(120, TextX + w + RightPad, 600), 2 * Edge + RowHeight * visibleCount());
    update();
}
int CrumbMenu::visibleCount() const { return qBound(1, int(m_items.size()), qMax(1, (m_limit - 2 * Edge) / RowHeight)); }

void CrumbMenu::openAt(QPoint global, QScreen *screen)
{
    if (screen) {
        const QRect a = screen->availableGeometry();
        m_limit = qMax(100, a.bottom() - global.y());
        fit();
        global.setX(qBound(a.left(), global.x(), qMax(a.left(), a.right() - width())));
    }
    move(global);
    show();
    setFocus();
}
QRect CrumbMenu::itemRect(int i) const { return {Edge, Edge + (i - m_top) * RowHeight, width() - 2 * Edge, RowHeight}; }
int CrumbMenu::itemAt(QPoint p) const
{
    for (int i = m_top; i < qMin(int(m_items.size()), m_top + visibleCount()); ++i)
        if (itemRect(i).contains(p))
            return i;
    return -1;
}
void CrumbMenu::select(int i)
{
    if (m_items.isEmpty())
        return;
    m_hot = (i + int(m_items.size())) % int(m_items.size());
    m_top = qBound(m_hot - visibleCount() + 1, m_top, m_hot);
    update();
    QAccessibleAnnouncementEvent say(this, m_items[m_hot].name); // an item is no widget
    QAccessible::updateAccessibility(&say);
}

void CrumbMenu::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    p.fillRect(rect(), QColor(0x646464));
    p.fillRect(rect().adjusted(1, 1, -1, -1), QColor(0xf2f2f2));
    p.fillRect(QRect(1, 1, Gutter - 1, height() - 2), QColor(0xf0f0f0));
    p.setPen(m_items.isEmpty() ? QColor(0x6d6d6d) : QColor(Qt::black));
    if (m_items.isEmpty()) {
        p.drawText(QRect(TextX, Edge, width() - TextX - Edge, RowHeight), Qt::AlignVCenter, m_message);
        return;
    }
    for (int i = m_top; i < qMin(int(m_items.size()), m_top + visibleCount()); ++i) {
        const QRect r = itemRect(i);
        if (i == m_hot) {
            p.fillRect(QRect(Edge, r.y(), width() - 8, RowHeight), QColor(0xc3def5));
            p.fillRect(QRect(Edge, r.y(), Gutter - Edge, RowHeight), QColor(0xc1dcf3));
        }
        Glyphs::folder(p, QRect(IconX, r.y() + 2, 16, 16));
        QFont f = font();
        f.setBold(isBold(i));
        p.setFont(f);
        const QRect t(TextX, r.y(), width() - TextX - Edge - 4, RowHeight);
        p.drawText(t, Qt::AlignVCenter, QFontMetrics(f).elidedText(m_items[i].name, Qt::ElideRight, t.width()));
    }
}
void CrumbMenu::mouseMoveEvent(QMouseEvent *e)
{
    const QPoint pos = e->position().toPoint();
    if (!rect().contains(pos)) {
        Q_EMIT pointerOutside(e->globalPosition().toPoint());
        return;
    }
    const int i = itemAt(pos);
    if (i != m_hot) {
        m_hot = i;
        update();
    }
}
void CrumbMenu::mousePressEvent(QMouseEvent *e)
{
    if (!rect().contains(e->position().toPoint()))
        hide();
}
void CrumbMenu::mouseReleaseEvent(QMouseEvent *e)
{
    const int i = itemAt(e->position().toPoint());
    if (i < 0)
        return;
    const QUrl url = m_items[i].url;
    hide();
    Q_EMIT chosen(url);
}
void CrumbMenu::wheelEvent(QWheelEvent *e)
{
    m_top = qBound(0, m_top - e->angleDelta().y() / 40, qMax(0, int(m_items.size()) - visibleCount()));
    m_hot = itemAt(e->position().toPoint());
    update();
}
void CrumbMenu::keyPressEvent(QKeyEvent *e)
{
    switch (e->key()) {
    case Qt::Key_Escape: hide(); return;
    case Qt::Key_Down: select(m_hot + 1); return;
    case Qt::Key_Up: select(m_hot < 0 ? -1 : m_hot - 1); return;
    case Qt::Key_Home: select(0); return;
    case Qt::Key_End: select(-1); return;
    case Qt::Key_Left: Q_EMIT step(-1); return;
    case Qt::Key_Right: Q_EMIT step(1); return;
    case Qt::Key_Return:
    case Qt::Key_Enter:
        if (m_hot >= 0) {
            const QUrl url = m_items[m_hot].url;
            hide();
            Q_EMIT chosen(url);
        }
        return;
    default: break;
    }
    // Type the first letters of a name to select it.
    if (e->text().isEmpty() || !e->text().at(0).isPrint())
        return;
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    m_typed = now - m_typedAt < 1000 ? m_typed + e->text() : e->text();
    m_typedAt = now;
    const int n = int(m_items.size()), from = m_typed.size() > 1 ? qMax(0, m_hot) : m_hot + 1;
    for (int k = 0; k < n; ++k)
        if (m_items[(from + k) % n].name.startsWith(m_typed, Qt::CaseInsensitive)) {
            select((from + k) % n);
            return;
        }
}
void CrumbMenu::hideEvent(QHideEvent *) { Q_EMIT closed(); }
