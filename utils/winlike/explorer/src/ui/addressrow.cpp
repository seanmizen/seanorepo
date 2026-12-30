#include "addressrow.h"
#include "addressbar.h"
#include "filelist.h"
#include "glyphs.h"
#include "partbutton.h"
#include <QLineEdit>
#include <QMenu>
#include <QMouseEvent>
#include <QPainter>

// Measured on Windows 10 at 100% (docs/spec.md). The spec counts from the
// window border, so the x values here are 1 less.
static constexpr int BarX = 106, BarY = 6, Gap = 12, RightEdge = 12, SearchMin = 80, BarMin = 200;
static const QRect Buttons[] = {{4, 2, 30, 30}, {34, 2, 30, 30}, {64, 2, 17, 30}, {81, 2, 24, 30}};

AddressRow::AddressRow(Files *files, QWidget *parent)
    : QWidget(parent)
    , m_files(files)
    , m_bar(new AddressBar(files, this))
    , m_search(new QLineEdit(this))
{
    setFixedHeight(Height);
    setMinimumWidth(BarX + BarMin + Gap + SearchMin + RightEdge);
    setMouseTracking(true);
    setFocusPolicy(Qt::ClickFocus);
    m_search->setFrame(false);
    usePlainStyle(m_search);
    m_search->setAccessibleName(QStringLiteral("Search"));
    setAccessibleName(QStringLiteral("Toolbar"));
    for (int i = 0; const QString &name : {QStringLiteral("Back"), QStringLiteral("Forward"), QStringLiteral("Recent locations"), QStringLiteral("Up")}) {
        m_buttons[size_t(i)] = new PartButton(name, this);
        m_buttons[size_t(i)]->setGeometry(Buttons[i]);
        connect(m_buttons[size_t(i)], &QAbstractButton::clicked, this, [this, i] { press(i); });
        ++i;
    }
    tellButtons();
    connect(m_bar, &AddressBar::navigate, this, &AddressRow::navigate);
    connect(m_search, &QLineEdit::textEdited, this, &AddressRow::searchChanged);
    connect(m_search, &QLineEdit::textChanged, this, qOverload<>(&QWidget::update)); // the magnifier becomes a cross
    connect(m_search, &QLineEdit::returnPressed, this, &AddressRow::searchNow);
    m_search->installEventFilter(this);

    setPalette10(m_pal);
}

void AddressRow::setPalette10(const Palette &p)
{
    m_pal = p;
    m_bar->setPalette10(p);
    for (PartButton *b : m_buttons)
        b->setFrame(p.text);
    m_search->setStyleSheet(QStringLiteral("QLineEdit{background:%1;color:%2;border:0;placeholder-text-color:%3;selection-background-color:%4;selection-color:#fff}")
                                .arg(p.band.name(), p.text.name(), p.searchText.name(), p.selection.name()));
    update();
}

void AddressRow::placesChanged()
{
    m_bar->placesChanged();
    if (!m_url.isEmpty())
        m_search->setPlaceholderText(QStringLiteral("Search %1").arg(m_files->crumbs(m_url).last().name));
    tellButtons();
}
void AddressRow::setState(const QUrl &url, const QList<QUrl> &steps, int at, bool searching)
{
    const bool other = Location::normal(url) != m_bar->url();
    m_url = url;
    m_steps = steps;
    m_at = at;
    if (other) {
        m_bar->setUrl(url);
        m_search->setPlaceholderText(QStringLiteral("Search %1").arg(m_bar->crumbs().last().name));
    }
    m_bar->setSearching(searching);
    tellButtons();
    update();
}
void AddressRow::tellButtons()
{
    // First the ones that are on: the focus goes to one of them if its button goes off.
    for (bool on : {true, false})
        for (int i = 0; i < 4; ++i)
            if (enabled(i) == on)
                m_buttons[size_t(i)]->setEnabled(on);
}
QWidgetList AddressRow::stops() const { return {m_buttons[0], m_buttons[1], m_buttons[2], m_buttons[3], m_bar->lineEdit(), m_search}; }
void AddressRow::press(int b)
{
    if (!enabled(b))
        return;
    if (b == 0 || b == 1) {
        Q_EMIT step(b == 0 ? m_at - 1 : m_at + 1);
    } else if (b == 3) {
        Q_EMIT up();
    } else {
        QMenu m(this);
        for (int i = int(m_steps.size()) - 1; i >= 0; --i) {
            QAction *a = m.addAction(m_files->crumbs(m_steps[i]).last().name.replace(QLatin1Char('&'), QStringLiteral("&&")), this, [this, i] { Q_EMIT step(i); });
            a->setCheckable(true);
            a->setChecked(i == m_at);
        }
        m.exec(mapToGlobal(Buttons[2].bottomLeft()));
    }
}

void AddressRow::setSearch(const QString &text)
{
    // Not while the user types: the cursor moves, or a first space goes.
    const bool blank = text.isEmpty() && m_search->hasFocus() && m_search->text().trimmed().isEmpty();
    if (m_search->text() != text && !blank)
        m_search->setText(text);
}
bool AddressRow::eventFilter(QObject *o, QEvent *e)
{
    if (o == m_search && e->type() == QEvent::KeyPress && static_cast<QKeyEvent *>(e)->key() == Qt::Key_Escape) {
        m_search->clear();
        Q_EMIT searchChanged({});
        Q_EMIT searchLeft();
        return true;
    }
    return QWidget::eventFilter(o, e);
}
QRect AddressRow::searchRect() const { return {width() - RightEdge - m_searchWidth, BarY, m_searchWidth, AddressBar::Height}; }
QRect AddressRow::clearRect() const { return m_search->text().isEmpty() ? QRect() : QRect(searchRect().right() - 24, searchRect().top() + 1, 24, AddressBar::Height - 2); }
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
    return b == 0 ? m_at > 0 : b == 1 ? m_at + 1 < m_steps.size() : b == 2 ? m_steps.size() > 1 : b == 3 && !m_url.isEmpty() && m_files->crumbs(m_url).size() > 1;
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
    if (clearRect().isEmpty()) {
        Glyphs::magnifier(p, QPointF(s.right() - 14, s.top() + 12), m_pal.magnifier);
    } else {
        if (m_overClear)
            p.fillRect(clearRect(), m_pal.hover);
        Glyphs::cross(p, QPointF(s.right() - 14, s.top() + 11), m_pal.clear, 2.2);
    }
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
    m_overClear = clearRect().contains(p);
    update();
}
void AddressRow::mousePressEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    if (e->button() == Qt::BackButton)
        Q_EMIT step(m_at - 1);
    else if (e->button() == Qt::ForwardButton)
        Q_EMIT step(m_at + 1);
    else if (e->button() == Qt::LeftButton && dividerRect().contains(p))
        m_drag = true;
    else if (e->button() == Qt::LeftButton && buttonAt(p) == 2)
        press(2); // the menu opens at the press
}
void AddressRow::mouseReleaseEvent(QMouseEvent *e)
{
    if (m_drag || e->button() != Qt::LeftButton) {
        m_drag = false;
        return;
    }
    if (clearRect().contains(e->position().toPoint())) { // the user can type a new text at once
        m_search->clear();
        m_search->setFocus();
        Q_EMIT searchChanged({});
        return;
    }
    const int b = buttonAt(e->position().toPoint());
    if (b != 2)
        press(b);
}
void AddressRow::leaveEvent(QEvent *)
{
    m_hot = -1;
    m_overClear = false;
    update();
}
