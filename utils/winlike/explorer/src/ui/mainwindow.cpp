#include "mainwindow.h"
#include "addressbar.h"
#include "addressrow.h"
#include "conflictdialog.h"
#include "filelist.h"
#include "filetable.h"
#include "folderview.h"
#include "glyphs.h"
#include "navpane.h"
#include "options.h"
#include "results.h"
#include "statusbar.h"
#include "titlebar.h"
#include <QApplication>
#include <QClipboard>
#include <QLineEdit>
#include <QInputDialog>
#include <QMenu>
#include <functional>
#include <QMessageBox>
#include <QMouseEvent>
#include <QPainter>
#include <QSettings>
#include <QActionGroup>
#include <QKeyEvent>
#include <QShortcut>
#include <QSplitter>
#include <QStackedWidget>
#include <QStyleHints>
#include <QVBoxLayout>
#include <QWindow>

static const QString PinsKey = QStringLiteral("pinned"), SortKey = QStringLiteral("sort"), TitleBarKey = QStringLiteral("titleBar");
// What we remember for each kind of place.
using Kind = FolderView::Kind;
struct KindKeys { QString look, columns; Columns::Set set; };
static KindKeys keysOf(Kind kind)
{
    switch (kind) {
    case Kind::Results: return {QStringLiteral("resultsView"), QStringLiteral("resultsColumns"), Columns::Set::Results};
    case Kind::ThisPc: return {QStringLiteral("thisPcView"), QStringLiteral("thisPcColumns"), Columns::Set::ThisPc};
    case Kind::QuickAccess: return {QStringLiteral("quickAccessView"), QStringLiteral("quickAccessColumns"), Columns::Set::Folder};
    case Kind::Bin: return {QStringLiteral("binView"), QStringLiteral("binColumns"), Columns::Set::Bin};
    case Kind::Folder: break;
    }
    return {QStringLiteral("view"), QStringLiteral("columns"), Columns::Set::Folder};
}
static QSettings settings() { return QSettings(QStringLiteral("sexplorer"), QStringLiteral("sexplorer")); }

static const QString ThumbnailsKey = QStringLiteral("thumbnails"), FarThumbnailsKey = QStringLiteral("networkThumbnails");
MainWindow::MainWindow(Files *files, Theme theme)
    : m_files(files)
    , m_theme(theme)
    , m_commands(new Commands(this))
    , m_title(new TitleBar(m_commands, this))
    , m_row(new AddressRow(files, this))
    , m_nav(new NavPane(files, this))
    , m_split(new QSplitter(this))
    , m_stack(new QStackedWidget)
    , m_status(new StatusBar(this))
{
    // The same for each window, because the question knows its own window.
    files->onConflict = [](const NameConflict &c, QWidget *window, std::function<void(ConflictAnswer)> answer) { (new ConflictDialog(c, window, std::move(answer)))->open(); };
    setWindowFlag(Qt::FramelessWindowHint);
    setAttribute(Qt::WA_TranslucentBackground); // for the border only. The parts inside fill all their pixels
    setMinimumSize(500, 260);
    addCommands();
    addFocusKeys();

    auto *box = new QVBoxLayout(this);
    box->setContentsMargins(1, 1, 1, 1);
    box->setSpacing(0);
    box->addWidget(m_title);
    box->addWidget(m_row);
    box->addWidget(m_split, 1);
    box->addWidget(m_status);
    m_split->addWidget(m_nav);
    m_split->addWidget(m_stack);
    m_split->setHandleWidth(1);
    usePlainStyle(m_split);
    m_split->setChildrenCollapsible(false);
    m_split->handle(1)->setCursor(Qt::SizeHorCursor); // as on the edge of the window. Qt gives the one for columns
    m_split->setStretchFactor(1, 1);

    QSettings s = settings();
    resize(s.value(QStringLiteral("size"), QSize(1086, 633)).toSize());
    const int nav = s.value(QStringLiteral("navWidth"), 224).toInt();
    m_split->setSizes({nav, width() - nav});
    m_title->setButtons(s.value(TitleBarKey, TitleBar::standardButtons()).toStringList());
    connect(m_title, &TitleBar::buttonsChanged, this, &MainWindow::changeToolbar);
    connect(m_title, &TitleBar::moreCommandsWanted, this, &MainWindow::showOptions);
    setPins(s.contains(PinsKey) ? QUrl::fromStringList(s.value(PinsKey).toStringList()) : files->defaultPins());

    connect(m_nav, &NavPane::navigate, this, [this](const QUrl &u) { view()->open(u); });
    connect(m_nav, &NavPane::openInNewWindow, this, &MainWindow::openWindow);
    connect(m_nav, &NavPane::pinsChanged, this, &MainWindow::changePins);
    m_nav->setShowsBin(s.value(QStringLiteral("navBin"), false).toBool());
    connect(m_nav, &NavPane::emptyPartMenuWanted, this, [this](QPoint global) {
        QMenu m(this);
        fillNavMenu(&m);
        m.exec(global);
    });
    connect(m_nav, &NavPane::linksWanted, this, &MainWindow::makeLinks);
    connect(m_nav, &NavPane::filesDropped, this, &MainWindow::dropFiles);
    connect(m_row->bar(), &AddressBar::filesDropped, this, &MainWindow::dropFiles);
    connect(m_status->details(), &QAbstractButton::clicked, this, [this] { m_commands->run(QStringLiteral("viewDetails")); });
    connect(m_status->largeIcons(), &QAbstractButton::clicked, this, [this] { m_commands->run(QStringLiteral("viewLargeIcons")); });
    connect(m_row, &AddressRow::navigate, this, [this](const QUrl &u) { view()->open(u); view()->setFocus(); });
    connect(m_row, &AddressRow::step, this, [this](int i) { view()->goToStep(i); });
    connect(m_row, &AddressRow::up, this, [this] { view()->up(); });
    // To type or to delete never moves the focus. Only Esc and Enter can.
    connect(m_row, &AddressRow::searchChanged, this, [this](const QString &t) { view()->setSearch(t); });
    connect(m_row, &AddressRow::searchLeft, this, [this] { view()->setFocus(); });
    connect(m_row, &AddressRow::searchNow, this, [this] { view()->searchNow(); });
    connect(m_row->bar(), &AddressBar::stop, this, [this] { view()->stopSearch(); });
    connect(m_row->bar(), &AddressBar::refresh, this, [this] { view()->reload(); });
    connect(m_row->bar(), &AddressBar::invalidText, this,
            [this](const QString &t) { showError(QStringLiteral("Cannot find '%1'. Check the spelling and try again.").arg(t)); });
    connect(files, &Files::placesChanged, this, [this] {
        m_row->placesChanged();
        if (view())
            syncView(); // the title
    });
    connect(files, &Files::clipboardChanged, m_commands, &Commands::changed);
    connect(files, &Files::undoChanged, m_commands, &Commands::changed);
    connect(QApplication::styleHints(), &QStyleHints::colorSchemeChanged, this, &MainWindow::applyTheme);
    qApp->installEventFilter(this);
    applyTheme();
}
MainWindow::~MainWindow()
{
    qApp->removeEventFilter(this);
    for (FolderView *v : m_views)
        v->disconnect(this);
}

