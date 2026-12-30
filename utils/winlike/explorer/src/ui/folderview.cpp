#include "folderview.h"
#include "draglabel.h"
#include "helddrag.h"
#include "dropping.h"
#include "filelist.h"
#include "filetable.h"
#include "glyphs.h"
#include "results.h"
#include "search.h"
#include <QDropEvent>
#include <QItemSelectionModel>
#include <QScrollBar>
#include <QPainter>
#include <QKeyEvent>
#include <QScrollBar>
#include <QSplitter>
#include <QStackedWidget>
#include <QTimer>
#include <QVBoxLayout>

FolderView::FolderView(Files *files, QWidget *parent)
    : QWidget(parent)
    , m_files(files)
    , m_table(new FileTable(files, false, this))
    , m_stack(new QStackedWidget(this))
    , m_list(new FileList(this))
    , m_split(new QSplitter(Qt::Vertical, this)) // names above, so that the columns get the full width
    , m_delay(new QTimer(this))
    , m_search(new Search(files, this))
    , m_names(new FileTable(files, true, this))
    , m_found(new FileList(this))
    , m_text(new TextPane(files, this))
{
    m_list->setModel(m_table);
    m_names->setShowsHidden(true); // the search leaves them out
    m_found->setModel(m_names);
    m_tables = {m_table, m_names, new FileTable(files, false, this), new FileTable(files, false, this), new FileTable(files, false, this)};
    m_lists = {m_list, m_found, new FileList(this), new FileList(this), new FileList(this)};
    for (Kind k : {Kind::ThisPc, Kind::QuickAccess, Kind::Bin})
        list(k)->setModel(m_tables[size_t(k)]);
    auto *box = new QVBoxLayout(this);
    box->setContentsMargins(0, 0, 0, 0);
    box->addWidget(m_split);
    m_split->addWidget(m_stack);
    m_split->addWidget(m_text);
    m_split->setHandleWidth(1);
    m_split->setChildrenCollapsible(false);
    m_split->handle(1)->setCursor(Qt::SizeVerCursor);
    m_split->setStretchFactor(0, 1);
    m_split->setStretchFactor(1, 0);
    usePlainStyle(m_split);
    m_text->hide();
    for (FileList *l : m_lists) {
        m_stack->addWidget(l);
        setUpList(l);
        auto now = std::make_shared<QPointer<Task>>(); // one at a time: a new one is for what the user sees now
        connect(l, &FileList::thumbnailsWanted, this, [this, l, now](const QList<FileInfo> &files, int pixels) {
            if (*now)
                (*now)->cancel();
            if (files.isEmpty())
                return;
            *now = m_files->thumbnails(files, pixels, m_farThumbnails, this);
            connect(*now, &Task::picture, l, &FileList::addThumbnail);
            connect(*now, &Task::done, l, &FileList::endThumbnails);
        });
    }
    setFocusProxy(m_list);
    m_found->setLook(Looks::Content);
    list(Kind::ThisPc)->setLook(Looks::Tiles);
    list(Kind::ThisPc)->setColumns(Columns::standard(Columns::Set::ThisPc));
    list(Kind::QuickAccess)->setLook(Looks::Tiles);
    list(Kind::Bin)->setColumns(Columns::standard(Columns::Set::Bin));
    m_tables[size_t(Kind::Bin)]->setShowsHidden(true); // the user must see all that is there
    auto check = [this] {
        if (!m_pendingName.isEmpty())
            selectName(m_pendingName);
        selectMade();
        Q_EMIT countChanged();
    };
    for (FileTable *m : m_tables) {
        connect(m, &QAbstractItemModel::rowsInserted, this, check);
        connect(m, &QAbstractItemModel::rowsRemoved, this, check);
        connect(m, &QAbstractItemModel::modelReset, this, check);
    }

    connect(m_files, &Files::placesChanged, this, [this] {
        if (Location::isVirtual(m_url) && !m_watch)
            showPlaces();
    });
    m_delay->setSingleShot(true);
    m_delay->setInterval(250);
    connect(m_delay, &QTimer::timeout, this, &FolderView::searchNow);
    connect(m_search, &Search::namesFound, m_names, &FileTable::add);
    connect(m_search, &Search::textFound, this, [this](const QList<TextMatch> &m) {
        m_text->add(m);
        showSearchState();
    });
    connect(m_search, &Search::failed, this, &FolderView::failed);
    connect(m_search, &Search::stateChanged, this, [this] {
        if (!m_search->isRunning())
            m_names->flush();
        showSearchState();
    });
    connect(m_split, &QSplitter::splitterMoved, this, [this] {
        m_textHeight = m_text->height();
        Q_EMIT textPaneResized(m_textHeight);
    });
    connect(m_text->list(), &QTreeView::activated, this, [this](const QModelIndex &i) {
        TextList *l = m_text->list();
        if (i.data(TextResults::KindRole).toInt() == TextResults::Folder) // its place is the menu
            l->setExpanded(i, !l->isExpanded(i));
        else
            activate(i);
    });
    connect(m_text->list()->selectionModel(), &QItemSelectionModel::selectionChanged, this, &FolderView::selectionChanged);
    connect(m_text->list(), &QWidget::customContextMenuRequested, this, [this](QPoint p) {
        m_textActive = true;
        if (m_text->list()->indexAt(p).isValid())
            Q_EMIT menuRequested(m_text->list()->viewport()->mapToGlobal(p), true);
    });
    m_text->list()->installEventFilter(this);
}
void FolderView::setUpList(FileList *list)
{
    // Files that arrive above the first visible row do not move it.
    auto *table = static_cast<FileTable *>(list->model());
    connect(table, &FileTable::aboutToGrow, list, [this, list] {
        m_top = list->verticalScrollBar()->value() > 0 || list->horizontalScrollBar()->value() > 0 ? list->firstVisible() : QModelIndex();
        m_topAt = list->visualRect(m_top).topLeft();
    });
    connect(table, &FileTable::grown, list, [this, list] {
        if (m_top.isValid())
            list->scrollSoThat(m_top, m_topAt);
        m_top = QModelIndex();
    });
    list->setColumns(Columns::standard(list == m_found ? Columns::Set::Results : Columns::Set::Folder));
    list->sortByColumn(FileTable::Name, Qt::AscendingOrder);
    list->installEventFilter(this);
    list->viewport()->setAcceptDrops(true);
    connect(list, &FileList::dragWanted, this, [this, list](bool right) {
        const QList<FileInfo> files = selectedItems();
        if (files.isEmpty())
            return;
        // The drop of a place makes a link. The user must not move Documents by accident.
        if (!files.first().place)
            DragLabel::dragFiles(m_files, files, right, list->viewport()); // can take long. This can be deleted
        else if (!files.first().target.isEmpty())
            DragLabel::drag(m_files, files.first().target, list->viewport()); // the same
    });
    list->viewport()->installEventFilter(this);

    connect(list, &QTreeView::activated, this, &FolderView::activate);
    connect(list->selectionModel(), &QItemSelectionModel::selectionChanged, this, [this] {
        if (!m_selecting) {
            ++m_choices;
            m_made.clear();
        }
        Q_EMIT selectionChanged();
    });
    connect(list, &QWidget::customContextMenuRequested, this, [this, list](QPoint p) {
        const bool onFile = list->isOnFile(p);
        if (!onFile)
            list->clearSelection();
        Q_EMIT menuRequested(list->viewport()->mapToGlobal(p), onFile);
    });
    connect(list, &FileList::editNext, this, [this](int step) {
        if (m_renamingAll)
            m_editStep = step;
        else
            editBeside(step);
    });
    connect(list->names(), &FileDelegate::renamed, this, [this](const QModelIndex &i, const QString &name) {
        const auto file = i.data(FileTable::FileRole).value<FileInfo>();
        if (name.isEmpty() || name == file.name)
            return;
        if (!m_renaming.isEmpty() && m_renaming.first().url == file.url) {
            renameAll(name);
            return;
        }
        if (const QString error = m_files->nameError(name); !error.isEmpty()) {
            Q_EMIT failed(error);
            return;
        }
        Task *task = m_files->rename(file, name, this);
        connect(task, &Task::found, this, [this, from = file.url](const QList<FileInfo> &now) {
            m_names->change({{from, now.first()}});
            m_text->results()->remove({from}); // its lines have the old name
        });
    });
}
FolderView::~FolderView()
{
    m_search->disconnect(this);
    // An open editor gives its text when the list goes, and then we are gone.
    for (FileList *l : m_lists)
        l->names()->disconnect(this);
    delete m_watch;
}

