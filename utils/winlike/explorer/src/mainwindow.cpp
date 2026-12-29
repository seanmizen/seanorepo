#include "mainwindow.h"
#include "addressbar.h"
#include "addressrow.h"
#include "filelist.h"
#include "folderview.h"
#include "location.h"
#include "navpane.h"
#include "titlebar.h"
#include <KFileItemActions>
#include <KFileItemListProperties>
#include <KIO/FileUndoManager>
#include <KDirModel>
#include <KIO/Global>
#include <KIO/JobUiDelegateFactory>
#include <KTerminalLauncherJob>
#include <KWindowShadow>
#include <QApplication>
#include <QClipboard>
#include <QLineEdit>
#include <QMenu>
#include <QMessageBox>
#include <QMouseEvent>
#include <QPainter>
#include <QSettings>
#include <QShortcut>
#include <QSplitter>
#include <QStackedWidget>
#include <QStandardPaths>
#include <QStyleHints>
#include <QVBoxLayout>
#include <QWindow>

class StatusBar : public QWidget
{
public:
    explicit StatusBar(QWidget *parent)
        : QWidget(parent)
    {
        setFixedHeight(23);
    }
    const WindowPalette *pal = &WindowPalette::dark();
    QStringList parts;

protected:
    void paintEvent(QPaintEvent *) override
    {
        QPainter p(this);
        p.fillRect(rect(), pal->status);
        int x = 14;
        for (const QString &t : parts) {
            const int w = fontMetrics().horizontalAdvance(t);
            p.setPen(pal->statusText);
            p.drawText(QRect(x, 0, w + 1, height()), Qt::AlignVCenter, t);
            x += w + 9;
            p.fillRect(x, 6, 1, 11, QColor(0xf7f7f7));
            x += 10;
        }
    }
};

// Windows shows three digits: "3 bytes", "1.00 KB", "12.3 KB", "123 KB".
static QString sizeText(quint64 bytes)
{
    if (bytes < 1024)
        return bytes == 1 ? QStringLiteral("1 byte") : QStringLiteral("%1 bytes").arg(bytes);
    double v = double(bytes);
    int unit = -1;
    for (; v >= 1000 && unit < 4; ++unit)
        v /= 1024;
    static const char *const units[] = {"KB", "MB", "GB", "TB", "PB"};
    return QLocale().toString(v, 'f', v < 10 ? 2 : v < 100 ? 1 : 0) + QLatin1Char(' ') + QLatin1String(units[unit]);
}

static QSettings settings() { return QSettings(QStringLiteral("winlike"), QStringLiteral("explorer")); }

