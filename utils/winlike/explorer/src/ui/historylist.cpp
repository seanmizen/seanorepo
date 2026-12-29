#include "historylist.h"
#include "filelist.h"
#include "glyphs.h"
#include <QCoreApplication>
#include <QKeyEvent>
#include <QLineEdit>
#include <QMouseEvent>
#include <QPainter>
#include <QScreen>
#include <QScrollBar>
#include <QStandardItemModel>
#include <QStyledItemDelegate>

namespace {
constexpr int PathRole = Qt::UserRole + 1; // the real path, for the text field
constexpr int IconX = 1, TextX = 23, Spare = 2; // below the last row

class Row : public QStyledItemDelegate
{
public:
    using QStyledItemDelegate::QStyledItemDelegate;
    QSize sizeHint(const QStyleOptionViewItem &, const QModelIndex &) const override { return {10, HistoryList::RowHeight}; }
    void paint(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const override
    {
        const bool on = o.state & QStyle::State_Selected;
        if (on)
            p->fillRect(o.rect, pal->selection);
        Glyphs::ofPlace(*p, QRect(o.rect.x() + IconX, o.rect.y(), 16, 16), i.data(Qt::UserRole).toUrl());
        p->setPen(on ? QColor(Qt::white) : pal->text);
        const QRect t = o.rect.adjusted(TextX, 0, -4, 0);
        p->drawText(t, Qt::AlignVCenter | Qt::TextSingleLine, o.fontMetrics.elidedText(i.data().toString(), Qt::ElideRight, t.width()));
    }
    const Palette *pal = &Palette::dark();
};

// It is light in dark mode too.
class LightBar : public QScrollBar
{
public:
    using QScrollBar::QScrollBar;

protected:
    void paintEvent(QPaintEvent *e) override
    {
        QScrollBar::paintEvent(e);
        QPainter p(this);
        const QColor arrow(0x606060);
        p.translate(width() / 2.0, 8);
        p.scale(1, -1);
        Glyphs::chevronDownLarge(p, {0, 0}, arrow);
        p.resetTransform();
        Glyphs::chevronDownLarge(p, {width() / 2.0, height() - 8.0}, arrow);
    }
};
}

HistoryList::HistoryList(QLineEdit *edit, QWidget *parent)
    : QListView(parent)
    , m_edit(edit)
    , m_rows(new QStandardItemModel(this))
{
    setWindowFlags(Qt::Popup | Qt::FramelessWindowHint);
    setAttribute(Qt::WA_NoMouseReplay); // a click outside only closes the list
    setFocusPolicy(Qt::NoFocus);
    setFocusProxy(edit);
    usePlainStyle(this);
    setVerticalScrollBar(new LightBar(Qt::Vertical, this));
    usePlainStyle(verticalScrollBar());
    setModel(m_rows);
    setItemDelegate(new Row(this));
    setUniformItemSizes(true);
    setEditTriggers(QAbstractItemView::NoEditTriggers);
    setSelectionMode(QAbstractItemView::SingleSelection);
    setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    setMouseTracking(true);
    viewport()->setMouseTracking(true);
    setAccessibleName(QStringLiteral("Previous locations"));
    setPalette10(Palette::dark());
}
void HistoryList::setPalette10(const Palette &p)
{
    static_cast<Row *>(itemDelegate())->pal = &p == &Palette::light() || p.band == Palette::light().band ? &Palette::light() : &Palette::dark();
    WindowPalette bar = WindowPalette::light();
    bar.scrollTrack = 0xf0f0f0;
    bar.scrollBar = 0xcdcdcd;
    setStyleSheet(QStringLiteral("HistoryList{background:%1;border:1px solid %2;outline:0}").arg(p.band.name(), p.selection.name()) + scrollBarStyle(bar));
}
Crumb HistoryList::place(int row) const
{
    const QModelIndex i = m_rows->index(row, 0);
    return {i.data(PathRole).toString(), i.data(Qt::UserRole).toUrl()};
}
void HistoryList::openAt(QPoint global, int above, int width, const QList<Crumb> &places, const QUrl &current)
{
    m_rows->clear();
    int now = -1;
    for (const Crumb &c : places) {
        if (c.url == current)
            now = m_rows->rowCount();
        auto *i = new QStandardItem(Location::shownName(c.name));
        i->setData(c.name, PathRole);
        i->setData(c.url, Qt::UserRole);
        m_rows->appendRow(i);
    }
    resize(width, qMin(int(places.size()), MaxRows) * RowHeight + Spare + 2);
    if (const QScreen *s = parentWidget()->screen(); s && global.y() + height() > s->availableGeometry().bottom() && global.y() - above - height() >= s->availableGeometry().top())
        global.ry() -= above + height();
    move(global);
    m_pointerKnown = false;
    show();
    scrollToTop();
    now < 0 ? clearRow() : setCurrentIndex(m_rows->index(now, 0));
}
void HistoryList::clearRow()
{
    clearSelection();
    selectionModel()->setCurrentIndex({}, QItemSelectionModel::NoUpdate);
}
void HistoryList::go(int row)
{
    setCurrentIndex(m_rows->index(qBound(0, row, m_rows->rowCount() - 1), 0));
    Q_EMIT moved(place(this->row()));
}
void HistoryList::keyPressEvent(QKeyEvent *e)
{
    const auto mods = e->modifiers() & ~Qt::KeypadModifier;
    const int page = MaxRows - 1;
    if (e->key() == Qt::Key_F4 || (mods == Qt::AltModifier && (e->key() == Qt::Key_Up || e->key() == Qt::Key_Down))) {
        hide();
        return;
    }
    if (!mods)
        switch (e->key()) {
        case Qt::Key_Down: go(row() + 1); return;
        case Qt::Key_Up: go(row() - 1); return;
        case Qt::Key_PageDown: go(row() + page); return;
        case Qt::Key_PageUp: go(row() - page); return;
        case Qt::Key_Home: go(0); return;
        case Qt::Key_End: go(m_rows->rowCount() - 1); return;
        default: break;
        }
    switch (e->key()) {
    case Qt::Key_Escape:
        hide();
        Q_EMIT cancelled();
        return;
    case Qt::Key_Return:
    case Qt::Key_Enter:
        hide();
        Q_EMIT entered();
        return;
    default: QCoreApplication::sendEvent(m_edit, e);
    }
}
// A click outside comes to the list itself, and a scroll area ignores those.
bool HistoryList::event(QEvent *e)
{
    if (e->type() == QEvent::MouseButtonPress && !rect().contains(static_cast<QMouseEvent *>(e)->position().toPoint())) {
        hide();
        return true;
    }
    // Qt would move the focus for Tab, and never ask keyPressEvent().
    if (e->type() == QEvent::KeyPress)
        if (auto *k = static_cast<QKeyEvent *>(e); k->key() == Qt::Key_Tab || k->key() == Qt::Key_Backtab) {
            hide();
            return true;
        }
    return QListView::event(e);
}
void HistoryList::mouseMoveEvent(QMouseEvent *e)
{
    // A list that opens below the pointer gets an event, but nothing moved.
    const QPoint at = e->globalPosition().toPoint();
    const bool really = m_pointerKnown && at != m_pointer;
    m_pointer = at;
    m_pointerKnown = true;
    const QModelIndex i = indexAt(e->position().toPoint());
    if (really && i.isValid() && viewport()->rect().contains(e->position().toPoint()))
        setCurrentIndex(i);
}
void HistoryList::mouseReleaseEvent(QMouseEvent *e)
{
    const QPoint at = e->position().toPoint();
    const QModelIndex i = indexAt(at);
    if (e->button() != Qt::LeftButton || !i.isValid() || !viewport()->rect().contains(at))
        return;
    const Crumb c = place(i.row());
    hide();
    Q_EMIT chosen(c);
}
void HistoryList::wheelEvent(QWheelEvent *e)
{
    QListView::wheelEvent(e);
    if (const QModelIndex i = indexAt(e->position().toPoint()); i.isValid()) // the row that is below the pointer now
        setCurrentIndex(i);
}
void HistoryList::hideEvent(QHideEvent *e)
{
    QListView::hideEvent(e);
    Q_EMIT closed();
}