int MainWindow::addView(const QUrl &url)
{
    auto *v = new FolderView(m_files);
    m_views.append(v);
    m_stack->addWidget(v);
    auto ifCurrent = [this, v](auto fn) { return [this, v, fn] { if (view() == v) fn(); }; };
    connect(v, &FolderView::locationChanged, this, ifCurrent([this] { syncView(); }));
    connect(v, &FolderView::selectionChanged, this, ifCurrent([this] { Q_EMIT m_commands->changed(); }));
    connect(v, &FolderView::countChanged, this, ifCurrent([this] { Q_EMIT m_commands->changed(); }));
    connect(v, &FolderView::searchStateChanged, this, ifCurrent([this] {
        m_row->bar()->setBusy(view()->isSearching());
        Q_EMIT m_commands->changed();
    }));
    v->setTextPaneHeight(settings().value(QStringLiteral("textPaneHeight"), v->textPaneHeight()).toInt());
    v->textPane()->setFlat(settings().value(QStringLiteral("textFlat"), false).toBool());
    connect(v->textPane(), &TextPane::flatChanged, this, [](bool on) { settings().setValue(QStringLiteral("textFlat"), on); });
    connect(v, &FolderView::textPaneResized, this, [this, v](int h) {
        settings().setValue(QStringLiteral("textPaneHeight"), h);
        for (FolderView *other : m_views)
            if (other != v)
                other->setTextPaneHeight(h);
    });
    connect(v, &FolderView::failed, this, &MainWindow::showError);
    connect(v, &FolderView::stayed, m_nav, [this, v] {
        if (v == view())
            m_nav->stay();
    });
    connect(v, &FolderView::linksWanted, this, &MainWindow::makeLinks);
    connect(v, &FolderView::filesDropped, this, &MainWindow::dropFiles);
    v->setPinned(m_pins);
    const QStringList sort = settings().value(SortKey).toString().split(QLatin1Char(':'));
    for (Kind kind : FolderView::Kinds) {
        FileList *l = v->list(kind);
        const KindKeys keys = keysOf(kind);
        v->setLook(kind, Look::fromText(settings().value(keys.look).toString(), v->look(kind)));
        l->setColumns(Columns::fromText(settings().value(keys.columns).toStringList(), keys.set));
        connect(l, &FileList::columnsChanged, this, [this, l, kind, key = keys.columns] {
            settings().setValue(key, Columns::toText(l->columns()));
            for (FolderView *other : m_views)
                if (FileList *o = other->list(kind); o != l)
                    o->setColumns(l->columns());
        });
        connect(l, &FileList::sorted, this, &MainWindow::saveSort);
        connect(l, &FileList::zoomed, this, [this, l](int steps) { chooseLook(l->look().zoomed(steps)); });
    }
    if (const int c = Columns::fromId(sort.first()); c >= 0)
        v->list(Kind::Folder)->sortByColumn(c, sort.last() == QLatin1String("down") ? Qt::DescendingOrder : Qt::AscendingOrder);
    connect(v, &FolderView::menuRequested, this, &MainWindow::showMenu);
    v->setShowsHidden(settings().value(QStringLiteral("hidden"), false).toBool());
    v->setShowsExtensions(settings().value(QStringLiteral("extensions"), true).toBool());
    v->setThumbnails(settings().value(ThumbnailsKey, true).toBool(), settings().value(FarThumbnailsKey, false).toBool());
    setCurrentView(viewCount() - 1);
    applyTheme();
    v->open(url);
    return m_current;
}
void MainWindow::setCurrentView(int index)
{
    if (index < 0 || index >= viewCount())
        return;
    m_current = index;
    m_stack->setCurrentWidget(view());
    view()->setFocus();
    syncView();
}
void MainWindow::closeView(int index)
{
    if (index < 0 || index >= viewCount())
        return;
    if (viewCount() == 1) {
        close();
        return;
    }
    FolderView *v = m_views.takeAt(index);
    m_stack->removeWidget(v);
    v->deleteLater();
    if (index < m_current || m_current >= viewCount())
        --m_current;
    setCurrentView(m_current);
}
void MainWindow::syncView()
{
    if (view()->url().isEmpty()) // a new view, before its folder arrives
        return;
    m_row->setState(view()->url(), view()->steps(), view()->stepIndex(), view()->isSearch());
    m_row->setSearch(view()->searchText());
    m_row->bar()->setBusy(view()->isSearching());
    m_nav->setCurrent(view()->url());
    m_title->setTitle(view()->title());
    setWindowTitle(view()->title());
    Q_EMIT m_commands->changed();
}

