// One open folder: its location, its history, its files and its selection.
//
// This class knows nothing about the window. The window holds a list of folder
// views and shows one of them. A tab, when we add tabs, is one FolderView.
#pragma once
#include <array>
#include "drop.h"
#include "filelist.h"
#include "files.h"
#include "palette.h"
#include <functional>
#include <QSet>
#include <QPersistentModelIndex>
#include <QPointer>
#include <QWidget>

class FileList;
class FileTable;
class QSplitter;
class QTimer;
class QTreeView;
class Search;
class TextPane;
class QModelIndex;
class QStackedWidget;

class FolderView : public QWidget
{
    Q_OBJECT
public:
    explicit FolderView(Files *files, QWidget *parent = nullptr);
    ~FolderView() override;

    // Each kind of place has its own list, with its own view, columns and order.
    enum class Kind { Folder, Results, ThisPc, QuickAccess, Bin };
    static constexpr std::array Kinds{Kind::Folder, Kind::Results, Kind::ThisPc, Kind::QuickAccess, Kind::Bin};
    Kind kind() const;
    FileList *list(Kind kind) const { return m_lists[size_t(kind)]; }
    Look look() const { return look(kind()); }
    Look look(Kind kind) const { return list(kind)->look(); }
    void setLook(Kind kind, Look look) { list(kind)->setLook(look); }

    QUrl url() const { return m_url; }
    QString title() const;
    // While a search is open it is one more step, so Back closes it.
    QList<QUrl> steps() const;
    int stepIndex() const { return isSearch() ? m_at + 1 : m_at; }
    bool canGoUp() const;
    void setPinned(const QList<QUrl> &urls); // the contents of Quick access

    void open(const QUrl &url); // checks the folder, then adds a history step
    void goToStep(int index);
    void up();
    void reload();

    // The search in this folder. Each view has its own.
    void setSearch(const QString &text); // starts soon, when the user stops typing. Empty: closes it
    void searchNow();
    void stopSearch(); // keeps what it found
    bool isSearch() const { return !m_searchText.isEmpty(); }
    bool isSearching() const;
    QString searchText() const { return m_searchText; }
    void openFileLocation();
    TextPane *textPane() const { return m_text; }
    int textPaneHeight() const { return m_textHeight; }
    void setTextPaneHeight(int h);

    QList<QWidgetList> parts() const; // for F6, and in each part the places for Tab
    int count() const;
    QList<FileInfo> selectedItems() const;
    void selectAll();
    void selectNone();
    void invertSelection();
    void selectName(const QString &name); // now, or when the file appears
    // Selects the files that this work makes in the folder, if the user is still
    // there, and did not select others in the meantime.
    void selectResult(Task *work, const QUrl &folder);

    // File actions. The system does the work, shows the progress and allows Undo.
    void openSelected();
    void rename();
    void newFile(const FileInfo &from); // one of Files::templates()
    void newFolder();
    void copy(bool cut);
    void paste();
    void remove(bool permanently);
    void properties();
    void eject();
    void restore(); // the selected files, or all files if there are none
    void emptyBin();

    bool showsHidden() const;
    void setShowsHidden(bool on);
    bool showsExtensions() const { return m_extensions; }
    void setShowsExtensions(bool on);
    void setThumbnails(bool on, bool network);
    void setPalette10(const WindowPalette &p);
    FileList *resultsList() const { return m_found; }
    FileList *list() const { return list(kind()); }

Q_SIGNALS:
    void locationChanged();
    void stayed(); // the place that open() asked for did not open
    void selectionChanged();
    void countChanged();
    void searchStateChanged();
    void textPaneResized(int height);
    void failed(const QString &message);
    void menuRequested(QPoint global, bool onFile);
    void linksWanted(const QList<QUrl> &places, const QUrl &folder);
    void filesDropped(const DraggedFiles &files, const QUrl &folder, DropAction action, QPoint global);

protected:
    bool eventFilter(QObject *o, QEvent *e) override;

private:
    void setUpList(FileList *list);
    void showPlaces();
    bool dragEvent(FileList *list, QEvent *e);
    void menuFromKeys(QTreeView *list);
    void removeResults(const QList<QUrl> &urls);
    void showSearchState();
    void rememberSearch();
    void arriveAt(const QUrl &url, const QString &select);
    void show(const QUrl &url);
    void activate(const QModelIndex &index);
    void openItem(const FileInfo &file);
    void openFile(const FileInfo &file);
    FileTable *shown() const { return m_tables[size_t(kind())]; }
    Files *m_files;
    QPointer<Watch> m_watch; // null in This PC and in Network
    QPointer<Task> m_look;
    bool m_farThumbnails = false; // of files on the network too
    QUrl m_url;
    QList<QUrl> m_pins;
    QList<QUrl> m_steps;
    QStringList m_stepSearch; // the search that was open in each step
    int m_at = -1;
    bool m_extensions = true;
    QString m_pendingName;
    bool m_pendingEdit = false;
    void selectMade();
    QSet<QString> m_made; // the names from selectResult() that are not there yet
    bool m_firstMade = false, m_selecting = false;
    int m_choices = 0; // of the user
    void edit(int row);
    void makeNew(const QString &name, const std::function<Task *(const QString &)> &make);
    void renameAll(const QString &typed);
    void editBeside(int step);
    QList<FileInfo> m_renaming; // the chosen files, when the editor is for more than one. The first has the editor
    bool m_renamingAll = false; // the names change now
    int m_editStep = 0; // Tab came during that time
    FileTable *m_table;
    QPersistentModelIndex m_top; // while files arrive
    QPoint m_topAt;
    QStackedWidget *m_stack;
    FileList *m_list;
    std::array<FileTable *, Kinds.size()> m_tables;
    std::array<FileList *, Kinds.size()> m_lists;
    void showList(); // of this kind
    QSplitter *m_split;
    QTimer *m_delay;
    Search *m_search;
    FileTable *m_names;
    FileList *m_found;
    TextPane *m_text;
    bool m_textActive = false; // the user works in the text pane
    int m_textHeight = 200;
    QString m_searchText;
};
