#include "filelist.h"
#include "filetable.h"
#include "glyphs.h"
#include "search.h"
#include <QLineEdit>
#include <QMouseEvent>
#include <QApplication>
#include <QHelpEvent>
#include <QMenu>
#include <QPainter>
#include <QStyleFactory>
#include <QToolTip>

// Measured on Windows 10 at 100% (docs/spec.md).
static constexpr int HeaderHeight = 25, RowInset = 14, IconInset = 18, NameInset = 39;
// The Content view, from the top of a row and from the left of the list. The
// two columns at the right move with the width: we have only one width of
// Windows (859), so that they move is our choice.
static constexpr int ContentIconX = 48, ContentIconY = 8, ContentTextX = 87, ContentLineX = 19, ContentLineEnd = 10;
static constexpr int ContentBase1 = 20, ContentBase2 = 38, ContentBase3 = 21, ContentNameSize = 15;
static constexpr double ContentPathX = 387 / 859.0, ContentSizeX = 561 / 859.0;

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
    if (content) {
        QPainter(viewport()).fillRect(viewport()->rect(), pal->list);
        return;
    }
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
                model()->headerData(section, orientation()).toString());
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
    const QString text = index.data().toString();
    if (index.column() != FileTable::Name)
        return text;
    const QString name = QString(text).replace(QLatin1Char('\n'), QLatin1Char(' '));
    const qsizetype dot = name.lastIndexOf(QLatin1Char('.'));
    return extensions || dot <= 0 || index.data(FileTable::FileRole).value<FileInfo>().folder ? name : name.left(dot);
}
void FileDelegate::paint(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const
{
    const bool name = i.column() == FileTable::Name;
    QRect r = o.rect;
    if (name) {
        const auto file = i.data(FileTable::FileRole).value<FileInfo>();
        const QRect icon(r.x() + IconInset, r.y() + 2, 16, 16);
        const double opacity = p->opacity();
        if (file.hidden)
            p->setOpacity(0.5);
        if (file.folder)
            Glyphs::folder(*p, icon);
        else
            i.data(Qt::DecorationRole).value<QIcon>().paint(p, icon);
        p->setOpacity(opacity);
        r.setLeft(r.x() + NameInset);
    } else {
        r.adjust(6, 0, -8, 0);
    }
    if (name) {
        paintName(p, r, o.fontMetrics.elidedText(display(i), Qt::ElideRight, r.width()), 2, 3, 16);
        return;
    }
    p->setPen(pal->detail);
    const auto side = i.column() == FileTable::Size ? Qt::AlignRight : Qt::AlignLeft;
    p->drawText(r, Qt::AlignVCenter | side, o.fontMetrics.elidedText(display(i), Qt::ElideRight, r.width()));
}
// The name, and a box behind each match. The box starts `before` px left of the
// text, is `after` px longer than it, and ends 1 px above the end of the row.
void FileDelegate::paintName(QPainter *p, const QRect &r, const QString &text, int before, int after, int height) const
{
    const QFontMetrics fm(p->font());
    const int top = r.center().y() - height / 2 + 1;
    for (const auto &[at, n] : Search::marks(text, marked)) {
        const int x = fm.horizontalAdvance(text.left(at)), end = fm.horizontalAdvance(text.left(at + n));
        const QRectF box = QRectF(r.x() + x - before, top, end - x + after, height).adjusted(0.5, 0.5, -0.5, -0.5);
        p->save();
        p->setRenderHint(QPainter::Antialiasing);
        QColor fill(0xffff00);
        fill.setAlphaF(0.3);
        p->setPen(QColor(0xfffd00));
        p->setBrush(fill);
        p->drawRoundedRect(box, 1.5, 1.5);
        if (const int faded = markAge - MarkHold; faded < MarkFade) {
            p->setOpacity(1 - qMax(0, faded) / double(MarkFade));
            p->setPen(faded < 0 ? QColor(0xffab00) : QColor(0xffaf00));
            p->setBrush(faded < 0 ? pal->markNew : pal->markFade);
            p->drawRoundedRect(box, 1.5, 1.5);
        }
        p->restore();
    }
    p->setPen(pal->name);
    p->drawText(r, Qt::AlignVCenter | Qt::TextSingleLine, text);
}
void FileDelegate::paintContent(QPainter *p, const QRect &row, const QModelIndex &i) const
{
    const auto file = i.data(FileTable::FileRole).value<FileInfo>();
    const QRect icon(row.x() + ContentIconX, row.y() + ContentIconY, 32, 32);
    const int text = row.x() + ContentTextX, path = row.x() + qRound(row.width() * ContentPathX), size = row.x() + qRound(row.width() * ContentSizeX);
    p->save();
    if (file.hidden)
        p->setOpacity(0.5);
    if (file.folder) {
        QIcon::fromTheme(QStringLiteral("folder")).paint(p, icon);
        if (!QIcon::hasThemeIcon(QStringLiteral("folder"))) {
            p->translate(icon.topLeft());
            p->scale(2, 2);
            Glyphs::folder(*p, QRect(0, 0, 16, 16));
        }
    } else {
        i.data(Qt::DecorationRole).value<QIcon>().paint(p, icon);
    }
    p->restore();

    const QFont normal = p->font();
    QFont large = normal;
    large.setPixelSize(ContentNameSize);
    p->setFont(large);
    const QFontMetrics fm(large);
    // The rectangle is as high as the font, so its base line is at ContentBase1.
    const QRect name(text, row.y() + ContentBase1 - fm.ascent(), path - text - 10, fm.height());
    paintName(p, name, fm.elidedText(display(i), Qt::ElideRight, name.width()), 1, 4, 21);
    p->setFont(normal);

    const QFontMetrics small(normal);
    auto put = [&](int x, int base, int end, const QString &label, const QString &value) {
        p->setPen(pal->detail);
        p->drawText(QPoint(x, row.y() + base), label);
        x += small.horizontalAdvance(label);
        p->setPen(pal->name);
        p->drawText(QPoint(x, row.y() + base), small.elidedText(value, Qt::ElideRight, end - x));
    };
    put(text, ContentBase2, path - 10, QStringLiteral("Date modified: "), dateText(file.modified));
    put(path, ContentBase3, size - 12, {}, i.siblingAtColumn(FileTable::FolderPath).data().toString());
    if (!file.folder)
        put(size, ContentBase3, row.right() - 8, QStringLiteral("Size: "), sizeText(file.size));
}
int FileDelegate::fitWidth(const QModelIndex &i, const QFontMetrics &fm) const
{
    return fm.horizontalAdvance(display(i)) + (i.column() == FileTable::Name ? NameInset + 8 : 15);
}
bool FileDelegate::helpEvent(QHelpEvent *e, QAbstractItemView *v, const QStyleOptionViewItem &o, const QModelIndex &i)
{
    if (content)
        return false;
    // Only for a text that does not fit. Else it repeats what the user sees.
    const int space = o.rect.width() - (i.column() == FileTable::Name ? NameInset : 14);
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
    const auto file = i.data(FileTable::FileRole).value<FileInfo>();
    e->setText(file.name);
    // Windows selects the name without the extension.
    const qsizetype dot = file.folder ? -1 : file.name.lastIndexOf(QLatin1Char('.'));
    QMetaObject::invokeMethod(e, [e, dot] { dot > 0 ? e->setSelection(0, int(dot)) : e->selectAll(); }, Qt::QueuedConnection);
}
void FileDelegate::setModelData(QWidget *editor, QAbstractItemModel *, const QModelIndex &i) const
{
    Q_EMIT renamed(i, static_cast<QLineEdit *>(editor)->text());
}
void FileDelegate::updateEditorGeometry(QWidget *editor, const QStyleOptionViewItem &o, const QModelIndex &) const
{
    if (content)
        editor->setGeometry(QRect(o.rect.x() + ContentTextX - 4, o.rect.y() + 2, qRound(o.rect.width() * ContentPathX) - ContentTextX, 22));
    else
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
        if (other && Columns::startsWithLargest(c))
            sortByColumn(c, Qt::DescendingOrder);
        Q_EMIT sorted();
    });
    m_header->setFirstSectionMovable(true);
    connect(m_header, &QHeaderView::sectionResized, this, &FileList::readHeader);
    connect(m_header, &QHeaderView::sectionMoved, this, &FileList::readHeader);
    connect(m_header, &QHeaderView::sectionHandleDoubleClicked, this, &FileList::fitColumn);
    m_header->setContextMenuPolicy(Qt::CustomContextMenu);
    connect(m_header, &QWidget::customContextMenuRequested, this, [this](QPoint p) {
        if (isContent())
            return;
        QMenu m(this);
        fillHeaderMenu(&m, m_header->logicalIndexAt(p));
        m.exec(m_header->viewport()->mapToGlobal(p));
    });
}
void FileList::setPalette10(const WindowPalette &p)
{
    m_pal = m_header->pal = m_delegate->pal = &p;
    setStyleSheet(QStringLiteral("QTreeView{background:%1;border:0;outline:0}").arg(p.list.name()) + scrollBarStyle(p));
    m_header->viewport()->update();
    viewport()->update();
}
void FileList::setMarked(const QString &text)
{
    m_delegate->marked = text;
    m_delegate->markAge = 0;
    m_fade.stop();
    m_new = true;
    viewport()->update();
}
void FileList::rowsInserted(const QModelIndex &parent, int first, int last)
{
    QTreeView::rowsInserted(parent, first, last);
    if (m_delegate->marked.isEmpty() || !std::exchange(m_new, false))
        return;
    m_age.start();
    m_fade.start(FileDelegate::MarkStep, this);
}
void FileList::timerEvent(QTimerEvent *e)
{
    if (e->timerId() != m_fade.timerId()) {
        QTreeView::timerEvent(e);
        return;
    }
    m_delegate->markAge = int(m_age.elapsed());
    if (m_delegate->markAge >= FileDelegate::MarkHold + FileDelegate::MarkFade)
        m_fade.stop();
    if (m_delegate->markAge >= FileDelegate::MarkHold) // before it, nothing changes
        viewport()->update();
}

