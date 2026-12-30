#include "results.h"
#include "filelist.h"
#include "filetable.h"
#include "glyphs.h"
#include <QAbstractButton>
#include <QHeaderView>
#include <QMouseEvent>
#include <QPainter>
#include <QScrollBar>
#include <QStyle>
#include <QVBoxLayout>
#include <algorithm>

struct TextResults::Node {
    Kind kind = Folder;
    Node *parent = nullptr;
    int row = 0, count = 0; // the lines below
    bool described = false;
    QString label, where; // where: only of a file, if flat
    FileInfo file;     // of a folder and of a file
    TextMatch match;   // of a line, without the file
    QList<QUrl> path;  // of a folder: each folder from the top of the search down to it
    std::vector<std::unique_ptr<Node>> children;

    bool before(const Node &o) const // folders, then files, each by name
    {
        if (kind != o.kind || kind == Line)
            return kind != o.kind ? kind < o.kind : match.line < o.match.line;
        const int folder = Location::compareNames(where, o.where); // flat: the files of one folder stay together
        return (folder ? folder : Location::compareNames(label, o.label)) < 0;
    }
    void number(size_t from = 0)
    {
        for (; from < children.size(); ++from)
            children[from]->row = int(from);
    }
};

TextResults::TextResults(const Files *files, QObject *parent)
    : QAbstractItemModel(parent)
    , m_source(files)
    , m_details(files, this)
    , m_root(new Node)
{
    connect(&m_details, &Details::found, this, [this](const QList<FileInfo> &files) {
        for (const FileInfo &f : files)
            if (Node *n = m_fileOf.value(f.url)) {
                n->file = f;
                Q_EMIT dataChanged(indexOf(n), indexOf(n));
            }
    });
}
TextResults::~TextResults() = default;
QModelIndex TextResults::indexOf(const Node *n) const { return n == m_root.get() ? QModelIndex() : createIndex(n->row, 0, n); }
QModelIndex TextResults::index(int row, int column, const QModelIndex &p) const
{
    const Node *n = p.isValid() ? node(p) : m_root.get();
    return column == 0 && row >= 0 && row < int(n->children.size()) ? createIndex(row, 0, n->children[size_t(row)].get()) : QModelIndex();
}
QModelIndex TextResults::parent(const QModelIndex &i) const { return i.isValid() ? indexOf(node(i)->parent) : QModelIndex(); }
int TextResults::rowCount(const QModelIndex &p) const { return int((p.isValid() ? node(p) : m_root.get())->children.size()); }
Qt::ItemFlags TextResults::flags(const QModelIndex &i) const
{
    return QAbstractItemModel::flags(i) | (i.isValid() && node(i)->kind == Line ? Qt::ItemNeverHasChildren : Qt::NoItemFlags);
}
const FileInfo &TextResults::file(const QModelIndex &i) const
{
    const Node *n = node(i);
    return n->kind == Line ? n->parent->file : n->file;
}
QVariant TextResults::data(const QModelIndex &i, int role) const
{
    if (!i.isValid())
        return {};
    Node *n = node(i);
    switch (role) {
    case FileTable::FileRole: return QVariant::fromValue(file(i));
    case LineRole: return n->match.line;
    case MatchRole: return QVariant::fromValue(n->match.at);
    case KindRole: return n->kind;
    case CountRole: return n->count;
    case WhereRole: return n->where;
    case Qt::DisplayRole: return n->kind == Line ? n->match.text : n->label;
    case Qt::AccessibleTextRole: { // the view itself tells if a row is open
        if (n->kind == Line)
            return QStringLiteral("Line %1: %2").arg(n->match.line).arg(n->match.text);
        const QString lines = n->count == 1 ? QStringLiteral("1 line") : QStringLiteral("%1 lines").arg(n->count);
        return n->kind == Folder ? QStringLiteral("%1, folder, %2").arg(n->label, lines) : n->where.isEmpty() ? QStringLiteral("%1, %2").arg(n->label, lines) : QStringLiteral("%1, in %2, %3").arg(n->label, n->where, lines);
    }
    case Qt::DecorationRole:
        if (n->kind == File && !std::exchange(n->described, true) && !m_source->describe(n->file))
            const_cast<TextResults *>(this)->m_details.want(n->file);
        return n->file.icon;
    default: return {};
    }
}

