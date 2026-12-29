#include "filelist.h"
#include "glyphs.h"
#include <KDirModel>
#include <KFileItem>
#include <QLineEdit>
#include <QMouseEvent>
#include <QApplication>
#include <QHelpEvent>
#include <QPainter>
#include <QStyleFactory>
#include <QToolTip>

// Measured on Windows 10 at 100% (docs/spec.md).
static constexpr int HeaderHeight = 25, RowInset = 14, IconInset = 18, NameInset = 39;

FileHeader::FileHeader(QWidget *parent)
    : QHeaderView(Qt::Horizontal, parent)
{
    setSectionsClickable(true);
    setSectionsMovable(true);
    setStretchLastSection(false);
    setMinimumSectionSize(30);
    setMouseTracking(true);
}
void FileHeader::paintEvent(QPaintEvent *e)
{
    QHeaderView::paintEvent(e);
    // The style draws the part after the last column in its own colour.
    QPainter(viewport()).fillRect(QRect(length() - offset(), 0, width(), height()), pal->list);
}
void FileHeader::paintSection(QPainter *p, const QRect &r, int section) const
{
    p->save();
    p->fillRect(r, pal->list);
    p->fillRect(QRect(r.right(), 0, 1, HeaderHeight), pal->headerLine);
    p->setPen(pal->headerText);
    const int inset = visualIndex(section) == 0 ? 18 : 6;
    p->drawText(QRect(r.x() + inset, 0, r.width() - inset - 8, HeaderHeight), Qt::AlignVCenter,
                section == KDirModel::ModifiedTime ? QStringLiteral("Date modified") : model()->headerData(section, orientation()).toString());
    if (sortIndicatorSection() == section) { // a small symbol at the top, as in Windows
        const QPointF c(r.center().x() + 0.5, 3);
        p->setRenderHint(QPainter::Antialiasing);
        p->setPen(QPen(pal->headerText, 1));
        const double d = sortIndicatorOrder() == Qt::AscendingOrder ? 1.5 : -1.5;
        p->drawPolyline(QList<QPointF>{c + QPointF(-3, d), c - QPointF(0, d), c + QPointF(3, d)});
    }
    p->restore();
}

