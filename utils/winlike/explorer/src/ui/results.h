// What a search found in the text of files: the model and the pane.
#pragma once
#include "files.h"
#include "palette.h"
#include <QAbstractItemModel>
#include <QPersistentModelIndex>
#include <QTreeView>
#include <memory>

// Folders, the files in them, and the lines of each file. A folder that holds
// only one folder is one row with it, "src/ui", as in VS Code.
class TextResults : public QAbstractItemModel
{
    Q_OBJECT
public:
    enum Role { LineRole = Qt::UserRole + 1, MatchRole, KindRole, CountRole }; // the count of the lines below
    enum Kind { Folder, File, Line };
    TextResults(const Files *files, QObject *parent);
    ~TextResults() override;
    QModelIndex index(int row, int column = 0, const QModelIndex &parent = {}) const override;
    QModelIndex parent(const QModelIndex &i) const override;
    int rowCount(const QModelIndex &p = {}) const override;
    int columnCount(const QModelIndex & = {}) const override { return 1; }
    QVariant data(const QModelIndex &i, int role) const override;
    Qt::ItemFlags flags(const QModelIndex &i) const override;

    void clear(const QUrl &folder = {}); // the search is in this folder
    void add(const QList<TextMatch> &matches);
    void remove(const QList<QUrl> &urls); // and all that is in them
    const FileInfo &file(const QModelIndex &i) const; // of a line: its file
    int files() const { return int(m_fileOf.size()); }
    int matches() const { return m_matches; }

private:
    struct Node;
    static Node *node(const QModelIndex &i) { return static_cast<Node *>(i.internalPointer()); }
    QModelIndex indexOf(const Node *n) const;
    Node *insert(Node *parent, std::unique_ptr<Node> n); // at its place
    Node *folder(const QUrl &url);
    void setLabel(Node *folder);
    void count(Node *from, int more);
    void take(Node *n); // and each folder that is empty then
    const Files *m_source;
    QUrl m_top;
    std::unique_ptr<Node> m_root;
    QHash<QUrl, Node *> m_folderOf, m_fileOf;
    int m_matches = 0;
};

class TextList : public QTreeView
{
    Q_OBJECT
public:
    explicit TextList(QWidget *parent);
    const WindowPalette *pal = &WindowPalette::dark();
    QRect arrowRect(const QModelIndex &i) const; // empty for a line
    void openAll();
    void closeAll(); // the rows that come later are closed too

protected:
    void drawRow(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const override;
    void rowsInserted(const QModelIndex &parent, int first, int last) override;
    void keyPressEvent(QKeyEvent *e) override;
    void mousePressEvent(QMouseEvent *e) override;
    void mouseDoubleClickEvent(QMouseEvent *e) override;
    void mouseMoveEvent(QMouseEvent *e) override;
    void leaveEvent(QEvent *e) override;
    void reset() override;

private:
    void openNew(const QModelIndex &i);
    void setHot(const QModelIndex &i);
    static int depth(QModelIndex i);
    QPersistentModelIndex m_hot;
    bool m_openNew = true;
};

// The pane below the names: a title with two buttons, then the tree.
class TextPane : public QWidget
{
    Q_OBJECT
public:
    TextPane(const Files *files, QWidget *parent);
    TextResults *results() const { return m_results; }
    TextList *list() const { return m_list; }
    void add(const QList<TextMatch> &matches); // the first visible row stays at its place
    QList<FileInfo> selectedItems() const; // files. Folders only if no file is selected
    void setTitle(const QString &t);
    QString title() const { return m_title; }
    void setPalette10(const WindowPalette &p);

protected:
    void paintEvent(QPaintEvent *) override;
    void resizeEvent(QResizeEvent *) override;

private:
    TextResults *m_results;
    TextList *m_list;
    QWidget *m_open, *m_close;
    QString m_title;
};
