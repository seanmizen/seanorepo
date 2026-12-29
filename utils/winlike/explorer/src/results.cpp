#include "results.h"
#include "filelist.h"
#include "glyphs.h"
#include "location.h"
#include <QHeaderView>
#include <QMouseEvent>
#include <QPainter>
#include <QVBoxLayout>

static bool within(const QUrl &url, const QUrl &top) { return url == top || top.isParentOf(url); }

QVariant NameResults::data(const QModelIndex &i, int role) const
{
    const KFileItem &item = m_items[i.row()];
    if (role == KDirModel::FileItemRole)
        return QVariant::fromValue(item);
    if (role != Qt::DisplayRole)
        return {};
    return i.column() == Folder ? Location::toText(item.url().adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash)) : item.text();
}
QVariant NameResults::headerData(int s, Qt::Orientation o, int role) const
{
    if (o != Qt::Horizontal || role != Qt::DisplayRole)
        return {};
    switch (s) {
    case KDirModel::Name: return QStringLiteral("Name");
    case KDirModel::Size: return QStringLiteral("Size");
    case KDirModel::Type: return QStringLiteral("Type");
    case Folder: return QStringLiteral("Folder");
    default: return {};
    }
}
Qt::ItemFlags NameResults::flags(const QModelIndex &i) const
{
    return QAbstractTableModel::flags(i) | (i.column() == KDirModel::Name ? Qt::ItemIsEditable : Qt::NoItemFlags);
}
void NameResults::clear()
{
    beginResetModel();
    m_items.clear();
    endResetModel();
}
void NameResults::add(const KFileItemList &items)
{
    beginInsertRows({}, int(m_items.size()), int(m_items.size() + items.size()) - 1);
    m_items.append(items);
    endInsertRows();
}
void NameResults::remove(const QUrl &url)
{
    for (int r = int(m_items.size()) - 1; r >= 0; --r)
        if (within(m_items[r].url(), url)) {
            beginRemoveRows({}, r, r);
            m_items.removeAt(r);
            endRemoveRows();
        }
}
void NameResults::rename(const QUrl &from, const QUrl &to)
{
    for (int r = 0; r < m_items.size(); ++r)
        if (m_items[r].url() == from) {
            m_items[r].setUrl(to);
            m_items[r].setName(to.fileName());
            Q_EMIT dataChanged(index(r, 0), index(r, Folder));
        }
}

QVariant TextResults::data(const QModelIndex &i, int role) const
{
    const Row &r = m_rows[i.row()];
    switch (role) {
    case KDirModel::FileItemRole: return QVariant::fromValue(r.file);
    case LineRole: return r.match.line;
    case MatchRole: return QVariant::fromValue(r.match.at);
    case Qt::DisplayRole: return r.match.line ? r.match.text : r.file.name();
    default: return {};
    }
}
void TextResults::clear()
{
    beginResetModel();
    m_rows.clear();
    m_files = 0;
    endResetModel();
}
void TextResults::add(const QList<TextMatch> &matches)
{
    QList<Row> rows;
    KFileItem file = m_rows.isEmpty() ? KFileItem() : m_rows.last().file;
    for (const TextMatch &m : matches) { // ripgrep gives all lines of a file together
        if (file.isNull() || file.url() != m.file) {
            file = KFileItem(m.file);
            rows.append({file, {}});
            ++m_files;
        }
        rows.append({file, m});
    }
    if (rows.isEmpty())
        return;
    beginInsertRows({}, int(m_rows.size()), int(m_rows.size() + rows.size()) - 1);
    m_rows.append(rows);
    endInsertRows();
}
void TextResults::remove(const QUrl &url)
{
    for (int r = int(m_rows.size()) - 1; r >= 0; --r)
        if (within(m_rows[r].file.url(), url)) {
            beginRemoveRows({}, r, r);
            m_files -= m_rows[r].match.line == 0;
            m_rows.removeAt(r);
            endRemoveRows();
        }
}

namespace {
class RowHeight : public QStyledItemDelegate
{
public:
    using QStyledItemDelegate::QStyledItemDelegate;
    QSize sizeHint(const QStyleOptionViewItem &, const QModelIndex &) const override { return {100, 21}; } // as in the file list
};
}
TextList::TextList(QWidget *parent)
    : QTreeView(parent)
{
    setItemDelegate(new RowHeight(this));
    header()->hide();
    setFrameShape(QFrame::NoFrame);
    setRootIsDecorated(false);
    setIndentation(0);
    setUniformRowHeights(true);
    setSelectionMode(QAbstractItemView::ExtendedSelection);
    setEditTriggers(QAbstractItemView::NoEditTriggers);
    setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    setMouseTracking(true);
    setContextMenuPolicy(Qt::CustomContextMenu);
    usePlainStyle(this);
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
    const int line = i.data(TextResults::LineRole).toInt();
    const QString text = i.data().toString().replace(QLatin1Char('\n'), QLatin1Char(' '));
    if (line == 0) {
        const KFileItem file = i.data(KDirModel::FileItemRole).value<KFileItem>();
        QIcon::fromTheme(file.iconName(), QIcon::fromTheme(QStringLiteral("text-x-generic"))).paint(p, QRect(r.x() + 4, r.y() + 2, 16, 16));
        p->setPen(pal->name);
        const QRect t(r.x() + 25, r.y(), r.width() - 29, 21);
        p->drawText(t, Qt::AlignVCenter, o.fontMetrics.elidedText(text, Qt::ElideRight, t.width()));
        return;
    }
    const int number = o.fontMetrics.horizontalAdvance(QStringLiteral("00000"));
    p->setPen(pal->isDark ? QColor(0x808080) : pal->detail);
    p->drawText(QRect(r.x() + 25, r.y(), number, 21), Qt::AlignVCenter | Qt::AlignRight, QString::number(line));
    // The text, with each match in bold.
    int x = r.x() + 25 + number + 8;
    const int end = r.right() - 4;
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
void TextList::mouseMoveEvent(QMouseEvent *e)
{
    const QModelIndex i = indexAt(e->position().toPoint());
    if (i != m_hot) {
        m_hot = i;
        viewport()->update();
    }
    QTreeView::mouseMoveEvent(e);
}
void TextList::leaveEvent(QEvent *e)
{
    m_hot = QModelIndex();
    viewport()->update();
    QTreeView::leaveEvent(e);
}

TextPane::TextPane(QWidget *parent)
    : QWidget(parent)
    , m_results(new TextResults(this))
    , m_list(new TextList(this))
{
    m_list->setModel(m_results);
    auto *box = new QVBoxLayout(this);
    box->setContentsMargins(0, 31, 0, 0); // the header of the file list, and its space
    box->addWidget(m_list);
    setMinimumWidth(120);
    setFocusProxy(m_list);
}
KFileItemList TextPane::selectedItems() const
{
    KFileItemList out; // two lines of one file are one file
    for (const QModelIndex &i : m_list->selectionModel()->selectedRows()) {
        const KFileItem f = i.data(KDirModel::FileItemRole).value<KFileItem>();
        if (!out.contains(f))
            out.append(f);
    }
    return out;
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
    const QRect t(8, 0, width() - 16, 25);
    p.drawText(t, Qt::AlignVCenter, fontMetrics().elidedText(m_title, Qt::ElideRight, t.width()));
}