void TextResults::clear(const QUrl &folder)
{
    beginResetModel();
    m_root = std::make_unique<Node>();
    m_details.clear();
    m_folderOf.clear();
    m_fileOf.clear();
    m_matches = 0;
    m_top = folder;
    endResetModel();
}
TextResults::Node *TextResults::insert(Node *parent, std::unique_ptr<Node> n)
{
    auto &all = parent->children;
    const auto at = std::upper_bound(all.begin(), all.end(), n, [](const auto &a, const auto &b) { return a->before(*b); });
    const int row = int(at - all.begin());
    Node *out = n.get();
    n->parent = parent;
    beginInsertRows(indexOf(parent), row, row);
    all.insert(at, std::move(n));
    parent->number(size_t(row));
    endInsertRows();
    return out;
}
// The path of a folder, from one of its parents. Files knows how a path looks,
// and we do not.
QString TextResults::pathFrom(const QUrl &first, const QUrl &folder) const
{
    const QString all = m_source->shownPath(folder), up = m_source->shownPath(m_source->parentOf(first));
    const qsizetype at = first.fileName().isEmpty() || !all.startsWith(up) ? -1 : all.indexOf(Location::shownName(first.fileName()), up.size());
    return at < 0 ? all : all.mid(at);
}
void TextResults::setLabel(Node *n) { n->label = pathFrom(n->path[n->parent ? n->parent->path.size() : 0], n->path.last()); } // from the row above
QString TextResults::where(const QUrl &file) const
{
    const QUrl folder = m_source->parentOf(file);
    for (QUrl u = folder; u != m_top;) {
        const QUrl up = m_source->parentOf(u);
        if (up == m_top || up == u || up.isEmpty())
            return pathFrom(u, folder);
        u = up;
    }
    return {};
}
QModelIndex TextResults::find(const QUrl &file, int line) const
{
    const Node *f = m_fileOf.value(file);
    if (!f || line < 0)
        return f ? indexOf(f) : QModelIndex();
    for (const auto &l : f->children)
        if (l->match.line == line)
            return indexOf(l.get());
    return indexOf(f);
}
void TextResults::setFlat(bool on)
{
    if (on == m_flat)
        return;
    std::vector<std::unique_ptr<Node>> files;
    auto collect = [&files](auto &self, std::unique_ptr<Node> n) -> void {
        if (n->kind == File)
            files.push_back(std::move(n));
        else
            for (auto &c : n->children)
                self(self, std::move(c));
    };
    beginResetModel();
    collect(collect, std::exchange(m_root, std::make_unique<Node>()));
    m_folderOf.clear();
    m_flat = on;
    for (auto &f : files)
        f->where = on ? where(f->file.url) : QString();
    if (on) {
        std::sort(files.begin(), files.end(), [](const auto &a, const auto &b) { return a->before(*b); });
        for (auto &f : files) {
            f->parent = m_root.get();
            m_root->children.push_back(std::move(f));
        }
        m_root->number();
    }
    endResetModel();
    if (!on)
        for (auto &f : files) { // as if they came now
            Node *up = folder(m_source->parentOf(f->file.url));
            const int lines = f->count;
            insert(up, std::move(f));
            count(up, lines);
        }
}
TextResults::Node *TextResults::folder(const QUrl &url)
{
    if (m_flat || url == m_top || url.isEmpty())
        return m_root.get();
    if (Node *known = m_folderOf.value(url))
        return known;
    QList<QUrl> path;
    for (QUrl u = url; u != m_top;) {
        path.prepend(u);
        const QUrl up = m_source->parentOf(u);
        if (up == u || up.isEmpty())
            break;
        u = up;
    }
    auto make = [&](Node *parent, const QList<QUrl> &path) {
        auto n = std::make_unique<Node>();
        n->path = path;
        n->parent = parent;
        n->file.url = n->file.target = path.last();
        n->file.name = path.last().fileName();
        n->file.label = Location::shownName(n->file.name);
        n->file.folder = true;
        setLabel(n.get());
        return m_folderOf[path.last()] = insert(parent, std::move(n));
    };
    for (Node *up = m_root.get();;) {
        const qsizetype start = up->path.size();
        const auto same = std::find_if(up->children.begin(), up->children.end(), [&](const auto &c) { return c->kind == Folder && c->path[start] == path[start]; });
        if (same == up->children.end())
            return make(up, path);
        Node *next = same->get();
        qsizetype both = start;
        while (both < path.size() && both < next->path.size() && path[both] == next->path[both])
            ++both;
        if (both < next->path.size()) {
            // "a/b/c" is one row, and now "a" gets more. The row goes into a new "a".
            Node *above = make(up, path.first(both));
            const int from = next->row;
            beginMoveRows(indexOf(up), from, from, indexOf(above), 0);
            auto moved = std::move(up->children[size_t(from)]);
            up->children.erase(up->children.begin() + from);
            up->number();
            moved->parent = above;
            moved->row = 0;
            above->count = moved->count;
            above->children.push_back(std::move(moved));
            endMoveRows();
            setLabel(next);
            Q_EMIT dataChanged(indexOf(next), indexOf(next));
            next = above;
        }
        if (both == path.size())
            return next;
        up = next;
    }
}
void TextResults::count(Node *n, int more)
{
    for (; n && n != m_root.get(); n = n->parent) {
        n->count += more;
        Q_EMIT dataChanged(indexOf(n), indexOf(n));
    }
}
void TextResults::add(const QList<TextMatch> &matches)
{
    for (qsizetype i = 0; i < matches.size();) {
        const FileInfo &file = matches[i].file;
        std::vector<std::unique_ptr<Node>> lines; // of one file
        for (; i < matches.size() && matches[i].file.url == file.url; ++i) {
            auto n = std::make_unique<Node>();
            n->kind = Line;
            n->match = matches[i];
            n->match.file = {};
            lines.push_back(std::move(n));
        }
        const int more = int(lines.size());
        Node *known = m_fileOf.value(file.url);
        Node *f = known;
        std::unique_ptr<Node> fresh;
        if (!known) {
            fresh = std::make_unique<Node>();
            f = fresh.get();
            f->kind = File;
            f->file = file;
            f->label = file.label;
            if (m_flat)
                f->where = where(file.url);
        }
        const int old = int(f->children.size());
        if (known)
            beginInsertRows(indexOf(f), old, old + more - 1);
        for (auto &l : lines) {
            l->parent = f;
            l->row = int(f->children.size());
            f->children.push_back(std::move(l));
        }
        if (known)
            endInsertRows();
        else // it comes with its lines, so that the view works one time
            f = m_fileOf[file.url] = insert(folder(m_source->parentOf(file.url)), std::move(fresh));
        count(f, more);
        m_matches += more;
    }
}
void TextResults::take(Node *n)
{
    while (n->parent != m_root.get() && n->parent->children.size() == 1)
        n = n->parent;
    Node *up = n->parent;
    count(up, -n->count);
    m_matches -= n->count;
    auto forget = [this](auto &self, const Node *x) -> void {
        x->kind == File ? m_fileOf.remove(x->file.url) : m_folderOf.remove(x->file.url);
        if (x->kind == Folder)
            for (const auto &c : x->children)
                self(self, c.get());
    };
    forget(forget, n);
    const int row = n->row;
    beginRemoveRows(indexOf(up), row, row);
    up->children.erase(up->children.begin() + row);
    up->number(size_t(row));
    endRemoveRows();
}
void TextResults::remove(const QList<QUrl> &urls)
{
    const QSet<QUrl> gone(urls.begin(), urls.end());
    for (const QUrl &u : m_fileOf.keys())
        if (isWithin(m_source, u, gone))
            if (Node *n = m_fileOf.value(u))
                take(n);
}