MainWindow::MainWindow(Theme theme)
    : m_theme(theme)
    , m_commands(new Commands(this))
    , m_title(new TitleBar(m_commands, this))
    , m_row(new AddressRow(this))
    , m_nav(new NavPane(this))
    , m_split(new QSplitter(this))
    , m_stack(new QStackedWidget)
    , m_status(new StatusBar(this))
{
    setWindowFlag(Qt::FramelessWindowHint);
    setMinimumSize(500, 260);
    addCommands();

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
    m_split->setStretchFactor(1, 1);

    QSettings s = settings();
    resize(s.value(QStringLiteral("size"), QSize(1086, 633)).toSize());
    const int nav = s.value(QStringLiteral("navWidth"), 224).toInt();
    m_split->setSizes({nav, width() - nav});
    m_title->setButtons(s.value(QStringLiteral("titleBar"), QStringList{QStringLiteral("properties"), QStringLiteral("newFolder")}).toStringList());
    connect(m_title, &TitleBar::buttonsChanged, this, [](const QStringList &ids) { settings().setValue(QStringLiteral("titleBar"), ids); });
    QList<QUrl> pins;
    for (auto l : {QStandardPaths::DesktopLocation, QStandardPaths::DownloadLocation, QStandardPaths::DocumentsLocation, QStandardPaths::PicturesLocation})
        pins.append(QUrl::fromLocalFile(QStandardPaths::writableLocation(l)));
    m_nav->setPinned(s.contains(QStringLiteral("pinned")) ? QUrl::fromStringList(s.value(QStringLiteral("pinned")).toStringList()) : pins);

    connect(m_nav, &NavPane::navigate, this, [this](const QUrl &u) { view()->open(u); });
    connect(m_row, &AddressRow::navigate, this, [this](const QUrl &u) { view()->open(u); view()->setFocus(); });
    connect(m_row, &AddressRow::step, this, [this](int i) { view()->goToStep(i); });
    connect(m_row, &AddressRow::up, this, [this] { view()->up(); });
    connect(m_row, &AddressRow::searchChanged, this, [this](const QString &t) {
        view()->setSearch(t);
        if (t.isEmpty())
            view()->setFocus();
    });
    connect(m_row, &AddressRow::searchNow, this, [this] { view()->searchNow(); });
    connect(m_row->bar(), &AddressBar::stop, this, [this] { view()->stopSearch(); });
    connect(m_row->bar(), &AddressBar::refresh, this, [this] { view()->reload(); });
    connect(m_row->bar(), &AddressBar::invalidText, this,
            [this](const QString &t) { showError(QStringLiteral("Cannot find '%1'. Check the spelling and try again.").arg(t)); });
    connect(QApplication::clipboard(), &QClipboard::dataChanged, m_commands, &Commands::changed);
    connect(KIO::FileUndoManager::self(), &KIO::FileUndoManager::undoAvailable, m_commands, &Commands::changed);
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
    auto *v = new FolderView;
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
    v->setTextPaneWidth(settings().value(QStringLiteral("textPaneWidth"), v->textPaneWidth()).toInt());
    connect(v, &FolderView::textPaneResized, this, [this, v](int w) {
        settings().setValue(QStringLiteral("textPaneWidth"), w);
        for (FolderView *other : m_views)
            if (other != v)
                other->setTextPaneWidth(w);
    });
    connect(v, &FolderView::failed, this, &MainWindow::showError);
    connect(v, &FolderView::menuRequested, this, &MainWindow::showMenu);
    v->setShowsHidden(settings().value(QStringLiteral("hidden"), false).toBool());
    v->setShowsExtensions(settings().value(QStringLiteral("extensions"), true).toBool());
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
    m_row->setState(view()->url(), view()->steps(), view()->stepIndex());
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
    auto add = [this](const char *id, const char *text, QList<QKeySequence> keys, std::function<void()> run,
                      std::function<bool()> enabled = [] { return true; }, std::function<bool()> checked = {}) {
        m_commands->add({QString::fromLatin1(id), QString::fromUtf8(text), keys, run, enabled, checked});
        for (const QKeySequence &k : keys)
            connect(new QShortcut(k, this), &QShortcut::activated, this, [this, id = QString::fromLatin1(id)] { m_commands->run(id); });
    };
    add("back", "Back", {Qt::ALT | Qt::Key_Left, Qt::Key_Backspace}, [this] { view()->goToStep(view()->stepIndex() - 1); },
        [this] { return view() && view()->stepIndex() > 0; });
    add("forward", "Forward", {Qt::ALT | Qt::Key_Right}, [this] { view()->goToStep(view()->stepIndex() + 1); },
        [this] { return view() && view()->stepIndex() + 1 < view()->steps().size(); });
    add("up", "Up", {Qt::ALT | Qt::Key_Up}, [this] { view()->up(); }, [this] { return view() && view()->canGoUp(); });
    add("refresh", "Refresh", {Qt::Key_F5, Qt::CTRL | Qt::Key_R}, [this] { view()->reload(); }, real);
    add("open", "Open", {}, [this] { view()->openSelected(); }, some);
    add("cut", "Cut", {Qt::CTRL | Qt::Key_X}, [this] { view()->copy(true); }, some);
    add("copy", "Copy", {Qt::CTRL | Qt::Key_C}, [this] { view()->copy(false); }, some);
    add("copyPath", "Copy path", {Qt::CTRL | Qt::SHIFT | Qt::Key_C},
        [this] {
            QStringList out;
            for (const KFileItem &i : view()->selectedItems())
                out.append(Location::toText(i.url()));
            QApplication::clipboard()->setText(out.join(QLatin1Char('\n')));
        },
        some);
    add("paste", "Paste", {Qt::CTRL | Qt::Key_V}, [this] { view()->paste(); }, [this, real] { return real() && !view()->isSearch() && FolderView::clipboardHasFiles(); });
    add("undo", "Undo", {Qt::CTRL | Qt::Key_Z}, [] { KIO::FileUndoManager::self()->undo(); },
        [] { return KIO::FileUndoManager::self()->isUndoAvailable(); });
    add("delete", "Delete", {Qt::Key_Delete, Qt::CTRL | Qt::Key_D}, [this] { view()->remove(false); }, some);
    add("deletePermanently", "Permanently delete", {Qt::SHIFT | Qt::Key_Delete}, [this] { view()->remove(true); }, some);
    add("rename", "Rename", {Qt::Key_F2}, [this] { view()->rename(); }, one);
    add("newFolder", "New folder", {Qt::CTRL | Qt::SHIFT | Qt::Key_N}, [this] { view()->newFolder(); }, [this, real] { return real() && !view()->isSearch(); });
    add("properties", "Properties", {Qt::ALT | Qt::Key_Return}, [this] { view()->properties(); }, real);
    add("selectAll", "Select all", {Qt::CTRL | Qt::Key_A}, [this] { view()->selectAll(); }, real);
    add("selectNone", "Select none", {}, [this] { view()->selectNone(); }, some);
    add("invertSelection", "Invert selection", {}, [this] { view()->invertSelection(); }, real);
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
    for (auto [id, text, column] : {std::tuple{"sortName", "Name", int(KDirModel::Name)}, {"sortDate", "Date modified", int(KDirModel::ModifiedTime)},
                                    {"sortType", "Type", int(KDirModel::Type)}, {"sortSize", "Size", int(KDirModel::Size)}})
        add(id, text, {}, [this, column = column] { sortBy(column, view()->list()->header()->sortIndicatorOrder()); }, real,
            [this, column = column] { return view()->list()->header()->sortIndicatorSection() == column; });
    for (auto [id, text, order] : {std::tuple{"sortUp", "Ascending", Qt::AscendingOrder}, {"sortDown", "Descending", Qt::DescendingOrder}})
        add(id, text, {}, [this, order = order] { sortBy(view()->list()->header()->sortIndicatorSection(), order); }, real,
            [this, order = order] { return view()->list()->header()->sortIndicatorOrder() == order; });
    add("terminal", "Open in Terminal", {},
        [this] {
            auto *job = new KTerminalLauncherJob(QString());
            job->setWorkingDirectory(view()->url().toLocalFile());
            job->setUiDelegate(KIO::createDefaultJobUiDelegate(KJobUiDelegate::AutoHandlingEnabled, this));
            job->start();
        },
        [this, real] { return real() && view()->url().isLocalFile(); });
    add("openInNewWindow", "Open in new window", {}, [this] { openWindow(view()->selectedItems().first().targetUrl()); },
        [this, one] { return one() && view()->selectedItems().first().isDir(); });
    add("openFileLocation", "Open file location", {}, [this] { view()->openFileLocation(); }, [this, one] { return one() && view()->isSearch(); });
    add("newWindow", "Open new window", {Qt::CTRL | Qt::Key_N}, [this] { openWindow(view()->url()); });
    add("close", "Close", {Qt::CTRL | Qt::Key_W}, [this] { closeView(m_current); });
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
        const KFileItemList sel = view()->selectedItems();
        QStringList parts{n == 1 ? QStringLiteral("1 item") : QStringLiteral("%1 items").arg(n)};
        if (!sel.isEmpty()) {
            QString t = sel.size() == 1 ? QStringLiteral("1 item selected") : QStringLiteral("%1 items selected").arg(sel.size());
            KIO::filesize_t bytes = 0;
            bool files = true;
            for (const KFileItem &i : sel) {
                files = files && !i.isDir();
                bytes += i.isDir() ? 0 : i.size();
            }
            if (files) // Windows gives no size if a folder is selected.
                t += QStringLiteral("  ") + sizeText(bytes);
            parts.append(t);
        }
        m_status->parts = parts;
        m_status->update();
    });
}
void MainWindow::openWindow(const QUrl &url)
{
    auto *w = new MainWindow(m_theme);
    w->setAttribute(Qt::WA_DeleteOnClose);
    w->addView(url);
    w->show();
}
void MainWindow::sortBy(int column, Qt::SortOrder order)
{
    view()->list()->sortByColumn(column, order);
    Q_EMIT m_commands->changed();
}
QString MainWindow::statusText() const { return m_status->parts.join(QStringLiteral(" | ")); }

