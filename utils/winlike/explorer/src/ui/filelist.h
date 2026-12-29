// The files of a folder or of a search, as Windows 10 shows them: the Details
// view, or the Content view of the search results. A QTreeView does the work.
#pragma once
#include "columns.h"
#include "palette.h"
#include <QHeaderView>
#include <QStyledItemDelegate>
#include <QTreeView>
#include <QBasicTimer>
#include <QElapsedTimer>
class QMenu;

class FileHeader : public QHeaderView
{
public:
    explicit FileHeader(QWidget *parent);
    const WindowPalette *pal = &WindowPalette::dark();
    bool content = false; // the Content view has only a space there
    QSize sizeHint() const override { return {0, content ? 7 : 31}; } // 25, and 6 empty above the first row

protected:
    void paintSection(QPainter *p, const QRect &r, int section) const override;
    void paintEvent(QPaintEvent *e) override;
};

class FileDelegate : public QStyledItemDelegate
{
    Q_OBJECT
public:
    using QStyledItemDelegate::QStyledItemDelegate;
    const WindowPalette *pal = &WindowPalette::dark();
    bool extensions = true;
    bool content = false;
    QString marked; // the text of the search. The names show where it is
    int markAge = 0; // in ms, from the first result
    static constexpr int MarkHold = 2000, MarkFade = 1500, MarkStep = 60;
    static constexpr int ContentHeight = 48;
    QString display(const QModelIndex &index) const;
    void paint(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const override;
    void paintContent(QPainter *p, const QRect &row, const QModelIndex &i) const;
    int fitWidth(const QModelIndex &i, const QFontMetrics &fm) const; // of the column, for this cell
    QSize sizeHint(const QStyleOptionViewItem &, const QModelIndex &) const override { return {100, content ? ContentHeight : 21}; }
    QWidget *createEditor(QWidget *parent, const QStyleOptionViewItem &o, const QModelIndex &i) const override;
    void setEditorData(QWidget *editor, const QModelIndex &i) const override;
    void setModelData(QWidget *editor, QAbstractItemModel *, const QModelIndex &i) const override;
    void updateEditorGeometry(QWidget *editor, const QStyleOptionViewItem &o, const QModelIndex &) const override;
    bool helpEvent(QHelpEvent *e, QAbstractItemView *v, const QStyleOptionViewItem &o, const QModelIndex &i) override;

Q_SIGNALS:
    void renamed(const QModelIndex &index, const QString &name) const;

private:
    void paintName(QPainter *p, const QRect &r, const QString &text, int before, int after, int height) const;
};

class FileList : public QTreeView
{
    Q_OBJECT
public:
    explicit FileList(QWidget *parent);
    void setPalette10(const WindowPalette &p);
    FileDelegate *names() const { return m_delegate; }
    QString message() const { return m_message; }
    void setMessage(const QString &m) { m_message = m; viewport()->update(); } // shown when there are no rows
    QRect rowRect(const QModelIndex &index) const; // the highlight, 22 high. 49 in the Content view

    // The columns of the Details view. The Content view keeps them.
    const ColumnList &columns() const { return m_columns; }
    void setColumns(const ColumnList &columns);
    void fitColumn(int column);
    void fitAllColumns();
    void chooseColumns(int current = 0); // opens the dialog
    void fillHeaderMenu(QMenu *menu, int column);
    void setContent(bool on);
    bool isContent() const { return m_delegate->content; }
    void setMarked(const QString &text); // a new search: its results are bright for a short time
    void setDropRow(const QModelIndex &i) { m_drop = i; viewport()->update(); }
    QModelIndex dropRow() const { return m_drop; }

Q_SIGNALS:
    void columnsChanged(); // by the user
    void sorted();         // by the user, with a click

protected:
    void paintEvent(QPaintEvent *e) override;
    void drawRow(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const override;
    void mouseMoveEvent(QMouseEvent *e) override;
    void mousePressEvent(QMouseEvent *e) override;
    void keyPressEvent(QKeyEvent *e) override;
    void leaveEvent(QEvent *e) override;
    void timerEvent(QTimerEvent *e) override;
    void rowsInserted(const QModelIndex &parent, int first, int last) override;

private:
    const WindowPalette *m_pal = &WindowPalette::dark();
    FileHeader *m_header;
    FileDelegate *m_delegate;
    void applyColumns();
    void changeColumns(const ColumnList &columns);
    void readHeader();
    ColumnList m_columns;
    bool m_applying = false;
    QBasicTimer m_fade;
    QElapsedTimer m_age;
    bool m_new = false; // no result came yet
    QPersistentModelIndex m_drop;
    QPersistentModelIndex m_hot;
    QString m_message;
    bool m_keys = false;
    int m_sorted = 0; // the column of the last sort
};
// Our own controls (fields, lists) are drawn as measured, so they need a plain
// style. The style of the desktop adds its own outlines. Menus and dialogs keep
// the style of the desktop.
void usePlainStyle(QWidget *w);
// The style sheet for the thin Windows 10 scroll bars.
QString scrollBarStyle(const WindowPalette &p);
