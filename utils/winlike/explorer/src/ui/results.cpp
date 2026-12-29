#include "results.h"
#include "filelist.h"
#include "filetable.h"
#include "glyphs.h"
#include <QHeaderView>
#include <QMouseEvent>
#include <QPainter>
#include <QVBoxLayout>

QVariant TextResults::data(const QModelIndex &i, int role) const
{
    const Row &r = m_rows.at(i.row());
    switch (role) {
    case FileTable::FileRole: return QVariant::fromValue(r.file);
    case LineRole: return r.match.line;
    case MatchRole: return QVariant::fromValue(r.match.at);
    case Qt::DisplayRole: return r.match.line ? r.match.text : r.file.name;
    case Qt::DecorationRole:
        if (r.file.icon.isNull())
            m_source->describe(m_rows[i.row()].file);
        return m_rows.at(i.row()).file.icon;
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
    QUrl file = m_rows.isEmpty() ? QUrl() : m_rows.last().file.url;
    for (const TextMatch &m : matches) { // all lines of a file come together
        if (file != m.file.url) {
            file = m.file.url;
            rows.append({m.file, {}});
            ++m_files;
        }
        rows.append({m.file, m});
    }
    if (rows.isEmpty())
        return;
    beginInsertRows({}, int(m_rows.size()), int(m_rows.size() + rows.size()) - 1);
    m_rows.append(rows);
    endInsertRows();
}
void TextResults::remove(const QList<QUrl> &urls)
{
    const QSet<QUrl> gone(urls.begin(), urls.end());
    for (int r = int(m_rows.size()) - 1; r >= 0; --r)
        if (isWithin(m_source, m_rows.at(r).file.url, gone)) {
            beginRemoveRows({}, r, r);
            m_files -= m_rows.at(r).match.line == 0;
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
        i.data(Qt::DecorationRole).value<QIcon>().paint(p, QRect(r.x() + 4, r.y() + 2, 16, 16));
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

TextPane::TextPane(const Files *files, QWidget *parent)
    : QWidget(parent)
    , m_results(new TextResults(files, this))
    , m_list(new TextList(this))
{
    m_list->setModel(m_results);
    auto *box = new QVBoxLayout(this);
    box->setContentsMargins(0, 31, 0, 0); // the header of the file list, and its space
    box->addWidget(m_list);
    setMinimumWidth(120);
    setFocusProxy(m_list);
}
QList<FileInfo> TextPane::selectedItems() const
{
    QList<FileInfo> out; // two lines of one file are one file
    QSet<QUrl> seen;
    for (const QModelIndex &i : m_list->selectionModel()->selectedRows()) {
        const FileInfo &f = m_results->file(i.row());
        if (!seen.contains(f.url))
            out.append(f);
        seen.insert(f.url);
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
