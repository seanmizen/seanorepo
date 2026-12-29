#include "folderview.h"
#include "draglabel.h"
#include "dropping.h"
#include "filelist.h"
#include "filetable.h"
#include "glyphs.h"
#include "results.h"
#include "search.h"
#include <QDropEvent>
#include <QItemSelectionModel>
#include <QScrollBar>
#include <QListWidget>
#include <QPainter>
#include <QKeyEvent>
#include <QScrollBar>
#include <QSplitter>
#include <QStackedWidget>
#include <QTimer>
#include <QVBoxLayout>

// A theme can have no icons, and only we have one for Quick access.
static QIcon iconOf(const QUrl &place)
{
    QPixmap own(16, 16);
    own.fill(Qt::transparent);
    QPainter p(&own);
    Glyphs::ofPlace(p, own.rect(), place);
    p.end();
    return Location::isVirtual(place) ? QIcon(own) : QIcon::fromTheme(QStringLiteral("folder"), QIcon(own));
}

FolderView::FolderView(Files *files, QWidget *parent)
    : QWidget(parent)
    , m_files(files)
    , m_table(new FileTable(files, false, this))
    , m_stack(new QStackedWidget(this))
    , m_list(new FileList(this))
    , m_places(new QListWidget(this))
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
    auto *box = new QVBoxLayout(this);
    box->setContentsMargins(0, 0, 0, 0);
    box->addWidget(m_split);
    m_split->addWidget(m_stack);
    m_split->addWidget(m_text);
    m_split->setHandleWidth(1);
    m_split->setChildrenCollapsible(false);
    m_split->setStretchFactor(0, 1);
    m_split->setStretchFactor(1, 0);
    usePlainStyle(m_split);
    m_text->hide();
    m_stack->addWidget(m_list);
    m_stack->addWidget(m_found);
    m_stack->addWidget(m_places);
    m_places->setFrameShape(QFrame::NoFrame);
    usePlainStyle(m_places);
    setFocusProxy(m_list);
    connect(m_places, &QListWidget::itemActivated, this, [this](QListWidgetItem *i) { open(i->data(Qt::UserRole).toUrl()); });

    setUpList(m_list);
    setUpList(m_found);
    m_found->setLook(Looks::Content);
    auto check = [this] {
        if (!m_pendingName.isEmpty())
            selectName(m_pendingName);
        Q_EMIT countChanged();
    };
    for (FileTable *m : {m_table, m_names}) {
        connect(m, &QAbstractItemModel::rowsInserted, this, check);
        connect(m, &QAbstractItemModel::rowsRemoved, this, check);
        connect(m, &QAbstractItemModel::modelReset, this, check);
    }

    connect(m_files, &Files::placesChanged, this, [this] {
        if (Location::isVirtual(m_url)) {
            showPlaces();
            Q_EMIT countChanged();
        }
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
    list->setColumns(Columns::standard(list == m_found));
    list->sortByColumn(FileTable::Name, Qt::AscendingOrder);
    list->installEventFilter(this);
    list->viewport()->setAcceptDrops(true);
    connect(list, &FileList::dragWanted, this, [this, list](bool right) {
        if (const QList<FileInfo> files = selectedItems(); !files.isEmpty())
            DragLabel::dragFiles(m_files, files, right, list->viewport()); // can take long. This can be deleted
    });
    list->viewport()->installEventFilter(this);

    connect(list, &QTreeView::activated, this, &FolderView::activate);
    connect(list->selectionModel(), &QItemSelectionModel::selectionChanged, this, &FolderView::selectionChanged);
    connect(list, &QWidget::customContextMenuRequested, this, [this, list](QPoint p) {
        const bool onFile = list->isOnFile(p);
        if (!onFile)
            list->clearSelection();
        Q_EMIT menuRequested(list->viewport()->mapToGlobal(p), onFile);
    });
    connect(list->names(), &FileDelegate::renamed, this, [this](const QModelIndex &i, const QString &name) {
        const auto file = i.data(FileTable::FileRole).value<FileInfo>();
        if (name.isEmpty() || name == file.name)
            return;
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
    for (FileList *l : {m_list, m_found})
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
        m_stack->setCurrentWidget(m_found);
        m_text->setVisible(m_files->canSearchText(m_url));
        setTextPaneHeight(m_textHeight);
        setFocusProxy(m_found);
        m_delay->start();
    } else {
        m_names->clear();
        m_text->results()->clear();
        m_text->hide();
        m_stack->setCurrentWidget(m_list);
        setFocusProxy(m_list);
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
        DragLabel::end(this);
        return true;
    }
    auto *drop = static_cast<QDropEvent *>(e);
    const QList<QUrl> places = m_files->draggedPlaces(*drop);
    const QPoint p = drop->position().toPoint();
    const QModelIndex i = list->indexAt(p);
    const auto file = i.isValid() && list->rowRect(i).contains(p) ? i.data(FileTable::FileRole).value<FileInfo>() : FileInfo();
    // The results of a search are no folder.
    const QUrl target = file.folder ? file.target : isSearch() ? QUrl() : m_url;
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
bool FolderView::eventFilter(QObject *o, QEvent *e)
{
    switch (e->type()) {
    case QEvent::DragEnter:
    case QEvent::DragMove:
    case QEvent::DragLeave:
    case QEvent::Drop:
        for (FileList *l : {m_list, m_found})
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
    delete m_watch;
    m_table->clear();
    m_places->clear(); // a new page starts with no current row
    if (Location::isVirtual(url)) {
        showPlaces();
        m_stack->setCurrentWidget(m_places);
        setFocusProxy(m_places);
    } else {
        m_stack->setCurrentWidget(m_list);
        setFocusProxy(m_list);
        m_watch = m_files->watch(url, this);
        // Before the first files, an empty list does not mean an empty folder.
        m_list->setMessage({});
        connect(m_watch, &Watch::reset, this, [this] { m_list->setMessage({}); });
        connect(m_watch, &Watch::done, m_table, &FileTable::flush);
        connect(m_watch, &Watch::done, this, [this] { m_list->setMessage(QStringLiteral("This folder is empty.")); });
        connect(m_watch, &Watch::reset, m_table, &FileTable::clear);
        connect(m_watch, &Watch::added, m_table, &FileTable::add);
        connect(m_watch, &Watch::changed, m_table, &FileTable::change);
        connect(m_watch, &Watch::removed, m_table, &FileTable::remove);
        connect(m_watch, &Watch::failed, this, &FolderView::failed);
    }
    m_list->scrollToTop();
    Q_EMIT locationChanged();
    Q_EMIT countChanged();
}
void FolderView::setPinned(const QList<QUrl> &urls)
{
    m_pins = urls;
    if (m_url == Location::quickAccess()) {
        showPlaces();
        Q_EMIT countChanged();
    }
}
void FolderView::showPlaces()
{
    // The same places can come again with one more. The user keeps the row.
    const auto *now = m_places->currentItem();
    const QUrl current = now ? now->data(Qt::UserRole).toUrl() : QUrl();
    const bool selected = now && now->isSelected();
    const int scroll = m_places->verticalScrollBar()->value();
    m_places->clear();
    QList<Crumb> all;
    if (m_url == Location::thisPc())
        all = m_files->places();
    else if (m_url == Location::quickAccess())
        for (const QUrl &u : m_pins)
            all.append(m_files->crumbs(u).last());
    for (const Crumb &c : all) {
        auto *i = new QListWidgetItem(iconOf(c.url), Location::shownName(c.name), m_places);
        i->setData(Qt::UserRole, c.url);
        if (c.url == current)
            m_places->setCurrentItem(i, selected ? QItemSelectionModel::ClearAndSelect : QItemSelectionModel::NoUpdate);
    }
    m_places->verticalScrollBar()->setValue(scroll);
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
}

int FolderView::count() const { return Location::isVirtual(m_url) ? m_places->count() : list()->model()->rowCount(); }
QList<FileInfo> FolderView::selectedItems() const
{
    QList<FileInfo> out;
    if (Location::isVirtual(m_url))
        return out; // The hidden list can still have a selection.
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
    if (!Location::isVirtual(m_url) && count() > 0)
        list()->selectionModel()->select(QItemSelection(list()->model()->index(0, 0), list()->model()->index(count() - 1, 0)),
                                         QItemSelectionModel::Toggle | QItemSelectionModel::Rows);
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

void FolderView::activate(const QModelIndex &index)
{
    openItem(index.data(FileTable::FileRole).value<FileInfo>());
}
void FolderView::openItem(const FileInfo &file)
{
    if (file.isNull())
        return;
    if (file.folder)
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
    for (const FileInfo &i : items) // Two folders would need tabs or windows.
        if (items.size() == 1 || !i.folder)
            openItem(i);
}
void FolderView::rename()
{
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
    const auto rows = list()->selectionModel()->selectedRows();
    if (rows.isEmpty() || Location::isVirtual(m_url))
        return;
    // The table allows the edit only for names. The view needs
    // the trigger, because the normal triggers are off.
    list()->setCurrentIndex(rows.first());
    list()->edit(rows.first().siblingAtColumn(FileTable::Name));
}
void FolderView::newFolder()
{
    if (Location::isVirtual(m_url) || isSearch())
        return;
    const QStringList used = m_table->names();
    QString name = QStringLiteral("New folder");
    for (int n = 2; used.contains(name, Qt::CaseInsensitive); ++n)
        name = QStringLiteral("New folder (%1)").arg(n);
    connect(m_files->makeFolder(m_url, name, this), &Task::done, this, [this](Task::End end, const QString &error) {
        if (end == Task::End::Failed)
            Q_EMIT failed(error);
    });
    m_pendingEdit = true;
    selectName(name);
}
void FolderView::copy(bool cut)
{
    const QList<FileInfo> items = selectedItems();
    if (!items.isEmpty())
        m_files->putInClipboard(items, cut);
}
void FolderView::paste()
{
    if (m_files->clipboardHasFiles() && !Location::isVirtual(m_url) && !isSearch())
        m_files->paste(m_url, this);
}
void FolderView::remove(bool permanently)
{
    const QList<FileInfo> items = selectedItems();
    if (items.isEmpty())
        return;
    Task *task = m_files->remove(items, permanently, this);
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
void FolderView::properties()
{
    QList<FileInfo> items = selectedItems();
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
    for (FileList *l : {m_list, m_found})
        l->setExtensions(on);
}
void FolderView::setPalette10(const WindowPalette &p)
{
    m_list->setPalette10(p);
    m_found->setPalette10(p);
    m_text->setPalette10(p);
    m_split->setStyleSheet(QStringLiteral("QSplitter::handle{background:%1}").arg(p.line.name()));
    m_places->setStyleSheet(QStringLiteral("QListWidget{background:%1;color:%2;border:0;outline:0;padding:6px 14px}"
                                           "QListWidget::item{height:22px}QListWidget::item:hover{background:%3}"
                                           "QListWidget::item:selected{background:%4;color:%2}")
                                .arg(p.list.name(), p.name.name(), p.rowHover.name(), p.rowSelected.name())
                            + scrollBarStyle(p));
}
