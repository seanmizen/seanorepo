// The files of a folder or of a search, as Windows 10 shows them, in one of the
// views of viewlayout.h. A QTreeView does the work, so all views have one
// selection and one order. It draws the Details view. The other views get their
// places from Cells: a calculation, so 40,000 files cost no more than 40.
#pragma once
#include "columns.h"
#include "palette.h"
#include "filetable.h"
#include "viewlayout.h"
#include <QHeaderView>
#include <QStyledItemDelegate>
#include <QSet>
#include <QTreeView>
#include <QBasicTimer>
#include <QCache>
#include <QElapsedTimer>
#include <functional>
#include <optional>
class QMenu;

class FileHeader : public QHeaderView
{
    Q_OBJECT
public:
    explicit FileHeader(QWidget *parent);
    const WindowPalette *pal = &WindowPalette::dark();
    QSize sizeHint() const override { return {0, 31}; } // 25, and 6 empty above the first row
    int focusSection() const { return m_at; } // the keys work on it
    QVariant inputMethodQuery(Qt::InputMethodQuery q) const override; // the place of a menu from the keys

Q_SIGNALS:
    void shown(int section); // the keys went to it

protected:
    void paintSection(QPainter *p, const QRect &r, int section) const override;
    void paintEvent(QPaintEvent *e) override;
    void focusInEvent(QFocusEvent *e) override;
    void focusOutEvent(QFocusEvent *e) override;
    void keyPressEvent(QKeyEvent *e) override;

private:
    void go(int visual, int step); // to this column, or to the next one that is shown
    void tell();
    int m_at = -1;
};

class FileDelegate : public QStyledItemDelegate
{
    Q_OBJECT
public:
    using QStyledItemDelegate::QStyledItemDelegate;
    const WindowPalette *pal = &WindowPalette::dark();
    bool extensions = true;
    ViewLayout layout = ViewLayout::of(Looks::Details);
    QString marked; // the text of the search. The names show where it is
    int markAge = 0; // in ms, from the first result
    std::function<const QPixmap *(const FileInfo &file)> thumbnail; // null: the icon
    static constexpr int MarkHold = 2000, MarkFade = 1500, MarkStep = 60;
    QString display(const QModelIndex &index) const;
    void paint(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const override; // a cell of the Details view
    void paintItem(QPainter *p, const QRect &item, const QModelIndex &i) const; // a file in the other views
    int itemHeight(const QModelIndex &i, const QFont &font) const; // a long name has more lines
    int fitWidth(const QModelIndex &i, const QFontMetrics &fm) const; // of the column, for this cell
    QSize sizeHint(const QStyleOptionViewItem &, const QModelIndex &) const override { return {100, 21}; }
    QWidget *createEditor(QWidget *parent, const QStyleOptionViewItem &o, const QModelIndex &i) const override;
    void setEditorData(QWidget *editor, const QModelIndex &i) const override;
    void setModelData(QWidget *editor, QAbstractItemModel *, const QModelIndex &i) const override;
    void updateEditorGeometry(QWidget *editor, const QStyleOptionViewItem &o, const QModelIndex &) const override;
    bool helpEvent(QHelpEvent *e, QAbstractItemView *v, const QStyleOptionViewItem &o, const QModelIndex &i) override;

Q_SIGNALS:
    void renamed(const QModelIndex &index, const QString &name) const;

private:
    using Marks = QList<std::pair<int, int>>;
    void paintName(QPainter *p, const QRect &r, const QString &text, const Marks &marks, int before, int after, int height) const;
    void paintPicture(QPainter *p, const QRect &r, const QModelIndex &i) const;
    void paintContent(QPainter *p, const QRect &item, const QModelIndex &i) const;
    struct Line { QString text; int from; }; // from: the place in the name
    static QList<Line> split(const QString &name, const QFont &font, int width, bool *all = nullptr); // two at most
    QList<Line> nameLines(const QModelIndex &i, const QFont &font, int itemWidth, bool *all = nullptr) const;
};

class FileList : public QTreeView
{
    Q_OBJECT
public:
    explicit FileList(QWidget *parent);
    void setPalette10(const WindowPalette &p);
    FileDelegate *names() const { return m_delegate; }
    QString message() const { return m_message; }
    void setMessage(const QString &m) { m_message = m; setAccessibleDescription(m); viewport()->update(); } // shown when there are no rows
    QRect rowRect(const QModelIndex &index) const; // the highlight