QString FolderView::title() const
{
    if (m_url.isEmpty())
        return {};
    const QString name = m_files->crumbs(m_url).last().name;
    return isSearch() ? QStringLiteral("%1 - Search Results in %2").arg(m_searchText, name) : name;
}

QList<QUrl> FolderView::steps() const
{
    if (!isSearch())
        return m_steps;
    QList<QUrl> out = m_steps.mid(0, m_at + 1);
    out.append(m_url);
    return out;
}
bool FolderView::isSearching() const { return isSearch() && (m_delay->isActive() || m_search->isRunning()); }
void FolderView::setSearch(const QString &text)
{
    const QString now = text.trimmed().isEmpty() || Location::isVirtual(m_url) ? QString() : text;
    if (now == m_searchText)
        return;
    const bool was = isSearch();
    m_searchText = now;
    m_delay->stop();
    m_search->stop();
    m_textActive = false;
    if (isSearch()) {
        if (!was) {
            m_names->clear();
            m_text->results()->clear();
        }
        m_text->setVisible(m_files->canSearchText(m_url));
        setTextPaneHeight(m_textHeight);
        showList();
        m_delay->start();
    } else {
        m_names->clear();
        m_text->results()->clear();
        m_text->hide();
        showList();
    }
    showSearchState();
    Q_EMIT locationChanged();
}
void FolderView::searchNow()
{
    m_delay->stop();
    if (!isSearch())
        return;
    m_search->stop();
    m_names->clear();
    m_text->results()->clear(m_url);
    m_text->setVisible(m_files->canSearchText(m_url));
    m_found->setMarked(m_searchText);
    m_search->start(m_url, m_searchText, showsHidden());
}
void FolderView::stopSearch()
{
    if (m_delay->isActive()) { // The rows are still those of the text before.
        m_names->clear();
        m_text->results()->clear();
    }
    m_delay->stop();
    m_search->stop();
    showSearchState();
}
void FolderView::showSearchState()
{
    const bool on = isSearching();
    const TextResults *t = m_text->results();
    QString title = t->matches() == 1 ? QStringLiteral("Text in files: 1 line") : QStringLiteral("Text in files: %L1 lines").arg(t->matches());
    if (t->files() > 1)
        title += QStringLiteral(" in %L1 files").arg(t->files());
    if (t->matches() >= Search::MaxMatches)
        title = QStringLiteral("Text in files: the first %L1 lines").arg(t->matches());
    // The pane draws the dots. The names can take longer than the text.
    const bool reading = isSearch() && (m_delay->isActive() || m_search->isReadingText());
    if (reading)
        title = t->matches() ? title + QStringLiteral(", still searching") : QStringLiteral("Text in files: searching");
    m_text->setTitle(title);
    m_text->setBusy(reading);
    m_found->setMessage(!isSearch() ? QString() : on ? QStringLiteral("Working on it...") : QStringLiteral("No items match your search."));
    Q_EMIT searchStateChanged();
}
void FolderView::setTextPaneHeight(int h)
{
    m_textHeight = h;
    if (m_text->isVisibleTo(m_split))
        m_split->setSizes({qMax(1, m_split->height() - h - 1), h});
}
void FolderView::openFileLocation()
{
    const QList<FileInfo> items = selectedItems();
    if (items.size() == 1)
        arriveAt(m_files->parentOf(items.first().url), items.first().name);
}
void FolderView::removeResults(const QList<QUrl> &urls)
{
    m_names->remove(urls);
    m_text->results()->remove(urls);
    showSearchState();
}
// Back to a folder opens the search that was there.
void FolderView::rememberSearch()
{
    if (m_at >= 0) {
        m_stepSearch.resize(m_steps.size());
        m_stepSearch[m_at] = m_searchText;
    }
}
// A place that is dropped on a folder, or on the empty part, makes a link there.
bool FolderView::dragEvent(FileList *list, QEvent *e)
{
    if (e->type() == QEvent::DragLeave) {
        list->setDropRow({});
        HeldDrag::of(list)->end();
        DragLabel::end(this);
        return true;
    }
    auto *drop = static_cast<QDropEvent *>(e);
    if (e->type() == QEvent::Drop)
        HeldDrag::of(list)->end();
    else
        HeldDrag::of(list)->at(drop, m_files->dataOf(*drop));
    const QList<QUrl> places = m_files->draggedPlaces(*drop);
    const QPoint p = drop->position().toPoint();
    const QModelIndex i = list->indexAt(p);
    const auto file = i.isValid() && list->rowRect(i).contains(p) ? i.data(FileTable::FileRole).value<FileInfo>() : FileInfo();
    // The results of a search are no folder.
    const QUrl target = kind() == Kind::Bin ? QUrl() : file.folder ? file.target : isSearch() || Location::isVirtual(m_url) ? QUrl() : m_url;
    const bool dropped = e->type() == QEvent::Drop;
    if (const DraggedFiles files = m_files->draggedFiles(*drop); !files.isEmpty()) {
        const DropAction action = Dropping::take(m_files, files, target, drop);
        list->setDropRow(action != DropAction::None && file.folder && !dropped ? i : QModelIndex());
        if (!dropped) {
            DragLabel::put(list->viewport(), p, action, file.folder ? file.label : m_files->crumbs(m_url).last().name);
        } else {
            DragLabel::end(this);
            if (drop->isAccepted())
                Q_EMIT filesDropped(files, target, action, list->viewport()->mapToGlobal(p));
        }
        return true;
    }
    const QUrl folder = places.isEmpty() ? QUrl() : target;
    list->setDropRow(!folder.isEmpty() && file.folder && !dropped ? i : QModelIndex());
    if (folder.isEmpty()) {
        DragLabel::end(this);
        drop->setAccepted(e->type() == QEvent::DragEnter && !places.isEmpty()); // Qt sends no moves after a refused enter
        return true;
    }
    drop->setDropAction(Qt::CopyAction);
    drop->accept();
    if (dropped) {
        DragLabel::end(this);
        Q_EMIT linksWanted(places, folder);
    } else {
        DragLabel::put(list->viewport(), p, QStringLiteral("Create link in "), file.folder ? file.label : m_files->crumbs(m_url).last().name);
    }
    return true;
}
QList<QWidgetList> FolderView::parts() const
{
    // The text pane is ours, so its place in the order is our choice.
    return {{list()}, {list()->header()}, m_text->stops()};
}
// The selected files, or the folder. Qt gives the middle of the list if there is no
// current file, and some file can be there.
void FolderView::menuFromKeys(QTreeView *l)
{
    const QItemSelectionModel *chosen = l->selectionModel();
    const bool onFile = chosen->hasSelection();
    const QModelIndex now = l->currentIndex(), i = chosen->isRowSelected(now.row(), now.parent()) ? now : chosen->selectedRows().value(0);
    if (!onFile && l == m_text->list())
        return;
    const QRect r = l->visualRect(i.siblingAtColumn(FileTable::Name)), all = l->viewport()->rect();
    const QPoint p = onFile ? QPoint(r.x() + qMin(r.width(), 40) / 2, r.center().y()) : QPoint(20, 20);
    Q_EMIT menuRequested(l->viewport()->mapToGlobal(QPoint(qBound(0, p.x(), all.right()), qBound(0, p.y(), all.bottom()))), onFile);
}
bool FolderView::eventFilter(QObject *o, QEvent *e)
{
    if (e->type() == QEvent::ContextMenu && static_cast<QContextMenuEvent *>(e)->reason() == QContextMenuEvent::Keyboard)
        if (auto *l = qobject_cast<QTreeView *>(o)) {
            menuFromKeys(l);
            return true;
        }
    switch (e->type()) {
    case QEvent::DragEnter:
    case QEvent::DragMove:
    case QEvent::DragLeave:
    case QEvent::Drop:
        for (FileList *l : m_lists)
            if (o == l->viewport())
                return dragEvent(l, e);
        break;
    default: break;
    }
    if (e->type() == QEvent::FocusIn && (o == m_text->list() || o == m_found)) {
        m_textActive = o == m_text->list();
        Q_EMIT selectionChanged();
    }
    if (e->type() == QEvent::KeyPress && isSearch() && static_cast<QKeyEvent *>(e)->key() == Qt::Key_Escape) {
        setSearch({});
        return true;
    }
    return QWidget::eventFilter(o, e);
}

