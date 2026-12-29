// The files of one folder, or the files that a search found, as a table. Our
// own model, because it must work with each implementation of Files.
#pragma once
#include "files.h"
#include <QAbstractTableModel>
#include <QSet>
#include <QSortFilterProxyModel>

class FileTable : public QAbstractTableModel
{
    Q_OBJECT
public:
    // The first four are the standard ones. columns.h has the names and the order.
    enum Column { Name, Size, Modified, Type, Folder, FolderPath, Created, Accessed, Attributes, Extension, LinkTarget, Owner, ColumnCount };
    enum Role { FileRole = Qt::UserRole + 100 }; // a FileInfo, without the type and the icon
    // The results of a search can hold a folder and the files in it.
    FileTable(const Files *files, bool isSearch, QObject *parent);
    int rowCount(const QModelIndex &p = {}) const override { return p.isValid() ? 0 : int(m_files.size()); }
    int columnCount(const QModelIndex & = {}) const override { return ColumnCount; }
    QVariant data(const QModelIndex &i, int role) const override; // reads the type and the icon at the first use
    QVariant headerData(int s, Qt::Orientation o, int role) const override;
    Qt::ItemFlags flags(const QModelIndex &i) const override;

    const FileInfo &at(int row) const { return m_files[row]; }
    const FileInfo &described(int row) const;
    const QList<FileInfo> &all() const { return m_files; }
    void clear();
    void add(const QList<FileInfo> &files);
    void remove(const QList<QUrl> &urls); // and, in the results, all that is in them
    void change(const QList<std::pair<QUrl, FileInfo>> &files); // the URL before, and the file now

private:
    const Files *m_source;
    bool m_isSearch;
    mutable QList<FileInfo> m_files;
};

// The order of Windows, and the hidden files.
class SortedFiles : public QSortFilterProxyModel
{
    Q_OBJECT
public:
    SortedFiles(FileTable *table, QObject *parent);
    const FileInfo &at(int row) const { return m_table->at(mapToSource(index(row, 0)).row()); }
    bool showsHidden() const { return m_hidden; }
    void setShowsHidden(bool on);

protected:
    bool lessThan(const QModelIndex &l, const QModelIndex &r) const override;
    bool filterAcceptsRow(int row, const QModelIndex &) const override { return m_hidden || !m_table->at(row).hidden; }

private:
    FileTable *m_table;
    bool m_hidden = false;
};

// Windows shows three digits: "3 bytes", "1.00 KB", "12.3 KB", "123 KB".
QString sizeText(quint64 bytes);
QString dateText(const QDateTime &t);

// True for these places, and for all that is in them.
bool isWithin(const Files *files, const QUrl &url, const QSet<QUrl> &places);
