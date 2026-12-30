#include "titlebar.h"
#include "commands.h"
#include "glyphs.h"
#include "partbutton.h"
#include <QApplication>
#include <QHelpEvent>
#include <QMenu>
#include <QMouseEvent>
#include <QPainter>
#include <QToolTip>
#include <QWindow>

// Measured on Windows 10 at 100% (docs/spec.md). The spec counts from the
// window border, so the x and y values here are 1 less.
static constexpr int FirstButton = 38, ButtonWidth = 22, CaptionWidth = 46;

TitleBar::TitleBar(Commands *commands, QWidget *parent)
    : QWidget(parent)
    , m_commands(commands)
{
    setFixedHeight(Height);
    setMouseTracking(true);
    setAccessibleName(QStringLiteral("Title bar"));
    for (int i = 0; i < 3; ++i) {
        m_caption[size_t(i)] = new PartButton({}, this);
        m_caption[size_t(i)]->setFocusPolicy(Qt::NoFocus);
        connect(m_caption[size_t(i)], &QAbstractButton::clicked, this, [this, i] { press(Min + i); });
    }
    tellParts();
    connect(commands, &Commands::changed, this, [this] {
        tellParts();
        update();
    });
}
// The buttons for the screen reader and the keys.
void TitleBar::tellParts()
{
    while (m_keys.size() <= m_ids.size()) {
        auto *b = new PartButton({}, this);
        b->installEventFilter(this);
        connect(b, &QAbstractButton::clicked, this, [this, i = int(m_keys.size())] { press(i < m_ids.size() ? i : More); });
        m_keys.append(b);
    }
    for (int i = 0; i < m_keys.size(); ++i) {
        PartButton *b = m_keys[i];
        const bool more = i == m_ids.size();
        b->setVisible(i <= m_ids.size()); // it stays, because its click can bring us here
        if (i > m_ids.size())
            continue;
        b->setGeometry(more ? moreRect() : buttonRect(i));
        b->setAccessibleName(more ? QStringLiteral("Customise Quick Access Toolbar") : m_commands->find(m_ids[i])->label());
        b->setEnabled(more || m_commands->isEnabled(m_ids[i]));
        b->setFrame(m_pal->titleText);
    }
    const QString names[] = {QStringLiteral("Minimise"), window()->isMaximized() ? QStringLiteral("Restore") : QStringLiteral("Maximise"), QStringLiteral("Close")};
    for (int i = 0; i < 3; ++i) {
        m_caption[size_t(i)]->setGeometry(captionRect(i));
        m_caption[size_t(i)]->setAccessibleName(names[i]);
    }
}
void TitleBar::takeFocus() { moveFocus(-1, 1); }
void TitleBar::moveFocus(int from, int step)
{
    const int n = int(m_ids.size()) + 1;
    for (int i = from + step, tried = 0; tried < n; i += step, ++tried)
        if (PartButton *b = m_keys[(i + n) % n]; b->isEnabled()) {
            b->setFocus(Qt::TabFocusReason);
            return;
        }
}
bool TitleBar::eventFilter(QObject *o, QEvent *e)
{
    if (e->type() == QEvent::KeyPress)
        switch (const int at = int(m_keys.indexOf(static_cast<PartButton *>(o))); static_cast<QKeyEvent *>(e)->key()) {
        case Qt::Key_Left: moveFocus(at, -1); return true;
        case Qt::Key_Right: moveFocus(at, 1); return true;
        case Qt::Key_Escape: Q_EMIT focusLeft(); return true;
        default: break;
        }
    return QWidget::eventFilter(o, e);
}
void TitleBar::setButtons(const QStringList &ids)
{
    QStringList known; // `ids` can be m_ids itself
    for (const QString &id : ids) // An old settings file can name a removed command.
        if (m_commands->find(id) && !known.contains(id))
            known.append(id);
    m_ids = known;
    tellParts();
    update();
}
QRect TitleBar::buttonRect(int i) const { return {FirstButton + i * ButtonWidth, 0, ButtonWidth, Height}; }
QRect TitleBar::moreRect() const { return {FirstButton + int(m_ids.size()) * ButtonWidth, 0, 18, Height}; }
QRect TitleBar::captionRect(int i) const { return {width() - (3 - i) * CaptionWidth, 0, CaptionWidth, Height}; }

