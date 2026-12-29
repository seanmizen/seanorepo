// The window: the title bar, the address row, the navigation pane, the status
// bar, and a list of folder views.
//
// How to add tabs: put a QTabBar above the stack, and connect it to addView,
// setCurrentView and closeView. The commands and the panes always use view(),
// so they need no change.
#pragma once
#include "commands.h"
#include "palette.h"
#include <QUrl>
#include <QWidget>

class AddressRow;
class FolderView;
class KFileItemActions;
class KWindowShadow;
class NavPane;
class QMenu;
class QSplitter;
class QStackedWidget;
class StatusBar;
class TitleBar;

class MainWindow : public QWidget
{
    Q_OBJECT
public:
    enum class Theme { System, Light, Dark };
    explicit MainWindow(Theme theme = Theme::System);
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
    QString statusText() const;
    void fillMenu(QMenu *menu, KFileItemActions *actions, bool onFile, bool more);

protected:
    bool eventFilter(QObject *o, QEvent *e) override;
    void changeEvent(QEvent *e) override;
    void showEvent(QShowEvent *e) override;
    void closeEvent(QCloseEvent *e) override;
    void paintEvent(QPaintEvent *) override;

private:
    void addCommands();
    void syncView(); // the current view, or its location, is different
    void applyTheme();
    void applyShadow();
    void openWindow(const QUrl &url);
    void sortBy(int column, Qt::SortOrder order);
    void showMenu(QPoint global, bool onFile);
    void showError(const QString &message);
    Qt::Edges edgesAt(QPoint p) const;

    Theme m_theme;
    Commands *m_commands;
    QList<FolderView *> m_views;
    int m_current = -1;
    TitleBar *m_title;
    AddressRow *m_row;
    NavPane *m_nav;
    QSplitter *m_split;
    QStackedWidget *m_stack;
    StatusBar *m_status;
    KWindowShadow *m_shadow = nullptr;
    bool m_edgeCursor = false;
};