    // The columns of the Details view. The other views keep them.
    const ColumnList &columns() const { return m_columns; }
    void setColumns(const ColumnList &columns);
    void fitColumn(int column);
    void fitAllColumns();
    void chooseColumns(int current = 0); // opens the dialog
    void fillHeaderMenu(QMenu *menu, int column);
    void setLook(Look look);
    Look look() const { return layout().look; }
    const ViewLayout &layout() const { return m_delegate->layout; }
    void setExtensions(bool on);
    // The small pictures of the files. The list asks for the ones that the user
    // sees, and keeps the last ones. In the views with small icons there are none.
    static constexpr int SmallestThumbnail = 32;
    void setThumbnails(bool on);
    void addThumbnail(const QUrl &file, const QImage &picture);
    void endThumbnails(); // the files without an answer have none
    bool hasThumbnail(const QUrl &file) const;
    // A file that stays at its place in the window, while others change.
    QModelIndex firstVisible() const;
    void scrollSoThat(const QModelIndex &i, QPoint isAt);
    bool isOnFile(QPoint p) const;
    bool isEditing() const { return state() == EditingState; }
    // The headers of the sections. A chosen one has all its files selected, and
    // the keys work on it. -1: none.
    int sectionAt(QPoint p) const;
    QRect sectionRect(int section) const;
    int chosenSection() const;
    void chooseSection(int section);
    bool isOpen(int section) const;
    void setOpen(int section, bool open);
    void selectNothing(); // and no current row
    void invertSelection();
    void selectAll() override; // not the files in a closed section, because the user cannot see them
    QRect selectionBox() const; // in the viewport. Empty: the user draws none

