#include "filelist.h"
#include "access.h"
#include "filetable.h"
#include "glyphs.h"
#include "plaintext.h"
#include "search.h"
#include "selectionbox.h"
#include <QHash>
#include <QLineEdit>
#include <QWheelEvent>
#include <algorithm>
#include <cmath>
#include <QMouseEvent>
#include <QAccessible>
#include <QApplication>
#include <QHelpEvent>
#include <QMenu>
#include <QPainter>
#include <QScrollBar>
#include <QStyleFactory>
#include <QTextLayout>
#include <QToolTip>

// Measured on Windows 10 at 100% (docs/spec.md).
static constexpr int HeaderHeight = 25, RowInset = 14, IconInset = 18, NameInset = 39;
// The Content view, from the top of a row and from the left of the list. The
// results have their own columns, and a larger space at the left.
static constexpr int ContentTextX = 57, ContentResultsX = 29, ContentLineX = 18, ContentLineEnd = 10;
static constexpr int ContentBase1 = 20, ContentBase2 = 38, ContentBase3 = 21, ContentNameSize = 15;
// The date moves with the width of the list. Windows gave 488 of 771, and 560 of 858.
static constexpr int contentDateX(int width) { return 488 + (width - 771) * 72 / 87; }
static constexpr double ContentPathX = 387 / 859.0, ContentSizeX = 561 / 859.0;

// The space bar of a disk. It has the same colours in both modes.
static constexpr int SpaceBarHeight = 13;
static void paintSpace(QPainter *p, const QRect &r, const FileInfo &disk)
{
    const double used = 1 - double(qMin(disk.free, disk.total)) / double(disk.total);
    p->fillRect(r, QColor(0xbcbcbc));
    const QRect in = r.adjusted(1, 1, -1, -1);
    p->fillRect(in, QColor(0xe6e6e6));
    p->fillRect(QRect(in.topLeft(), QSize(qRound(in.width() * used), in.height())), QColor(used >= 0.9 ? 0xda2626 : 0x26a0da));
}
static QString spaceText(const FileInfo &disk) { return QStringLiteral("%1 free of %2").arg(sizeText(disk.free), sizeText(disk.total)); }

static bool isResults(const QModelIndex &i)
{
    const auto *table = qobject_cast<const FileTable *>(i.model());
    return table && table->isSearch();
}

