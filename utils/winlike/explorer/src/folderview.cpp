#include "folderview.h"
#include "filelist.h"
#include "location.h"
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
#include <KPropertiesDialog>
#include <QApplication>
#include <QClipboard>
#include <QItemSelectionModel>
#include <QListWidget>
#include <QMimeData>
#include <QStackedWidget>
#include <QVBoxLayout>

namespace {
// Folders are first. When the user reverses the order of the names, Windows
// also puts the folders last. For the other columns the folders stay first.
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
            return a.isDir() == (column == KDirModel::Name || sortOrder() == Qt::AscendingOrder);
        int c = 0;
        if (column == KDirModel::ModifiedTime)
            c = a.time(KFileItem::ModificationTime) < b.time(KFileItem::ModificationTime) ? -1 : a.time(KFileItem::ModificationTime) > b.time(KFileItem::ModificationTime);
        else if (column == KDirModel::Size && !a.isDir())
            c = a.size() < b.size() ? -1 : a.size() > b.size();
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
{
    m_model->dirLister()->setAutoErrorHandlingEnabled(false);
    m_model->dirLister()->setMainWindow(window());
    m_proxy->setSourceModel(m_model);
    m_list->setModel(m_proxy);
    m_list->sortByColumn(KDirModel::Name, Qt::AscendingOrder);
    auto *box = new QVBoxLayout(this);
    box->setContentsMargins(0, 0, 0, 0);
    box->addWidget(m_stack);
    m_stack->addWidget(m_list);
    m_stack->addWidget(m_places);
    m_places->setFrameShape(QFrame::NoFrame);
    setFocusProxy(m_list);
    connect(m_places, &QListWidget::itemActivated, this, [this](QListWidgetItem *i) { open(i->data(Qt::UserRole).toUrl()); });

    auto *h = m_list->header();
    for (int c = 0; c < m_proxy->columnCount(); ++c)
        h->setSectionHidden(c, c != KDirModel::Name && c != KDirModel::ModifiedTime && c != KDirModel::Type && c != KDirModel::Size);
    // The order and the widths of Windows: Name, Date modified, Type, Size.
    h->moveSection(h->visualIndex(KDirModel::ModifiedTime), 1);
    h->moveSection(h->visualIndex(KDirModel::Type), 2);
    h->moveSection(h->visualIndex(KDirModel::Size), 3);
    h->resizeSection(KDirModel::Name, 273);
    h->resizeSection(KDirModel::ModifiedTime, 144);
    h->resizeSection(KDirModel::Type, 120);
    h->resizeSection(KDirModel::Size, 80);

    connect(m_list, &QTreeView::activated, this, &FolderView::activate);
    connect(m_list->selectionModel(), &QItemSelectionModel::selectionChanged, this, &FolderView::selectionChanged);
    connect(m_list, &QWidget::customContextMenuRequested, this, [this](QPoint p) {
        const QModelIndex i = m_list->indexAt(p);
        const bool onFile = i.isValid() && p.x() <= m_list->header()->length();
        if (!onFile)
            m_list->clearSelection();
        Q_EMIT menuRequested(m_list->viewport()->mapToGlobal(p), onFile);
    });
    connect(m_list->names(), &FileDelegate::renamed, this, [this](const QModelIndex &i, const QString &name) {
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
    });
    auto check = [this] {
        if (!m_pendingName.isEmpty())
            selectName(m_pendingName);
        Q_EMIT countChanged();
    };
    connect(m_proxy, &QAbstractItemModel::rowsInserted, this, check);
    connect(m_proxy, &QAbstractItemModel::rowsRemoved, this, check);
    connect(m_proxy, &QAbstractItemModel::modelReset, this, check);
    connect(m_model->dirLister(), &KCoreDirLister::jobError, this, [this](KIO::Job *job) { Q_EMIT failed(job->errorString()); });
}
FolderView::~FolderView() { m_model->dirLister()->stop(); }

QString FolderView::title() const { return m_url.isEmpty() ? QString() : Location::crumbs(m_url).last().name; }

void FolderView::open(const QUrl &url) { arriveAt(url, {}); }
void FolderView::arriveAt(const QUrl &input, const QString &select)
{
    const QUrl url = Location::normal(input);
    const int request = ++m_request; // Only the last request counts.
    auto arrive = [this, url, select] {
        if (m_steps.value(m_at) != url) {
            m_steps = m_steps.mid(0, m_at + 1);
            m_steps.append(url);
            m_at = int(m_steps.size()) - 1;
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
    if (index < 0 || index >= m_steps.size())
        return;
    ++m_request;
    const QUrl from = m_url;
    m_at = index;
    show(m_steps[index]);
    if (from.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash) == m_url)
        selectName(from.fileName());
}
void FolderView::show(const QUrl &url)
{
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
    if (!Location::isVirtual(m_url))
        m_model->dirLister()->openUrl(m_url, KDirLister::Reload);
}

int FolderView::count() const { return Location::isVirtual(m_url) ? m_places->count() : m_proxy->rowCount(); }
KFileItemList FolderView::selectedItems() const
{
    KFileItemList out;
    if (Location::isVirtual(m_url))
        return out; // The hidden list can still have a selection.
    for (const QModelIndex &i : m_list->selectionModel()->selectedRows())
        out.append(i.data(KDirModel::FileItemRole).value<KFileItem>());
    return out;
}
QList<QUrl> FolderView::selectedUrls() const { return selectedItems().urlList(); }
void FolderView::selectAll() { m_list->selectAll(); }
void FolderView::selectNone() { m_list->clearSelection(); }
void FolderView::invertSelection()
{
    if (!Location::isVirtual(m_url) && count() > 0)
        m_list->selectionModel()->select(QItemSelection(m_proxy->index(0, 0), m_proxy->index(count() - 1, 0)),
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
    const KFileItem item = index.data(KDirModel::FileItemRole).value<KFileItem>();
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
    const auto rows = m_list->selectionModel()->selectedRows();
    if (rows.size() == 1) {
        activate(rows.first());
        return;
    }
    for (const QModelIndex &i : rows) // Folders would need tabs or windows.
        if (!i.data(KDirModel::FileItemRole).value<KFileItem>().isDir())
            activate(i);
}
void FolderView::rename()
{
    const auto rows = m_list->selectionModel()->selectedRows();
    if (rows.isEmpty() || Location::isVirtual(m_url))
        return;
    // The proxy and KDirModel allow the edit only for names. The view needs
    // the trigger, because the normal triggers are off.
    m_list->setCurrentIndex(rows.first());
    m_list->edit(rows.first().siblingAtColumn(KDirModel::Name));
}
void FolderView::newFolder()
{
    if (Location::isVirtual(m_url))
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
    const auto rows = m_list->selectionModel()->selectedRows();
    if (rows.isEmpty() || Location::isVirtual(m_url))
        return;
    QMimeData *data = m_proxy->mimeData(rows);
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
    if (!clipboardHasFiles() || Location::isVirtual(m_url))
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
}
void FolderView::setShowsExtensions(bool on)
{
    m_extensions = on;
    m_list->names()->extensions = on;
    m_list->viewport()->update();
}
void FolderView::setPalette10(const WindowPalette &p)
{
    m_list->setPalette10(p);
    m_places->setStyleSheet(QStringLiteral("QListWidget{background:%1;color:%2;border:0;outline:0;padding:6px 14px}"
                                           "QListWidget::item{height:22px}QListWidget::item:hover{background:%3}"
                                           "QListWidget::item:selected{background:%4;color:%2}")
                                .arg(p.list.name(), p.name.name(), p.rowHover.name(), p.rowSelected.name())
                            + scrollBarStyle(p));
}
