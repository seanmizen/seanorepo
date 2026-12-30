#include "filetable.h"
#include "columns.h"
#include <QLocale>
#include <QTimerEvent>
#include <algorithm>
#include <cmath>

bool isWithin(const Files *files, const QUrl &url, const QSet<QUrl> &places)
{
    for (QUrl u = url;;) {
        if (places.contains(u))
            return true;
        const QUrl up = files->parentOf(u);
        if (up == u || up.isEmpty())
            return false;
        u = up;
    }
}

QString sizeText(quint64 bytes)
{
    if (bytes < 1024)
        return bytes == 1 ? QStringLiteral("1 byte") : QStringLiteral("%1 bytes").arg(bytes);
    double v = double(bytes);
    int unit = -1;
    for (; v >= 1000 && unit < 4; ++unit)
        v /= 1024;
    static const char *const units[] = {"KB", "MB", "GB", "TB", "PB"};
    // Windows does not round: 3000 bytes are 2.92 KB.
    const int digits = v < 10 ? 2 : v < 100 ? 1 : 0, whole = digits == 2 ? 100 : digits == 1 ? 10 : 1;
    return QLocale().toString(std::floor(v * whole) / whole, 'f', digits) + QLatin1Char(' ') + QLatin1String(units[unit]);
}

QString dateText(const QDateTime &t) { return QLocale().toString(t.toLocalTime(), QStringLiteral("dd/MM/yyyy HH:mm")); }

struct FileTable::Row {
    FileInfo file;
    QCollatorSortKey name;
    bool changed = false; // the type and the icon are of the file before
    int came; // the last thing that decides the order
    qint64 number = 0; // of a date or a size
    std::optional<QCollatorSortKey> text = {}; // of all other columns
    int at = 0; // for reorder()
    enum { No, ByName, Asked, Full } described = No; // ByName: the file itself knows more
};

