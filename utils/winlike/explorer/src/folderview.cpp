#include "folderview.h"
#include "filelist.h"
#include "location.h"
#include "results.h"
#include "search.h"
#include <KDirLister>
#include <KDirModel>
#include <KDirSortFilterProxyModel>
#include <KIO/CopyJob>
#include <KIO/DeleteOrTrashJob>
#include <KIO/FileUndoManager>
#include <KIO/JobUiDelegateFactory>
#include <KIO/MkdirJob>
#include <KIO/OpenUrlJob>
#include <KIO/Paste>
#include <KIO/PasteJob>
#include <KIO/StatJob>
#include <KJobWidgets>
#include <KIO/RenameFileDialog>
#include <KPropertiesDialog>
#include <KUrlMimeData>
#include <QApplication>
#include <QClipboard>
#include <QItemSelectionModel>
#include <QListWidget>
#include <QMimeData>
#include <QKeyEvent>
#include <QSplitter>
#include <QStackedWidget>
#include <QTimer>
#include <QVBoxLayout>

namespace {
// Folders are first. When the user reverses the order, Windows puts them last,
// but not when the type is the order.
class SortedFiles : public KDirSortFilterProxyModel
{
public:
    using KDirSortFilterProxyModel::KDirSortFilterProxyModel;

protected:
    bool lessThan(const QModelIndex &l, const QModelIndex &r) const override
    {
        const KFileItem a = l.data(KDirModel::FileItemRole).value<KFileItem>(), b = r.data(KDirModel::FileItemRole).value<KFileItem>();
        const int column = l.column();
        if (a.isDir() != b.isDir())
            return a.isDir() == (column != KDirModel::Type || sortOrder() == Qt::AscendingOrder);
        int c = 0;
        if (column == KDirModel::ModifiedTime)
            c = a.time(KFileItem::ModificationTime) < b.time(KFileItem::ModificationTime) ? -1 : a.time(KFileItem::ModificationTime) > b.time(KFileItem::ModificationTime);
        else if (column == KDirModel::Size && !a.isDir())
            c = a.size() < b.size() ? -1 : a.size() > b.size();
        else if (column == NameResults::Folder)
            c = Location::compareNames(l.data().toString(), r.data().toString());
        else if (column == KDirModel::Type)
            c = Location::compareNames(a.mimeComment(), b.mimeComment());
        return (c ? c : Location::compareNames(a.name(), b.name())) < 0;
    }
};
}