QString FileDelegate::display(const QModelIndex &index) const
{
    const KFileItem item = index.data(KDirModel::FileItemRole).value<KFileItem>();
    switch (index.column()) {
    case KDirModel::Name: {
        const QString name = item.text().replace(QLatin1Char('\n'), QLatin1Char(' '));
        const qsizetype dot = name.lastIndexOf(QLatin1Char('.'));
        return extensions || item.isDir() || dot <= 0 ? name : name.left(dot);
    }
    case KDirModel::ModifiedTime:
        return QLocale().toString(item.time(KFileItem::ModificationTime), QStringLiteral("dd/MM/yyyy HH:mm"));
    case KDirModel::Type:
        return item.isDir() ? QStringLiteral("File folder") : item.mimeComment();
    case KDirModel::Size:
        // Windows shows whole kilobytes, rounded up, and no size for a folder.
        return item.isDir() ? QString() : QStringLiteral("%L1 KB").arg((item.size() + 1023) / 1024);
    default:
        return index.data().toString();
    }
}
void FileDelegate::paint(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const
{
    const bool name = i.column() == KDirModel::Name;
    QRect r = o.rect;
    if (name) {
        const KFileItem item = i.data(KDirModel::FileItemRole).value<KFileItem>();
        const QRect icon(r.x() + IconInset, r.y() + 2, 16, 16);
        const double opacity = p->opacity();
        if (item.isHidden())
            p->setOpacity(0.5);
        if (item.isDir())
            Glyphs::folder(*p, icon);
        else
            QIcon::fromTheme(item.iconName(), QIcon::fromTheme(QStringLiteral("text-x-generic"))).paint(p, icon);
        p->setOpacity(opacity);
        r.setLeft(r.x() + NameInset);
    } else {
        r.adjust(6, 0, -8, 0);
    }
    p->setPen(name ? pal->name : pal->detail);
    const auto side = i.column() == KDirModel::Size ? Qt::AlignRight : Qt::AlignLeft;
    p->drawText(r, Qt::AlignVCenter | side, o.fontMetrics.elidedText(display(i), Qt::ElideRight, r.width()));
}
bool FileDelegate::helpEvent(QHelpEvent *e, QAbstractItemView *v, const QStyleOptionViewItem &o, const QModelIndex &i)
{
    // Only for a text that does not fit. Else it repeats what the user sees.
    const int space = o.rect.width() - (i.column() == KDirModel::Name ? NameInset : 14);
    const QString text = display(i);
    QToolTip::showText(e->globalPos(), v->fontMetrics().horizontalAdvance(text) > space ? text : QString(), v);
    return true;
}
QWidget *FileDelegate::createEditor(QWidget *parent, const QStyleOptionViewItem &, const QModelIndex &) const
{
    auto *e = new QLineEdit(parent);
    usePlainStyle(e);
    e->setFrame(false);
    e->setStyleSheet(QStringLiteral("QLineEdit{border:1px solid %1;background:%2;color:%3;selection-background-color:#0078d7;selection-color:#fff}")
                         .arg(pal->detail.name(), pal->list.name(), pal->name.name()));
    return e;
}
void FileDelegate::setEditorData(QWidget *editor, const QModelIndex &i) const
{
    auto *e = static_cast<QLineEdit *>(editor);
    if (!e->text().isEmpty())
        return; // The model changed while the user types.
    const KFileItem item = i.data(KDirModel::FileItemRole).value<KFileItem>();
    e->setText(item.name());
    // Windows selects the name without the extension.
    const qsizetype dot = item.isDir() ? -1 : item.name().lastIndexOf(QLatin1Char('.'));
    QMetaObject::invokeMethod(e, [e, dot] { dot > 0 ? e->setSelection(0, int(dot)) : e->selectAll(); }, Qt::QueuedConnection);
}
void FileDelegate::setModelData(QWidget *editor, QAbstractItemModel *, const QModelIndex &i) const
{
    Q_EMIT renamed(i, static_cast<QLineEdit *>(editor)->text());
}
void FileDelegate::updateEditorGeometry(QWidget *editor, const QStyleOptionViewItem &o, const QModelIndex &) const
{
    editor->setGeometry(o.rect.adjusted(NameInset - 4, 0, -4, 0));
}

FileList::FileList(QWidget *parent)
    : QTreeView(parent)
    , m_header(new FileHeader(this))
    , m_delegate(new FileDelegate(this))
{
    setHeader(m_header);
    setItemDelegate(m_delegate);
    setFrameShape(QFrame::NoFrame);
    setRootIsDecorated(false);
    setItemsExpandable(false);
    setIndentation(0);
    setUniformRowHeights(true);
    setAllColumnsShowFocus(true);
    setSelectionMode(QAbstractItemView::ExtendedSelection);
    setSelectionBehavior(QAbstractItemView::SelectRows);
    setEditTriggers(QAbstractItemView::NoEditTriggers);
    setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    setSortingEnabled(true);
    setDragDropMode(QAbstractItemView::NoDragDrop); // The view of the folder handles drops later.
    setMouseTracking(true);
    setContextMenuPolicy(Qt::CustomContextMenu);
    usePlainStyle(this);
    // Windows starts with the newest or the largest file.
    m_header->setSectionsClickable(true);
    connect(m_header, &QHeaderView::sectionClicked, this, [this](int c) {
        const bool other = std::exchange(m_sorted, c) != c;
        if (other && (c == KDirModel::ModifiedTime || c == KDirModel::Size))
            sortByColumn(c, Qt::DescendingOrder);
    });
}
void FileList::setPalette10(const WindowPalette &p)
{
    m_pal = m_header->pal = m_delegate->pal = &p;
    setStyleSheet(QStringLiteral("QTreeView{background:%1;border:0;outline:0}").arg(p.list.name()) + scrollBarStyle(p));
    m_header->viewport()->update();
    viewport()->update();
}
void FileList::paintEvent(QPaintEvent *e)
{
    QTreeView::paintEvent(e);
    if (m_message.isEmpty() || !model() || model()->rowCount() > 0)
        return;
    QPainter p(viewport());
    p.setPen(m_pal->detail);
    p.drawText(QRect(0, 14, viewport()->width(), 22), Qt::AlignCenter, m_message);
}
QRect FileList::rowRect(const QModelIndex &index) const
{
    const QRect first = visualRect(index.siblingAtColumn(header()->logicalIndex(0)));
    return {first.x() + RowInset, first.y(), header()->length() - RowInset - 4, 22};
}
void FileList::drawRow(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const
{
    // The highlight is 22 high and the rows are 21 apart, so each one covers
    // the first line of the next row.
    const QRect r = rowRect(i);
    const bool on = selectionModel()->isRowSelected(i.row(), i.parent());
    if (on || m_hot.row() == i.row()) {
        p->fillRect(r, on ? m_pal->rowSelectedEdge : m_pal->rowHoverEdge);
        p->fillRect(r.adjusted(1, 1, -1, -1), on ? m_pal->rowSelected : m_pal->rowHover);
    } else if (m_keys && hasFocus() && currentIndex().row() == i.row()) {
        p->setPen(m_pal->rowSelected);
        p->drawRect(r.adjusted(0, 0, -1, -1));
    }
    QStyleOptionViewItem cell = o;
    for (int v = 0; v < header()->count(); ++v) {
        const int c = header()->logicalIndex(v);
        if (header()->isSectionHidden(c))
            continue;
        cell.rect = QRect(columnViewportPosition(c), o.rect.y(), columnWidth(c), 21);
        m_delegate->paint(p, cell, i.siblingAtColumn(c));
    }
}
void FileList::mouseMoveEvent(QMouseEvent *e)
{
    const QModelIndex i = indexAt(e->position().toPoint());
    if (i.row() != m_hot.row()) {
        m_hot = i;
        viewport()->update();
    }
    QTreeView::mouseMoveEvent(e);
}
void FileList::leaveEvent(QEvent *e)
{
    m_hot = QModelIndex();
    viewport()->update();
    QTreeView::leaveEvent(e);
}
void FileList::mousePressEvent(QMouseEvent *e)
{
    m_keys = false;
    // A click right of the last column is a click on the background.
    if (e->position().x() > header()->length() && !(e->modifiers() & (Qt::ControlModifier | Qt::ShiftModifier)))
        clearSelection();
    QTreeView::mousePressEvent(e);
}

QString scrollBarStyle(const WindowPalette &p)
{
    return QStringLiteral(
               "QScrollBar:vertical{background:%1;width:17px;margin:17px 0 17px 0}"
               "QScrollBar::handle:vertical{background:%2;min-height:17px}"
               "QScrollBar:horizontal{background:%1;height:17px;margin:0 17px 0 17px}"
               "QScrollBar::handle:horizontal{background:%2;min-width:17px}"
               "QScrollBar::add-line,QScrollBar::sub-line{background:%1;width:17px;height:17px;subcontrol-origin:margin}"
               "QScrollBar::add-line{subcontrol-position:bottom right}QScrollBar::sub-line{subcontrol-position:top left}"
               "QScrollBar::add-page,QScrollBar::sub-page{background:%1}")
        .arg(p.scrollTrack.name(), p.scrollBar.name());
}
void FileList::keyPressEvent(QKeyEvent *e)
{
    m_keys = true; // Windows shows the focus frame only when the user uses keys.
    QTreeView::keyPressEvent(e);
}
void usePlainStyle(QWidget *w)
{
    static QStyle *plain = [] {
        QStyle *s = QStyleFactory::create(QStringLiteral("Fusion"));
        s->setParent(qApp);
        return s;
    }();
    w->setStyle(plain);
    for (QWidget *c : w->findChildren<QWidget *>())
        if (!c->isWindow())
            c->setStyle(plain);
}