// The order of Windows: open, the entries of other programs, the clipboard,
// change, Properties. The look comes from the style of the desktop.
void MainWindow::showMenu(QPoint global, bool onFile)
{
    QMenu m(this);
    KFileItemActions actions; // it owns entries of m, so it must live as long
    fillMenu(&m, &actions, onFile, QGuiApplication::keyboardModifiers() & Qt::ShiftModifier);
    m.exec(global);
}
void MainWindow::fillMenu(QMenu *menu, KFileItemActions *actions, bool onFile, bool more)
{
    auto putIn = [this](QMenu *m, const char *id) {
        const Command *c = m_commands->find(QString::fromLatin1(id));
        QAction *a = m->addAction(c->text, this, [this, id] { m_commands->run(QString::fromLatin1(id)); });
        a->setEnabled(c->enabled());
        if (c->checked) {
            a->setCheckable(true);
            a->setChecked(c->checked());
        }
        return a;
    };
    auto put = [&](const char *id) { return putIn(menu, id); };
    if (onFile) {
        const KFileItemList items = view()->selectedItems();
        menu->setDefaultAction(put("open"));
        if (items.size() == 1 && items.first().isDir())
            put("openInNewWindow");
        if (view()->isSearch())
            put("openFileLocation");
        actions->setItemListProperties(KFileItemListProperties(items));
        actions->setParentWidget(this);
        if (!items.isEmpty() && !items.first().isDir())
            actions->insertOpenWithActionsTo(nullptr, menu, {});
        // Compress, Extract and the others. The program that does the work
        // gives the entry, so it goes when the program goes.
        actions->addActionsTo(menu);
        menu->addSeparator();
        put("cut");
        put("copy");
        if (more) // Windows shows it with Shift only
            put("copyPath");
        menu->addSeparator();
        put("delete");
        put("rename");
    } else {
        QMenu *show = menu->addMenu(QStringLiteral("View"));
        putIn(show, "extensions");
        putIn(show, "hidden");
        QMenu *sort = menu->addMenu(QStringLiteral("Sort by"));
        for (const char *id : {"sortName", "sortDate", "sortType", "sortSize"})
            putIn(sort, id);
        sort->addSeparator();
        putIn(sort, "sortUp");
        putIn(sort, "sortDown");
        put("refresh");
        menu->addSeparator();
        put("paste");
        if (m_commands->isEnabled(QStringLiteral("undo")))
            put("undo");
        put("terminal");
        menu->addSeparator();
        put("newFolder");
    }
    menu->addSeparator();
    put("properties");
    // KDE adds its own lines, so two can be together.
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
    auto *b = new QMessageBox(QMessageBox::Warning, QStringLiteral("File Explorer"), message, QMessageBox::Ok, this);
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
    m_status->pal = &p;
    m_status->update();
    m_split->setStyleSheet(QStringLiteral("QSplitter::handle{background:%1}").arg(p.line.name()));
    for (FolderView *v : m_views)
        v->setPalette10(p);
    QPalette own = palette();
    own.setColor(QPalette::Window, p.edge);
    setPalette(own);
}
void MainWindow::paintEvent(QPaintEvent *)
{
    if (!isMaximized())
        QPainter(this).fillRect(rect(), palette().color(QPalette::Window)); // the 1 px border
}
void MainWindow::changeEvent(QEvent *e)
{
    if (e->type() == QEvent::WindowStateChange) {
        const int b = isMaximized() || isFullScreen() ? 0 : 1;
        layout()->setContentsMargins(b, b, b, b);
    }
    if (e->type() == QEvent::ActivationChange || e->type() == QEvent::WindowStateChange)
        m_title->update();
    QWidget::changeEvent(e);
}
void MainWindow::closeEvent(QCloseEvent *e)
{
    QSettings s = settings();
    if (!isMaximized())
        s.setValue(QStringLiteral("size"), size());
    s.setValue(QStringLiteral("navWidth"), m_split->sizes().first());
    QWidget::closeEvent(e);
}
void MainWindow::showEvent(QShowEvent *e)
{
    QWidget::showEvent(e);
    applyShadow();
}
void MainWindow::applyShadow()
{
    // A window without a frame has no shadow. The window manager draws the one
    // that we describe here.
    if (m_shadow || !windowHandle())
        return;
    constexpr int R = 16;
    QImage im(2 * R + 1, 2 * R + 1, QImage::Format_ARGB32_Premultiplied);
    im.fill(Qt::transparent);
    for (int y = 0; y < im.height(); ++y)
        for (int x = 0; x < im.width(); ++x) {
            const double d = std::hypot(x - R, y - R) / R;
            const double a = d >= 1 ? 0 : 0.32 * (1 - d) * (1 - d);
            im.setPixelColor(x, y, QColor::fromRgbF(0, 0, 0, float(a)));
        }
    auto tile = [&](int x, int y, int w, int h) {
        auto t = KWindowShadowTile::Ptr::create();
        t->setImage(im.copy(x, y, w, h));
        return t;
    };
    m_shadow = new KWindowShadow(this);
    m_shadow->setTopLeftTile(tile(0, 0, R, R));
    m_shadow->setTopTile(tile(R, 0, 1, R));
    m_shadow->setTopRightTile(tile(R + 1, 0, R, R));
    m_shadow->setRightTile(tile(R + 1, R, R, 1));
    m_shadow->setBottomRightTile(tile(R + 1, R + 1, R, R));
    m_shadow->setBottomTile(tile(R, R + 1, 1, R));
    m_shadow->setBottomLeftTile(tile(0, R + 1, R, R));
    m_shadow->setLeftTile(tile(0, R, R, 1));
    m_shadow->setPadding(QMargins(R, R, R, R));
    m_shadow->setWindow(windowHandle());
    m_shadow->create();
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
bool MainWindow::eventFilter(QObject *o, QEvent *e)
{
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