int TitleBar::partAt(QPoint p) const
{
    for (int i = 0; i < 3; ++i)
        if (captionRect(i).contains(p))
            return Min + i;
    for (int i = 0; i < m_ids.size(); ++i)
        if (buttonRect(i).contains(p))
            return i;
    return moreRect().contains(p) ? More : QRect(6, 0, 24, Height).contains(p) ? Icon : None;
}

void TitleBar::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    const bool on = window()->isActiveWindow();
    p.fillRect(rect(), on ? m_pal->title : m_pal->titleBack);
    const QColor ink = on ? m_pal->titleText : m_pal->titleOff;
    Glyphs::folder(p, QRect(10, 6, 16, 16));
    auto line = [&](int x) {
        if (m_pal->isDark) {
            p.fillRect(x, 8, 1, 13, m_pal->separator);
            p.fillRect(x + 1, 8, 1, 13, QColor(0x181818));
            p.fillRect(x + 2, 8, 1, 13, m_pal->separator);
        } else {
            p.fillRect(x + 1, 8, 1, 13, m_pal->separator);
        }
    };
    line(30);
    for (int i = 0; i < m_ids.size(); ++i) {
        const QRect r = buttonRect(i);
        if (m_hot == i && m_commands->isEnabled(m_ids[i]))
            p.fillRect(r, m_pal->captionHover);
        p.setOpacity(m_commands->isEnabled(m_ids[i]) ? 1 : 0.4);
        Glyphs::command(p, QRect(r.x() + 4, 6, 16, 16), m_ids[i], ink);
        p.setOpacity(1);
    }
    const QRect more = moreRect();
    if (m_hot == More)
        p.fillRect(more, m_pal->captionHover);
    const int mx = more.x() + 4;
    p.fillRect(mx, 13, 7, 1, ink);
    for (int i = 0; i < 3; ++i)
        p.fillRect(mx + 1 + i, 16 + i, 5 - 2 * i, 1, ink);
    line(more.right() + 1);

    p.setPen(ink);
    const int tx = more.right() + 10;
    const QRect text(tx, 0, captionRect(0).left() - tx - 8, Height);
    p.drawText(text, Qt::AlignVCenter, fontMetrics().elidedText(m_title, Qt::ElideRight, text.width()));

    for (int i = 0; i < 3; ++i) {
        const QRect r = captionRect(i);
        const bool hot = m_hot == Min + i;
        if (hot)
            p.fillRect(r, i == 2 ? QColor(0xe81123) : m_pal->captionHover);
        const QColor c = hot && i == 2 ? QColor(Qt::white) : ink;
        const int x = r.x() + 18, y = 9; // the 10 x 10 symbol
        p.setPen(c);
        if (i == 0) {
            p.fillRect(x, y + 5, 10, 1, c);
        } else if (i == 1 && !window()->isMaximized()) {
            p.drawRect(x, y, 9, 9);
        } else if (i == 1) {
            p.drawRect(x, y + 2, 7, 7);
            p.drawPolyline(QList<QPoint>{{x + 2, y + 2}, {x + 2, y}, {x + 9, y}, {x + 9, y + 7}, {x + 7, y + 7}});
        } else {
            p.setRenderHint(QPainter::Antialiasing);
            p.setPen(QPen(c, 1.1));
            p.drawLine(QPointF(x, y), QPointF(x + 10, y + 10));
            p.drawLine(QPointF(x + 10, y), QPointF(x, y + 10));
        }
    }
}

