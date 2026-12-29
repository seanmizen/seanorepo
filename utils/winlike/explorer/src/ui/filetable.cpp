#include "filetable.h"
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

FileTable::FileTable(const Files *files, bool withFolder, QObject *parent)
    : QAbstractTableModel(parent)
    , m_source(files)
    , m_withFolder(withFolder)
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
    case Modified: return QLocale().toString(f.modified, QStringLiteral("dd/MM/yyyy HH:mm"));
    case Type: return f.folder ? QStringLiteral("File folder") : described(i.row()).type;
    // Windows shows whole kilobytes, rounded up, and no size for a folder.
    case Size: return f.folder ? QString() : QStringLiteral("%L1 KB").arg((f.size + 1023) / 1024);
    case Folder: return m_source->toText(m_source->parentOf(f.url));
    default: return {};
    }
}
QVariant FileTable::headerData(int s, Qt::Orientation o, int role) const
{
    static const QStringList names{QStringLiteral("Name"), QStringLiteral("Size"), QStringLiteral("Date modified"), QStringLiteral("Type"), QStringLiteral("Folder")};
    return o == Qt::Horizontal && role == Qt::DisplayRole ? QVariant(names.value(s)) : QVariant();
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
    auto isGone = [&](int row) { return m_withFolder ? isWithin(m_source, m_files.at(row).url, gone) : gone.contains(m_files.at(row).url); };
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
    if (column == FileTable::Modified)
        c = a.modified < b.modified ? -1 : a.modified > b.modified;
    else if (column == FileTable::Size && !a.folder)
        c = a.size < b.size ? -1 : a.size > b.size;
    else if (column == FileTable::Folder)
        c = Location::compareNames(l.data().toString(), r.data().toString());
    else if (column == FileTable::Type)
        c = Location::compareNames(m_table->described(l.row()).type, m_table->described(r.row()).type);
    return (c ? c : Location::compareNames(a.name, b.name)) < 0;
}