FileTable::FileTable(const Files *files, bool isSearch, QObject *parent)
    : QAbstractTableModel(parent)
    , m_source(files)
    , m_isSearch(isSearch)
    , m_details(files, this)
{
    connect(&m_details, &Details::found, this, &FileTable::use);
}
FileTable::~FileTable() = default;
const FileInfo &FileTable::at(int row) const { return m_shown.at(row)->file; }
const FileInfo &FileTable::described(const Row &row) const
{
    if (row.described == Row::No) {
        Row &r = const_cast<Row &>(row);
        const QString type = r.file.type;
        const QIcon icon = r.file.icon;
        const bool full = !type.isEmpty() && !r.changed; // a place has all from the start
        r.described = full || m_source->describe(r.file) ? Row::Full : Row::ByName;
        if (r.described == Row::ByName && r.changed) { // the old ones, until the new ones come
            r.file.type = type;
            r.file.icon = icon;
        }
    }
    return row.file;
}
const FileInfo &FileTable::read(const Row &row) const
{
    described(row);
    if (row.described == Row::ByName) {
        auto *self = const_cast<FileTable *>(this);
        Row &r = const_cast<Row &>(row);
        r.described = Row::Asked;
        self->m_reading.insert(r.file.url, &r);
        self->m_details.want(r.file);
    }
    return row.file;
}
void FileTable::forgetRead(Row *row)
{
    if (m_reading.remove(row->file.url, row) && !m_reading.contains(row->file.url))
        m_details.forget(row->file.url);
}
void FileTable::use(const QList<FileInfo> &files)
{
    int first = rowCount(), last = -1;
    for (const FileInfo &f : files) {
        const QList<Row *> rows = m_reading.values(f.url);
        m_reading.remove(f.url);
        for (Row *r : rows) {
            r->file.type = f.type;
            r->file.icon = f.icon;
            r->described = Row::Full;
            if (const int row = int(m_shown.indexOf(r)); row >= 0) {
                first = qMin(first, row);
                last = qMax(last, row);
            }
        }
    }
    // More than one column, because a change of one cell writes into an open editor.
    if (last >= 0)
        Q_EMIT dataChanged(index(first, 0), index(last, ColumnCount - 1));
}
QVariant FileTable::data(const QModelIndex &i, int role) const
{
    const Row &r = *m_shown.at(i.row());
    if (role == FileRole)
        return QVariant::fromValue(r.file);
    if (role == Qt::DecorationRole && i.column() == Name)
        return read(r).icon;
    return role == Qt::DisplayRole ? text(r, i.column()) : QVariant();
}
QString FileTable::text(const Row &r, int column) const
{
    const FileInfo &f = r.file;
    switch (column) {
    case Name: return f.label;
    case Modified: return dateText(f.modified);
    case Type:
        if (!f.note.isEmpty())
            return QStringLiteral("%1 (%2)").arg(f.type, f.note.toLower()); // "Local Disk (not mounted)"
        return f.folder && !f.place ? QStringLiteral("File folder") : read(r).type;
    // Windows shows whole kilobytes, rounded up, and no size for a folder.
    case Size: return f.folder ? QString() : QStringLiteral("%L1 KB").arg((f.size + 1023) / 1024);
    case Folder: {
        // "Beta (D:\Alpha)": the name, then the folder that has it.
        const QUrl in = m_source->parentOf(f.url), above = m_source->parentOf(in);
        // crumbs() is slow, so only the top of a disk or a server uses it.
        const QString name = in.fileName();
        return above == in || name.isEmpty() ? m_source->crumbs(in).last().name : QStringLiteral("%1 (%2)").arg(Location::shownName(name), m_source->shownPath(above));
    }
    case FolderPath: return m_source->shownPath(m_source->parentOf(f.url));
    case Created: return dateText(f.created);
    case Accessed: return dateText(f.accessed);
    case Attributes: return described(r).attributes;
    case Extension: {
        const qsizetype dot = f.folder ? -1 : f.name.lastIndexOf(QLatin1Char('.'));
        return dot > 0 ? Location::shownName(f.name.mid(dot)) : QString();
    }
    case LinkTarget: return described(r).linkTo;
    case Owner: return described(r).owner;
    case Group: return described(r).group;
    case Permissions: return described(r).permissions;
    case TotalSize: return f.total ? sizeText(f.total) : QString();
    case FreeSpace: return f.total ? sizeText(f.free) : QString();
    case Original: return f.original.isEmpty() ? QString() : m_source->shownPath(m_source->parentOf(f.original));
    case Deleted: return dateText(f.deleted);
    default: return {};
    }
}
QVariant FileTable::headerData(int s, Qt::Orientation o, int role) const
{
    return o == Qt::Horizontal && role == Qt::DisplayRole && s >= 0 && s < ColumnCount ? QVariant(Columns::name(s)) : QVariant();
}
Qt::ItemFlags FileTable::flags(const QModelIndex &i) const
{
    return QAbstractTableModel::flags(i) | (i.column() == Name ? Qt::ItemIsEditable : Qt::NoItemFlags);
}

// The order. Each row has its keys before we compare it.
void FileTable::makeKey(Row &r) const
{
    const FileInfo &f = r.file;
    auto number = [](const QDateTime &t) { return t.isValid() ? t.toMSecsSinceEpoch() : std::numeric_limits<qint64>::min(); };
    r.number = 0;
    r.text.reset();
    switch (m_column) {
    case Name: return;
    case Modified: r.number = number(f.modified); return;
    case Created: r.number = number(f.created); return;
    case Accessed: r.number = number(f.accessed); return;
    case Deleted: r.number = number(f.deleted); return;
    case Size: r.number = f.folder ? 0 : qint64(f.size); return;
    case TotalSize: r.number = qint64(f.total); return;
    case FreeSpace: r.number = qint64(f.free); return;
    default: break;
    }
    // The type comes from the name, as in Windows. To read 40,000 files is slow.
    const QString t = m_column == Type ? (f.place ? f.type : f.folder ? QString() : m_source->typeFromName(f)) : text(r, m_column);
    auto it = m_keys.constFind(t);
    if (it == m_keys.constEnd())
        it = m_keys.insert(t, Location::nameKey(t));
    r.text = *it;
}
// Folders are first. When the user reverses the order, Windows puts them last,
// but not when the type is the order.
bool FileTable::before(const Row *a, const Row *b) const
{
    const bool up = m_order == Qt::AscendingOrder;
    // The sections keep their places in each order.
    if (a->file.section && b->file.section && a->file.section->order != b->file.section->order)
        return a->file.section->order < b->file.section->order;
    if (a->file.folder != b->file.folder)
        return a->file.folder == (up || m_column == Type);
    int c = a->number < b->number ? -1 : a->number > b->number;
    if (!c && a->text && b->text)
        c = a->text->compare(*b->text);
    if (!c)
        c = a->name.compare(b->name);
    if (!c)
        c = a->file.name.compare(b->file.name); // "a" and "A" can be two files
    return c ? (up ? c < 0 : c > 0) : a->came < b->came;
}
void FileTable::sort(int column, Qt::SortOrder order)
{
    if (column < 0 || column >= ColumnCount)
        return;
    flush();
    if (column != m_column) {
        m_column = column;
        m_keys.clear();
        for (const auto &r : m_all)
            makeKey(*r);
    }
    m_order = order;
    reorder([this] { std::sort(m_shown.begin(), m_shown.end(), [this](auto *a, auto *b) { return before(a, b); }); });
}
// The rows stay, and only their order changes. The selection, the current row
// and an open editor go with their row.
void FileTable::reorder(const std::function<void()> &change)
{
    Q_EMIT layoutAboutToBeChanged({}, VerticalSortHint);
    const QModelIndexList from = persistentIndexList();
    QList<const Row *> rows;
    for (const QModelIndex &i : from)
        rows.append(m_shown.at(i.row()));
    change();
    for (int i = 0; i < m_shown.size(); ++i)
        m_shown[i]->at = i;
    QModelIndexList to;
    for (int i = 0; i < from.size(); ++i)
        to.append(index(rows[i]->at, from[i].column()));
    changePersistentIndexList(from, to);
    Q_EMIT layoutChanged({}, VerticalSortHint);
}