void FolderView::open(const QUrl &url) { arriveAt(url, {}); }
void FolderView::arriveAt(const QUrl &input, const QString &select)
{
    const QUrl url = Location::normal(input);
    if (m_look) // Only the last request counts.
        m_look->cancel();
    auto arrive = [this, select](const QUrl &url) {
        rememberSearch();
        if (m_steps.value(m_at) != url) {
            m_steps = m_steps.mid(0, m_at + 1);
            m_steps.append(url);
            m_at = int(m_steps.size()) - 1;
            m_stepSearch.resize(m_at);
            m_stepSearch.append(QString());
        }
        show(url);
        if (!select.isEmpty())
            selectName(select);
    };
    if (Location::isVirtual(url)) {
        arrive(url);
        return;
    }
    m_look = m_files->look(url, this);
    connect(m_look, &Task::found, this, [this, arrive](const QList<FileInfo> &files) {
        // Files gives the URL again, because the text of a path can differ
        // from its real name.
        if (files.first().folder) {
            arrive(files.first().url);
        } else { // The address of a file opens the file, as in Windows.
            FileInfo file;
            file.url = files.first().url;
            openFile(file);
        }
    });
    connect(m_look, &Task::done, this, [this, url](Task::End end) {
        if (end == Task::End::Good)
            return;
        Q_EMIT stayed();
        const QString why = m_files->problemOf(url);
        Q_EMIT failed(why.isEmpty() ? QStringLiteral("Cannot find '%1'. Check the spelling and try again.").arg(m_files->toText(url)) : why);
    });
}
void FolderView::goToStep(int index)
{
    if (index < 0 || index >= steps().size())
        return;
    if (m_look)
        m_look->cancel();
    if (isSearch() && index >= m_at) { // Back from the search to its folder
        if (index == m_at)
            setSearch({});
        return;
    }
    rememberSearch();
    const QUrl from = m_url;
    m_at = index;
    const QString search = m_stepSearch.value(index);
    show(m_steps[index]);
    setSearch(search);
    if (!Location::isVirtual(from) && m_files->parentOf(from) == m_url)
        selectName(from.fileName());
}
void FolderView::show(const QUrl &url)
{
    setSearch({});
    m_url = url;
    m_pendingName.clear();
    m_pendingEdit = false;
    m_made.clear();
    delete m_watch;
    m_table->clear();
    m_tables[size_t(Kind::Bin)]->clear();
    showList();
    list()->selectNothing(); // a place that opens again starts with no current row
    list()->setMessage({});
    if (Location::isVirtual(url) && kind() != Kind::Bin) {
        if (kind() == Kind::ThisPc)
            m_files->refreshComputer();
        showPlaces();
    } else {
        m_watch = m_files->watch(url, this);
        FileTable *t = shown();
        FileList *l = list();
        // Before the first files, an empty list does not mean an empty folder.
        connect(m_watch, &Watch::reset, l, [l] { l->setMessage({}); });
        connect(m_watch, &Watch::done, t, &FileTable::flush);
        connect(m_watch, &Watch::done, l, [l] { l->setMessage(QStringLiteral("This folder is empty.")); });
        connect(m_watch, &Watch::reset, t, &FileTable::clear);
        connect(m_watch, &Watch::added, t, &FileTable::add);
        connect(m_watch, &Watch::changed, t, &FileTable::change);
        connect(m_watch, &Watch::removed, t, &FileTable::remove);
        connect(m_watch, &Watch::failed, this, &FolderView::failed);
    }
    list()->scrollToTop();
    Q_EMIT locationChanged();
    Q_EMIT countChanged();
}
void FolderView::setPinned(const QList<QUrl> &urls)
{
    m_pins = urls;
    if (m_url == Location::quickAccess()) {
        showPlaces();
    }
}
FolderView::Kind FolderView::kind() const
{
    return isSearch() ? Kind::Results : m_url == Location::thisPc() ? Kind::ThisPc : m_url == Location::quickAccess() ? Kind::QuickAccess : m_url == Location::recycleBin() ? Kind::Bin : Kind::Folder;
}
void FolderView::showList()
{
    m_stack->setCurrentWidget(list());
    setFocusProxy(list());
}
// The same places can come again with one more. The user keeps the row.
void FolderView::showPlaces()
{
    QList<FileInfo> all;
    if (kind() == Kind::ThisPc) {
        all = m_files->computer();
    } else if (kind() == Kind::QuickAccess) {
        static const auto pinned = std::make_shared<const Section>(Section{QStringLiteral("pinned"), QStringLiteral("Frequent folders"), 0});
        for (const QUrl &u : std::as_const(m_pins)) {
            FileInfo f;
            f.url = f.target = u;
            f.name = m_files->crumbs(u).last().name;
            f.label = Location::shownName(f.name);
            f.folder = f.place = true;
            f.type = QStringLiteral("File folder");
            f.section = pinned;
            all.append(f);
        }
    }
    shown()->set(all);
    Q_EMIT countChanged();
}
bool FolderView::canGoUp() const { return !m_url.isEmpty() && m_files->crumbs(m_url).size() > 1; }
void FolderView::up()
{
    if (!canGoUp())
        return;
    const auto c = m_files->crumbs(m_url);
    arriveAt(c[c.size() - 2].url, m_url.fileName());
}
void FolderView::reload()
{
    if (isSearch())
        searchNow();
    else if (m_watch)
        m_watch->reload();
    else if (kind() == Kind::ThisPc)
        m_files->refreshComputer();
}

