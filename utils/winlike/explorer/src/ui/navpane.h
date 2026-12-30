// The navigation pane: Quick access, This PC and Network, as a tree. The user
// can drag Quick access and the folders in it, and drop a place on a folder (a
// link) or in Quick access (a pin).
#pragma once
#include "drop.h"
#include "files.h"
#include "palette.h"
#include <QTimer>
#include <QAbstractScrollArea>
#include <QUrl>
#include <memory>
#include <vector>
class QDropEvent;
class QMenu;

struct NavNode {
    QString name;
    QUrl url;
    NavNode *parent = nullptr;
    int depth = 0;
    bool expanded = false, loaded = false, leaf = false;
    std::vector<std::unique_ptr<NavNode>> children;
};

class NavPane : public QAbstractScrollArea
{
    Q_OBJECT
public:
    NavPane(Files *files, QWidget *parent);
    ~NavPane() override;
    // One place can have two rows: in Quick access, and in This PC. The current
    // row is the one that the user clicked.
    void setCurrent(const QUrl &url); // the folder that is open now
    void stay(); // the folder of a click did not open, so the row before it is current again
    void setPinned(const QList<QUrl> &urls);
    void setShowsBin(bool on); // Windows hides it here by default
    bool showsBin() const;
    QList<QUrl> pinned() const;
    static QList<QUrl> withPin(QList<QUrl> pins, const QUrl &url, int at = -1); // moves it if it is there. -1: the end
    void setPalette10(const WindowPalette &p);
    void fillMenu(QMenu *menu, int row);
    // For the tests.
    QStringList shownNames() const;
    QRect rowRect(int i) const;
    QRect arrowRect(int i) const;
    int currentRow() const;
    // Not measured. Microsoft gives no number. Firefox takes this one as the usual
    // time of Windows, and the trees of other makers do too.
    static constexpr int OpenDelay = 1000; // ms
    void expandToCurrent(); // opens the rows above the open folder, and goes to it
    // For the screen reader.
    int rowCount() const { return int(m_rows.size()); }
    const NavNode *nodeAt(int row) const { return row >= 0 && row < m_rows.size() ? m_rows[row].node : nullptr; }
    int rowOf(const NavNode *n) const; // -1: it has none now
    int rowAt(QPoint p) const;
    int focusRow() const { return m_rows.isEmpty() ? -1 : qMax(0, currentRow()); } // the open folder can have no row
    void openRow(int row) { go(row); }
    void toggleRow(int row) { toggle(m_rows[row].node); }
    int insertLine() const { return m_insertY; } // -1: none

Q_SIGNALS:
    void navigate(const QUrl &url);
    void openInNewWindow(const QUrl &url);
    void emptyPartMenuWanted(QPoint global);
    void pinsChanged(const QList<QUrl> &urls); // by the user
    void linksWanted(const QList<QUrl> &places, const QUrl &folder);
    void filesDropped(const DraggedFiles &files, const QUrl &folder, DropAction action, QPoint global);

protected:
    void paintEvent(QPaintEvent *) override;
    void resizeEvent(QResizeEvent *) override;
    void mouseMoveEvent(QMouseEvent *e) override;
    void mousePressEvent(QMouseEvent *e) override;
    void mouseReleaseEvent(QMouseEvent *e) override;
    void mouseDoubleClickEvent(QMouseEvent *e) override;
    void contextMenuEvent(QContextMenuEvent *e) override;
    void keyPressEvent(QKeyEvent *e) override;
    void focusInEvent(QFocusEvent *) override;
    void focusOutEvent(QFocusEvent *) override { viewport()->update(); }
    void dragEnterEvent(QDragEnterEvent *e) override;
    void dragMoveEvent(QDragMoveEvent *e) override;
    void dragLeaveEvent(QDragLeaveEvent *e) override;
    void dropEvent(QDropEvent *e) override;
    bool viewportEvent(QEvent *e) override;

private:
    struct Row { NavNode *node; int y; };
    struct Drop { // what a drop does at a point
        int pinAt = -1;   // a pin before this one
        int insertY = -1; // the line that shows it
        int row = -1;     // the highlight
        QUrl folder;      // a link in this folder, or the files
    };
    void setChildren(NavNode *parent, const QList<Crumb> &places);
    void showPlaces();
    NavNode *addChild(NavNode *parent, const QString &name, const QUrl &url);
    void toggle(NavNode *n);
    void load(NavNode *n);
    void layoutRows();
    void go(int row);
    void endDrop();
    void openSoon(QPoint p);
    Drop dropAt(QPoint p, bool canPin) const;
    void filesOver(QDropEvent *e, const DraggedFiles &files);
    bool isPin(const NavNode *n) const { return n->parent == m_quick; }
    void reach();
    void showRow(int row);
    Files *m_files;
    NavNode m_root;
    NavNode *m_quick, *m_pc;
    // The row that the user chose is the current row at once, before its folder is
    // open. Without one, the current row is the first with the URL of the folder.
    NavNode *m_chosen = nullptr;
    NavNode *m_arrived = nullptr; // m_chosen when the last folder opened
    QList<Row> m_rows;
    int m_hot = -1, m_down = -1, m_dropRow = -1, m_insertY = -1;
    QPoint m_downAt;
    bool m_inside = false;
    QTimer m_openTimer; // a drag opens the closed folder that it stays on
    NavNode *m_waiting = nullptr;
    QUrl m_current;
    QUrl m_reach; // expandToCurrent() is on its way to this folder
    const WindowPalette *m_pal = &WindowPalette::dark();
};