void MainWindow::addCommands()
{
    auto some = [this] { return view() && !view()->selectedItems().isEmpty(); };
    auto one = [this] { return view() && view()->selectedItems().size() == 1; };
    auto real = [this] { return view() && !view()->url().isEmpty() && !Location::isVirtual(view()->url()); };
    // This PC and Quick access show their items as a folder does, but the items stay.
    auto listed = [this] { return view() && !view()->url().isEmpty() && view()->url() != Location::network(); };
    auto free = [this, some] { return some() && !view()->selectedItems().first().place; };
    auto bin = [this] { return view() && view()->kind() == Kind::Bin; };
    auto there = [this, some] { return some() && !view()->selectedItems().first().target.isEmpty(); }; // not a disk that is not mounted
    auto has = [this, listed](int column) {
        const ColumnList all = listed() ? view()->list()->columns() : ColumnList();
        return std::any_of(all.begin(), all.end(), [column](const ColumnState &c) { return c.column == column; });
    };
    auto add = [this](const char *id, const char *text, QList<QKeySequence> keys, std::function<void()> run,
                      std::function<bool()> enabled = [] { return true; }, std::function<bool()> checked = {}, const char *group = "") {
        m_commands->add({QString::fromLatin1(id), QString::fromUtf8(text), keys, run, enabled, checked, QString::fromLatin1(group)});
        for (const QKeySequence &k : keys)
            connect(new QShortcut(k, this), &QShortcut::activated, this, [this, id = QString::fromLatin1(id)] { m_commands->run(id); });
    };
    add("back", "Back", {Qt::ALT | Qt::Key_Left, Qt::Key_Backspace}, [this] { view()->goToStep(view()->stepIndex() - 1); },
        [this] { return view() && view()->stepIndex() > 0; });
    add("forward", "Forward", {Qt::ALT | Qt::Key_Right}, [this] { view()->goToStep(view()->stepIndex() + 1); },
        [this] { return view() && view()->stepIndex() + 1 < view()->steps().size(); });
    add("up", "Up", {Qt::ALT | Qt::Key_Up}, [this] { view()->up(); }, [this] { return view() && view()->canGoUp(); });
    add("refresh", "Refresh", {Qt::Key_F5, Qt::CTRL | Qt::Key_R, Qt::CTRL | Qt::Key_F5}, [this] { view()->reload(); }, listed);
    add("open", "Open", {}, [this] { view()->openSelected(); }, some);
    add("cut", "Cut", {Qt::CTRL | Qt::Key_X}, [this] { view()->copy(true); }, free);
    add("copy", "Copy", {Qt::CTRL | Qt::Key_C, Qt::CTRL | Qt::Key_Insert}, [this] { view()->copy(false); }, [there, bin] { return there() && !bin(); });
    add("copyPath", "Copy path", {Qt::CTRL | Qt::SHIFT | Qt::Key_C},
        [this] {
            QStringList out;
            for (const FileInfo &f : view()->selectedItems())
                out.append(m_files->toText(f.url));
            QApplication::clipboard()->setText(out.join(QLatin1Char('\n')));
        },
        some);
    add("paste", "Paste", {Qt::CTRL | Qt::Key_V, Qt::SHIFT | Qt::Key_Insert}, [this] { view()->paste(); }, [this, real] { return real() && !view()->isSearch() && m_files->clipboardHasFiles(); });
    add("undo", "Undo", {Qt::CTRL | Qt::Key_Z}, [this] { m_files->undo(); },
        [this] { return m_files->canUndo(); });
    add("delete", "Delete", {Qt::Key_Delete, Qt::CTRL | Qt::Key_D}, [this] { view()->remove(false); }, free);
    add("deletePermanently", "Permanently delete", {Qt::SHIFT | Qt::Key_Delete}, [this] { view()->remove(true); }, free);
    add("rename", "Rename", {Qt::Key_F2}, [this] { view()->rename(); }, [free, bin] { return free() && !bin(); });
    add("restore", "Restore", {}, [this] { view()->restore(); }, [bin, some] { return bin() && some(); });
    add("restoreAll", "Restore all items", {}, [this] { view()->selectNone(); view()->restore(); }, [this, bin] { return bin() && view()->count(); });
    add("emptyBin", "Empty Recycle Bin", {}, [this] { view()->emptyBin(); }, [this, bin] { return bin() && view()->count(); });
    add("navBin", "Show Recycle Bin", {},
        [this] {
            m_nav->setShowsBin(!m_nav->showsBin());
            settings().setValue(QStringLiteral("navBin"), m_nav->showsBin());
            m_nav->setCurrent(view()->url());
            Q_EMIT m_commands->changed();
        },
        [] { return true; }, [this] { return m_nav->showsBin(); });
    add("newFolder", "New folder", {Qt::CTRL | Qt::SHIFT | Qt::Key_N}, [this] { view()->newFolder(); }, [this, real] { return real() && !view()->isSearch(); });
    add("properties", "Properties", {Qt::ALT | Qt::Key_Return}, [this] { view()->properties(); }, [real, there] { return real() || there(); });
    add("eject", "Eject", {}, [this] { view()->eject(); }, [this, one] { return one() && view()->selectedItems().first().ejects; });
    add("selectAll", "Select all", {Qt::CTRL | Qt::Key_A}, [this] { view()->selectAll(); }, listed);
    add("selectNone", "Select none", {}, [this] { view()->selectNone(); }, some);
    add("invertSelection", "Invert selection", {}, [this] { view()->invertSelection(); }, listed);
    add("extensions", "File name extensions", {},
        [this] {
            const bool on = !view()->showsExtensions();
            settings().setValue(QStringLiteral("extensions"), on);
            for (FolderView *v : m_views)
                v->setShowsExtensions(on);
            Q_EMIT m_commands->changed();
        },
        [] { return true; }, [this] { return view()->showsExtensions(); });
    add("hidden", "Hidden items", {Qt::CTRL | Qt::Key_H},
        [this] {
            const bool on = !view()->showsHidden();
            settings().setValue(QStringLiteral("hidden"), on);
            for (FolderView *v : m_views)
                v->setShowsHidden(on);
            Q_EMIT m_commands->changed();
        },
        [] { return true; }, [this] { return view()->showsHidden(); });
    for (auto [id, text, column] : {std::tuple{"sortName", "Name", int(FileTable::Name)}, {"sortDate", "Date modified", int(FileTable::Modified)},
                                    {"sortType", "Type", int(FileTable::Type)}, {"sortSize", "Size", int(FileTable::Size)},
                                    {"sortTotal", "Total size", int(FileTable::TotalSize)}, {"sortFree", "Free space", int(FileTable::FreeSpace)},
                                    {"sortOriginal", "Original location", int(FileTable::Original)}, {"sortDeleted", "Date deleted", int(FileTable::Deleted)}})
        add(id, text, {}, [this, column = column] { sortBy(column, view()->list()->header()->sortIndicatorOrder()); }, [has, column = column] { return has(column); },
            [this, column = column] { return view()->list()->header()->sortIndicatorSection() == column; }, "Sort by");
    for (auto [id, text, order] : {std::tuple{"sortUp", "Ascending", Qt::AscendingOrder}, {"sortDown", "Descending", Qt::DescendingOrder}})
        add(id, text, {}, [this, order = order] { sortBy(view()->list()->header()->sortIndicatorSection(), order); }, listed,
            [this, order = order] { return view()->list()->header()->sortIndicatorOrder() == order; }, "Sort by");
    for (int key = Qt::Key_1; const NamedLook &n : NamedLooks)
        add(qPrintable(n.command()), n.title, {Qt::CTRL | Qt::SHIFT | Qt::Key(key++)}, [this, l = n.look] { chooseLook(l); }, listed,
            [this, l = n.look] { return view()->look() == l; }, "View");
    auto details = [this, listed] { return listed() && view()->look() == Looks::Details; };
    add("fitColumns", "Size all columns to fit", {Qt::CTRL | Qt::Key_Plus}, [this] { view()->list()->fitAllColumns(); }, details);
    add("chooseColumns", "Choose columns...", {}, [this] { view()->list()->chooseColumns(); }, details);
    auto folder = [this, one, there, bin] { return one() && there() && !bin() && view()->selectedItems().first().folder; };
    auto isPin = [this] { return m_pins.contains(Location::normal(view()->selectedItems().first().target)); };
    add("pin", "Pin to Quick access", {}, [this] { changePins(NavPane::withPin(m_pins, view()->selectedItems().first().target)); },
        [folder, isPin] { return folder() && !isPin(); });
    add("unpin", "Unpin from Quick access", {},
        [this] {
            QList<QUrl> now = m_pins;
            now.removeAll(Location::normal(view()->selectedItems().first().target));
            changePins(now);
        },
        [folder, isPin] { return folder() && isPin(); });
    add("terminal", "Open in Terminal", {},
        [this] {
            connect(m_files->openTerminal(view()->url(), this), &Task::done, this, [this](Task::End end, const QString &error) {
                if (end == Task::End::Failed)
                    showError(error);
            });
        },
        [this, real] { return real() && m_files->canOpenTerminal(view()->url()); });
    add("openInNewWindow", "Open in new window", {}, [this] { openWindow(view()->selectedItems().first().target); },
        folder);
    add("openFileLocation", "Open file location", {}, [this] { view()->openFileLocation(); }, [this, one] { return one() && view()->isSearch(); });
    add("newWindow", "Open new window", {Qt::CTRL | Qt::Key_N}, [this] { openWindow(view()->url()); });
    add("fullScreen", "Full screen", {Qt::Key_F11}, [this] { setWindowState(windowState() ^ Qt::WindowFullScreen); },
        [] { return true; }, [this] { return isFullScreen(); });
    add("expandToFolder", "Expand to open folder", {Qt::CTRL | Qt::SHIFT | Qt::Key_E}, [this] { m_nav->expandToCurrent(); });
    add("close", "Close", {Qt::CTRL | Qt::Key_W}, [this] { closeView(m_current); });
    add("options", "Change folder and search options", {}, [this] { showOptions(); });
    // Tested on Windows 10: Ctrl+L and Alt+D select all the text. F4 opens the
    // history. Ctrl+E, Ctrl+F and F3 go to the search box.
    add("address", "Edit address", {Qt::CTRL | Qt::Key_L, Qt::ALT | Qt::Key_D}, [this] { m_row->bar()->edit(); });
    add("addressHistory", "Previous locations", {Qt::Key_F4}, [this] { m_row->bar()->openHistory(); });
    add("search", "Search", {Qt::CTRL | Qt::Key_E, Qt::CTRL | Qt::Key_F, Qt::Key_F3},
        [this] { m_row->search()->setFocus(); m_row->search()->selectAll(); });
    connect(m_commands, &Commands::changed, this, [this] {
        if (!view())
            return;
        const int n = view()->count();
        const QList<FileInfo> sel = view()->selectedItems();
        QStringList parts{n == 1 ? QStringLiteral("1 item") : QStringLiteral("%1 items").arg(n)};
        if (!sel.isEmpty()) {
            QString t = sel.size() == 1 ? QStringLiteral("1 item selected") : QStringLiteral("%1 items selected").arg(sel.size());
            quint64 bytes = 0;
            bool files = true;
            for (const FileInfo &f : sel) {
                files = files && !f.folder;
                bytes += f.folder ? 0 : f.size;
            }
            if (files) // Windows gives no size if a folder is selected.
                t += QStringLiteral("  ") + sizeText(bytes);
            parts.append(t);
        }
        m_status->setParts(parts);
        m_status->details()->setOn(view()->look() == Looks::Details);
        m_status->largeIcons()->setOn(view()->look() == Looks::LargeIcons);
    });
}
// These move the focus and change nothing, so they are no commands.
void MainWindow::addFocusKeys()
{
    auto on = [this](QKeySequence key, std::function<void()> run) { connect(new QShortcut(key, this), &QShortcut::activated, this, run); };
    on(Qt::Key_F6, [this] { moveFocus(true, true); });
    on(Qt::SHIFT | Qt::Key_F6, [this] { moveFocus(false, true); });
    // The ribbon of Windows. We have its first buttons, in the title bar.
    on(Qt::Key_F10, [this] { m_title->takeFocus(); });
    connect(m_title, &TitleBar::focusLeft, this, [this] { view()->setFocus(Qt::TabFocusReason); });
    on(Qt::SHIFT | Qt::Key_F10, [this] { // Qt has only the Menu key here
        QWidget *w = focusWidget();
        if (!w)
            return;
        const QPoint p = w->inputMethodQuery(Qt::ImCursorRectangle).toRect().center();
        QContextMenuEvent e(QContextMenuEvent::Keyboard, p, w->mapToGlobal(p));
        QApplication::sendEvent(w, &e);
    });
}
bool MainWindow::focusNextPrevChild(bool next)
{
    moveFocus(next, false);
    return true;
}
// The order of Windows: the files, the sort buttons, the status bar, the toolbar
// and the navigation pane.
void MainWindow::moveFocus(bool next, bool part)
{
    struct Stop { int part; QWidget *widget; };
    QList<Stop> stops;
    QList<QWidgetList> parts = view() ? view()->parts() : QList<QWidgetList>();
    const int row = int(parts.size()) + 1;
    parts << QWidgetList{m_status->details(), m_status->largeIcons()} << m_row->stops() << QWidgetList{m_nav};
    for (int i = 0; i < parts.size(); ++i)
        for (QWidget *w : std::as_const(parts[i]))
            if (w->isVisibleTo(this) && w->isEnabled())
                stops.append({i, w});
    if (stops.isEmpty())
        return;
    const QWidget *now = focusWidget();
    int at = -1, in = -1; // the stop with the focus, and its part
    for (int i = 0; now && i < stops.size(); ++i)
        if (stops[i].widget == now || stops[i].widget->isAncestorOf(now)) { // the header is in the list, and comes later
            at = i;
            in = stops[i].part;
        }
    auto first = [&](int p) { return int(std::find_if(stops.begin(), stops.end(), [p](const Stop &s) { return s.part >= p; }) - stops.begin()); };
    const int n = int(stops.size());
    if (at < 0 && now && (now == m_row || m_row->isAncestorOf(now))) { // its background
        in = row;
        at = first(row) - (next ? 1 : 0);
    }
    int to = 0;
    if (!part)
        to = at < 0 && !next ? n - 1 : (at + (next ? 1 : -1) + n) % n;
    else if (next)
        to = first(in + 1) % n;
    else
        to = first(stops[in < 0 || first(in) == 0 ? n - 1 : first(in) - 1].part);
    QWidget *w = stops[to].widget;
    if (part && w == m_status->details() && m_status->largeIcons()->isChecked())
        w = m_status->largeIcons();
    w->setFocus(next ? Qt::TabFocusReason : Qt::BacktabFocusReason);
}
void MainWindow::openWindow(const QUrl &url)
{
    auto *w = new MainWindow(m_files, m_theme);
    w->setAttribute(Qt::WA_DeleteOnClose);
    w->addView(url);
    w->show();
}
void MainWindow::makeLinks(const QList<QUrl> &places, const QUrl &folder)
{
    Task *work = m_files->makeLinks(places, folder, this);
    view()->selectResult(work, folder);
    connect(work, &Task::done, this, [this](Task::End end, const QString &error) {
        if (end == Task::End::Failed)
            showError(error);
    });
}
void MainWindow::transfer(const QList<QUrl> &files, const QUrl &folder, DropAction action)
{
    Task *work = m_files->transfer(files, folder, action, this);
    view()->selectResult(work, folder);
    connect(work, &Task::done, this, [this](Task::End end, const QString &error) {
        if (end == Task::End::Failed && !error.isEmpty())
            showError(error);
    });
}
void MainWindow::dropFiles(const DraggedFiles &files, const QUrl &folder, DropAction action, QPoint global)
{
    if (!files.rightButton) {
        transfer(files.urls, folder, action);
        return;
    }
    // The system waits for the end of the drop, so the menu comes after it.
    QMetaObject::invokeMethod(this, [this, files, folder, action, global] {
        QMenu m(this);
        m.setObjectName(QStringLiteral("dropMenu"));
        auto put = [&](const QString &text, DropAction a, Qt::KeyboardModifiers keys) {
            // A move to the same folder is there as in Windows, and does nothing.
            QAction *entry = m.addAction(text, this, [this, files, folder, a, keys] {
                if (m_files->dropAction(files, folder, keys) == a)
                    transfer(files.urls, folder, a);
            });
            if (a == (action == DropAction::None ? DropAction::Move : action))
                m.setDefaultAction(entry);
        };
        put(QStringLiteral("Copy here"), DropAction::Copy, Qt::ControlModifier);
        put(QStringLiteral("Move here"), DropAction::Move, Qt::ShiftModifier);
        put(QStringLiteral("Create shortcuts here"), DropAction::Link, Qt::AltModifier);
        m.addSeparator();
        m.addAction(QStringLiteral("Cancel"));
        m.exec(global);
    }, Qt::QueuedConnection);
}
void MainWindow::setPins(const QList<QUrl> &urls)
{
    m_pins.clear();
    for (const QUrl &u : urls)
        m_pins.append(Location::normal(u));
    m_nav->setPinned(m_pins);
    for (FolderView *v : m_views)
        v->setPinned(m_pins);
    Q_EMIT m_commands->changed();
}
void MainWindow::changePins(const QList<QUrl> &urls)
{
    settings().setValue(PinsKey, QUrl::toStringList(urls));
    for (QWidget *w : QApplication::topLevelWidgets())
        if (auto *other = qobject_cast<MainWindow *>(w); other && other->m_files == m_files)
            other->setPins(urls);
}
QRect MainWindow::detailsButton() const { return m_status->details()->geometry().translated(m_status->pos()); }
void MainWindow::changeToolbar(const QStringList &ids)
{
    settings().setValue(TitleBarKey, ids);
    for (QWidget *w : QApplication::topLevelWidgets())
        if (auto *other = qobject_cast<MainWindow *>(w); other && other->m_files == m_files)
            other->m_title->setButtons(ids);
}
void MainWindow::showOptions()
{
    auto *d = new OptionsDialog(this);
    d->setAttribute(Qt::WA_DeleteOnClose);
    auto *bar = new ToolbarPage(m_commands, m_title->buttons(), TitleBar::standardButtons());
    d->addPage(QStringLiteral("Quick Access Toolbar"), bar, [this, bar] { changeToolbar(bar->ids()); });
    auto *look = new ViewPage(settings().value(ThumbnailsKey, true).toBool(), settings().value(FarThumbnailsKey, false).toBool());
    d->addPage(QStringLiteral("View"), look, [this, look] {
        settings().setValue(ThumbnailsKey, look->thumbnails());
        settings().setValue(FarThumbnailsKey, look->network());
        for (FolderView *v : m_views)
            v->setThumbnails(look->thumbnails(), look->network());
    });
    d->open();
}
// Of this kind of place, now and later.
void MainWindow::chooseLook(Look look)
{
    const Kind kind = view()->kind();
    settings().setValue(keysOf(kind).look, look.toText());
    for (FolderView *v : m_views)
        v->setLook(kind, look);
    Q_EMIT m_commands->changed();
}
void MainWindow::saveSort()
{
    if (view()->kind() != Kind::Folder) // the others start with their own order
        return;
    const QHeaderView *h = view()->list()->header();
    settings().setValue(SortKey, QStringLiteral("%1:%2").arg(Columns::id(h->sortIndicatorSection()), h->sortIndicatorOrder() == Qt::DescendingOrder ? QStringLiteral("down") : QStringLiteral("up")));
}
void MainWindow::sortBy(int column, Qt::SortOrder order)
{
    view()->list()->sortByColumn(column, order);
    saveSort();
    Q_EMIT m_commands->changed();
}
QString MainWindow::statusText() const { return m_status->parts().join(QStringLiteral(" | ")); }

