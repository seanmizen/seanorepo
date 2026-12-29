#include "filetable.h"
#include "columns.h"
#include <QLocale>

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
    return QLocale().toString(v, 'f', v < 10 ? 2 : v < 100 ? 1 : 0) + QLatin1Char(' ') + QLatin1String(units[unit]);
}

QString dateText(const QDateTime &t) { return QLocale().toString(t, QStringLiteral("dd/MM/yyyy HH:mm")); }

FileTable::FileTable(const Files *files, bool isSearch, QObject *parent)
    : QAbstractTableModel(parent)
    , m_source(files)
    , m_isSearch(isSearch)
{
}
const FileInfo &FileTable::described(int row) const
{
    if (m_files.at(row).type.isEmpty()) {
        FileInfo &f = m_files[row];
        m_source->describe(f);
    }
    return m_files.at(row);
}
QVariant FileTable::data(const QModelIndex &i, int role) const
{
    const FileInfo &f = m_files.at(i.row());
    if (role == FileRole)
        return QVariant::fromValue(f);
    if (role == Qt::DecorationRole && i.column() == Name)
        return described(i.row()).icon;
    if (role != Qt::DisplayRole)
        return {};
    switch (i.column()) {
    case Name: return f.label;
    case Modified: return dateText(f.modified);
    case Type: return f.folder ? QStringLiteral("File folder") : described(i.row()).type;
    // Windows shows whole kilobytes, rounded up, and no size for a folder.
    case Size: return f.folder ? QString() : QStringLiteral("%L1 KB").arg((f.size + 1023) / 1024);
    case Folder: {
        // "Beta (D:\Alpha)": the name, then the folder that has it.
        const QUrl in = m_source->parentOf(f.url), above = m_source->parentOf(in);
        // crumbs() is slow, so only the top of a disk or a server uses it.
        const QString name = in.fileName();
        return above == in || name.isEmpty() ? m_source->crumbs(in).last().name : QStringLiteral("%1 (%2)").arg(name, m_source->shownPath(above));
    }
    case FolderPath: return m_source->shownPath(m_source->parentOf(f.url));
    case Created: return dateText(f.created);
    case Accessed: return dateText(f.accessed);
    case Attributes: return described(i.row()).attributes;
    case Extension: {
        const qsizetype dot = f.folder ? -1 : f.name.lastIndexOf(QLatin1Char('.'));
        return dot > 0 ? f.name.mid(dot) : QString();
    }
    case LinkTarget: return described(i.row()).linkTo;
    case Owner: return described(i.row()).owner;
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
void FileTable::clear()
{
    if (m_files.isEmpty())
        return;
    beginResetModel();
    m_files.clear();
    endResetModel();
}
void FileTable::add(const QList<FileInfo> &files)
{
    if (files.isEmpty())
        return;
    beginInsertRows({}, int(m_files.size()), int(m_files.size() + files.size()) - 1);
    m_files.append(files);
    endInsertRows();
}
void FileTable::remove(const QList<QUrl> &urls)
{
    const QSet<QUrl> gone(urls.begin(), urls.end());
    auto isGone = [&](int row) { return m_isSearch ? isWithin(m_source, m_files.at(row).url, gone) : gone.contains(m_files.at(row).url); };
    // Rows that are together go together, because each removal costs time.
    for (int last = int(m_files.size()) - 1; last >= 0; --last) {
        if (!isGone(last))
            continue;
        int first = last;
        while (first > 0 && isGone(first - 1))
            --first;
        beginRemoveRows({}, first, last);
        m_files.remove(first, last - first + 1);
        endRemoveRows();
        last = first;
    }
}
void FileTable::change(const QList<std::pair<QUrl, FileInfo>> &files)
{
    QHash<QUrl, FileInfo> now;
    for (const auto &[url, file] : files)
        now.insert(url, file);
    for (int r = 0; r < m_files.size() && !now.isEmpty(); ++r)
        if (const auto it = now.constFind(m_files.at(r).url); it != now.constEnd()) {
            m_files[r] = *it;
            now.erase(it);
            Q_EMIT dataChanged(index(r, 0), index(r, columnCount() - 1));
        }
}

SortedFiles::SortedFiles(FileTable *table, QObject *parent)
    : QSortFilterProxyModel(parent)
    , m_table(table)
{
    setSourceModel(table);
}
void SortedFiles::setShowsHidden(bool on)
{
    m_hidden = on;
    invalidateFilter();
}
// Folders are first. When the user reverses the order, Windows puts them last,
// but not when the type is the order.
bool SortedFiles::lessThan(const QModelIndex &l, const QModelIndex &r) const
{
    const FileInfo &a = m_table->at(l.row()), &b = m_table->at(r.row());
    const int column = l.column();
    if (a.folder != b.folder)
        return a.folder == (column != FileTable::Type || sortOrder() == Qt::AscendingOrder);
    int c = 0;
    auto date = [](const QDateTime &x, const QDateTime &y) { return x < y ? -1 : x > y; };
    if (column == FileTable::Modified)
        c = date(a.modified, b.modified);
    else if (column == FileTable::Created)
        c = date(a.created, b.created);
    else if (column == FileTable::Accessed)
        c = date(a.accessed, b.accessed);
    else if (column == FileTable::Size)
        c = a.folder || a.size == b.size ? 0 : a.size < b.size ? -1 : 1;
    else if (column == FileTable::Type)
        c = Location::compareNames(m_table->described(l.row()).type, m_table->described(r.row()).type);
    else if (column != FileTable::Name)
        c = Location::compareNames(l.data().toString(), r.data().toString());
    return (c ? c : Location::compareNames(a.name, b.name)) < 0;
}