FileHeader::FileHeader(QWidget *parent)
    : QHeaderView(Qt::Horizontal, parent)
{
    setSectionsClickable(true);
    setSectionsMovable(true);
    setStretchLastSection(false);
    setMinimumSectionSize(30);
    setMouseTracking(true);
    setFocusPolicy(Qt::TabFocus); // a click keeps the focus in the files
    setAccessibleName(QStringLiteral("Sort buttons")); // later, the name of the column with the focus
}
void FileHeader::focusInEvent(QFocusEvent *e)
{
    // Windows starts at the column that gives the order. A menu or another window gives the focus back.
    if (const auto why = e->reason(); m_at < 0 || isSectionHidden(m_at) || (why != Qt::PopupFocusReason && why != Qt::ActiveWindowFocusReason))
        go(qMax(0, visualIndex(sortIndicatorSection())), 1);
    viewport()->update();
}
void FileHeader::focusOutEvent(QFocusEvent *) { viewport()->update(); }
void FileHeader::go(int visual, int step)
{
    for (int v = visual; v >= 0 && v < count(); v += step)
        if (const int s = logicalIndex(v); !isSectionHidden(s)) {
            m_at = s;
            Q_EMIT shown(s);
            tell();
            viewport()->update();
            return;
        }
}
void FileHeader::tell()
{
    setAccessibleName(model()->headerData(m_at, Qt::Horizontal).toString());
    setAccessibleDescription(sortIndicatorSection() != m_at ? QString()
                             : sortIndicatorOrder() == Qt::AscendingOrder ? QStringLiteral("Sorted ascending") : QStringLiteral("Sorted descending"));
    QStringList words{accessibleName(), accessibleDescription()};
    words.removeAll(QString());
    QAccessibleAnnouncementEvent say(this, words.join(QStringLiteral(", "))); // a column is no widget
    QAccessible::updateAccessibility(&say);
}
void FileHeader::keyPressEvent(QKeyEvent *e)
{
    switch (e->modifiers() & ~Qt::KeypadModifier ? 0 : e->key()) {
    case Qt::Key_Left: go(visualIndex(m_at) - 1, -1); return;
    case Qt::Key_Right: go(visualIndex(m_at) + 1, 1); return;
    case Qt::Key_Return:
    case Qt::Key_Enter:
    case Qt::Key_Space: // as a click
        setSortIndicator(m_at, sortIndicatorSection() == m_at && sortIndicatorOrder() == Qt::AscendingOrder ? Qt::DescendingOrder : Qt::AscendingOrder);
        Q_EMIT sectionClicked(m_at);
        tell();
        return;
    default: e->ignore();
    }
}
QVariant FileHeader::inputMethodQuery(Qt::InputMethodQuery q) const
{
    if (q == Qt::ImCursorRectangle && m_at >= 0)
        return QRect(sectionViewportPosition(m_at), 0, sectionSize(m_at), height());
    return QHeaderView::inputMethodQuery(q);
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
                model()->headerData(section, orientation()).toString());
    if (sortIndicatorSection() == section) { // a small symbol at the top, as in Windows
        const QPointF c(r.center().x() + 0.5, 3);
        p->setRenderHint(QPainter::Antialiasing);
        p->setPen(QPen(pal->headerText, 1));
        const double d = sortIndicatorOrder() == Qt::AscendingOrder ? 1.5 : -1.5;
        p->drawPolyline(QList<QPointF>{c + QPointF(-3, d), c - QPointF(0, d), c + QPointF(3, d)});
    }
    p->restore();
    if (hasFocus() && m_at == section) {
        p->setPen(pal->headerText);
        p->drawRect(QRect(r.x(), 0, r.width() - 2, HeaderHeight - 1));
    }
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
        paintPicture(p, {r.x() + IconInset, r.y() + 2, 16, 16}, i);
        r.setLeft(r.x() + NameInset);
    } else {
        r.adjust(6, 0, -8, 0);
    }
    if (name) {
        const QString text = o.fontMetrics.elidedText(display(i), Qt::ElideRight, r.width());
        paintName(p, r, text, Search::marks(text, marked), 2, 3, 16);
        return;
    }
    p->setPen(pal->detail);
    const auto side = i.column() == FileTable::Size || i.column() == FileTable::TotalSize || i.column() == FileTable::FreeSpace ? Qt::AlignRight : Qt::AlignLeft;
    p->drawText(r, Qt::AlignVCenter | side, o.fontMetrics.elidedText(display(i), Qt::ElideRight, r.width()));
}
// The name, and a box behind each match. The box starts `before` px left of the
// text, is `after` px longer than it, and ends 1 px above the end of the row.
void FileDelegate::paintName(QPainter *p, const QRect &r, const QString &text, const Marks &marks, int before, int after, int height) const
{
    const QFontMetrics fm(p->font());
    const int top = r.center().y() - height / 2 + 1;
    for (const auto &[at, n] : marks) {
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
// A thumbnail goes here, in the place of the icon, when we have them.
void FileDelegate::paintPicture(QPainter *p, const QRect &r, const QModelIndex &i) const
{
    const auto file = i.data(FileTable::FileRole).value<FileInfo>();
    p->save();
    if (file.hidden || !file.note.isEmpty())
        p->setOpacity(0.5);
    if (const QPixmap *small = thumbnail ? thumbnail(file) : nullptr) {
        // Never larger than the picture is. It stands at the bottom, as in Windows.
        const QRect space = r.marginsRemoved(layout.aroundThumbnail);
        const QSizeF own = QSizeF(small->size()) / p->device()->devicePixelRatio();
        QRectF from(small->rect());
        QSize size = (own.width() > space.width() || own.height() > space.height() ? own.scaled(space.size(), Qt::KeepAspectRatio) : own).toSize();
        if (layout.squareThumbnail && own.width() >= space.width() && own.height() >= space.height()) { // the middle of it
            size = space.size();
            const QSizeF part = QSizeF(size).scaled(from.size(), Qt::KeepAspectRatio);
            from = QRectF(QPointF((from.width() - part.width()) / 2, (from.height() - part.height()) / 2), part);
        }
        size = size.expandedTo({1, 1});
        const QRect to(QPoint(space.x() + (space.width() - size.width()) / 2, space.y() + space.height() - size.height()), size);
        p->setRenderHint(QPainter::SmoothPixmapTransform);
        p->drawPixmap(QRectF(to), *small, from);
        if (!layout.aroundThumbnail.isNull()) {
            static constexpr int Shadow[] = {70, 32, 8}; // of 255, from the edge
            for (int n = 0; n < 3; ++n) {
                const QColor c(0, 0, 0, Shadow[n]);
                p->fillRect(to.right() + 1 + n, to.y() + 2 + n, 1, to.height() - 2, c);
                p->fillRect(to.x() + 2 + n, to.bottom() + 1 + n, to.width() - 1, 1, c);
            }
        }
    } else if (const QIcon icon = file.place || !file.folder ? i.data(Qt::DecorationRole).value<QIcon>() : QIcon(); file.place && !icon.isNull()) {
        // The small icons of a theme have one dark colour, so a large one gets smaller.
        p->setRenderHint(QPainter::SmoothPixmapTransform);
        p->drawPixmap(r, icon.pixmap(QSize(64, 64).expandedTo(r.size()), p->device()->devicePixelRatio()));
    } else if (!file.folder) {
        icon.paint(p, r);
    } else {
        Glyphs::folder(*p, r);
    }
    p->restore();
}
void FileDelegate::paintItem(QPainter *p, const QRect &item, const QModelIndex &i) const
{
    paintPicture(p, {item.topLeft() + layout.pictureAt, QSize(layout.look.picture, layout.look.picture)}, i);
    if (layout.look.view == View::Content) {
        paintContent(p, item, i);
        return;
    }
    const QFontMetrics fm(p->font());
    const Marks marks = Search::marks(display(i), marked);
    QRect line(item.topLeft() + layout.nameAt, QSize(layout.nameWidth(item.width(), false), ViewLayout::NameLine));
    if (layout.look.view == View::Tiles) {
        // A folder has its name only.
        const auto file = i.data(FileTable::FileRole).value<FileInfo>();
        const QStringList more = file.total ? QStringList{QString(), spaceText(file)} : !file.note.isEmpty() ? QStringList{file.note} : file.folder ? QStringList() : QStringList{i.siblingAtColumn(FileTable::Type).data().toString(), sizeText(file.size)};
        const int lines = int(more.size()) + 1;
        line = ViewLayout::tileLine(item, 0, lines);
        p->setPen(pal->detail);
        for (int n = 1; n < lines; ++n) {
            const QRect r = ViewLayout::tileLine(item, n, lines);
            if (file.total && n == 1)
                paintSpace(p, {r.x(), r.y() + 1, r.width() - 1, SpaceBarHeight}, file);
            p->drawText(r, Qt::AlignVCenter | Qt::TextSingleLine, fm.elidedText(more[n - 1], Qt::ElideRight, r.width()));
        }
    }
    for (const Line &l : nameLines(i, p->font(), item.width())) {
        Marks here; // the part of each match that is on this line
        for (const auto &[at, n] : marks)
            if (const int a = qMax(at - l.from, 0), b = qMin(at + n - l.from, int(l.text.size())); a < b)
                here.append({a, b - a});
        QRect r = line;
        if (layout.centred)
            r.moveLeft(item.x() + (!marks.isEmpty() && layout.markedAt >= 0 ? layout.markedAt : (item.width() - fm.horizontalAdvance(l.text.trimmed())) / 2));
        paintName(p, r, l.text, here, 2, 3, 16);
        line.translate(0, ViewLayout::NameLine);
    }
}
void FileDelegate::paintContent(QPainter *p, const QRect &item, const QModelIndex &i) const
{
    const auto file = i.data(FileTable::FileRole).value<FileInfo>();
    const bool results = isResults(i);
    // From the left of the list. The highlight starts on the line of the row above.
    const QRect row(item.x() - ViewLayout::Left, item.y() + 1, item.width() + ViewLayout::Left, item.height() - 1);
    const int text = row.x() + ContentTextX + (results ? ContentResultsX : 0), size = row.x() + qRound(row.width() * ContentSizeX);
    const int path = row.x() + (results ? qRound(row.width() * ContentPathX) : qMax(row.width() / 2, contentDateX(row.width())));
    const QFont normal = p->font();
    QFont large = normal;
    large.setPixelSize(ContentNameSize);
    p->setFont(large);
    const QFontMetrics fm(large);
    // The rectangle is as high as the font, so its base line is at ContentBase1.
    const QRect name(text, row.y() + ContentBase1 - fm.ascent(), path - text - 10, fm.height());
    const QString shown = fm.elidedText(display(i), Qt::ElideRight, name.width());
    paintName(p, name, shown, Search::marks(shown, marked), 1, 4, 21);
    p->setFont(normal);

    const QFontMetrics small(normal);
    auto put = [&](int x, int base, int end, const QString &label, const QString &value) {
        p->setPen(pal->detail);
        p->drawText(QPoint(x, row.y() + base), label);
        x += small.horizontalAdvance(label);
        p->setPen(pal->name);
        p->drawText(QPoint(x, row.y() + base), small.elidedText(value, Qt::ElideRight, end - x));
    };
    if (file.total) {
        paintSpace(p, {text - 1, row.y() + 28, path - text - 12, SpaceBarHeight}, file);
        put(path, ContentBase3, row.right() - 8, {}, i.siblingAtColumn(FileTable::Type).data().toString());
        put(path, ContentBase2, row.right() - 8, {}, spaceText(file));
        return;
    }
    if (!file.note.isEmpty())
        put(path, ContentBase3, row.right() - 8, {}, file.note);
    if (!results && !file.modified.isValid())
        return;
    if (!results) {
        put(path, ContentBase3, row.right() - 8, QStringLiteral("Date modified: "), dateText(file.modified));
        if (!file.folder) {
            put(path, ContentBase2, row.right() - 8, QStringLiteral("Size: "), sizeText(file.size));
            put(text, ContentBase2, path - 10, QStringLiteral("Type: "), i.siblingAtColumn(FileTable::Type).data().toString());
        }
        return;
    }
    put(text, ContentBase2, path - 10, QStringLiteral("Date modified: "), dateText(file.modified));
    put(path, ContentBase3, size - 12, {}, i.siblingAtColumn(FileTable::FolderPath).data().toString());
    if (!file.folder)
        put(size, ContentBase3, row.right() - 8, QStringLiteral("Size: "), sizeText(file.size));
}
QList<FileDelegate::Line> FileDelegate::split(const QString &name, const QFont &font, int width, bool *all)
{
    if (QFontMetrics(font).horizontalAdvance(name) <= width) { // most names, and much faster
        if (all)
            *all = true;
        return {{name, 0}};
    }
    QTextOption o;
    o.setWrapMode(QTextOption::WrapAtWordBoundaryOrAnywhere);
    QTextLayout layout(name, font);
    layout.setTextOption(o);
    QList<Line> out;
    layout.beginLayout();
    if (all)
        *all = true;
    for (QTextLine l = layout.createLine(); l.isValid(); l = layout.createLine()) {
        l.setLineWidth(width);
        out.append({name.mid(l.textStart(), l.textLength()), l.textStart()});
        if (out.size() < 2 || l.textStart() + l.textLength() == name.size())
            continue;
        out.last().text = QFontMetrics(font).elidedText(name.mid(l.textStart()), Qt::ElideRight, width);
        if (all)
            *all = false;
        break;
    }
    layout.endLayout();
    return out;
}
QList<FileDelegate::Line> FileDelegate::nameLines(const QModelIndex &i, const QFont &font, int itemWidth, bool *all) const
{
    const QString name = display(i);
    const int width = layout.nameWidth(itemWidth, !Search::marks(name, marked).isEmpty());
    if (layout.nameLines > 1)
        return split(name, font, width, all);
    const QString shown = QFontMetrics(font).elidedText(name, Qt::ElideRight, width);
    if (all)
        *all = shown == name;
    return {{shown, 0}};
}
int FileDelegate::itemHeight(const QModelIndex &i, const QFont &font) const
{
    const int more = layout.nameLines > 1 ? int(nameLines(i, font, layout.item.width()).size()) - 1 : 0;
    return layout.item.height() + qMax(0, more) * ViewLayout::NameLine;
}
int FileDelegate::fitWidth(const QModelIndex &i, const QFontMetrics &fm) const
{
    return fm.horizontalAdvance(display(i)) + (i.column() == FileTable::Name ? NameInset + 8 : 15);
}
bool FileDelegate::helpEvent(QHelpEvent *e, QAbstractItemView *v, const QStyleOptionViewItem &o, const QModelIndex &i)
{
    if (layout.look.view == View::Content)
        return false;
    if (layout.look.view != View::Details) {
        bool all = true;
        nameLines(i, v->font(), o.rect.width(), &all);
        QToolTip::showText(e->globalPos(), all ? QString() : tipText(display(i)), v);
        return true;
    }
    // Only for a text that does not fit. Else it repeats what the user sees.
    const int space = o.rect.width() - (i.column() == FileTable::Name ? NameInset : 14);
    const QString text = display(i);
    QToolTip::showText(e->globalPos(), v->fontMetrics().horizontalAdvance(text) > space ? tipText(text) : QString(), v);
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
void FileDelegate::updateEditorGeometry(QWidget *editor, const QStyleOptionViewItem &o, const QModelIndex &i) const
{
    const QRect r = o.rect;
    const int name = r.x() + layout.nameAt.x() - 4;
    if (layout.look.view == View::Details)
        editor->setGeometry(r.adjusted(NameInset - 4, 0, -4, 0));
    else if (layout.look.view == View::Content)
        editor->setGeometry(QRect(name + (isResults(i) ? ContentResultsX : 0), r.y() + 3, r.width() / 3, 22));
    else if (layout.centred)
        editor->setGeometry(QRect(r.x(), r.y() + layout.nameAt.y() - 3, r.width(), 21));
    else if (layout.look.view == View::Tiles)
        editor->setGeometry(ViewLayout::tileLine(r, 0, i.data(FileTable::FileRole).value<FileInfo>().total ? 3 : i.data(FileTable::FileRole).value<FileInfo>().folder ? 1 : 3).adjusted(-4, -2, 0, 4));
    else // the List view can be narrower than a new name
        editor->setGeometry(QRect(name, r.y(), qMax(120, r.right() + 1 - name), r.height()));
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
    Access::install();
    setAccessibleName(QStringLiteral("Items View"));
    connect(m_header, &FileHeader::shown, this, [this](int c) {
        const int x = columnViewportPosition(c), over = x + columnWidth(c) - viewport()->width();
        if (x < 0 || over > 0)
            horizontalScrollBar()->setValue(horizontalScrollBar()->value() + (x < 0 ? x : qMin(over, x)));
    });
    usePlainStyle(this);
    // A file that is on the screen without its picture: ask for all of them, soon.
    m_delegate->thumbnail = [this](const FileInfo &file) -> const QPixmap * {
        if (!m_thumbnails || look().picture < SmallestThumbnail || file.folder || file.place || !file.size)
            return nullptr;
        if (!thumbnailOf(file) && !m_wanted.contains(file.url) && !m_wantTimer.isActive())
            m_wantTimer.start(50, this);
        const Thumbnail *t = m_pictures.object(file.url); // the old one is better than none
        return t && !t->picture.isNull() ? &t->picture : nullptr;
    };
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
    forgetPlaces();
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
    if (e->timerId() == m_wantTimer.timerId()) {
        m_wantTimer.stop();
        wantThumbnails();
        return;
    }
    if (e->timerId() == m_boxTimer.timerId()) {
        // Faster, when the pointer is farther from the edge.
        auto step = [](int at, int size) { return at < 0 ? qMax(-60, at / 2 - 4) : at >= size ? qMin(60, (at - size) / 2 + 4) : 0; };
        const int x = step(m_pointer.x(), viewport()->width()), y = step(m_pointer.y(), viewport()->height());
        if (x || y) {
            horizontalScrollBar()->setValue(horizontalScrollBar()->value() + x);
            verticalScrollBar()->setValue(verticalScrollBar()->value() + y);
            moveBox();
        }
        return;
    }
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
    for (int c = 0; c < m_header->count(); ++c) // a list does not offer all columns
        if (std::none_of(m_columns.cbegin(), m_columns.cend(), [c](const ColumnState &s) { return s.column == c; }))
            m_header->setSectionHidden(c, true);
    for (int at = 0; at < m_columns.size(); ++at) {
        const ColumnState &c = m_columns[at];
        m_header->moveSection(m_header->visualIndex(c.column), at);
        m_header->setSectionHidden(c.column, !c.shown);
        if (c.shown)
            m_header->resizeSection(c.column, c.width);
    }
    m_applying = false;
    viewport()->update();
}
// The user moved or resized a column.
void FileList::readHeader()
{
    if (m_applying || m_columns.isEmpty())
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
        if (const auto it = std::find_if(m_columns.cbegin(), m_columns.cend(), [id](const ColumnState &c) { return c.column == id; }); it != m_columns.cend())
            usual.append(*it);
    // And those that the user added.
    for (const ColumnState &c : std::as_const(m_columns))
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
void FileList::setLook(Look now)
{
    if (now == look())
        return;
    // One file stays in view: the one under the pointer, the one that the user
    // works with, or the first one.
    const QPoint pointer = viewport()->mapToGlobal(m_zoomAt);
    QPersistentModelIndex keep = m_zooming ? m_zoomFile : QPersistentModelIndex();
    const bool atPointer = keep.isValid();
    if (!atPointer && currentIndex().isValid() && selectionModel()->isRowSelected(currentIndex().row(), {}))
        keep = currentIndex();
    const bool atTop = !keep.isValid();
    if (atTop)
        keep = firstVisible();

    m_delegate->layout = ViewLayout::of(now);
    m_cells.reset();
    m_header->setHidden(!isTable());
    updateGeometries();
    doItemsLayout();
    horizontalScrollBar()->setValue(0);
    m_header->setOffset(0);
    if (!keep.isValid())
        return;
    if (atPointer)
        scrollSoThat(keep, viewport()->mapFromGlobal(pointer) - QRect({}, visualRect(keep).size()).center());
    else if (atTop)
        scrollSoThat(keep, {ViewLayout::Left, layout().top});
    else
        scrollTo(keep);
}
void FileList::setExtensions(bool on)
{
    m_delegate->extensions = on;
    forgetPlaces();
    updateGeometries();
    viewport()->update();
}
QModelIndex FileList::firstVisible() const
{
    if (isPlain())
        return indexAt({1, 1});
    const auto rows = cells().touched(viewport()->rect().translated(horizontalOffset(), verticalOffset()));
    return rows.isEmpty() ? QModelIndex() : model()->index(rows.first().first, FileTable::Name);
}
void FileList::scrollSoThat(const QModelIndex &i, QPoint isAt)
{
    executeDelayedItemsLayout();
    const QPoint by = visualRect(i).topLeft() - isAt;
    if (layout().down)
        horizontalScrollBar()->setValue(horizontalScrollBar()->value() + by.x());
    else
        verticalScrollBar()->setValue(verticalScrollBar()->value() + by.y());
}

// The places of the files, in all views but Details.
void FileList::setModel(QAbstractItemModel *model)
{
    // Before the view connects itself, because it asks for the places then.
    connect(model, &QAbstractItemModel::rowsInserted, this, &FileList::forgetPlaces);
    connect(model, &QAbstractItemModel::rowsRemoved, this, &FileList::forgetPlaces);
    connect(model, &QAbstractItemModel::layoutChanged, this, &FileList::forgetPlaces);
    connect(model, &QAbstractItemModel::modelReset, this, &FileList::forgetPlaces);
    connect(model, &QAbstractItemModel::modelReset, this, &FileList::forgetWanted);
    connect(model, &QAbstractItemModel::dataChanged, this, [this] {
        forgetPlaces();
        if (layout().down || layout().nameLines > 1) // a new name can need more space
            scheduleDelayedItemsLayout();
    });
    QTreeView::setModel(model);
}
// A square shows only the middle, so it needs a larger picture.
int FileList::thumbnailPixels() const { return int(std::ceil(look().picture * (layout().squareThumbnail ? 2 : 1) * devicePixelRatioF())); }
const FileList::Thumbnail *FileList::thumbnailOf(const FileInfo &file) const
{
    const Thumbnail *t = m_pictures.object(file.url);
    return t && t->modified == file.modified && t->size == file.size && t->pixels >= thumbnailPixels() ? t : nullptr;
}
bool FileList::hasThumbnail(const QUrl &file) const
{
    const Thumbnail *t = m_pictures.object(file);
    return t && !t->picture.isNull();
}
void FileList::setThumbnails(bool on)
{
    m_thumbnails = on;
    m_pictures.clear(); // a file that had none can have one now
    forgetWanted();
    viewport()->update();
}
void FileList::forgetWanted()
{
    m_wantTimer.stop();
    if (!std::exchange(m_wanted, {}).isEmpty())
        Q_EMIT thumbnailsWanted({}, 0);
}
// What the user sees now, and nothing that went out of the window.
void FileList::wantThumbnails()
{
    if (!m_thumbnails || look().picture < SmallestThumbnail)
        return;
    QList<FileInfo> files;
    m_wanted.clear();
    for (auto [first, last] : cells().touched(viewport()->rect().translated(horizontalOffset(), verticalOffset())))
        for (int row = first; row <= last; ++row)
            if (const auto file = model()->index(row, FileTable::Name).data(FileTable::FileRole).value<FileInfo>(); !file.folder && !file.place && file.size && !thumbnailOf(file)) {
                files.append(file);
                m_wanted.insert(file.url, file);
            }
    Q_EMIT thumbnailsWanted(files, thumbnailPixels());
}
void FileList::addThumbnail(const QUrl &file, const QImage &picture)
{
    const auto it = m_wanted.constFind(file);
    if (it == m_wanted.cend())
        return;
    m_pictures.insert(file, new Thumbnail{QPixmap::fromImage(picture), it->modified, it->size, thumbnailPixels()}, 1 + picture.sizeInBytes() / 1024);
    m_wanted.erase(it);
    viewport()->update();
}
void FileList::endThumbnails()
{
    for (const FileInfo &f : std::exchange(m_wanted, {}))
        m_pictures.insert(f.url, new Thumbnail{{}, f.modified, f.size, thumbnailPixels()}, 1);
    viewport()->update(); // a file that came while we waited
}
void FileList::changeEvent(QEvent *e)
{
    if (e->type() == QEvent::FontChange)
        forgetPlaces();
    QTreeView::changeEvent(e);
}
void FileList::forgetPlaces()
{
    m_cells.reset();
    m_sections.reset();
    m_nameWidths.clear();
}
static QString titleOf(const FileTable::Part &s) { return QStringLiteral("%1 (%L2)").arg(s.section->title).arg(s.count); }
const QList<FileTable::Part> &FileList::sections() const
{
    if (!m_sections) {
        const auto *table = qobject_cast<const FileTable *>(model());
        m_sections = table ? table->sections() : QList<FileTable::Part>();
    }
    return *m_sections;
}
Cells FileList::cells() const
{
    const int count = model() ? model()->rowCount() : 0;
    if (!sections().isEmpty()) {
        const QSize space = isTable() ? QSize(header()->length() - 4, viewport()->height()) : maximumViewportSize();
        if (!m_cells || m_cellsFor != space) {
            m_cellsFor = space;
            QList<Cells::Part> parts;
            for (const FileTable::Part &s : sections())
                parts.append({s.count, !m_closed.contains(s.section->id), fontMetrics().horizontalAdvance(titleOf(s))});
            m_cells.emplace(layout(), parts, space, isTable() ? 0 : verticalScrollBar()->sizeHint().width(), !m_delegate->marked.isEmpty(),
                            [this](int first, int end) { return widthOfNames(first, end); });
        }
        return *m_cells;
    }
    if (isTable()) // the columns can end before the list does
        return Cells(layout(), count, {header()->length() - 3, 0}, 0);
    if (!m_cells || m_cells->count != count || m_cellsFor != maximumViewportSize()) {
        m_cellsFor = maximumViewportSize();
        m_cells.emplace(layout(), count, m_cellsFor, verticalScrollBar()->sizeHint().width(), !m_delegate->marked.isEmpty(),
                        [this](int first, int end) { return widthOfNames(first, end); });
    }
    return *m_cells;
}
// The exact width of 40,000 names takes too long. The sum of the letters is the
// same or a little more.
int FileList::widthOfNames(int first, int end) const
{
    if (m_nameWidths.isEmpty()) {
        const QFontMetricsF fm(font());
        QHash<char16_t, qreal> widths;
        const int count = model()->rowCount();
        m_nameWidths.reserve(count);
        for (int r = 0; r < count; ++r) {
            const QString name = m_delegate->display(model()->index(r, FileTable::Name));
            qreal w = 0;
            for (const QChar c : name) {
                auto it = widths.constFind(c.unicode());
                if (it == widths.constEnd())
                    it = widths.insert(c.unicode(), fm.horizontalAdvance(c));
                w += *it;
            }
            m_nameWidths.append(int(std::ceil(w)));
        }
    }
    return *std::max_element(m_nameWidths.cbegin() + first, m_nameWidths.cbegin() + end);
}
int FileList::horizontalOffset() const { return isTable() ? QTreeView::horizontalOffset() : horizontalScrollBar()->value(); }
QRect FileList::visualRect(const QModelIndex &i) const
{
    if (isPlain())
        return QTreeView::visualRect(i);
    if (!i.isValid())
        return {};
    QRect r = cells().item(i.row());
    if (r.isNull()) // in a closed section
        return {};
    r.translate(-horizontalOffset(), -verticalOffset());
    if (isTable())
        return {columnViewportPosition(i.column()), r.y(), columnWidth(i.column()), 21};
    r.setHeight(m_delegate->itemHeight(i.siblingAtColumn(FileTable::Name), font()));
    return r;
}
QModelIndex FileList::indexAt(const QPoint &p) const
{
    if (isPlain())
        return QTreeView::indexAt(p);
    if (isTable()) {
        const auto rows = cells().touched({ViewLayout::Left, p.y() + verticalOffset(), 1, 1});
        return rows.isEmpty() ? QModelIndex() : model()->index(rows.last().second, header()->logicalIndexAt(p.x()));
    }
    const auto rows = cells().touched({p + QPoint(horizontalOffset(), verticalOffset()), QSize(1, 1)});
    const QModelIndex i = rows.isEmpty() ? QModelIndex() : model()->index(rows.first().first, FileTable::Name);
    return i.isValid() && visualRect(i).contains(p) ? i : QModelIndex(); // a short name leaves a space
}
void FileList::scrollTo(const QModelIndex &index, ScrollHint hint)
{
    if (isPlain()) {
        QTreeView::scrollTo(index, hint);
        return;
    }
    if (!index.isValid())
        return;
    executeDelayedItemsLayout();
    // The first line shows with the space before it.
    QRect r = visualRect(index);
    if (r.isEmpty())
        return;
    const Cells places = cells();
    if (!places.blocks.empty()) {
        const Cells::Block &b = places.blocks[places.blockOf(index.row())];
        if (!layout().down && index.row() - b.first < b.cells.perLine)
            r.setTop(b.header.y() - verticalOffset() - (b.first ? 0 : layout().top));
    } else if (index.row() < places.perLine)
        r.adjust(layout().down ? -ViewLayout::Left : 0, layout().down ? 0 : -layout().top, 0, 0);
    auto scroll = [hint](QScrollBar *bar, int from, int size, int all) {
        const int space = all - size;
        if (hint == PositionAtCenter)
            bar->setValue(bar->value() + from - space / 2);
        else if (hint == PositionAtTop || (hint == EnsureVisible && (from < 0 || space < 0)))
            bar->setValue(bar->value() + from);
        else if (hint == PositionAtBottom || from > space)
            bar->setValue(bar->value() + from - space);
    };
    if (layout().down)
        scroll(horizontalScrollBar(), r.x(), r.width(), viewport()->width());
    else
        scroll(verticalScrollBar(), r.y(), r.height(), viewport()->height());
}
void FileList::closeEditor(QWidget *editor, QAbstractItemDelegate::EndEditHint hint)
{
    const int step = hint == QAbstractItemDelegate::EditNextItem ? 1 : hint == QAbstractItemDelegate::EditPreviousItem ? -1 : 0;
    // Qt goes to the next column, and stops at the last file.
    QTreeView::closeEditor(editor, step ? QAbstractItemDelegate::NoHint : hint);
    if (step)
        Q_EMIT editNext(step);
}
QModelIndex FileList::moveCursor(CursorAction action, Qt::KeyboardModifiers modifiers)
{
    if (isPlain())
        return QTreeView::moveCursor(action, modifiers);
    if (!sections().isEmpty())
        return model()->index(moveInSections(action), FileTable::Name);
    const Cells c = cells();
    if (!c.count)
        return {};
    // In a line to the next file, or to the same place in the next line.
    const bool down = layout().down, one = !layout().step.width() && !down;
    const int n = c.perLine, last = c.count - 1, at = currentIndex().row();
    const int seen = down ? 1 : qMax(1, viewport()->height() / layout().step.height()), page = n * seen;
    auto line = [&](int by) { return by < 0 ? (at >= n ? at - n : at) : at / n < last / n ? at + n : at; };
    int to = at;
    switch (action) {
    case MovePrevious: to = at - 1; break;
    case MoveNext: to = at + 1; break;
    case MoveLeft: to = one ? at : down ? line(-1) : at - 1; break;
    case MoveRight: to = one ? at : down ? line(1) : at + 1; break;
    case MoveUp: to = down ? at - 1 : line(-1); break;
    case MoveDown: to = down ? at + 1 : line(1); break;
    case MovePageUp: to = at >= page ? at - page : at % n; break;
    case MovePageDown: to = at + page; break;
    case MoveHome: to = 0; break;
    case MoveEnd: to = last; break;
    }
    return model()->index(at < 0 && action != MoveEnd ? 0 : qBound(0, to, last), FileTable::Name);
}
// Qt gives a point, or for Shift a rectangle from the first file to the last
// one. Windows selects all files between them in the order of the list.
void FileList::setSelection(const QRect &rect, QItemSelectionModel::SelectionFlags command)
{
    if (isPlain()) {
        QTreeView::setSelection(rect, command);
        return;
    }
    const QModelIndex a = indexAt(rect.topLeft()), b = indexAt(rect.bottomRight());
    QItemSelection s;
    if (a.isValid() && b.isValid())
        s = visible(qMin(a.row(), b.row()), qMax(a.row(), b.row()));
    selectionModel()->select(s, command | QItemSelectionModel::Rows);
}
QRegion FileList::visualRegionForSelection(const QItemSelection &s) const
{
    return isPlain() ? QTreeView::visualRegionForSelection(s) : QRegion(viewport()->rect());
}
void FileList::updateGeometries()
{
    if (isTable()) {
        const int at = verticalScrollBar()->value();
        QTreeView::updateGeometries();
        if (!isPlain()) { // QTreeView knows nothing of the headers
            verticalScrollBar()->setRange(0, qMax(0, cells().size.height() - viewport()->height()));
            verticalScrollBar()->setPageStep(viewport()->height());
            verticalScrollBar()->setValue(at);
        }
        return;
    }
    setViewportMargins(0, 0, 0, 0);
    const Cells c = cells();
    const bool down = layout().down;
    const int high = layout().step.height();
    verticalScrollBar()->setPageStep(c.space.height());
    verticalScrollBar()->setSingleStep(high > 60 ? high / 3 : high); // a notch of the wheel: one row, or three low ones
    verticalScrollBar()->setRange(0, down ? 0 : qMax(0, c.size.height() - c.space.height()));
    horizontalScrollBar()->setPageStep(c.space.width());
    horizontalScrollBar()->setSingleStep(40);
    horizontalScrollBar()->setRange(0, down ? qMax(0, c.size.width() - c.space.width()) : 0);
    QAbstractItemView::updateGeometries();
}
void FileList::scrollContentsBy(int dx, int dy)
{
    if (isTable())
        QTreeView::scrollContentsBy(dx, dy);
    if (!isPlain())
        updateEditorGeometries();
    if (!isPlain() || m_boxOn) // the box does not move with the rows
        viewport()->update();
}
void FileList::wheelEvent(QWheelEvent *e)
{
    if (e->modifiers() & Qt::ControlModifier) {
        m_wheel += e->angleDelta().y(); // a fine wheel sends small parts of a step
        const int steps = m_wheel / QWheelEvent::DefaultDeltasPerStep;
        m_wheel %= QWheelEvent::DefaultDeltasPerStep;
        // The pointer can come between two files, so the first notch decides.
        if (const QPoint p = e->position().toPoint(); !m_zoomFile.isValid() || p != m_zoomAt) {
            m_zoomAt = p;
            m_zoomFile = indexAt(p);
        }
        m_zooming = true;
        if (steps)
            Q_EMIT zoomed(steps);
        m_zooming = false;
        e->accept();
        return;
    }
    m_wheel = 0;
    m_zoomFile = QModelIndex();
    if (layout().down)
        QApplication::sendEvent(horizontalScrollBar(), e);
    else
        QTreeView::wheelEvent(e);
}
void FileList::paintItems(const QRect &part)
{
    QPainter p(viewport());
    p.fillRect(part, m_pal->list);
    p.setFont(font());
    const bool content = look().view == View::Content;
    const Cells places = cells();
    auto line = [&](int y, const QColor &c) { p.fillRect(QRect(ContentLineX, y, viewport()->width() - ContentLineEnd - ContentLineX, 1), c); };
    for (int s = 0; s < int(places.blocks.size()); ++s)
        if (sectionRect(s).intersects(part))
            paintSection(&p, s);
    for (auto [first, last] : places.touched(part.translated(horizontalOffset(), verticalOffset()))) {
        for (int row = first; row <= last; ++row) {
            const QModelIndex i = model()->index(row, FileTable::Name);
            const QRect r = visualRect(i);
            paintBack(&p, i);
            if (isTable()) {
                paintCells(&p, i, r.y());
                continue;
            }
            const Cells::Block *in = places.blocks.empty() ? nullptr : &places.blocks[places.blockOf(row)];
            const int top = in ? in->first : 0, end = in ? in->first + in->count : model()->rowCount();
            if (content && row > top && (isBright(i) || m_hot.row() == row))
                line(r.y(), isBright(i) ? m_pal->rowLineSelected : m_pal->rowLineHover);
            if (content && row < end - 1)
                line(r.bottom(), m_pal->rowLine);
            m_delegate->paintItem(&p, r, i);
        }
    }
}

// The sections.
static constexpr int SectionTitleX = 20, SectionListX = 5, SectionLineGap = 7;
int FileList::sectionAt(QPoint p) const
{
    if (sections().isEmpty() || !viewport()->rect().contains(p))
        return -1;
    // In Details a header is as wide as the list, and it does not move with the columns.
    return cells().blockAt({isTable() ? 0 : p.x() + (layout().down ? horizontalOffset() : 0), p.y() + verticalOffset()});
}
QRect FileList::sectionRect(int s) const
{
    QRect r = cells().blocks.at(s).header.translated(layout().down ? -horizontalOffset() : 0, -verticalOffset());
    if (isTable()) // the columns can end before the list does
        r.setWidth(viewport()->width());
    return r;
}
int FileList::chosenSection() const
{
    for (int s = 0; s < sections().size(); ++s)
        if (sections()[s].section->id == m_chosen)
            return s;
    return -1;
}
bool FileList::isOpen(int s) const { return !m_closed.contains(sections().at(s).section->id); }
void FileList::setOpen(int s, bool open)
{
    const FileTable::Part part = sections().at(s);
    if (open == isOpen(s))
        return;
    open ? (void)m_closed.remove(part.section->id) : (void)m_closed.insert(part.section->id);
    // The user cannot see these files now, so a command must not change them.
    // A chosen header says that they are selected.
    if (!open && chosenSection() != s)
        selectionModel()->select(QItemSelection(model()->index(part.first, 0), model()->index(part.first + part.count - 1, 0)),
                                 QItemSelectionModel::Deselect | QItemSelectionModel::Rows);
    m_cells.reset();
    updateGeometries();
    viewport()->update();
}
void FileList::chooseSection(int s)
{
    const FileTable::Part part = sections().at(s);
    m_choosing = true;
    m_chosen = part.section->id;
    selectionModel()->select(QItemSelection(model()->index(part.first, 0), model()->index(part.first + part.count - 1, 0)),
                             QItemSelectionModel::ClearAndSelect | QItemSelectionModel::Rows);
    m_choosing = false;
    if (const QRect r = sectionRect(s); !layout().down)
        verticalScrollBar()->setValue(verticalScrollBar()->value() + (r.top() < 0 ? r.top() : qMax(0, r.bottom() - viewport()->height())));
    // A header is no row, so a screen reader hears of it here.
    QAccessibleAnnouncementEvent say(this, QStringLiteral("%1, %2").arg(titleOf(part), isOpen(s) ? QStringLiteral("open") : QStringLiteral("closed")));
    QAccessible::updateAccessibility(&say);
    viewport()->update();
}
void FileList::selectionChanged(const QItemSelection &on, const QItemSelection &off)
{
    if (!m_choosing && !m_chosen.isEmpty()) {
        m_chosen.clear();
        viewport()->update();
    }
    QTreeView::selectionChanged(on, off);
}
QItemSelection FileList::visible(int first, int last) const
{
    QItemSelection out;
    if (sections().isEmpty()) {
        out.select(model()->index(first, 0), model()->index(last, 0));
        return out;
    }
    for (int s = 0; s < sections().size(); ++s) {
        const FileTable::Part &part = sections()[s];
        if (const int a = qMax(first, part.first), b = qMin(last, part.first + part.count - 1); a <= b && isOpen(s))
            out.select(model()->index(a, 0), model()->index(b, 0));
    }
    return out;
}
void FileList::selectNothing()
{
    m_keys = false;
    selectionModel()->clear();
}
void FileList::invertSelection()
{
    if (const int n = model()->rowCount())
        selectionModel()->select(visible(0, n - 1), QItemSelectionModel::Toggle | QItemSelectionModel::Rows);
}
void FileList::selectAll()
{
    if (sections().isEmpty())
        QTreeView::selectAll();
    else
        selectionModel()->select(visible(0, model()->rowCount() - 1), QItemSelectionModel::ClearAndSelect | QItemSelectionModel::Rows);
}
void FileList::paintSection(QPainter *p, int s) const
{
    const QRect r = sectionRect(s);
    const bool open = isOpen(s), chosen = chosenSection() == s, list = layout().down;
    if (chosen && !open) {
        p->fillRect(r, m_pal->rowSelectedEdge);
        p->fillRect(r.adjusted(0, 1, 0, -1), m_pal->sectionOn);
    } else if (chosen) {
        p->setPen(m_pal->sectionEdge);
        p->drawRect(r.adjusted(0, 0, -1, -1));
    } else if (m_hotSection == s) {
        p->fillRect(r, m_pal->rowHover);
    }
    const QString title = titleOf(sections()[s]);
    const int x = r.x() + (list ? SectionListX : SectionTitleX);
    p->setPen(m_pal->sectionTitle);
    p->drawText(QRect(x, r.y(), r.right() - x, r.height()), Qt::AlignVCenter | Qt::TextSingleLine, title);
    const int from = x + p->fontMetrics().horizontalAdvance(title) + SectionLineGap;
    p->fillRect(QRect(from, r.y() + 13, r.right() - SectionLineGap - from + 1, 1), m_pal->sectionLine);
    if (list)
        return;
    p->save();
    p->setRenderHint(QPainter::Antialiasing);
    p->setPen(QPen(open ? m_pal->sectionArrow : m_pal->sectionClosed, 1.2));
    const QPointF at = r.topLeft();
    p->drawPolyline(open ? QPolygonF{at + QPointF(6.7, 10.2), at + QPointF(11, 14.5), at + QPointF(15.3, 10.2)}
                         : QPolygonF{at + QPointF(9.2, 8.7), at + QPointF(13.5, 13), at + QPointF(9.2, 17.3)});
    p->restore();
}
// The arrow keys between the headers and the files. True: the key did its work.
bool FileList::keyInSections(QKeyEvent *e)
{
    if (sections().isEmpty() || (e->modifiers() & ~Qt::KeypadModifier))
        return false;
    const Cells c = cells();
    const int on = chosenSection(), row = currentIndex().row();
    auto go = [this](int to) {
        m_chosen.clear();
        const QModelIndex i = model()->index(to, FileTable::Name);
        selectionModel()->setCurrentIndex(i, QItemSelectionModel::ClearAndSelect | QItemSelectionModel::Rows);
        scrollTo(i);
        viewport()->update();
    };
    if (on >= 0) {
        const Cells::Block &b = c.blocks[on];
        switch (e->key()) {
        case Qt::Key_Left: setOpen(on, false); return true;
        case Qt::Key_Right: setOpen(on, true); return true;
        case Qt::Key_Down:
            if (b.open)
                go(b.first);
            else if (on + 1 < int(c.blocks.size()))
                chooseSection(on + 1);
            return true;
        case Qt::Key_Up:
            if (on > 0) {
                const Cells::Block &above = c.blocks[on - 1];
                const int n = layout().down ? 1 : above.cells.perLine;
                above.open ? go(above.first + (above.count - 1) / n * n) : chooseSection(on - 1);
            }
            return true;
        default: return false;
        }
    }
    if (row < 0)
        return false;
    const int s = c.blockOf(row);
    const Cells::Block &b = c.blocks[s];
    const int at = row - b.first, n = b.cells.perLine;
    if (e->key() == Qt::Key_Up && (layout().down ? at % n == 0 : at < n)) {
        chooseSection(s);
        return true;
    }
    if (e->key() == Qt::Key_Down && s + 1 < int(c.blocks.size()) && (layout().down ? at == b.count - 1 : at / n == (b.count - 1) / n)) {
        chooseSection(s + 1);
        return true;
    }
    return false;
}
int FileList::moveInSections(CursorAction action) const
{
    const Cells c = cells();
    QList<int> rows; // what the user can see
    for (const Cells::Block &b : c.blocks)
        for (int i = 0; b.open && i < b.count; ++i)
            rows.append(b.first + i);
    if (rows.isEmpty())
        return -1;
    const int row = currentIndex().row(), was = int(rows.indexOf(row));
    if (was < 0)
        return action == MoveEnd ? rows.last() : rows.first();
    const Cells::Block &b = c.blocks[c.blockOf(row)];
    const int at = row - b.first, n = b.cells.perLine, last = b.count - 1;
    const bool down = layout().down, one = !layout().step.width() && !down;
    auto next = [&](int by) { return rows[qBound(qsizetype(0), qsizetype(was + by), rows.size() - 1)]; };
    auto line = [&](int by) { return b.first + (by < 0 ? (at >= n ? at - n : at) : at / n < last / n ? qMin(at + n, last) : at); };
    // The last file that is not more than one page away.
    auto page = [&](int by) {
        const int far = b.cells.item(at).y() + b.at.y() + by * viewport()->height();
        int to = row;
        for (int i = was; i >= 0 && i < rows.size(); i += by)
            if (const QRect r = c.item(rows[i]); by < 0 ? r.y() >= far : r.y() <= far)
                to = rows[i];
        return to;
    };
    switch (action) {
    case MovePrevious: return next(-1);
    case MoveNext: return next(1);
    case MoveLeft: return one ? row : down ? line(-1) : next(-1);
    case MoveRight: return one ? row : down ? line(1) : next(1);
    case MoveUp: return down ? next(-1) : line(-1);
    case MoveDown: return down ? next(1) : line(1);
    case MovePageUp: return page(-1);
    case MovePageDown: return page(1);
    case MoveHome: return rows.first();
    case MoveEnd: return rows.last();
    }
    return row;
}

// The selection box.
bool FileList::isOnFile(QPoint p) const
{
    // Right of the last column there is only the background.
    return indexAt(p).isValid() && (!isTable() || p.x() <= header()->length() - horizontalOffset());
}
bool FileList::isOnName(QPoint p) const
{
    const QModelIndex i = isOnFile(p) ? indexAt(p) : QModelIndex();
    if (!i.isValid() || !isTable())
        return i.isValid();
    const QRect name = visualRect(i.siblingAtColumn(FileTable::Name)); // the icon and the text, not the space after it
    const int end = NameInset + fontMetrics().horizontalAdvance(m_delegate->display(i.siblingAtColumn(FileTable::Name))) + 4;
    return p.x() >= name.x() + IconInset && p.x() < name.x() + qMin(name.width(), end);
}
QRect FileList::selectionBox() const
{
    if (!m_boxOn)
        return {};
    // The pointer can be outside, but the box ends at the edge.
    const QRect v = viewport()->rect();
    const QPoint to(qBound(v.left(), m_pointer.x(), v.right()), qBound(v.top(), m_pointer.y(), v.bottom()));
    const QPoint from = m_from - QPoint(horizontalOffset(), verticalOffset());
    return QRect(QPoint(qMin(from.x(), to.x()), qMin(from.y(), to.y())), QPoint(qMax(from.x(), to.x()), qMax(from.y(), to.y())));
}
void FileList::moveBox()
{
    viewport()->update();
    const auto rows = cells().touched(selectionBox().translated(horizontalOffset(), verticalOffset()));
    if (rows == m_boxRows)
        return;
    m_boxRows = rows;
    QItemSelection now;
    for (auto [first, last] : rows)
        now.select(model()->index(first, 0), model()->index(last, model()->columnCount() - 1));
    if (m_boxKeys) {
        QItemSelection all = m_before;
        all.merge(now, m_boxKeys & Qt::ControlModifier ? QItemSelectionModel::Toggle : QItemSelectionModel::Select);
        now = all;
    }
    selectionModel()->select(now, QItemSelectionModel::ClearAndSelect);
}

void FileList::paintEvent(QPaintEvent *e)
{
    findHot(); // the rows can move below a pointer that stands still
    if (isPlain())
        QTreeView::paintEvent(e);
    else
        paintItems(e->rect());
    QPainter p(viewport());
    if (const QRect box = selectionBox(); !box.isEmpty())
        drawSelectionBox(p, box);
    if (m_message.isEmpty() || !model() || model()->rowCount() > 0)
        return;
    p.setPen(m_pal->message);
    p.drawText(QRect(0, isTable() ? 14 : 12, viewport()->width(), 22), Qt::AlignCenter, m_message);
}
QRect FileList::rowRect(const QModelIndex &index) const
{
    if (!isTable())
        return visualRect(index);
    const QRect first = visualRect(index.siblingAtColumn(header()->logicalIndex(0)));
    return {first.x() + RowInset, first.y(), header()->length() - RowInset - 4, 22};
}
// The highlight of a file.
void FileList::paintBack(QPainter *p, const QModelIndex &i) const
{
    const QRect r = rowRect(i);
    if (isBright(i) || m_hot.row() == i.row()) {
        const bool on = isBright(i);
        p->fillRect(r, on ? m_pal->rowSelectedEdge : m_pal->rowHoverEdge);
        p->fillRect(r.adjusted(1, 1, -1, -1), on ? m_pal->rowSelected : m_pal->rowHover);
    } else if (m_keys && hasFocus() && currentIndex().row() == i.row()) {
        p->setPen(m_pal->rowSelected);
        p->drawRect(r.adjusted(0, 0, -1, -1));
    }
}
bool FileList::isBright(const QModelIndex &i) const
{
    return selectionModel()->isRowSelected(i.row(), i.parent()) || (m_drop.isValid() && m_drop.row() == i.row());
}
void FileList::drawRow(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const
{
    // The highlight is 22 high and the rows are 21 apart, so each one covers
    // the first line of the next row.
    paintBack(p, i);
    paintCells(p, i, o.rect.y());
}
void FileList::paintCells(QPainter *p, const QModelIndex &i, int y) const
{
    QStyleOptionViewItem cell;
    initViewItemOption(&cell);
    for (int v = 0; v < header()->count(); ++v) {
        const int c = header()->logicalIndex(v);
        if (header()->isSectionHidden(c))
            continue;
        cell.rect = QRect(columnViewportPosition(c), y, columnWidth(c), 21);
        m_delegate->paint(p, cell, i.siblingAtColumn(c));
    }
}
void FileList::findHot()
{
    const QModelIndex i = m_hotAt ? indexAt(*m_hotAt) : QModelIndex();
    const int s = m_hotAt ? sectionAt(*m_hotAt) : -1;
    if (i.row() == m_hot.row() && s == m_hotSection)
        return;
    m_hot = i;
    m_hotSection = s;
    viewport()->update();
}
void FileList::mouseMoveEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    m_hotAt = m_boxOn ? std::optional<QPoint>() : p;
    findHot();
    // After the start of a drag, Qt would select each file below the pointer.
    if (m_press == Press::Dragged && (e->buttons() & m_button))
        return;
    if (m_press == Press::None || m_press == Press::Dragged || !(e->buttons() & m_button)) {
        QTreeView::mouseMoveEvent(e);
        return;
    }
    if (m_press == Press::Name) {
        // A click with a small move is a click.
        if ((p - m_downAt).manhattanLength() < QApplication::startDragDistance() || state() == EditingState || (m_pressed.isEmpty() && !selectionModel()->hasSelection()))
            return;
        // A press with Ctrl takes the file out of the selection. A drag has it.
        if (!m_pressed.isEmpty())
            selectionModel()->select(m_pressed, QItemSelectionModel::ClearAndSelect);
        // The system takes the mouse now. If a release still comes, it is no click.
        m_press = Press::Dragged;
        setState(NoState);
        m_hotAt.reset();
        findHot();
        Q_EMIT dragWanted(m_button == Qt::RightButton); // can take long. This can be deleted
        return;
    }
    m_pointer = p;
    const QPoint from = m_from - QPoint(horizontalOffset(), verticalOffset());
    if (!m_boxOn && (p - from).manhattanLength() < QApplication::startDragDistance())
        return;
    if (!std::exchange(m_boxOn, true)) {
        m_boxRows = {{-1, -1}}; // not a value that moveBox() can find
        m_boxTimer.start(30, this);
    }
    moveBox();
}
void FileList::mouseReleaseEvent(QMouseEvent *e)
{
    m_boxTimer.stop();
    if (std::exchange(m_press, Press::None) == Press::Dragged)
        return;
    if (e->button() != Qt::LeftButton || !std::exchange(m_boxOn, false)) {
        QTreeView::mouseReleaseEvent(e);
        return;
    }
    viewport()->update();
    m_before.clear();
    // The keys continue from a file of the box.
    if (!m_boxRows.isEmpty())
        selectionModel()->setCurrentIndex(model()->index(m_boxRows.first().first, 0), QItemSelectionModel::NoUpdate);
}
bool FileList::viewportEvent(QEvent *e)
{
    if (e->type() == QEvent::Leave) { // also to the header or the scroll bar
        m_hotAt.reset();
        findHot();
    }
    return QTreeView::viewportEvent(e);
}
void FileList::mouseDoubleClickEvent(QMouseEvent *e)
{
    if (const int s = sectionAt(e->position().toPoint()); s >= 0) {
        setOpen(s, !isOpen(s));
        return;
    }
    // QTreeView looks for the row in its own layout.
    isPlain() ? QTreeView::mouseDoubleClickEvent(e) : QAbstractItemView::mouseDoubleClickEvent(e);
}
void FileList::mousePressEvent(QMouseEvent *e)
{
    m_keys = false;
    m_zoomFile = QModelIndex();
    m_boxOn = false;
    m_boxTimer.stop();
    const QPoint p = e->position().toPoint();
    const Qt::KeyboardModifiers keys = e->modifiers() & (Qt::ControlModifier | Qt::ShiftModifier);
    m_button = e->button();
    m_downAt = p;
    const bool left = m_button == Qt::LeftButton;
    if (const int s = sectionAt(p); s >= 0 && left) {
        m_press = Press::None;
        // The arrow opens and closes it. List has no arrow.
        if (!layout().down && p.x() < SectionTitleX)
            setOpen(s, !isOpen(s));
        else
            chooseSection(s);
        return;
    }
    m_press = !left && m_button != Qt::RightButton ? Press::None : isOnName(p) ? Press::Name : left ? Press::Box : Press::None;
    if (m_press == Press::Box) {
        m_from = p + QPoint(horizontalOffset(), verticalOffset());
        m_boxKeys = keys;
        m_before = keys ? selectionModel()->selection() : QItemSelection();
    }
    const QModelIndex on = indexAt(p);
    m_pressed = m_press == Press::Name && selectionModel()->isRowSelected(on.row(), on.parent()) ? selectionModel()->selection() : QItemSelection();
    if (!isOnFile(p) && !keys)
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
void FileList::focusInEvent(QFocusEvent *e)
{
    const bool keys = e->reason() == Qt::TabFocusReason || e->reason() == Qt::BacktabFocusReason;
    m_keys = m_keys || keys;
    QTreeView::focusInEvent(e);
    // The keys start on a file, and it has the frame. It is not selected.
    if (keys && !currentIndex().isValid() && model()->rowCount())
        selectionModel()->setCurrentIndex(moveCursor(MoveHome, Qt::NoModifier), QItemSelectionModel::NoUpdate);
    viewport()->update();
}
void FileList::keyPressEvent(QKeyEvent *e)
{
    m_zoomFile = QModelIndex();
    m_keys = true; // Windows shows the focus frame only when the user uses keys.
    if (keyInSections(e))
        return;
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