void FileList::setColumns(const ColumnList &columns)
{
    m_columns = columns;
    const int by = m_header->sortIndicatorSection();
    for (const ColumnState &c : columns)
        if (c.column == by && !c.shown) // else the user cannot see the order
            sortByColumn(FileTable::Name, Qt::AscendingOrder);
    applyColumns();
}
void FileList::changeColumns(const ColumnList &columns)
{
    setColumns(columns);
    Q_EMIT columnsChanged();
}
void FileList::applyColumns()
{
    if (!model())
        return;
    m_applying = true;
    // In the Content view one column has the full width, so that a click
    // anywhere in a row is a click on it.
    m_header->setSectionResizeMode(FileTable::Name, isContent() ? QHeaderView::Stretch : QHeaderView::Interactive);
    m_header->setSectionsClickable(!isContent());
    m_header->setSectionsMovable(!isContent());
    for (int at = 0; at < m_columns.size(); ++at) {
        const ColumnState &c = m_columns[at];
        m_header->moveSection(m_header->visualIndex(c.column), at);
        m_header->setSectionHidden(c.column, isContent() ? c.column != FileTable::Name : !c.shown);
        if (!isContent() && c.shown)
            m_header->resizeSection(c.column, c.width);
    }
    m_applying = false;
    viewport()->update();
}
// The user moved or resized a column.
void FileList::readHeader()
{
    if (m_applying || isContent() || m_columns.isEmpty())
        return;
    ColumnList now;
    for (int v = 0; v < m_header->count(); ++v)
        for (ColumnState c : std::as_const(m_columns))
            if (c.column == m_header->logicalIndex(v)) {
                c.width = c.shown ? m_header->sectionSize(c.column) : c.width;
                now.append(c);
            }
    if (now == m_columns)
        return;
    m_columns = now;
    Q_EMIT columnsChanged();
}
void FileList::fitColumn(int column)
{
    int width = m_header->fontMetrics().horizontalAdvance(Columns::name(column)) + 26;
    for (int r = 0; r < model()->rowCount(); ++r)
        width = qMax(width, m_delegate->fitWidth(model()->index(r, column), fontMetrics()));
    m_header->resizeSection(column, width);
}
void FileList::fitAllColumns()
{
    for (const ColumnState &c : ColumnList(m_columns))
        if (c.shown)
            fitColumn(c.column);
}
void FileList::chooseColumns(int current)
{
    auto *d = new ColumnDialog(m_columns, current, this);
    d->setAttribute(Qt::WA_DeleteOnClose);
    connect(d, &QDialog::accepted, this, [this, d] { changeColumns(d->columns()); });
    d->open();
}
// Windows also has Authors, Tags and Title here. Files cannot fill them.
void FileList::fillHeaderMenu(QMenu *menu, int column)
{
    QAction *fit = menu->addAction(QStringLiteral("Size Column to Fit"), this, [this, column] { fitColumn(column); });
    fit->setEnabled(column >= 0);
    menu->addAction(QStringLiteral("Size All Columns to Fit"), this, &FileList::fitAllColumns);
    menu->addSeparator();
    ColumnList usual;
    for (int id : {FileTable::Name, FileTable::Modified, FileTable::Type, FileTable::Size, FileTable::Created})
        usual.append(*std::find_if(m_columns.begin(), m_columns.end(), [id](const ColumnState &c) { return c.column == id; }));
    for (const ColumnState &c : std::as_const(m_columns)) // and those that the user added
        if (c.shown && !usual.contains(c))
            usual.append(c);
    for (const ColumnState &c : std::as_const(usual)) {
        QAction *a = menu->addAction(Columns::name(c.column), this, [this, id = c.column] {
            ColumnList now = m_columns;
            const auto it = std::find_if(now.begin(), now.end(), [id](const ColumnState &s) { return s.column == id; });
            ColumnState s = *it;
            now.erase(it);
            s.shown = !s.shown;
            // A new column comes after the last one. A hidden one is the first of the hidden.
            now.insert(std::count_if(now.begin(), now.end(), [](const ColumnState &o) { return o.shown; }), s);
            changeColumns(now);
        });
        a->setCheckable(true);
        a->setChecked(c.shown);
        a->setEnabled(c.column != FileTable::Name);
    }
    menu->addSeparator();
    menu->addAction(QStringLiteral("More..."), this, [this, column] { chooseColumns(column); });
}
void FileList::setContent(bool on)
{
    if (on == isContent())
        return;
    m_delegate->content = m_header->content = on;
    applyColumns();
    m_header->updateGeometry();
    updateGeometries();
    doItemsLayout();
}