FolderView::FolderView(QWidget *parent)
    : QWidget(parent)
    , m_model(new KDirModel(this))
    , m_proxy(new SortedFiles(this))
    , m_stack(new QStackedWidget(this))
    , m_list(new FileList(this))
    , m_places(new QListWidget(this))
    , m_split(new QSplitter(this))
    , m_delay(new QTimer(this))
    , m_search(new Search(this))
    , m_names(new NameResults(this))
    , m_namesProxy(new SortedFiles(this))
    , m_found(new FileList(this))
    , m_text(new TextPane(this))
{
    m_model->dirLister()->setAutoErrorHandlingEnabled(false);
    m_model->dirLister()->setMainWindow(window());
    m_proxy->setSourceModel(m_model);
    m_list->setModel(m_proxy);
    m_namesProxy->setSourceModel(m_names);
    m_found->setModel(m_namesProxy);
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
    auto check = [this] {
        if (!m_pendingName.isEmpty())
            selectName(m_pendingName);
        Q_EMIT countChanged();
    };
    for (QAbstractItemModel *m : {static_cast<QAbstractItemModel *>(m_proxy), static_cast<QAbstractItemModel *>(m_namesProxy)}) {
        connect(m, &QAbstractItemModel::rowsInserted, this, check);
        connect(m, &QAbstractItemModel::rowsRemoved, this, check);
        connect(m, &QAbstractItemModel::modelReset, this, check);
    }

    m_delay->setSingleShot(true);
    m_delay->setInterval(250);
    connect(m_delay, &QTimer::timeout, this, &FolderView::searchNow);
    connect(m_search, &Search::namesFound, m_names, &NameResults::add);
    connect(m_search, &Search::textFound, this, [this](const QList<TextMatch> &m) {
        m_text->results()->add(m);
        showSearchState();
    });
    connect(m_search, &Search::failed, this, &FolderView::failed);
    connect(m_search, &Search::stateChanged, this, &FolderView::showSearchState);
    connect(m_split, &QSplitter::splitterMoved, this, [this] {
        m_textWidth = m_text->width();
        Q_EMIT textPaneResized(m_textWidth);
    });
    connect(m_text->list(), &QTreeView::activated, this, &FolderView::activate);
    connect(m_text->list()->selectionModel(), &QItemSelectionModel::selectionChanged, this, &FolderView::selectionChanged);
    connect(m_text->list(), &QWidget::customContextMenuRequested, this, [this](QPoint p) {
        m_textActive = true;
        if (m_text->list()->indexAt(p).isValid())
            Q_EMIT menuRequested(m_text->list()->viewport()->mapToGlobal(p), true);
    });
    m_text->list()->installEventFilter(this);
    connect(m_model->dirLister(), &KCoreDirLister::jobError, this, [this](KIO::Job *job) { Q_EMIT failed(job->errorString()); });
}
void FolderView::setUpList(FileList *list)
{
    auto *h = list->header();
    for (int c = 0; c < list->model()->columnCount(); ++c)
        h->setSectionHidden(c, c != KDirModel::Name && c != KDirModel::ModifiedTime && c != KDirModel::Type && c != KDirModel::Size && c != NameResults::Folder);
    // The order and the widths of Windows: Name, Date modified, Type, Size.
    h->moveSection(h->visualIndex(KDirModel::ModifiedTime), 1);
    h->moveSection(h->visualIndex(KDirModel::Type), 2);
    h->moveSection(h->visualIndex(KDirModel::Size), 3);
    h->resizeSection(KDirModel::Name, 273);
    h->resizeSection(KDirModel::ModifiedTime, 144);
    h->resizeSection(KDirModel::Type, 120);
    h->resizeSection(KDirModel::Size, 80);
    if (h->count() > NameResults::Folder)
        h->resizeSection(NameResults::Folder, 240);
    list->sortByColumn(KDirModel::Name, Qt::AscendingOrder);
    list->installEventFilter(this);

    connect(list, &QTreeView::activated, this, &FolderView::activate);
    connect(list->selectionModel(), &QItemSelectionModel::selectionChanged, this, &FolderView::selectionChanged);
    connect(list, &QWidget::customContextMenuRequested, this, [this, list](QPoint p) {
        const QModelIndex i = list->indexAt(p);
        const bool onFile = i.isValid() && p.x() <= list->header()->length();
        if (!onFile)
            list->clearSelection();
        Q_EMIT menuRequested(list->viewport()->mapToGlobal(p), onFile);
    });
    connect(list->names(), &FileDelegate::renamed, this, [this](const QModelIndex &i, const QString &name) {
        const KFileItem item = i.data(KDirModel::FileItemRole).value<KFileItem>();
        if (name.isEmpty() || name == item.name())
            return;
        if (name.contains(QLatin1Char('/')) || name == QLatin1String(".") || name == QLatin1String("..")) {
            Q_EMIT failed(QStringLiteral("A file name cannot contain '/'."));
            return;
        }
        const QUrl from = item.url();
        QUrl target = from.adjusted(QUrl::RemoveFilename);
        target.setPath(target.path() + name);
        auto *job = KIO::moveAs(from, target);
        KJobWidgets::setWindow(job, window());
        KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Rename, {from}, target, job);
        connect(job, &KJob::result, this, [this, job, from, target] {
            if (job->error())
                return;
            m_names->rename(from, target);
            m_text->results()->remove(from); // its lines have the old name
        });
    });
}
FolderView::~FolderView()
{
    m_search->disconnect(this);
    m_model->dirLister()->stop();
}