namespace {
constexpr int Indent = 10, Left = 4, ArrowWidth = 16, High = 21; // rows as in the file list
class RowHeight : public QStyledItemDelegate
{
public:
    using QStyledItemDelegate::QStyledItemDelegate;
    QSize sizeHint(const QStyleOptionViewItem &, const QModelIndex &) const override { return {100, High}; }
};

class PaneButton : public QAbstractButton
{
public:
    enum Sign { Open, Close, Flat };
    PaneButton(Sign sign, const QString &name, TextPane *pane)
        : QAbstractButton(pane)
        , m_sign(sign)
        , m_pane(pane)
    {
        setAccessibleName(name);
        setToolTip(name);
        setFocusPolicy(Qt::TabFocus);
        setAttribute(Qt::WA_Hover);
        resize(22, 21);
    }

protected:
    void paintEvent(QPaintEvent *) override
    {
        const WindowPalette &pal = *m_pane->list()->pal;
        QPainter p(this);
        p.fillRect(rect(), isChecked() ? pal.rowSelected : underMouse() ? pal.rowHover : pal.list);
        if (hasFocus()) {
            p.setPen(pal.rowSelectedEdge);
            p.drawRect(rect().adjusted(0, 0, -1, -1));
        }
        p.setPen(pal.headerText);
        if (m_sign == Flat) { // rows, all at the same depth
            for (int y : {5, 10, 15}) {
                p.drawLine(5, y, 6, y);
                p.drawLine(9, y, 16, y);
            }
            return;
        }
        // Two squares, and a plus or a minus.
        p.drawPolyline(QList<QPoint>{{8, 6}, {8, 4}, {17, 4}, {17, 13}, {15, 13}});
        p.drawRect(5, 7, 9, 9);
        p.drawLine(7, 11, 12, 11);
        if (m_sign == Open)
            p.drawLine(9, 9, 9, 14);
    }

private:
    Sign m_sign;
    TextPane *m_pane;
};
}