// The order of Windows: open, the entries of other programs, the clipboard,
// change, Properties. The look comes from the style of the desktop.
void MainWindow::askShortcut()
{
    auto *d = new QInputDialog(this);
    d->setAttribute(Qt::WA_DeleteOnClose);
    d->setWindowTitle(QStringLiteral("Create Shortcut"));
    d->setLabelText(QStringLiteral("Type the location of the item:"));
    connect(d, &QInputDialog::textValueSelected, this, [this, folder = view()->url()](const QString &text) {
        const QUrl to = m_files->fromText(text, folder);
        const QString wrong = QStringLiteral("Cannot find '%1'. Check the spelling and try again.").arg(Location::shownName(text));
        if (!to.isValid() || to.isEmpty())
            return showError(wrong);
        if (Location::isVirtual(to))
            return makeLinks({to}, folder);
        connect(m_files->look(to, this), &Task::done, this, [this, to, folder, wrong](Task::End end) {
            if (end == Task::End::Good)
                makeLinks({to}, folder);
            else if (end == Task::End::Failed)
                showError(wrong);
        });
    });
    d->open();
}
void MainWindow::fillNew(QMenu *menu)
{
    menu->clear();
    auto add = [menu](const QIcon &icon, QString text, const std::function<void()> &run) {
        menu->addAction(icon, text.replace(QLatin1Char('&'), QStringLiteral("&&")), run);
    };
    add(QIcon::fromTheme(QStringLiteral("folder")), QStringLiteral("Folder"), [this] { m_commands->run(QStringLiteral("newFolder")); });
    add(QIcon::fromTheme(QStringLiteral("emblem-symbolic-link")), QStringLiteral("Shortcut"), [this] { askShortcut(); });
    menu->addSeparator();
    for (const FileInfo &f : m_files->templates())
        add(f.icon, f.label, [this, f] { view()->newFile(f); });
}
void MainWindow::fillNavMenu(QMenu *menu)
{
    const Command *c = m_commands->find(QStringLiteral("navBin"));
    QAction *a = menu->addAction(c->text, this, [this] { m_commands->run(QStringLiteral("navBin")); });
    a->setCheckable(true);
    a->setChecked(c->checked());
}
void MainWindow::showMenu(QPoint global, bool onFile)
{
    QMenu m(this);
    fillMenu(&m, onFile, QGuiApplication::keyboardModifiers() & Qt::ShiftModifier);
    m.exec(global);
}
void MainWindow::fillMenu(QMenu *menu, bool onFile, bool more)
{
    auto putIn = [this](QMenu *m, const QString &id) {
        const Command *c = m_commands->find(id);
        QAction *a = m->addAction(c->text, this, [this, id] { m_commands->run(id); });
        c->describe(a);
        a->setEnabled(c->enabled());
        if (c->checked) {
            a->setCheckable(true);
            a->setChecked(c->checked());
        }
        return a;
    };
    auto put = [&](const char *id) { return putIn(menu, QString::fromLatin1(id)); };
    if (view()->kind() == Kind::Bin && onFile) { // the menu of Windows
        put("restore");
        menu->addSeparator();
        put("cut");
        menu->addSeparator();
        put("delete");
    } else if (onFile) {
        const QList<FileInfo> items = view()->selectedItems();
        menu->setDefaultAction(put("open"));
        if (items.size() == 1 && items.first().folder) {
            put("openInNewWindow");
            put(m_commands->isEnabled(QStringLiteral("unpin")) ? "unpin" : "pin");
        }
        if (view()->isSearch())
            put("openFileLocation");
        const bool place = !items.isEmpty() && items.first().place;
        if (!items.isEmpty() && !items.first().folder)
            menu->addActions(m_files->openWithEntries(items, this, menu));
        if (m_commands->isEnabled(QStringLiteral("eject")))
            put("eject");
        if (!place)
            menu->addActions(m_files->otherEntries(items, this, menu)); // Compress, Extract, ...
        menu->addSeparator();
        if (!place)
            put("cut");
        put("copy");
        if (more) // Windows shows it with Shift only
            put("copyPath");
        menu->addSeparator();
        if (!place) {
            put("delete");
            put("rename");
        }
    } else {
        QMenu *show = menu->addMenu(QStringLiteral("View"));
        // One of a group is on, so they have the round mark.
        auto choice = [&](QMenu *in, const QStringList &ids) {
            auto *group = new QActionGroup(in);
            for (const QString &id : ids)
                group->addAction(putIn(in, id));
        };
        QStringList looks;
        for (const NamedLook &n : NamedLooks)
            looks.append(n.command());
        choice(show, looks);
        show->addSeparator();
        putIn(show, QStringLiteral("extensions"));
        putIn(show, QStringLiteral("hidden"));
        QMenu *sort = menu->addMenu(QStringLiteral("Sort by"));
        QStringList orders;
        for (const char *id : {"sortName", "sortDate", "sortType", "sortSize", "sortTotal", "sortFree", "sortOriginal", "sortDeleted"})
            if (m_commands->isEnabled(QString::fromLatin1(id)))
                orders.append(QString::fromLatin1(id));
        choice(sort, orders);
        sort->addSeparator();
        choice(sort, {QStringLiteral("sortUp"), QStringLiteral("sortDown")});
        put("refresh");
        menu->addSeparator();
        if (view()->kind() == Kind::Bin) {
            put("emptyBin");
            put("restoreAll");
            menu->addSeparator();
        }
        put("paste");
        if (m_commands->isEnabled(QStringLiteral("undo")))
            put("undo");
        put("terminal");
        menu->addSeparator();
        QMenu *make = menu->addMenu(QStringLiteral("New"));
        make->setEnabled(m_commands->isEnabled(QStringLiteral("newFolder")));
        fillNew(make);
        // The answer comes before the user is at this entry.
        connect(make, &QMenu::aboutToShow, this, [this, make] { fillNew(make); });
        m_files->refreshTemplates();
    }
    menu->addSeparator();
    put("properties");
    // Other programs add their own lines, so two can be together.
    bool line = true;
    for (QAction *a : menu->actions()) {
        if (a->isSeparator() && line)
            menu->removeAction(a);
        else if (a->isVisible())
            line = a->isSeparator();
    }
}
void MainWindow::showError(const QString &message)
{
    auto *b = new QMessageBox(QMessageBox::Warning, QStringLiteral("sean's explorer"), Location::shownText(message), QMessageBox::Ok, this);
    b->setTextFormat(Qt::PlainText); // a path can look like HTML
    b->setAttribute(Qt::WA_DeleteOnClose);
    b->open();
}