static constexpr int Few = 16; // so many rows can move one after the other
void FileTable::show(QList<Row *> rows)
{
    if (rows.isEmpty())
        return;
    auto less = [this](const Row *a, const Row *b) { return before(a, b); };
    const int old = int(m_shown.size());
    if (old && rows.size() <= Few) {
        for (Row *r : rows) {
            const int to = int(std::upper_bound(m_shown.begin(), m_shown.end(), r, less) - m_shown.begin());
            beginInsertRows({}, to, to);
            m_shown.insert(to, r);
            endInsertRows();
        }
        return;
    }
    // One new block at the end, then one change of the order. A view does the
    // work two times, and not one time for each row.
    std::sort(rows.begin(), rows.end(), less);
    beginInsertRows({}, old, old + int(rows.size()) - 1);
    m_shown.append(rows);
    endInsertRows();
    if (old && less(m_shown[old], m_shown[old - 1]))
        reorder([&] { std::inplace_merge(m_shown.begin(), m_shown.begin() + old, m_shown.end(), less); });
}
void FileTable::hide(const QSet<const Row *> &rows)
{
    // Rows that are together go together, because each removal costs time.
    for (int last = int(m_shown.size()) - 1; last >= 0; --last) {
        if (!rows.contains(m_shown[last]))
            continue;
        int first = last;
        while (first > 0 && rows.contains(m_shown[first - 1]))
            --first;
        beginRemoveRows({}, first, last);
        m_shown.remove(first, last - first + 1);
        endRemoveRows();
        last = first;
    }
}
void FileTable::setShowsHidden(bool on)
{
    if (on == m_hidden)
        return;
    flush();
    m_hidden = on;
    QList<Row *> rows;
    for (const auto &r : m_all)
        if (r->file.hidden)
            rows.append(r.get());
    on ? show(rows) : hide(QSet<const Row *>(rows.begin(), rows.end()));
}
QList<FileTable::Part> FileTable::sections() const
{
    QList<Part> out;
    if (m_shown.isEmpty() || !m_shown.first()->file.section)
        return out;
    for (int row = 0; row < m_shown.size(); ++row) {
        const auto &s = m_shown[row]->file.section;
        if (out.isEmpty() || (s && s->order != out.last().section->order))
            out.append({s, row, 0});
        ++out.last().count;
    }
    return out;
}
QStringList FileTable::names()
{
    flush();
    QStringList out;
    for (const auto &r : m_all)
        out.append(r->file.name);
    return out;
}