TextList::TextList(QWidget *parent)
    : QTreeView(parent)
{
    setItemDelegate(new RowHeight(this));
    header()->hide();
    setFrameShape(QFrame::NoFrame);
    setRootIsDecorated(false); // we draw the arrows
    setIndentation(0);
    setExpandsOnDoubleClick(false);
    setUniformRowHeights(true);
    setSelectionMode(QAbstractItemView::ExtendedSelection);
    setEditTriggers(QAbstractItemView::NoEditTriggers);
    setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    setMouseTracking(true);
    setContextMenuPolicy(Qt::CustomContextMenu);
    setAccessibleName(QStringLiteral("Text in files"));
    usePlainStyle(this);
}
int TextList::depth(QModelIndex i)
{
    int d = 0;
    for (i = i.parent(); i.isValid(); i = i.parent())
        ++d;
    return d;
}
QRect TextList::arrowRect(const QModelIndex &i) const
{
    if (!i.isValid() || i.data(TextResults::KindRole).toInt() == TextResults::Line)
        return {};
    return {Left + depth(i) * Indent, visualRect(i).y(), ArrowWidth, High};
}
void TextList::drawRow(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const
{
    // The numbers of the file list: rows 21 apart, the highlight 22 high.
    const QRect r(o.rect.x() + 4, o.rect.y(), viewport()->width() - 8, 22);
    const bool on = selectionModel()->isSelected(i);
    if (on || m_hot == i) {
        p->fillRect(r, on ? pal->rowSelectedEdge : pal->rowHoverEdge);
        p->fillRect(r.adjusted(1, 1, -1, -1), on ? pal->rowSelected : pal->rowHover);
    }
    if (hasFocus() && currentIndex() == i && !on) {
        p->setPen(pal->rowSelectedEdge);
        p->drawRect(r.adjusted(0, 0, -1, -1));
    }
    const int kind = i.data(TextResults::KindRole).toInt();
    const QString text = i.data().toString().replace(QLatin1Char('\n'), QLatin1Char(' '));
    int x = Left + depth(i) * Indent;
    const int end = r.right() - 4;
    if (kind != TextResults::Line) {
        const QPointF c(x + ArrowWidth / 2 + 0.5, r.y() + 10.5);
        isExpanded(i) ? Glyphs::chevronDown(*p, c, pal->detail) : Glyphs::chevronRight(*p, c, pal->detail);
        x += ArrowWidth + 2;
        const QRect icon(x, r.y() + 2, 16, 16);
        if (kind == TextResults::Folder)
            Glyphs::folder(*p, icon);
        else
            i.data(Qt::DecorationRole).value<QIcon>().paint(p, icon);
        x += 21;
        const QString count = QString::number(i.data(TextResults::CountRole).toInt());
        const int side = o.fontMetrics.horizontalAdvance(count) + 10;
        const QString name = o.fontMetrics.elidedText(text, Qt::ElideRight, qMax(0, end - x - side));
        p->setPen(pal->name);
        p->drawText(QRect(x, r.y(), end - x, 21), Qt::AlignVCenter | Qt::TextSingleLine, name);
        p->setPen(pal->detail);
        x += o.fontMetrics.horizontalAdvance(name) + 10;
        if (const QString where = i.data(TextResults::WhereRole).toString(); !where.isEmpty() && end - x - side > 20) {
            const QString shown = o.fontMetrics.elidedText(where, Qt::ElideMiddle, end - x - side);
            p->drawText(QRect(x, r.y(), end - x, 21), Qt::AlignVCenter | Qt::TextSingleLine, shown);
            x += o.fontMetrics.horizontalAdvance(shown) + 10;
        }
        p->drawText(QRect(x, r.y(), side, 21), Qt::AlignVCenter, count);
        return;
    }
    const int line = i.data(TextResults::LineRole).toInt();
    const int number = o.fontMetrics.horizontalAdvance(QStringLiteral("00000"));
    p->setPen(pal->isDark ? QColor(0x808080) : pal->detail);
    p->drawText(QRect(x + 8, r.y(), number, 21), Qt::AlignVCenter | Qt::AlignRight, QString::number(line));
    // The text, with each match in bold.
    x += 8 + number + 8;
    QFont bold = p->font();
    bold.setBold(true);
    const QFont normal = p->font();
    auto put = [&](const QString &s, bool strong) {
        if (x >= end || s.isEmpty())
            return;
        p->setFont(strong ? bold : normal);
        p->setPen(strong ? pal->name : pal->detail);
        const QFontMetrics fm(p->font());
        p->drawText(QRect(x, r.y(), end - x, 21), Qt::AlignVCenter | Qt::TextSingleLine, fm.elidedText(s, Qt::ElideRight, end - x));
        x += fm.horizontalAdvance(s);
    };
    int at = 0;
    for (const auto &[a, n] : i.data(TextResults::MatchRole).value<QList<std::pair<int, int>>>()) {
        put(text.mid(at, a - at), false);
        put(text.mid(a, n), true);
        at = a + n;
    }
    put(text.mid(at), false);
    p->setFont(normal);
}

// Each new row is open, but not after the user closed all.
void TextList::openNew(const QModelIndex &i)
{
    if (i.data(TextResults::KindRole).toInt() == TextResults::Line)
        return;
    expand(i);
    if (i.data(TextResults::KindRole).toInt() == TextResults::Folder)
        for (int r = 0; r < model()->rowCount(i); ++r)
            openNew(model()->index(r, 0, i));
}
void TextList::rowsInserted(const QModelIndex &parent, int first, int last)
{
    QTreeView::rowsInserted(parent, first, last);
    if (m_openNew && !(parent.isValid() && parent.data(TextResults::KindRole).toInt() == TextResults::File))
        for (int r = first; r <= last; ++r)
            openNew(model()->index(r, 0, parent));
}
void TextList::reset()
{
    QTreeView::reset();
    m_openNew = true;
}
void TextList::openAll()
{
    m_openNew = true;
    expandAll();
}
void TextList::closeAll()
{
    m_openNew = false;
    // The current row would be in a closed one, so its top row gets the focus.
    QModelIndex top = currentIndex();
    while (top.parent().isValid())
        top = top.parent();
    if (top.isValid())
        setCurrentIndex(top);
    collapseAll();
}
void TextList::keyPressEvent(QKeyEvent *e)
{
    // As in the navigation pane and in VS Code.
    const QModelIndex i = currentIndex();
    const bool left = e->key() == Qt::Key_Left, right = e->key() == Qt::Key_Right;
    if (i.isValid() && (left || right) && !(e->modifiers() & ~Qt::KeypadModifier)) {
        const bool has = model()->rowCount(i) > 0;
        if (left && has && isExpanded(i))
            collapse(i);
        else if (left && i.parent().isValid())
            setCurrentIndex(i.parent());
        else if (right && has && !isExpanded(i))
            expand(i);
        else if (right && has)
            setCurrentIndex(model()->index(0, 0, i));
        return;
    }
    QTreeView::keyPressEvent(e); // "*" opens all that is below
}
void TextList::mousePressEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    if (const QModelIndex i = indexAt(p); e->button() == Qt::LeftButton && arrowRect(i).contains(p)) {
        setExpanded(i, !isExpanded(i));
        return;
    }
    QTreeView::mousePressEvent(e);
}
void TextList::mouseDoubleClickEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    if (arrowRect(indexAt(p)).contains(p)) // two fast clicks on the arrow
        mousePressEvent(e);
    else
        QTreeView::mouseDoubleClickEvent(e);
}
void TextList::setHot(const QModelIndex &i)
{
    if (i == m_hot)
        return;
    const QModelIndex old = m_hot;
    m_hot = i;
    for (const QModelIndex &x : {old, i}) // only these two rows change
        if (x.isValid())
            viewport()->update(0, visualRect(x).y(), viewport()->width(), High + 1);
}
void TextList::mouseMoveEvent(QMouseEvent *e)
{
    setHot(indexAt(e->position().toPoint()));
    QTreeView::mouseMoveEvent(e);
}
void TextList::leaveEvent(QEvent *e)
{
    setHot({});
    QTreeView::leaveEvent(e);
}