int FolderView::count() const { return shown()->rowCount(); }
QList<FileInfo> FolderView::selectedItems() const
{
    QList<FileInfo> out;
    if (isSearch() && m_textActive)
        return m_text->selectedItems();
    for (const QModelIndex &i : list()->selectionModel()->selectedRows())
        out.append(shown()->at(i.row()));
    return out;
}
void FolderView::selectAll() { isSearch() && m_textActive ? m_text->list()->selectAll() : list()->selectAll(); }
void FolderView::selectNone()
{
    list()->clearSelection();
    m_text->list()->clearSelection();
}
void FolderView::invertSelection()
{
    list()->invertSelection();
}
void FolderView::selectName(const QString &name)
{
    m_pendingName = name;
    for (int r = 0; r < m_table->rowCount(); ++r) {
        if (m_table->at(r).name != name)
            continue;
        const QModelIndex i = m_table->index(r, 0);
        const bool edit = m_pendingEdit;
        m_pendingName.clear();
        m_pendingEdit = false;
        m_list->setCurrentIndex(i);
        m_list->scrollTo(i);
        if (edit)
            QMetaObject::invokeMethod(this, &FolderView::rename, Qt::QueuedConnection);
        return;
    }
}

void FolderView::selectResult(Task *work, const QUrl &folder)
{
    connect(work, &Task::found, this, [this, folder, before = m_choices](const QList<FileInfo> &files) {
        if (Location::normal(m_url) != Location::normal(folder) || kind() != Kind::Folder || m_choices != before || m_list->isEditing())
            return;
        for (const FileInfo &f : files)
            m_made.insert(f.name);
        m_firstMade = true;
        selectMade();
    });
}
void FolderView::selectMade()
{
    if (m_made.isEmpty())
        return;
    QItemSelection now;
    for (int r = 0; r < m_table->rowCount(); ++r)
        if (m_made.remove(m_table->at(r).name))
            now.select(m_table->index(r, 0), m_table->index(r, m_table->columnCount() - 1));
    if (now.isEmpty())
        return;
    m_selecting = true;
    const bool first = std::exchange(m_firstMade, false);
    m_list->selectionModel()->select(now, first ? QItemSelectionModel::ClearAndSelect : QItemSelectionModel::Select);
    if (first) {
        const QModelIndex i = now.first().topLeft();
        m_list->selectionModel()->setCurrentIndex(i, QItemSelectionModel::NoUpdate);
        m_list->scrollTo(i);
    }
    m_selecting = false;
}