QString FolderView::title() const
{
    if (m_url.isEmpty())
        return {};
    const QString name = Location::crumbs(m_url).last().name;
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
        m_text->setVisible(Search::canSearchText(m_url));
        setTextPaneWidth(m_textWidth);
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
    m_text->results()->clear();
    m_text->setVisible(Search::canSearchText(m_url));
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
    m_text->setTitle(on && !t->matches() ? QStringLiteral("Text in files: working on it...") : title);
    m_found->setMessage(!isSearch() ? QString() : on ? QStringLiteral("Working on it...") : QStringLiteral("No items match your search."));
    Q_EMIT searchStateChanged();
}
void FolderView::setTextPaneWidth(int w)
{
    m_textWidth = w;
    if (m_text->isVisibleTo(m_split))
        m_split->setSizes({qMax(1, m_split->width() - w - 1), w});
}
void FolderView::openFileLocation()
{
    const KFileItemList items = selectedItems();
    if (items.size() == 1)
        arriveAt(items.first().url().adjusted(QUrl::RemoveFilename), items.first().name());
}
void FolderView::removeResults(const QList<QUrl> &urls)
{
    for (const QUrl &u : urls) {
        m_names->remove(u);
        m_text->results()->remove(u);
    }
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
bool FolderView::eventFilter(QObject *o, QEvent *e)
{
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
    const int request = ++m_request; // Only the last request counts.
    auto arrive = [this, url, select] {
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
        arrive();
        return;
    }
    auto *job = KIO::stat(url, KIO::StatJob::SourceSide, KIO::StatDefaultDetails, KIO::HideProgressInfo);
    KJobWidgets::setWindow(job, window());
    connect(job, &KJob::result, this, [this, job, url, request, arrive] {
        if (request != m_request)
            return;
        if (job->error()) {
            Q_EMIT failed(QStringLiteral("Cannot find '%1'. Check the spelling and try again.").arg(Location::toText(url)));
        } else if (job->statResult().isDir()) {
            arrive();
        } else { // The address of a file opens the file, as in Windows.
            auto *run = new KIO::OpenUrlJob(url);
            run->setUiDelegate(KIO::createDefaultJobUiDelegate(KJobUiDelegate::AutoHandlingEnabled, window()));
            run->start();
        }
    });
}
void FolderView::goToStep(int index)
{
    if (index < 0 || index >= steps().size())
        return;
    ++m_request;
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
    if (from.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash) == m_url)
        selectName(from.fileName());
}
void FolderView::show(const QUrl &url)
{
    setSearch({});
    m_url = url;
    m_pendingName.clear();
    m_pendingEdit = false;
    if (Location::isVirtual(url)) {
        m_model->dirLister()->stop();
        m_places->clear();
        if (url == Location::thisPc())
            for (const Crumb &c : Location::thisPcChildren()) {
                auto *i = new QListWidgetItem(QIcon::fromTheme(QStringLiteral("folder")), c.name, m_places);
                i->setData(Qt::UserRole, c.url);
            }
        m_stack->setCurrentWidget(m_places);
        setFocusProxy(m_places);
    } else {
        m_stack->setCurrentWidget(m_list);
        setFocusProxy(m_list);
        m_model->dirLister()->openUrl(url);
    }
    m_list->scrollToTop();
    Q_EMIT locationChanged();
    Q_EMIT countChanged();
}
bool FolderView::canGoUp() const { return !m_url.isEmpty() && Location::crumbs(m_url).size() > 1; }
void FolderView::up()
{
    if (!canGoUp())
        return;
    const auto c = Location::crumbs(m_url);
    arriveAt(c[c.size() - 2].url, m_url.fileName());
}
void FolderView::reload()
{
    if (isSearch())
        searchNow();
    else if (!Location::isVirtual(m_url))
        m_model->dirLister()->openUrl(m_url, KDirLister::Reload);
}

