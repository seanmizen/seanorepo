// What a search found: a model for the names, and the pane for the text.
#pragma once
#include "palette.h"
#include "search.h"
#include <KDirModel>
#include <QAbstractListModel>
#include <QTreeView>

// It has the columns and the roles of KDirModel, so the Details view shows it.
class NameResults : public QAbstractTableModel
{
    Q_OBJECT
public:
    static constexpr int Folder = KDirModel::ColumnCount; // one more column
    using QAbstractTableModel::QAbstractTableModel;
    int rowCount(const QModelIndex &p = {}) const override { return p.isValid() ? 0 : int(m_items.size()); }
    int columnCount(const QModelIndex & = {}) const override { return Folder + 1; }
    QVariant data(const QModelIndex &i, int role) const override;
    QVariant headerData(int s, Qt::Orientation o, int role) const override;
    Qt::ItemFlags flags(const QModelIndex &i) const override;
    void clear();
    void add(const KFileItemList &items);
    void remove(const QUrl &url); // and all that is in it
    void rename(const QUrl &from, const QUrl &to);

private:
    KFileItemList m_items;
};

class TextResults : public QAbstractListModel
{
    Q_OBJECT
public:
    enum Role { LineRole = Qt::UserRole + 1, MatchRole };
    using QAbstractListModel::QAbstractListModel;
    int rowCount(const QModelIndex &p = {}) const override { return p.isValid() ? 0 : int(m_rows.size()); }
    QVariant data(const QModelIndex &i, int role) const override;
    void clear();
    void add(const QList<TextMatch> &matches);
    void remove(const QUrl &url);
    int files() const { return m_files; }
    int matches() const { return int(m_rows.size()) - m_files; }

private:
    struct Row { KFileItem file; TextMatch match; }; // line 0: the row of the file
    QList<Row> m_rows;
    int m_files = 0;
};

class TextList : public QTreeView
{
    Q_OBJECT
public:
    explicit TextList(QWidget *parent);
    const WindowPalette *pal = &WindowPalette::dark();

protected:
    void drawRow(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const override;
    void mouseMoveEvent(QMouseEvent *e) override;
    void leaveEvent(QEvent *e) override;

private:
    QPersistentModelIndex m_hot;
};

// The pane on the right side: a title, then the files and their lines.
class TextPane : public QWidget
{
    Q_OBJECT
public:
    explicit TextPane(QWidget *parent);
    TextResults *results() const { return m_results; }
    TextList *list() const { return m_list; }
    KFileItemList selectedItems() const;
    void setTitle(const QString &t) { m_title = t; update(); }
    QString title() const { return m_title; }
    void setPalette10(const WindowPalette &p);

protected:
    void paintEvent(QPaintEvent *) override;

private:
    TextResults *m_results;
    TextList *m_list;
    QString m_title;
};