void FileTable::clear()
{
    m_new.clear();
    m_reading.clear();
    m_details.clear();
    m_timer.stop();
    m_since.invalidate();
    if (m_all.empty())
        return;
    beginResetModel();
    m_shown.clear();
    m_all.clear();
    m_keys.clear();
    endResetModel();
}
void FileTable::set(const QList<FileInfo> &files)
{
    flush();
    QHash<QUrl, FileInfo> now;
    for (const FileInfo &f : files)
        now.insert(f.url, f);
    QList<QUrl> gone;
    QList<std::pair<QUrl, FileInfo>> stay;
    for (const auto &r : m_all) {
        if (const auto it = now.constFind(r->file.url); it == now.constEnd()) {
            gone.append(r->file.url);
        } else {
            stay.append({it.key(), *it});
            now.erase(it);
        }
    }
    remove(gone);
    change(stay);
    QList<FileInfo> added;
    for (const FileInfo &f : files) // in their order
        if (now.contains(f.url))
            added.append(f);
    m_new.append(added);
    flush();
}
void FileTable::add(const QList<FileInfo> &files)
{
    m_new.append(files);
    if (!m_since.isValid() || m_since.elapsed() >= Together)
        flush();
    else if (!m_timer.isActive())
        m_timer.start(Together - int(m_since.elapsed()), this);
}
void FileTable::timerEvent(QTimerEvent *e)
{
    if (e->timerId() == m_timer.timerId())
        flush();
}
void FileTable::flush()
{
    m_timer.stop();
    if (m_new.isEmpty())
        return;
    const QList<FileInfo> files = std::exchange(m_new, {});
    QList<Row *> rows;
    for (const FileInfo &f : files) {
        m_all.push_back(std::make_unique<Row>(Row{.file = f, .name = Location::nameKey(f.name), .came = m_next++}));
        makeKey(*m_all.back());
        if (m_hidden || !f.hidden)
            rows.append(m_all.back().get());
    }
    Q_EMIT aboutToGrow();
    show(rows);
    Q_EMIT grown();
    m_since.start(); // after the work, so that the window always has time
}
void FileTable::remove(const QList<QUrl> &urls)
{
    flush();
    const QSet<QUrl> gone(urls.begin(), urls.end());
    QSet<const Row *> rows;
    for (const auto &r : m_all)
        if (m_isSearch ? isWithin(m_source, r->file.url, gone) : gone.contains(r->file.url))
            rows.insert(r.get());
    if (rows.isEmpty())
        return;
    hide(rows);
    for (const auto &r : m_all)
        if (rows.contains(r.get()))
            forgetRead(r.get());
    std::erase_if(m_all, [&](const auto &r) { return rows.contains(r.get()); });
}
void FileTable::change(const QList<std::pair<QUrl, FileInfo>> &files)
{
    flush();
    QHash<QUrl, FileInfo> now;
    for (const auto &[url, file] : files)
        now.insert(url, file);
    auto less = [this](const Row *a, const Row *b) { return before(a, b); };
    const bool many = now.size() > Few;
    for (const auto &r : m_all) {
        const auto it = now.constFind(r->file.url);
        if (it == now.constEnd())
            continue;
        const bool was = m_hidden || !r->file.hidden, is = m_hidden || !it->hidden;
        forgetRead(r.get());
        FileInfo file = *it;
        r->changed = file.type.isEmpty() && r->described != Row::No && file.name == r->file.name && file.folder == r->file.folder && file.link == r->file.link;
        if (r->changed) {
            file.type = r->file.type;
            file.icon = r->file.icon;
        }
        r->file = file;
        r->described = Row::No;
        r->name = Location::nameKey(r->file.name);
        makeKey(*r);
        if (was && !is)
            hide({r.get()});
        if (!was && is)
            show({r.get()});
        if (many || !was || !is)
            continue;
        // One row goes to its new place.
        const int from = int(m_shown.indexOf(r.get()));
        const auto begin = m_shown.begin(), here = begin + from, end = m_shown.end();
        int to = int(std::upper_bound(begin, here, r.get(), less) - begin);
        if (to == from)
            to = int(std::upper_bound(here + 1, end, r.get(), less) - begin);
        if (to != from + 1 && beginMoveRows({}, from, from, {}, to)) {
            m_shown.move(from, to > from ? to - 1 : to);
            endMoveRows();
        }
        const int row = to > from ? to - 1 : to;
        Q_EMIT dataChanged(index(row, 0), index(row, ColumnCount - 1));
    }
    if (many && !m_shown.isEmpty()) {
        reorder([&] { std::sort(m_shown.begin(), m_shown.end(), less); });
        Q_EMIT dataChanged(index(0, 0), index(rowCount() - 1, ColumnCount - 1));
    }
}
