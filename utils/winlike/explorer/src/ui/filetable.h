// The files of one folder, or the files that a search found, as a table in the
// order of Windows. Our own model, because it must work with each
// implementation of Files, and stay fast with 40,000 files.
//
// It sorts itself. A QSortFilterProxyModel reports each group of new rows
// alone, and compares names letter by letter, so a large folder needs seconds.
#pragma once
#include "details.h"
#include "files.h"
#include <QAbstractTableModel>
#include <QBasicTimer>
#include <QCollatorSortKey>
#include <QElapsedTimer>
#include <QSet>
#include <functional>
#include <memory>
#include <optional>
#include <vector>

class FileTable : public QAbstractTableModel
{
    Q_OBJECT
public:
    // The first four are the standard ones. columns.h has the names and the order.
    enum Column { Name, Size, Modified, Type, Folder, FolderPath, Created, Accessed, Attributes, Extension, LinkTarget, Owner, Group, Permissions, TotalSize, FreeSpace, Original, Deleted, ColumnCount };
    enum Role { FileRole = Qt::UserRole + 100 }; // a FileInfo, without the type and the icon
    static constexpr int Together = 100; // ms. New files show at most this often, all together
    // The results of a search can hold a folder and the files in it.
    FileTable(const Files *files, bool isSearch, QObject *parent);
    ~FileTable() override;
    int rowCount(const QModelIndex &p = {}) const override { return p.isValid() ? 0 : int(m_shown.size()); }
    int columnCount(const QModelIndex & = {}) const override { return ColumnCount; }
    QVariant data(const QModelIndex &i, int role) const override; // finds the type and the icon at the first use
    QVariant headerData(int s, Qt::Orientation o, int role) const override;
    Qt::ItemFlags flags(const QModelIndex &i) const override;
    void sort(int column, Qt::SortOrder order) override;

    const FileInfo &at(int row) const;
    bool isSearch() const { return m_isSearch; }
    bool showsHidden() const { return m_hidden; }
    void setShowsHidden(bool on);
    // The sections that have a file to show, from the top. Empty in a normal folder.
    struct Part { std::shared_ptr<const Section> section; int first, count; };
    QList<Part> sections() const;
    QStringList names(); // of all files, the hidden ones too

    void clear();
    void set(const QList<FileInfo> &files); // all of them. A row that stays keeps its selection
    void add(const QList<FileInfo> &files); // the first ones now, more of them soon
    void flush(); // shows all that add() keeps
    void remove(const QList<QUrl> &urls); // and, in the results, all that is in them
    void change(const QList<std::pair<QUrl, FileInfo>> &files); // the URL before, and the file now

Q_SIGNALS:
    void aboutToGrow(); // a view can keep its place between these two
    void grown();

protected:
    void timerEvent(QTimerEvent *e) override;

private:
    struct Row; // a file and its sort keys
    QString text(const Row &row, int column) const;
    const FileInfo &described(const Row &row) const;
    const FileInfo &read(const Row &row) const; // the same, and asks for what only the file tells
    void use(const QList<FileInfo> &files); // the answers
    void forgetRead(Row *row); // it changes or goes
    void makeKey(Row &row) const; // for the column of the order
    bool before(const Row *a, const Row *b) const;
    void show(QList<Row *> rows); // puts them at their places
    void hide(const QSet<const Row *> &rows);
    void reorder(const std::function<void()> &change);

    const Files *m_source;
    const bool m_isSearch;
    bool m_hidden = false;
    int m_column = Name;
    Qt::SortOrder m_order = Qt::AscendingOrder;
    std::vector<std::unique_ptr<Row>> m_all; // as they came
    QList<Row *> m_shown;                    // as the user sees them
    int m_next = 0;
    QList<FileInfo> m_new;
    QBasicTimer m_timer;
    Details m_details;
    QMultiHash<QUrl, Row *> m_reading; // the rows that wait for it. Two files can have one URL
    QElapsedTimer m_since; // the last time that new files showed
    mutable QHash<QString, QCollatorSortKey> m_keys; // many files have the same type
};

// Windows shows three digits: "3 bytes", "1.00 KB", "12.3 KB", "123 KB".
QString sizeText(quint64 bytes);
QString dateText(const QDateTime &t); // in local time

// True for these places, and for all that is in them.
bool isWithin(const Files *files, const QUrl &url, const QSet<QUrl> &places);
