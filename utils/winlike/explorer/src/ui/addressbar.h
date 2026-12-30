// The Windows 10 Explorer address bar.
//
// It has two states. In the folder state each folder in the path is a button,
// and the chevron after a folder lists its subfolders. In the text state the
// bar is one line of text, which holds the full path.
//
// The bar does not change folder by itself. It emits navigate(), and the owner
// calls setUrl() when the new folder is open.
#pragma once
#include "drop.h"
#include "files.h"
#include "palette.h"
#include <QBasicTimer>
#include <QElapsedTimer>
#include <QPointer>
#include <QStringListModel>
#include <QWidget>

class CrumbMenu;
class HistoryList;
class PartButton;
class QCompleter;
class QLineEdit;

class AddressBar : public QWidget
{
    Q_OBJECT
public:
    static constexpr int Height = 22;

    explicit AddressBar(Files *files, QWidget *parent = nullptr);
    ~AddressBar() override;

    void setUrl(const QUrl &url);
    void placesChanged(); // the same folder can have other crumbs now
    void setSearching(bool on); // one step, "Search Results in Alpha"
    QUrl url() const { return m_url; }
    void setPalette10(const Palette &p);

    bool isEditing() const;
    void edit();        // Ctrl+L, Alt+D: text state, all text selected
    // The text state with the history list. F4: the cursor is at the end. The
    // arrow: all the text is selected. If the list is open, it closes.
    void openHistory(bool select = false);
    bool isChanged() const { return isEditing() && m_changed; } // Refresh is Go
    void cancelEdit();
    void setBusy(bool on); // Refresh becomes Stop, and then a bar moves
    bool isBusy() const { return m_busy; }
    static constexpr int BusyDelay = 300, BusyStep = 33, BusyRound = 1800; // ms
    bool showsBusy() const; // not at once: a fast search shows no bar
    bool isMoving() const { return m_busyTimer.isActive(); }
    QRect busyRect(qint64 ms) const; // the coloured part, at this time
    QRect refreshRect() const;
    QRect historyRect() const;
    QRect iconRect() const; // the user can drag it

    // For the tests and for accessibility.
    const QList<Crumb> &crumbs() const { return m_crumbs; }
    QRect nameRect(int i) const;    // empty if the folder does not fit
    QRect chevronRect(int i) const; // empty if there is no chevron
    QRect rootRect() const;         // the first chevron, or the overflow button
    QString shownName(int i) const; // with "..." if it does not fit
    int firstVisible() const { return m_first; }
    CrumbMenu *menu() const { return m_menu; }
    HistoryList *historyList() const { return m_list; }
    QLineEdit *lineEdit() const { return m_edit; }
    QStringList suggestions() const { return m_suggestions.stringList(); }

    QSize sizeHint() const override { return {600, Height}; }
    QSize minimumSizeHint() const override { return {120, Height}; }

Q_SIGNALS:
    void filesDropped(const DraggedFiles &files, const QUrl &folder, DropAction action, QPoint global); // on the name of a folder
    void navigate(const QUrl &url);
    void refresh();
    void stop();
    void invalidText(const QString &text);

protected:
    void paintEvent(QPaintEvent *) override;
    void resizeEvent(QResizeEvent *) override;
    void mouseMoveEvent(QMouseEvent *) override;
    void mousePressEvent(QMouseEvent *) override;
    void mouseReleaseEvent(QMouseEvent *) override;
    void contextMenuEvent(QContextMenuEvent *) override;
    void dragEnterEvent(QDragEnterEvent *e) override;
    void dragMoveEvent(QDragMoveEvent *e) override;
    void dragLeaveEvent(QDragLeaveEvent *e) override;
    void dropEvent(QDropEvent *e) override;
    void leaveEvent(QEvent *) override;
    void changeEvent(QEvent *) override;
    void timerEvent(QTimerEvent *) override;
    void showEvent(QShowEvent *) override;
    void hideEvent(QHideEvent *) override;
    bool eventFilter(QObject *, QEvent *) override;

private:
    enum Part { None, Icon, Root, Name, Chevron, Blank, History, Refresh };
    struct Hit {
        Part part = None;
        int i = -1;
        bool operator==(const Hit &) const = default;
    };
    Hit hitTest(QPoint p) const;
    void layoutCrumbs();
    void openMenu(Hit h);
    void list(const QUrl &folder, const QUrl &current);
    void checkSubfolders();
    void accept(const QString &text);
    void suggest(const QString &text);
    void showPlace(const Crumb &place); // in the text state: its text and its icon
    // A screen reader gets each part as a button. The keys have F4, F5 and Ctrl+L.
    void press(Hit h);
    void tellParts();
    QList<std::pair<Hit, PartButton *>> m_parts;
    void moveBusy(); // the timer runs only while the bar is visible
    bool m_busy = false, m_searching = false;
    QBasicTimer m_busyTimer;
    QElapsedTimer m_busySince;
    QPoint m_downAt;

    Files *m_files;
    QUrl m_url;
    QList<Crumb> m_crumbs;
    QList<QRect> m_names, m_chevrons;
    int m_first = 0;
    bool m_lastHasSubfolders = false;
    Hit m_hot, m_down, m_open;
    Palette m_pal = Palette::dark();
    QStringListModel m_suggestions; // before m_completer, which uses it
    CrumbMenu *m_menu;
    QLineEdit *m_edit;
    QCompleter *m_completer;
    Suggestions *m_folders;
    HistoryList *m_list;
    QList<Crumb> m_history; // the text of each place, and the place
    QUrl m_shown; // the text state has its icon
    bool m_changed = false; // the text is not the open place
    QPointer<Task> m_listTask, m_checkTask;
};