TextPane::TextPane(const Files *files, QWidget *parent)
    : QWidget(parent)
    , m_results(new TextResults(files, this))
    , m_list(new TextList(this))
{
    m_flat = new PaneButton(PaneButton::Flat, QStringLiteral("Flat list"), this);
    m_flat->setCheckable(true);
    m_flat->setToolTip(QStringLiteral("Show the files without the folder tree"));
    m_open = new PaneButton(PaneButton::Open, QStringLiteral("Expand all"), this);
    m_close = new PaneButton(PaneButton::Close, QStringLiteral("Collapse all"), this);
    connect(m_flat, &QAbstractButton::toggled, this, [this](bool on) {
        setFlat(on);
        Q_EMIT flatChanged(on);
    });
    connect(m_open, &QAbstractButton::clicked, m_list, &TextList::openAll);
    connect(m_close, &QAbstractButton::clicked, m_list, &TextList::closeAll);
    m_list->setModel(m_results);
    auto *box = new QVBoxLayout(this);
    box->setContentsMargins(0, 31, 0, 0); // the header of the file list, and its space
    box->addWidget(m_list);
    setMinimumWidth(120);
    setFocusProxy(m_list);
}
QWidgetList TextPane::stops() const { return {m_list, m_flat, m_open, m_close}; }
void TextPane::setTitle(const QString &t)
{
    if (t == m_title)
        return;
    m_title = t;
    update(0, 0, width(), 31);
}
void TextPane::setFlat(bool on)
{
    if (on == isFlat())
        return;
    const QModelIndex i = m_list->currentIndex();
    const bool open = m_list->opensNew(), line = i.isValid() && i.data(TextResults::KindRole).toInt() == TextResults::Line;
    const QUrl file = i.isValid() ? m_results->file(i).url : QUrl();
    const int number = line ? i.data(TextResults::LineRole).toInt() : -1;
    m_results->setFlat(on);
    m_flat->setChecked(on);
    open ? m_list->openAll() : m_list->closeAll();
    if (QModelIndex now = m_results->find(file, number); now.isValid()) {
        while (!open && now.parent().isValid())
            now = now.parent();
        m_list->setCurrentIndex(now);
        m_list->scrollTo(now, QAbstractItemView::PositionAtCenter);
    }
}
void TextPane::setBusy(bool on)
{
    if (on == m_busy)
        return;
    m_busy = on;
    m_dots = 3;
    moveDots();
    update(0, 0, width(), 31);
}
void TextPane::moveDots()
{
    const bool still = !style()->styleHint(QStyle::SH_Widget_Animation_Duration, nullptr, this);
    m_busy && isVisible() && !still ? m_dotTimer.start(400, this) : m_dotTimer.stop();
}
void TextPane::timerEvent(QTimerEvent *e)
{
    if (e->timerId() != m_dotTimer.timerId())
        return QWidget::timerEvent(e);
    m_dots = m_dots % 3 + 1;
    update(0, 0, width(), 31);
}
void TextPane::showEvent(QShowEvent *e)
{
    moveDots();
    QWidget::showEvent(e);
}
void TextPane::hideEvent(QHideEvent *e)
{
    moveDots();
    QWidget::hideEvent(e);
}
void TextPane::resizeEvent(QResizeEvent *)
{
    m_flat->move(width() - 78, 2);
    m_close->move(width() - 30, 2);
    m_open->move(width() - 54, 2);
}
void TextPane::add(const QList<TextMatch> &matches)
{
    QScrollBar *bar = m_list->verticalScrollBar();
    const QPersistentModelIndex top = bar->value() > 0 ? m_list->indexAt({1, 1}) : QModelIndex();
    const int at = top.isValid() ? m_list->visualRect(top).y() : 0;
    m_results->add(matches);
    if (top.isValid())
        bar->setValue(bar->value() + m_list->visualRect(top).y() - at);
}
QList<FileInfo> TextPane::selectedItems() const
{
    QList<FileInfo> out, folders; // two lines of one file are one file
    QSet<QUrl> seen;
    for (const QModelIndex &i : m_list->selectionModel()->selectedRows()) {
        const FileInfo &f = m_results->file(i);
        if (f.folder)
            folders.append(f);
        else if (!seen.contains(f.url))
            out.append(f);
        seen.insert(f.url);
    }
    // With both, a folder is only the title of its files. Delete must not take it.
    return out.isEmpty() ? folders : out;
}
void TextPane::setPalette10(const WindowPalette &p)
{
    m_list->pal = &p;
    m_list->setStyleSheet(QStringLiteral("QTreeView{background:%1;border:0;outline:0}").arg(p.list.name()) + scrollBarStyle(p));
    update();
}
void TextPane::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    p.fillRect(rect(), m_list->pal->list);
    p.setPen(m_list->pal->headerText);
    const int dots = m_busy ? fontMetrics().horizontalAdvance(QStringLiteral("...")) : 0;
    const QRect t(8, 0, width() - 94, 25);
    const QString title = fontMetrics().elidedText(m_title, Qt::ElideRight, t.width() - dots);
    p.drawText(t, Qt::AlignVCenter, title + QString(m_busy ? m_dots : 0, QLatin1Char('.')));
}
