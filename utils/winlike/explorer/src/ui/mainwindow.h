// The window: the title bar, the address row, the navigation pane, the status
// bar, and a list of folder views.
//
// How to add tabs: put a QTabBar above the stack, and connect it to addView,
// setCurrentView and closeView. The commands and the panes always use view(),
// so they need no change.
#pragma once
#include "drop.h"
#include "commands.h"
#include "palette.h"
#include <QUrl>
#include <QWidget>

class AddressRow;
class FolderView;
class Files;
class NavPane;
class QMenu;
class QSplitter;
class QStackedWidget;
class StatusBar;
struct Look;
class TitleBar;

class MainWindow : public QWidget
{
    Q_OBJECT
public:
    enum class Theme { System, Light, Dark };
    explicit MainWindow(Files *files, Theme theme = Theme::System);
    ~MainWindow() override;

    int addView(const QUrl &url); // and shows it
    void setCurrentView(int index);
    void closeView(int index);
    int viewCount() const { return int(m_views.size()); }
    FolderView *view() const { return m_views.value(m_current); }

    Commands *commands() const { return m_commands; }
    AddressRow *addressRow() const { return m_row; }
    TitleBar *titleBar() const { return m_title; }
    NavPane *navPane() const { return m_nav; }
    void fillNavMenu(QMenu *menu); // of the empty part of the navigation pane
    QString statusText() const;
    void fillMenu(QMenu *menu, bool onFile, bool more);
    QRect detailsButton() const; // in the status bar, for the tests
    StatusBar *statusBar() const { return m_status; }
    QList<QUrl> pinned() const { return m_pins; }

protected:
    bool eventFilter(QObject *o, QEvent *e) override;
    bool focusNextPrevChild(bool next) override; // Tab
    void changeEvent(QEvent *e) override;
    void showEvent(QShowEvent *e) override;
    void closeEvent(QCloseEvent *e) override;
    void paintEvent(QPaintEvent *) override;

private:
    void addCommands();
    void addFocusKeys();
    void moveFocus(bool next, bool part); // to the next place, or to the next part of the window
    void syncView(); // the current view, or its location, is different
    void applyTheme();
    void openWindow(const QUrl &url);
    void dropFiles(const DraggedFiles &files, const QUrl &folder, DropAction action, QPoint global);
    void transfer(const QList<QUrl> &files, const QUrl &folder, DropAction action);
    void makeLinks(const QList<QUrl> &places, const QUrl &folder);
    void askShortcut();
    void fillNew(QMenu *menu);
    // Quick access is one list for all windows. These two change it for all.
    void changePins(const QList<QUrl> &urls);
    void setPins(const QList<QUrl> &urls);
    void changeToolbar(const QStringList &ids); // of all windows
    void showOptions();
    void chooseLook(Look look);
    bool digitKey(QObject *o, QKeyEvent *e);
    void saveSort();
    void sortBy(int column, Qt::SortOrder order);
    void showMenu(QPoint global, bool onFile);
    void showError(const QString &message);
    Qt::Edges edgesAt(QPoint p) const;

    Files *m_files;
    Theme m_theme;
    Commands *m_commands;
    QList<FolderView *> m_views;
    int m_current = -1;
    QList<QUrl> m_pins;
    TitleBar *m_title;
    AddressRow *m_row;
    NavPane *m_nav;
    const struct WindowPalette *m_pal = nullptr;
    QSplitter *m_split;
    QStackedWidget *m_stack;
    StatusBar *m_status;
    bool m_shadow = false;
    bool m_edgeCursor = false;
};