void FolderView::activate(const QModelIndex &index)
{
    openItem(index.data(FileTable::FileRole).value<FileInfo>());
}
void FolderView::openItem(const FileInfo &file)
{
    if (file.isNull())
        return;
    if (kind() == Kind::Bin) { // as in Windows: a deleted file does not open
        m_files->showProperties({file}, this);
        return;
    }
    if (file.folder && !file.target.isEmpty())
        open(file.target);
    else
        openFile(file);
}
void FolderView::openFile(const FileInfo &file)
{
    Task *task = m_files->open(file, this);
    connect(task, &Task::found, this, [this](const QList<FileInfo> &places) { open(places.first().url); }); // a link to a place
    connect(task, &Task::done, this, [this](Task::End end, const QString &error) {
        if (end == Task::End::Failed)
            Q_EMIT failed(error);
    });
}
void FolderView::openSelected()
{
    const QList<FileInfo> items = selectedItems();
    if (kind() == Kind::Bin) {
        properties();
        return;
    }
    for (const FileInfo &i : items) // Two folders would need tabs or windows.
        if (items.size() == 1 || !i.folder)
            openItem(i);
}
void FolderView::rename()
{
    if (kind() == Kind::Bin)
        return;
    if (isSearch() && m_textActive) { // A line of text is no place to type a name.
        const QList<FileInfo> items = selectedItems();
        if (items.isEmpty())
            return;
        connect(m_files->askRename(items, this), &Task::done, this, [this](Task::End end) {
            if (end == Task::End::Good)
                searchNow();
        });
        return;
    }
    QList<int> rows;
    for (const QModelIndex &i : list()->selectionModel()->selectedRows())
        rows.append(i.row());
    if (rows.isEmpty() || shown()->at(rows.first()).place || m_renamingAll)
        return;
    // The editor is at the current file. The numbers start there and go round.
    std::sort(rows.begin(), rows.end());
    const qsizetype first = qMax<qsizetype>(0, rows.indexOf(list()->currentIndex().row()));
    std::rotate(rows.begin(), rows.begin() + first, rows.end());
    m_renaming.clear();
    if (rows.size() > 1)
        for (int row : std::as_const(rows))
            m_renaming.append(shown()->at(row));
    edit(rows.first());
}
void FolderView::edit(int row)
{
    const QModelIndex i = shown()->index(row, FileTable::Name);
    list()->selectionModel()->setCurrentIndex(i, QItemSelectionModel::NoUpdate); // the others stay selected
    list()->scrollTo(i);
    list()->edit(i); // The table allows the edit only for names.
}
void FolderView::editBeside(int step)
{
    const int count = shown()->rowCount(), row = list()->currentIndex().row();
    if (row < 0 || shown()->at(row).place)
        return;
    m_renaming.clear();
    const int next = (row + step + count) % count; // from the last file to the first
    list()->setCurrentIndex(shown()->index(next, FileTable::Name));
    edit(next);
}
void FolderView::renameAll(const QString &typed)
{
    const QList<FileInfo> files = std::exchange(m_renaming, {});
    QList<Location::NamedFile> old;
    for (const FileInfo &f : files)
        old.append({f.name, f.folder});
    const QStringList names = Location::numberedNames(typed, old, shown()->names());
    for (const QString &name : names)
        if (const QString error = m_files->nameError(name); !error.isEmpty()) {
            Q_EMIT failed(error);
            return;
        }
    m_renamingAll = true;
    Task *task = m_files->renameAll(files, names, this);
    connect(task, &Task::found, this, [this, files](const QList<FileInfo> &now) {
        QList<std::pair<QUrl, FileInfo>> changed;
        QList<QUrl> before;
        for (qsizetype i = 0; i < qMin(files.size(), now.size()); ++i) {
            changed.append({files[i].url, now[i]});
            before.append(files[i].url);
        }
        shown()->change(changed); // now, because Tab opens an editor on the next one
        m_names->change(changed);
        m_text->results()->remove(before);
    });
    connect(task, &Task::done, this, [this] {
        m_renamingAll = false;
        if (const int step = std::exchange(m_editStep, 0))
            editBeside(step);
    });
}
void FolderView::newFolder()
{
    makeNew(QStringLiteral("New folder"), [this](const QString &name) { return m_files->makeFolder(m_url, name, this); });
}
void FolderView::newFile(const FileInfo &from)
{
    makeNew(from.name, [this, &from](const QString &name) { return m_files->makeFile(m_url, from, name, this); });
}
// Finds a free name, "New folder (2)", and opens the editor on the new file.
void FolderView::makeNew(const QString &first, const std::function<Task *(const QString &)> &make)
{
    if (Location::isVirtual(m_url) || isSearch())
        return;
    const QStringList used = m_table->names();
    const qsizetype dot = first.lastIndexOf(QLatin1Char('.')), end = dot > 0 ? first.size() - dot : 0;
    QString name = first;
    for (int n = 2; used.contains(name, Qt::CaseInsensitive); ++n)
        name = first.chopped(end) + QStringLiteral(" (%1)").arg(n) + first.right(end);
    connect(make(name), &Task::done, this, [this](Task::End how, const QString &error) {
        if (how == Task::End::Failed)
            Q_EMIT failed(error);
    });
    m_pendingEdit = true;
    selectName(name);
}
void FolderView::copy(bool cut)
{
    const QList<FileInfo> items = selectedItems();
    if (!items.isEmpty() && !(items.first().place && (cut || items.first().target.isEmpty())))
        m_files->putInClipboard(items, cut);
}
void FolderView::paste()
{
    if (m_files->clipboardHasFiles() && !Location::isVirtual(m_url) && !isSearch())
        selectResult(m_files->paste(m_url, this), m_url);
}
void FolderView::remove(bool permanently)
{
    const QList<FileInfo> items = selectedItems();
    if (items.isEmpty() || items.first().place)
        return;
    Task *task = m_files->remove(items, permanently || kind() == Kind::Bin, this);
    if (!isSearch())
        return; // the watch tells us
    QList<QUrl> urls;
    for (const FileInfo &f : items)
        urls.append(f.url);
    connect(task, &Task::done, this, [this, urls](Task::End end) {
        if (end == Task::End::Good)
            removeResults(urls);
    });
}
void FolderView::restore()
{
    if (kind() != Kind::Bin)
        return;
    QList<FileInfo> items = selectedItems();
    if (items.isEmpty())
        for (int r = 0; r < shown()->rowCount(); ++r)
            items.append(shown()->at(r));
    connect(m_files->restore(items, this), &Task::done, this, [this](Task::End end, const QString &error) {
        if (end == Task::End::Failed)
            Q_EMIT failed(error);
    });
}
void FolderView::emptyBin()
{
    if (kind() == Kind::Bin)
        m_files->emptyBin(this);
}
void FolderView::eject()
{
    const QList<FileInfo> items = selectedItems();
    if (items.size() != 1 || !items.first().ejects)
        return;
    connect(m_files->eject(items.first(), this), &Task::done, this, [this, name = items.first().label](Task::End end, const QString &error) {
        if (end == Task::End::Failed)
            Q_EMIT failed(QStringLiteral("Cannot eject '%1'. %2").arg(name, error));
    });
}
void FolderView::properties()
{
    QList<FileInfo> items = selectedItems();
    if (!items.isEmpty() && items.first().place && items.first().target.isEmpty())
        return; // a disk that is not mounted has none
    if (items.isEmpty() && m_watch)
        items.append(m_watch->folder());
    if (!items.isEmpty() && !items.first().isNull())
        m_files->showProperties(items, this);
}

bool FolderView::showsHidden() const { return m_table->showsHidden(); }
void FolderView::setShowsHidden(bool on)
{
    m_table->setShowsHidden(on);
    if (isSearch())
        searchNow();
}
void FolderView::setShowsExtensions(bool on)
{
    m_extensions = on;
    for (FileList *l : m_lists)
        l->setExtensions(on);
}
void FolderView::setThumbnails(bool on, bool network)
{
    m_farThumbnails = network;
    for (FileList *l : m_lists)
        l->setThumbnails(on);
}
void FolderView::setPalette10(const WindowPalette &p)
{
    for (FileList *l : m_lists)
        l->setPalette10(p);
    m_text->setPalette10(p);
    m_split->setStyleSheet(QStringLiteral("QSplitter::handle{background:%1}").arg(p.line.name()));
}
