// What a search found in the text of files: the model and the pane.
#pragma once
#include "files.h"
#include "palette.h"
#include <QAbstractListModel>
#include <QTreeView>

class TextResults : public QAbstractListModel
{
    Q_OBJECT
public:
    enum Role { LineRole = Qt::UserRole + 1, MatchRole };
    TextResults(const Files *files, QObject *parent) : QAbstractListModel(parent), m_source(files) {}
    int rowCount(const QModelIndex &p = {}) const override { return p.isValid() ? 0 : int(m_rows.size()); }
    QVariant data(const QModelIndex &i, int role) const override;
    void clear();
    void add(const QList<TextMatch> &matches);
    void remove(const QList<QUrl> &urls); // and all that is in them
    const FileInfo &file(int row) const { return m_rows[row].file; }
    int files() const { return m_files; }
    int matches() const { return int(m_rows.size()) - m_files; }

private:
    struct Row { FileInfo file; TextMatch match; }; // line 0: the row of the file
    const Files *m_source;
    mutable QList<Row> m_rows;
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
    TextPane(const Files *files, QWidget *parent);
    TextResults *results() const { return m_results; }
    TextList *list() const { return m_list; }
    QList<FileInfo> selectedItems() const;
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