    void setModel(QAbstractItemModel *model) override;
    QRect visualRect(const QModelIndex &index) const override;
    QModelIndex indexAt(const QPoint &p) const override;
    void scrollTo(const QModelIndex &index, ScrollHint hint = EnsureVisible) override;
    void setMarked(const QString &text); // a new search: its results are bright for a short time
    void setDropRow(const QModelIndex &i) { m_drop = i; viewport()->update(); }
    QModelIndex dropRow() const { return m_drop; }
    int hotRow() const { return m_hot.row(); } // below the pointer. -1: none

Q_SIGNALS:
    void thumbnailsWanted(const QList<FileInfo> &files, int pixels); // in place of all that it wanted before
    void editNext(int step); // Tab in the editor: 1, and Shift+Tab: -1. The editor gave its name before
    void dragWanted(bool rightButton); // of the selected files
    void columnsChanged(); // by the user
    void sorted();         // by the user, with a click
    void zoomed(int steps); // Ctrl and the wheel. More than 0: larger. The answer is setLook()

protected:
    void closeEditor(QWidget *editor, QAbstractItemDelegate::EndEditHint hint) override;
    void paintEvent(QPaintEvent *e) override;
    void drawRow(QPainter *p, const QStyleOptionViewItem &o, const QModelIndex &i) const override;
    void mouseMoveEvent(QMouseEvent *e) override;
    void mousePressEvent(QMouseEvent *e) override;
    void mouseReleaseEvent(QMouseEvent *e) override;
    void mouseDoubleClickEvent(QMouseEvent *e) override;
    QModelIndex moveCursor(CursorAction action, Qt::KeyboardModifiers modifiers) override;
    void setSelection(const QRect &rect, QItemSelectionModel::SelectionFlags command) override;
    QRegion visualRegionForSelection(const QItemSelection &selection) const override;
    void updateGeometries() override;
    int horizontalOffset() const override;
    void wheelEvent(QWheelEvent *e) override;
    void changeEvent(QEvent *e) override;
    void scrollContentsBy(int dx, int dy) override;
    void keyPressEvent(QKeyEvent *e) override;
    bool viewportEvent(QEvent *e) override;
    void focusInEvent(QFocusEvent *e) override;
    void timerEvent(QTimerEvent *e) override;
    void selectionChanged(const QItemSelection &on, const QItemSelection &off) override;
    void rowsInserted(const QModelIndex &parent, int first, int last) override;

private:
    const WindowPalette *m_pal = &WindowPalette::dark();
    struct Thumbnail { QPixmap picture; QDateTime modified; quint64 size; int pixels; }; // no picture: the file has none
    const Thumbnail *thumbnailOf(const FileInfo &file) const; // null: nobody asked yet, or the file is different now
    void wantThumbnails();
    void forgetWanted();
    int thumbnailPixels() const;
    bool m_thumbnails = false;
    QCache<QUrl, Thumbnail> m_pictures{64 * 1024}; // in KB
    QHash<QUrl, FileInfo> m_wanted;
    QBasicTimer m_wantTimer;
    FileHeader *m_header;
    FileDelegate *m_delegate;
    void applyColumns();
    bool isTable() const { return look().view == View::Details; }
    const QList<FileTable::Part> &sections() const;
    bool isPlain() const { return isTable() && sections().isEmpty(); } // QTreeView knows the places. Else Cells does
    void paintSection(QPainter *p, int section) const;
    void paintCells(QPainter *p, const QModelIndex &i, int y) const;
    bool keyInSections(QKeyEvent *e);
    int moveInSections(CursorAction action) const;
    QItemSelection visible(int first, int last) const; // these files, without the closed sections
    mutable std::optional<QList<FileTable::Part>> m_sections;
    QSet<QString> m_closed; // the ids
    QString m_chosen;
    bool m_choosing = false;
    int m_hotSection = -1;
    Cells cells() const;
    void forgetPlaces();
    int widthOfNames(int first, int end) const;
    bool isOnName(QPoint p) const;
    void paintItems(const QRect &part);
    void paintBack(QPainter *p, const QModelIndex &i) const;
    bool isBright(const QModelIndex &i) const; // selected, or the target of a drop
    // The selection box. A drag from a name is for the file, and all others draw
    // a box. m_from counts from the top of the list.
    enum class Press { None, Name, Box, Dragged };
    void moveBox();
    Press m_press = Press::None;
    Qt::MouseButton m_button = Qt::NoButton; // of this press
    QPoint m_downAt;
    QItemSelection m_pressed; // the selection at the press, if the file was in it
    bool m_boxOn = false;
    QPoint m_from, m_pointer;
    QItemSelection m_before; // with Ctrl or Shift: what was selected
    Qt::KeyboardModifiers m_boxKeys;
    QList<std::pair<int, int>> m_boxRows; // the files that it touches
    QBasicTimer m_boxTimer;  // scrolls at the edges
    mutable std::optional<Cells> m_cells; // the places, until something changes them
    mutable QSize m_cellsFor;
    mutable QList<int> m_nameWidths; // of all files, for the views that need them
    int m_wheel = 0;
    bool m_zooming = false;
    QPoint m_zoomAt;                 // the pointer
    QPersistentModelIndex m_zoomFile; // what was there at the first notch
    void changeColumns(const ColumnList &columns);
    void readHeader();
    ColumnList m_columns;
    bool m_applying = false;
    QBasicTimer m_fade;
    QElapsedTimer m_age;
    bool m_new = false; // no result came yet
    QPersistentModelIndex m_drop;
    void findHot();
    std::optional<QPoint> m_hotAt; // the pointer, if a row can light below it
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
