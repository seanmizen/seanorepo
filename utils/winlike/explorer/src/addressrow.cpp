#include "addressrow.h"
#include "addressbar.h"
#include "glyphs.h"
#include <QLineEdit>
#include <QMenu>
#include <QMouseEvent>
#include <QPainter>
#include <QShortcut>

// Measured on Windows 10 at 100% (docs/spec.md). The spec counts from the
// window border, so the x values here are 1 less.
static constexpr int BarX = 106, BarY = 6, Gap = 12, RightEdge = 12, SearchMin = 80, BarMin = 200;
static const QRect Buttons[] = {{4, 2, 30, 30}, {34, 2, 30, 30}, {64, 2, 17, 30}, {81, 2, 24, 30}};

AddressRow::AddressRow(QWidget *parent)
    : QWidget(parent)
    , m_bar(new AddressBar(this))
    , m_search(new QLineEdit(this))
{
    setFixedHeight(Height);
    setMinimumWidth(BarX + BarMin + Gap + SearchMin + RightEdge);
    setMouseTracking(true);
    setFocusPolicy(Qt::ClickFocus);
    m_search->setFrame(false);
    m_search->setAccessibleName(QStringLiteral("Search"));
    connect(m_bar, &AddressBar::navigate, this, &AddressRow::navigate);
    connect(m_search, &QLineEdit::textChanged, this, &AddressRow::searchChanged);

    auto key = [this](std::initializer_list<QKeySequence> keys, auto fn) {
        for (const QKeySequence &k : keys)
            connect(new QShortcut(k, this), &QShortcut::activated, this, fn);
    };
    // Tested on Windows 10: Ctrl+L and Alt+D select all the text. F4 opens the
    // history. Ctrl+E, Ctrl+F and F3 go to the search box.
    key({Qt::CTRL | Qt::Key_L, Qt::ALT | Qt::Key_D}, [this] { m_bar->edit(); });
    key({Qt::Key_F4}, [this] { m_bar->openHistory(); });
    key({Qt::CTRL | Qt::Key_E, Qt::CTRL | Qt::Key_F, Qt::Key_F3}, [this] { m_search->setFocus(); m_search->selectAll(); });
    key({Qt::ALT | Qt::Key_Left}, [this] { back(); });
    key({Qt::ALT | Qt::Key_Right}, [this] { forward(); });
    key({Qt::ALT | Qt::Key_Up}, [this] { up(); });
    setPalette10(m_pal);
}

void AddressRow::setPalette10(const Palette &p)
{
    m_pal = p;
    m_bar->setPalette10(p);
    m_search->setStyleSheet(QStringLiteral("QLineEdit{background:%1;color:%2;border:0;placeholder-text-color:%3;selection-background-color:%4;selection-color:#fff}")
                                .arg(p.band.name(), p.text.name(), p.searchText.name(), p.selection.name()));
    update();
}

void AddressRow::setUrl(const QUrl &input)
{
    const QUrl url = Location::normal(input);
    if (m_steps.value(m_at) != url) {
        m_steps = m_steps.mid(0, m_at + 1);
        m_steps.append(url);
        m_at = int(m_steps.size()) - 1;
    }
    m_bar->setUrl(url);
    m_search->clear();
    m_search->setPlaceholderText(QStringLiteral("Search %1").arg(m_bar->crumbs().last().name));
    update();
}
void AddressRow::go(int step)
{
    if (step < 0 || step >= m_steps.size())
        return;
    m_at = step; // setUrl() then sees the same folder and adds no step.
    Q_EMIT navigate(m_steps[step]);
}
void AddressRow::up()
{
    const auto &c = m_bar->crumbs();
    if (c.size() > 1)
        Q_EMIT navigate(c[c.size() - 2].url);
}

QRect AddressRow::searchRect() const { return {width() - RightEdge - m_searchWidth, BarY, m_searchWidth, AddressBar::Height}; }
QRect AddressRow::dividerRect() const { return {searchRect().left() - Gap, 0, Gap, Height}; }
void AddressRow::resizeEvent(QResizeEvent *)
{
    m_searchWidth = qBound(SearchMin, m_searchWidth, qMax(SearchMin, width() - RightEdge - Gap - BarX - BarMin));
    const QRect s = searchRect();
    m_bar->setGeometry(BarX, BarY, s.left() - Gap - BarX, AddressBar::Height);
    m_search->setGeometry(s.adjusted(6, 1, -26, -1));
}

int AddressRow::buttonAt(QPoint p) const
{
    for (int i = 0; i < 4; ++i)
        if (Buttons[i].contains(p))
            return i;
    return -1;
}
bool AddressRow::enabled(int b) const
{
    return b == 0 ? m_at > 0 : b == 1 ? m_at + 1 < m_steps.size() : b == 2 ? m_steps.size() > 1 : b == 3 && m_bar->crumbs().size() > 1;
}
void AddressRow::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    p.fillRect(rect(), m_pal.band);
    if (m_hot >= 0 && enabled(m_hot))
        p.fillRect(Buttons[m_hot], m_pal.hover);
    auto col = [&](int b) { return enabled(b) ? m_pal.arrow : m_pal.arrowOff; };
    Glyphs::arrowBack(p, {17.5, 17}, col(0), false);
    Glyphs::arrowBack(p, {50.5, 17}, col(1), true);
    Glyphs::chevronDown(p, {72.5, 16.5}, col(2));
    Glyphs::arrowUp(p, {93, 16.5}, col(3));
    const QRect s = searchRect();
    p.setPen(m_pal.border);
    p.drawRect(s.adjusted(0, 0, -1, -1));
    Glyphs::magnifier(p, QPointF(s.right() - 14, s.top() + 12), m_pal.magnifier);
}
void AddressRow::mouseMoveEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    if (m_drag) {
        m_searchWidth = width() - RightEdge - p.x() - Gap / 2;
        resizeEvent(nullptr);
        update();
        return;
    }
    setCursor(dividerRect().contains(p) ? Qt::SizeHorCursor : Qt::ArrowCursor);
    m_hot = buttonAt(p);
    update();
}
void AddressRow::mousePressEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    if (e->button() == Qt::BackButton)
        back();
    else if (e->button() == Qt::ForwardButton)
        forward();
    else if (e->button() == Qt::LeftButton && dividerRect().contains(p))
        m_drag = true;
    else if (e->button() == Qt::LeftButton && buttonAt(p) == 2 && enabled(2)) {
        QMenu m(this);
        for (int i = int(m_steps.size()) - 1; i >= 0; --i) {
            QAction *a = m.addAction(Location::crumbs(m_steps[i]).last().name, this, [this, i] { go(i); });
            a->setCheckable(true);
            a->setChecked(i == m_at);
        }
        m.exec(mapToGlobal(Buttons[2].bottomLeft()));
    }
}
void AddressRow::mouseReleaseEvent(QMouseEvent *e)
{
    if (m_drag || e->button() != Qt::LeftButton) {
        m_drag = false;
        return;
    }
    switch (buttonAt(e->position().toPoint())) {
    case 0: back(); break;
    case 1: forward(); break;
    case 3: up(); break;
    default: break;
    }
}
void AddressRow::leaveEvent(QEvent *)
{
    m_hot = -1;
    update();
}