int FolderView::count() const { return Location::isVirtual(m_url) ? m_places->count() : list()->model()->rowCount(); }
KFileItemList FolderView::selectedItems() const
{
    KFileItemList out;
    if (Location::isVirtual(m_url))
        return out; // The hidden list can still have a selection.
    if (isSearch() && m_textActive)
        return m_text->selectedItems();
    for (const QModelIndex &i : list()->selectionModel()->selectedRows())
        out.append(i.data(KDirModel::FileItemRole).value<KFileItem>());
    return out;
}
QList<QUrl> FolderView::selectedUrls() const { return selectedItems().urlList(); }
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
    for (int r = 0; r < m_proxy->rowCount(); ++r) {
        const QModelIndex i = m_proxy->index(r, 0);
        if (i.data(KDirModel::FileItemRole).value<KFileItem>().name() != name)
            continue;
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
    openItem(index.data(KDirModel::FileItemRole).value<KFileItem>());
}
void FolderView::openItem(const KFileItem &item)
{
    if (item.isNull())
        return;
    if (item.isDir()) {
        open(item.targetUrl());
        return;
    }
    auto *job = new KIO::OpenUrlJob(item.targetUrl(), item.mimetype());
    job->setUiDelegate(KIO::createDefaultJobUiDelegate(KJobUiDelegate::AutoHandlingEnabled, window()));
    job->start();
}
void FolderView::openSelected()
{
    const KFileItemList items = selectedItems();
    for (const KFileItem &i : items) // Two folders would need tabs or windows.
        if (items.size() == 1 || !i.isDir())
            openItem(i);
}
void FolderView::rename()
{
    if (isSearch() && m_textActive) { // A line of text is no place to type a name.
        const KFileItemList items = selectedItems();
        if (items.isEmpty())
            return;
        auto *d = new KIO::RenameFileDialog(items, window());
        d->setAttribute(Qt::WA_DeleteOnClose);
        connect(d, &KIO::RenameFileDialog::renamingFinished, this, &FolderView::searchNow);
        d->open();
        return;
    }
    const auto rows = list()->selectionModel()->selectedRows();
    if (rows.isEmpty() || Location::isVirtual(m_url))
        return;
    // The proxy and KDirModel allow the edit only for names. The view needs
    // the trigger, because the normal triggers are off.
    list()->setCurrentIndex(rows.first());
    list()->edit(rows.first().siblingAtColumn(KDirModel::Name));
}
void FolderView::newFolder()
{
    if (Location::isVirtual(m_url) || isSearch())
        return;
    QStringList used;
    for (const KFileItem &i : m_model->dirLister()->items(KCoreDirLister::AllItems))
        used.append(i.name());
    QString name = QStringLiteral("New folder");
    for (int n = 2; used.contains(name, Qt::CaseInsensitive); ++n)
        name = QStringLiteral("New folder (%1)").arg(n);
    QUrl url = m_url;
    url.setPath(m_url.path() + (m_url.path().endsWith(QLatin1Char('/')) ? QString() : QStringLiteral("/")) + name);
    auto *job = KIO::mkdir(url);
    KJobWidgets::setWindow(job, window());
    KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Mkdir, {}, url, job);
    connect(job, &KJob::result, this, [this, job] {
        if (job->error())
            Q_EMIT failed(job->errorString());
    });
    m_pendingEdit = true;
    selectName(name);
}
void FolderView::copy(bool cut)
{
    const KFileItemList items = selectedItems();
    if (items.isEmpty())
        return;
    QList<QUrl> local;
    for (const KFileItem &i : items)
        local.append(i.mostLocalUrl());
    auto *data = new QMimeData;
    KUrlMimeData::setUrls(items.urlList(), local, data);
    KIO::setClipboardDataCut(data, cut);
    QApplication::clipboard()->setMimeData(data);
}
bool FolderView::clipboardHasFiles()
{
    const QMimeData *d = QApplication::clipboard()->mimeData();
    return d && d->hasUrls();
}
void FolderView::paste()
{
    if (!clipboardHasFiles() || Location::isVirtual(m_url) || isSearch())
        return;
    auto *job = KIO::paste(QApplication::clipboard()->mimeData(), m_url);
    KJobWidgets::setWindow(job, window());
    connect(job, &KIO::PasteJob::copyJobStarted, this, [](KIO::CopyJob *c) { KIO::FileUndoManager::self()->recordCopyJob(c); });
}
void FolderView::remove(bool permanently)
{
    const QList<QUrl> urls = selectedUrls();
    if (urls.isEmpty())
        return;
    using Ask = KIO::AskUserActionInterface;
    // KDE asks before a permanent delete, always.
    auto *job = new KIO::DeleteOrTrashJob(urls, permanently ? Ask::Delete : Ask::Trash,
                                          permanently ? Ask::ForceConfirmation : Ask::DefaultConfirmation, this);
    KJobWidgets::setWindow(job, window());
    if (isSearch())
        connect(job, &KJob::result, this, [this, job, urls] {
            if (!job->error())
                removeResults(urls);
        });
    job->start();
}
void FolderView::properties()
{
    KFileItemList items = selectedItems();
    if (items.isEmpty() && !Location::isVirtual(m_url))
        items.append(m_model->dirLister()->rootItem());
    if (!items.isEmpty() && !items.first().isNull())
        KPropertiesDialog::showDialog(items, window(), false);
}

bool FolderView::showsHidden() const { return m_model->dirLister()->showHiddenFiles(); }
void FolderView::setShowsHidden(bool on)
{
    m_model->dirLister()->setShowHiddenFiles(on);
    m_model->dirLister()->emitChanges();
    if (isSearch())
        searchNow();
}
void FolderView::setShowsExtensions(bool on)
{
    m_extensions = on;
    for (FileList *l : {m_list, m_found}) {
        l->names()->extensions = on;
        l->viewport()->update();
    }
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