void FileList::paintEvent(QPaintEvent *e)
{
    QTreeView::paintEvent(e);
    if (m_message.isEmpty() || !model() || model()->rowCount() > 0)
        return;
    QPainter p(viewport());
    p.setPen(m_pal->message);
    p.drawText(QRect(0, isContent() ? 5 : 14, viewport()->width(), 22), Qt::AlignCenter, m_message);
}
QRect FileList::rowRect(const QModelIndex &index) const
{
    if (isContent()) // 1 px more at the top: it covers the line of the row above
        return {RowInset + 1, visualRect(index.siblingAtColumn(FileTable::Name)).y() - 1, viewport()->width() - RowInset - 1, FileDelegate::ContentHeight + 1};
    const QRect first = visualRect(index.siblingAtColumn(header()->logicalIndex(0)));
    return {first.x() + RowInset, first.y(), header()->length() - RowInset - 4, 22};
}
void FileList::drawRow(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const
{
    // The highlight is 22 high and the rows are 21 apart, so each one covers
    // the first line of the next row.
    const QRect r = rowRect(i);
    const bool on = selectionModel()->isRowSelected(i.row(), i.parent()) || (m_drop.isValid() && m_drop.row() == i.row());
    if (on || m_hot.row() == i.row()) {
        p->fillRect(r, on ? m_pal->rowSelectedEdge : m_pal->rowHoverEdge);
        p->fillRect(r.adjusted(1, 1, -1, -1), on ? m_pal->rowSelected : m_pal->rowHover);
    } else if (m_keys && hasFocus() && currentIndex().row() == i.row()) {
        p->setPen(m_pal->rowSelected);
        p->drawRect(r.adjusted(0, 0, -1, -1));
    }
    if (isContent()) {
        const int right = viewport()->width() - ContentLineEnd;
        auto line = [&](int y, const QColor &c) { p->fillRect(QRect(ContentLineX, y, right - ContentLineX, 1), c); };
        if (i.row() > 0 && (on || m_hot.row() == i.row()))
            line(r.y(), on ? m_pal->rowLineSelected : m_pal->rowLineHover);
        if (i.row() < model()->rowCount() - 1)
            line(r.bottom(), m_pal->rowLine);
        m_delegate->paintContent(p, QRect(0, o.rect.y(), viewport()->width(), FileDelegate::ContentHeight), i.siblingAtColumn(FileTable::Name));
        return;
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
