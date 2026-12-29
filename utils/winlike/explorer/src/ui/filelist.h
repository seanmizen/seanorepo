// The Details view: the header and the rows of Windows 10, on a QTreeView.
#pragma once
#include "palette.h"
#include <QHeaderView>
#include <QStyledItemDelegate>
#include <QTreeView>

class FileHeader : public QHeaderView
{
public:
    explicit FileHeader(QWidget *parent);
    const WindowPalette *pal = &WindowPalette::dark();
    QSize sizeHint() const override { return {0, 31}; } // 25, and 6 empty above the first row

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
    QString display(const QModelIndex &index) const;
    void paint(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const override;
    QSize sizeHint(const QStyleOptionViewItem &, const QModelIndex &) const override { return {100, 21}; }
    QWidget *createEditor(QWidget *parent, const QStyleOptionViewItem &o, const QModelIndex &i) const override;
    void setEditorData(QWidget *editor, const QModelIndex &i) const override;
    void setModelData(QWidget *editor, QAbstractItemModel *, const QModelIndex &i) const override;
    void updateEditorGeometry(QWidget *editor, const QStyleOptionViewItem &o, const QModelIndex &) const override;
    bool helpEvent(QHelpEvent *e, QAbstractItemView *v, const QStyleOptionViewItem &o, const QModelIndex &i) override;

Q_SIGNALS:
    void renamed(const QModelIndex &index, const QString &name) const;
};

class FileList : public QTreeView
{
    Q_OBJECT
public:
    explicit FileList(QWidget *parent);
    void setPalette10(const WindowPalette &p);
    FileDelegate *names() const { return m_delegate; }
    void setMessage(const QString &m) { m_message = m; viewport()->update(); } // shown when there are no rows
    QRect rowRect(const QModelIndex &index) const; // the highlight, 22 high

protected:
    void paintEvent(QPaintEvent *e) override;
    void drawRow(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const override;
    void mouseMoveEvent(QMouseEvent *e) override;
    void mousePressEvent(QMouseEvent *e) override;
    void keyPressEvent(QKeyEvent *e) override;
    void leaveEvent(QEvent *e) override;

private:
    const WindowPalette *m_pal = &WindowPalette::dark();
    FileHeader *m_header;
    FileDelegate *m_delegate;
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