void MainWindow::applyTheme()
{
    const bool dark = m_theme == Theme::Dark || (m_theme == Theme::System && QApplication::styleHints()->colorScheme() == Qt::ColorScheme::Dark);
    const WindowPalette &p = dark ? WindowPalette::dark() : WindowPalette::light();
    m_title->setPalette10(p);
    m_row->setPalette10(dark ? Palette::dark() : Palette::light());
    m_nav->setPalette10(p);
    m_status->setPalette10(p);
    m_split->setStyleSheet(QStringLiteral("QSplitter::handle{background:%1}").arg(p.line.name()));
    for (FolderView *v : m_views)
        v->setPalette10(p);
    m_pal = &p;
    update();
}
void MainWindow::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    p.setCompositionMode(QPainter::CompositionMode_Source); // the alpha must reach the screen
    p.fillRect(rect(), isActiveWindow() ? m_pal->edge : m_pal->edgeOff); // only the 1 px border stays visible
}
void MainWindow::changeEvent(QEvent *e)
{
    if (e->type() == QEvent::WindowStateChange) {
        const int b = isMaximized() || isFullScreen() ? 0 : 1;
        layout()->setContentsMargins(b, b, b, b);
    }
    if (e->type() == QEvent::ActivationChange || e->type() == QEvent::WindowStateChange)
        update(); // the border and the title bar
    QWidget::changeEvent(e);
}
void MainWindow::closeEvent(QCloseEvent *e)
{
    QSettings s = settings();
    if (!isMaximized() && !isFullScreen())
        s.setValue(QStringLiteral("size"), size());
    s.setValue(QStringLiteral("navWidth"), m_split->sizes().first());
    QWidget::closeEvent(e);
}
void MainWindow::showEvent(QShowEvent *e)
{
    QWidget::showEvent(e);
    if (!std::exchange(m_shadow, true)) // A window without a frame has none.
        m_files->addShadow(this);
}
Qt::Edges MainWindow::edgesAt(QPoint p) const
{
    constexpr int Side = 5, Corner = 12;
    Qt::Edges e;
    if (isMaximized() || isFullScreen() || !rect().contains(p))
        return e;
    const bool l = p.x() < Side, r = p.x() >= width() - Side, t = p.y() < Side, b = p.y() >= height() - Side;
    if (l || ((t || b) && p.x() < Corner)) e |= Qt::LeftEdge;
    if (r || ((t || b) && p.x() >= width() - Corner)) e |= Qt::RightEdge;
    if (t || ((l || r) && p.y() < Corner)) e |= Qt::TopEdge;
    if (b || ((l || r) && p.y() >= height() - Corner)) e |= Qt::BottomEdge;
    return e;
}
// Shift changes a digit to another character on most keyboards: Shift and 2 is a
// quote on the British one. Then the shortcut can miss it, so this looks at the
// key. The digits have the same places on each keyboard.
bool MainWindow::digitKey(QObject *o, QKeyEvent *e)
{
    constexpr quint32 Key1 = 10; // the scan code on X11 and on Wayland
    auto *w = qobject_cast<QWidget *>(o);
    if (!w || w->window() != this || (e->modifiers() & ~Qt::KeypadModifier) != (Qt::ControlModifier | Qt::ShiftModifier))
        return false;
    const quint32 at = e->nativeScanCode() - Key1; // a code below it gives a very large number
    return at < NamedLooks.size() && m_commands->run(NamedLooks[at].command());
}
bool MainWindow::eventFilter(QObject *o, QEvent *e)
{
    if (e->type() == QEvent::KeyPress)
        return digitKey(o, static_cast<QKeyEvent *>(e));
    // The edges of the window resize it, also where a child widget is.
    if (e->type() != QEvent::MouseMove && e->type() != QEvent::MouseButtonPress)
        return false;
    auto *w = qobject_cast<QWidget *>(o);
    if (!w || w->window() != this)
        return false;
    auto *m = static_cast<QMouseEvent *>(e);
    const Qt::Edges edges = edgesAt(mapFromGlobal(m->globalPosition().toPoint()));
    if (e->type() == QEvent::MouseButtonPress) {
        if (!edges || m->button() != Qt::LeftButton || !windowHandle())
            return false;
        return windowHandle()->startSystemResize(edges);
    }
    if (m->buttons())
        return false;
    if (edges) {
        const bool l = edges & Qt::LeftEdge, r = edges & Qt::RightEdge, t = edges & Qt::TopEdge, b = edges & Qt::BottomEdge;
        const Qt::CursorShape c = (l && t) || (r && b) ? Qt::SizeFDiagCursor : (r && t) || (l && b) ? Qt::SizeBDiagCursor
            : l || r ? Qt::SizeHorCursor : Qt::SizeVerCursor;
        m_edgeCursor ? QApplication::changeOverrideCursor(c) : QApplication::setOverrideCursor(c);
        m_edgeCursor = true;
    } else if (std::exchange(m_edgeCursor, false)) {
        QApplication::restoreOverrideCursor();
    }
    return false;
}