void TitleBar::toggleMaximised() { window()->isMaximized() || window()->isFullScreen() ? window()->showNormal() : window()->showMaximized(); }
void TitleBar::windowMenu(QPoint global)
{
    // The window manager draws no title bar for us, so we give its menu.
    QMenu m(this);
    QWidget *w = window();
    const bool big = w->isMaximized() || w->isFullScreen();
    m.addAction(QStringLiteral("Restore"), w, &QWidget::showNormal)->setEnabled(big);
    m.addAction(QStringLiteral("Minimise"), w, &QWidget::showMinimized);
    m.addAction(QStringLiteral("Maximise"), w, &QWidget::showMaximized)->setEnabled(!big);
    m.addSeparator();
    m.addAction(QStringLiteral("Close\tAlt+F4"), w, &QWidget::close);
    m.exec(global);
}
void TitleBar::customiseMenu(QPoint global)
{
    QMenu m(this);
    fillCustomiseMenu(&m);
    m.exec(global);
}
// The items of Windows. Two of them are for the ribbon, and Redo is not there,
// because KIO cannot do it. The Options window has all the other commands.
void TitleBar::fillCustomiseMenu(QMenu *menu)
{
    QStringList ids{QStringLiteral("undo"), QStringLiteral("delete"), QStringLiteral("properties"), QStringLiteral("newFolder"), QStringLiteral("rename")};
    for (const QString &id : std::as_const(m_ids)) // and those that the user added
        if (!ids.contains(id))
            ids.append(id);
    menu->addSection(QStringLiteral("Customise Quick Access Toolbar"));
    for (const QString &id : std::as_const(ids)) {
        const Command *c = m_commands->find(id);
        if (!c)
            continue;
        QAction *a = menu->addAction(c->label());
        c->describe(a);
        a->setCheckable(true);
        a->setChecked(m_ids.contains(id));
        connect(a, &QAction::triggered, this, [this, id](bool on) {
            QStringList now = m_ids;
            on ? now.append(id) : void(now.removeAll(id));
            setButtons(now);
            Q_EMIT buttonsChanged(m_ids);
        });
    }
    menu->addSeparator();
    menu->addAction(QStringLiteral("More commands..."), this, &TitleBar::moreCommandsWanted);
}
void TitleBar::mousePressEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    const int part = partAt(p);
    if (e->button() == Qt::RightButton) {
        windowMenu(e->globalPosition().toPoint());
        return;
    }
    if (e->button() != Qt::LeftButton)
        return;
    m_down = part;
    m_pressAt = p;
    if (part == More)
        press(More);
}
void TitleBar::mouseMoveEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    if ((e->buttons() & Qt::LeftButton) && m_down == None && (p - m_pressAt).manhattanLength() >= QApplication::startDragDistance()) {
        // The window manager moves the window, so snap works.
        if (QWindow *h = window()->windowHandle())
            h->startSystemMove();
        return;
    }
    m_hot = partAt(p);
    update();
}
void TitleBar::mouseReleaseEvent(QMouseEvent *e)
{
    const int part = partAt(e->position().toPoint());
    const int down = std::exchange(m_down, int(None));
    if (e->button() == Qt::LeftButton && part == down && part != More) // its menu opens at the press
        press(part);
}
void TitleBar::press(int part)
{
    if (part >= 0 && part < m_ids.size())
        m_commands->run(QString(m_ids[part]));
    else if (part == More)
        customiseMenu(mapToGlobal(moreRect().bottomLeft()));
    else if (part == Icon)
        windowMenu(mapToGlobal(QPoint(0, Height)));
    else if (part == Min)
        window()->showMinimized();
    else if (part == Max)
        toggleMaximised();
    else if (part == Close)
        window()->close();
}
void TitleBar::mouseDoubleClickEvent(QMouseEvent *e)
{
    const int part = partAt(e->position().toPoint());
    if (e->button() != Qt::LeftButton)
        return;
    if (part == None)
        toggleMaximised();
    else if (part == Icon)
        window()->close();
    else
        mousePressEvent(e); // a fast second click on a button
}
void TitleBar::leaveEvent(QEvent *)
{
    m_hot = None;
    update();
}
bool TitleBar::event(QEvent *e)
{
    if (e->type() == QEvent::ToolTip) {
        const auto *h = static_cast<QHelpEvent *>(e);
        const int i = partAt(h->pos());
        if (i >= 0 && i < m_ids.size())
            QToolTip::showText(h->globalPos(), m_commands->find(m_ids[i])->label(), this);
        else
            QToolTip::hideText();
        return true;
    }
    return QWidget::event(e);
}
