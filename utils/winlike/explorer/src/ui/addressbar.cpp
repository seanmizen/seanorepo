#include "addressbar.h"
#include "crumbmenu.h"
#include "draglabel.h"
#include "dropping.h"
#include "filelist.h"
#include "glyphs.h"
#include "historylist.h"
#include "partbutton.h"
#include "plaintext.h"
#include <QAbstractItemView>
#include <QApplication>
#include <QClipboard>
#include <QCompleter>
#include <QContextMenuEvent>
#include <QLineEdit>
#include <QMenu>
#include <QMouseEvent>
#include <QPainter>
#include <QScreen>
#include <QStyle>
#include <algorithm>
#include <memory>

// Measured on Windows 10 at 100% (docs/spec.md). All x values are from the
// left edge of the bar.
static constexpr int IconX = 5, RootX = 21, ChevronWidth = 14, PadLeft = 5, PadRight = 4;
static constexpr int HistoryWidth = 17, RefreshWidth = 19, BlankMin = 40, EditTextX = 25;

AddressBar::AddressBar(Files *files, QWidget *parent)
    : QWidget(parent)
    , m_files(files)
    , m_menu(new CrumbMenu(this))
    , m_edit(new QLineEdit(this))
    , m_completer(new QCompleter(&m_suggestions, this))
    , m_folders(files->suggestions(this))
    , m_list(new HistoryList(m_edit, this))
{
    setFixedHeight(Height);
    setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
    setMouseTracking(true);
    setAccessibleName(QStringLiteral("Address"));

    m_edit->setAccessibleName(QStringLiteral("Address"));
    m_edit->setFrame(false);
    usePlainStyle(m_edit);
    usePlainStyle(m_completer->popup());
    m_edit->setTextMargins(-2, 0, 0, 0); // QLineEdit adds 2 px of its own.
    m_edit->installEventFilter(this);
    setAcceptDrops(true);
    m_edit->hide();
    m_completer->setCompletionMode(QCompleter::UnfilteredPopupCompletion);
    m_completer->popup()->setItemDelegate(new PathDelegate(m_completer->popup()));
    m_completer->setMaxVisibleItems(14);
    m_completer->setWidget(m_edit);
    connect(m_edit, &QLineEdit::textEdited, this, [this](const QString &text) {
        m_changed = true;
        m_shown = QUrl();
        tellParts();
        update();
        suggest(text);
    });
    connect(m_list, &HistoryList::moved, this, &AddressBar::showPlace);
    connect(m_list, &HistoryList::chosen, this, [this](const Crumb &c) {
        cancelEdit();
        Q_EMIT navigate(c.url);
    });
    connect(m_list, &HistoryList::entered, this, [this] { accept(m_edit->text()); });
    connect(m_list, &HistoryList::cancelled, this, [this] { showPlace({m_files->toText(m_url), m_url}); });
    connect(m_list, &HistoryList::closed, this, [this] {
        m_hot = hitTest(mapFromGlobal(QCursor::pos()));
        update();
    });
    connect(m_completer, qOverload<const QString &>(&QCompleter::activated), this, &AddressBar::accept);
    connect(m_completer, qOverload<const QString &>(&QCompleter::highlighted), m_edit, &QLineEdit::setText);
    // A slow place gives its names later.
    connect(m_folders, &Suggestions::more, this, [this] {
        if (isEditing())
            suggest(m_edit->text());
    });

    connect(m_menu, &CrumbMenu::chosen, this, &AddressBar::navigate);
    connect(m_menu, &CrumbMenu::closed, this, [this] {
        if (m_listTask)
            m_listTask->cancel();
        m_open = {};
        m_hot = hitTest(mapFromGlobal(QCursor::pos()));
        update();
    });
    connect(m_menu, &CrumbMenu::pointerOutside, this, [this](QPoint g) {
        const Hit h = hitTest(mapFromGlobal(g));
        if ((h.part == Chevron || h.part == Root) && h != m_open)
            openMenu(h);
    });
    connect(m_menu, &CrumbMenu::step, this, [this](int d) {
        QList<Hit> all{{Root, -1}};
        for (int i = m_first; i < m_crumbs.size(); ++i)
            if (!chevronRect(i).isEmpty())
                all.append({Chevron, i});
        const qsizetype n = all.size();
        openMenu(all[(all.indexOf(m_open) + d + n) % n]);
    });
    setPalette10(m_pal);
}

AddressBar::~AddressBar()
{
    disconnect(m_menu, nullptr, this, nullptr);
    disconnect(m_list, nullptr, this, nullptr);
}

void AddressBar::setPalette10(const Palette &p)
{
    m_pal = p;
    m_list->setPalette10(p);
    m_edit->setStyleSheet(QStringLiteral("QLineEdit{background:%1;color:%2;border:0;selection-background-color:%3;selection-color:#fff}")
                              .arg(p.band.name(), p.text.name(), p.selection.name()));
    m_completer->popup()->setStyleSheet(QStringLiteral("QAbstractItemView{background:%1;color:%2;border:1px solid #0078d7;selection-background-color:%3;selection-color:#fff}")
                                            .arg(p.band.name(), p.text.name(), p.selection.name()));
    update();
}

void AddressBar::setUrl(const QUrl &url)
{
    m_url = Location::normal(url);
    m_searching = false;
    m_crumbs = m_files->crumbs(m_url);
    m_history.removeIf([this](const Crumb &c) { return c.url == m_url; });
    m_history.prepend({m_files->toText(m_url), m_url});
    while (m_history.size() > 25)
        m_history.removeLast();
    m_menu->hide();
    cancelEdit();
    checkSubfolders();
    layoutCrumbs();
}

void AddressBar::placesChanged()
{
    if (m_url.isEmpty() || m_searching || m_files->crumbs(m_url) == m_crumbs)
        return;
    m_crumbs = m_files->crumbs(m_url);
    m_hot = m_down = {};
    layoutCrumbs();
}
void AddressBar::setSearching(bool on)
{
    if (on == m_searching)
        return;
    m_searching = on;
    m_crumbs = m_files->crumbs(m_url);
    if (on)
        m_crumbs = {{QStringLiteral("Search Results in %1").arg(m_crumbs.last().name), m_url}};
    m_menu->hide();
    m_hot = m_down = {};
    layoutCrumbs();
}

void AddressBar::setBusy(bool on)
{
    if (on == m_busy)
        return;
    m_busy = on;
    if (on)
        m_busySince.start();
    tellParts();
    moveBusy();
    update();
}
void AddressBar::moveBusy()
{
    m_busy && isVisible() ? m_busyTimer.start(BusyStep, this) : m_busyTimer.stop();
}
void AddressBar::timerEvent(QTimerEvent *e)
{
    if (e->timerId() != m_busyTimer.timerId())
        return QWidget::timerEvent(e);
    if (!showsBusy())
        return;
    // The user can turn animations off. Then the bar is there, but still.
    if (!style()->styleHint(QStyle::SH_Widget_Animation_Duration, nullptr, this))
        m_busyTimer.stop();
    update();
}
void AddressBar::showEvent(QShowEvent *e)
{
    moveBusy();
    QWidget::showEvent(e);
}
void AddressBar::hideEvent(QHideEvent *e)
{
    moveBusy();
    QWidget::hideEvent(e);
}
bool AddressBar::showsBusy() const { return m_busy && !isEditing() && m_busySince.elapsed() >= BusyDelay; }
// Windows fills the bar from the left. We do not know how much is left, so a
// part of the bar moves from left to right, again and again.
QRect AddressBar::busyRect(qint64 ms) const
{
    const QRect all = rect().adjusted(1, 1, -1, -1);
    if (!style()->styleHint(QStyle::SH_Widget_Animation_Duration, nullptr, this))
        return all;
    const int w = all.width() / 3, way = all.width() + w;
    return QRect(all.x() - w + int(ms % BusyRound * way / BusyRound), all.y(), w, all.height()) & all;
}

// The last folder has a chevron only if it has subfolders. The step of a search
// always has one.
void AddressBar::checkSubfolders()
{
    if (m_checkTask)
        m_checkTask->cancel();
    m_lastHasSubfolders = m_url == Location::thisPc();
    if (Location::isVirtual(m_url))
        return;
    m_checkTask = m_files->list(m_url, false, this);
    connect(m_checkTask, &Task::found, this, [this](const QList<FileInfo> &files) {
        if (std::any_of(files.begin(), files.end(), [](const FileInfo &f) { return f.folder; })) {
            m_lastHasSubfolders = true;
            m_checkTask->cancel();
            layoutCrumbs();
        }
    });
}

QRect AddressBar::iconRect() const { return {IconX, 3, 16, 16}; }
QRect AddressBar::refreshRect() const { return {width() - 1 - RefreshWidth, 1, RefreshWidth, Height - 2}; }
QRect AddressBar::historyRect() const { return {refreshRect().left() - 1 - HistoryWidth, 1, HistoryWidth, Height - 2}; }
QRect AddressBar::rootRect() const { return {RootX, 1, ChevronWidth, Height - 2}; }
QRect AddressBar::nameRect(int i) const { return m_names.value(i); }
QRect AddressBar::chevronRect(int i) const { return m_chevrons.value(i); }

void AddressBar::layoutCrumbs()
{
    const int n = int(m_crumbs.size());
    const QFontMetrics fm(font());
    QList<int> w(n), c(n);
    for (int i = 0; i < n; ++i) {
        w[i] = PadLeft + fm.horizontalAdvance(m_crumbs[i].name) + PadRight;
        c[i] = i < n - 1 || m_lastHasSubfolders || m_searching ? ChevronWidth : 0;
    }
    // If the path is too long, the first folders go into the overflow menu.
    // The last folder always stays.
    const int room = historyRect().left() - BlankMin - (RootX + ChevronWidth);
    int total = 0;
    m_first = n;
    while (m_first > 0 && (m_first == n || total + w[m_first - 1] + c[m_first - 1] <= room)) {
        --m_first;
        total += w[m_first] + c[m_first];
    }
    if (n > 0 && total > room)
        w[n - 1] = qMax(20, w[n - 1] - (total - room));

    m_names = QList<QRect>(n);
    m_chevrons = QList<QRect>(n);
    int x = RootX + ChevronWidth;
    for (int i = m_first; i < n; ++i) {
        m_names[i] = QRect(x, 1, w[i], Height - 2);
        x += w[i];
        if (c[i])
            m_chevrons[i] = QRect(x, 1, c[i], Height - 2);
        x += c[i];
    }
    tellParts();
    update();
}

// Only the last folder can be too long for the bar.
QString AddressBar::shownName(int i) const
{
    const int room = m_names.value(i).width() - PadLeft - PadRight;
    // elidedText() rounds the width differently, and can shorten a name that
    // fits. Thus the check uses the function that the layout uses.
    const QFontMetrics fm(font());
    return fm.horizontalAdvance(m_crumbs[i].name) <= room ? m_crumbs[i].name : fm.elidedText(m_crumbs[i].name, Qt::ElideRight, room);
}

AddressBar::Hit AddressBar::hitTest(QPoint p) const
{
    if (!rect().contains(p))
        return {};
    if (refreshRect().contains(p))
        return {Refresh};
    if (historyRect().contains(p))
        return {History};
    if (isEditing())
        return {};
    if (iconRect().contains(p))
        return {Icon};
    if (rootRect().contains(p))
        return {Root};
    for (int i = m_first; i < m_names.size(); ++i) {
        if (m_names[i].contains(p))
            return {Name, i};
        if (m_chevrons[i].contains(p))
            return {Chevron, i};
    }
    return {Blank};
}

void AddressBar::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    p.fillRect(rect(), m_pal.border);
    p.fillRect(rect().adjusted(1, 1, -1, -1), m_pal.band);
    const bool busy = showsBusy();
    if (busy) {
        p.fillRect(rect(), m_pal.busyEdge);
        p.fillRect(rect().adjusted(1, 1, -1, -1), m_pal.busyBack);
        p.fillRect(busyRect(m_busySince.elapsed() - BusyDelay), m_pal.busy);
    }
    const QColor glyph = busy ? m_pal.text : m_pal.glyph; // grey on grey is not visible

    auto button = [&](const QRect &r, bool pressed) { // one cell, with a 1 px edge
        p.fillRect(r, pressed ? m_pal.pressedEdge : m_pal.hoverEdge);
        p.fillRect(r.adjusted(1, 1, 0, -1), pressed ? m_pal.pressed : m_pal.hover);
    };
    // Windows puts most symbols half a pixel right of and below the centre.
    auto centre = [](const QRect &r) { return QRectF(r).center() + QPointF(0.5, 0.5); };

    if (isEditing()) {
        const QRect r(1, 0, historyRect().right(), Height);
        p.setPen(m_pal.editEdge);
        p.drawRect(r.adjusted(0, 0, -1, -1));
        p.fillRect(historyRect().adjusted(0, 0, -1, 0), m_pal.editButton);
        Glyphs::ofPlace(p, iconRect().translated(1, 0), m_shown);
    } else {
        m_searching ? Glyphs::results(p, iconRect().translated(-1, -1)) : Glyphs::ofPlace(p, iconRect(), m_url);
        const Hit active = m_open.part != None ? m_open : m_down.part != None ? m_down : m_hot;
        const bool pressed = m_open.part != None || m_down.part != None;

        const bool rootOpen = m_open.part == Root;
        if (active.part == Root)
            button(rootRect(), pressed);
        if (m_first > 0)
            Glyphs::overflow(p, centre(rootRect()), glyph);
        else if (rootOpen)
            Glyphs::chevronDown(p, centre(rootRect()) - QPointF(0, 1), glyph);
        else
            Glyphs::chevronRight(p, centre(rootRect()), glyph);

        for (int i = m_first; i < m_crumbs.size(); ++i) {
            // The name and its chevron light together, as in Windows.
            const bool on = active.i == i && (active.part == Name || active.part == Chevron);
            const bool open = m_open == Hit{Chevron, i};
            if (on) {
                button(m_names[i], pressed);
                if (!m_chevrons[i].isEmpty())
                    button(m_chevrons[i], pressed);
                const QRect last = m_chevrons[i].isEmpty() ? m_names[i] : m_chevrons[i];
                p.fillRect(QRect(last.right() + 1, 1, 1, Height - 2), pressed ? m_pal.pressedEdge : m_pal.hoverEdge);
            }
            const int push = on && pressed ? 1 : 0; // a pressed name moves 1 px
            p.setPen(m_pal.text);
            const QRect t = m_names[i].adjusted(PadLeft + push, push, push, push);
            p.drawText(t, Qt::AlignVCenter | Qt::AlignLeft, shownName(i));
            if (m_chevrons[i].isEmpty())
                continue;
            if (open)
                Glyphs::chevronDown(p, centre(m_chevrons[i]) - QPointF(0, 1), glyph);
            else
                Glyphs::chevronRight(p, centre(m_chevrons[i]), glyph);
        }
    }
    if (m_hot.part == Refresh)
        p.fillRect(refreshRect(), m_pal.hover);
    if (!busy) { // Windows hides the arrow while the bar moves
        p.fillRect(QRect(refreshRect().left() - 1, 1, 1, Height - 2), m_pal.band.lightness() < 128 ? QColor(0x151515) : m_pal.border);
        const bool open = m_list->isVisible(), down = m_down.part == History;
        if (open || down || m_hot.part == History) {
            const QRect r = open ? historyRect().adjusted(0, -1, 0, 1) : historyRect().adjusted(-2, 0, 0, 0);
            p.fillRect(r, open ? m_pal.arrowOpenEdge : down ? m_pal.arrowDownEdge : m_pal.arrowHotEdge);
            p.fillRect(r.adjusted(1, 1, -1, -1), open ? m_pal.arrowOpen : down ? m_pal.arrowDown : m_pal.arrowHot);
        }
        Glyphs::chevronDownLarge(p, centre(historyRect()) + QPointF(-1, 1), m_pal.glyph);
    }
    if (isChanged())
        Glyphs::go(p, centre(refreshRect()), m_pal.glyph);
    else
        m_busy ? Glyphs::cross(p, centre(refreshRect()), glyph) : Glyphs::refresh(p, centre(refreshRect()), m_pal.glyph);
}

void AddressBar::resizeEvent(QResizeEvent *)
{
    m_edit->setGeometry(EditTextX, 2, historyRect().left() - EditTextX - 1, Height - 4);
    layoutCrumbs();
}
void AddressBar::changeEvent(QEvent *e)
{
    if (e->type() == QEvent::FontChange)
        layoutCrumbs();
    QWidget::changeEvent(e);
}
// Files can go to each folder of the path. The name lights, as below the pointer.
void AddressBar::dragEnterEvent(QDragEnterEvent *e) { dragMoveEvent(e); }
void AddressBar::dragMoveEvent(QDragMoveEvent *e)
{
    const DraggedFiles files = m_files->draggedFiles(*e);
    if (files.isEmpty()) {
        e->ignore();
        return;
    }
    const QPoint p = e->position().toPoint();
    const Hit h = isEditing() || m_searching ? Hit() : hitTest(p);
    const bool name = h.part == Name;
    const DropAction action = Dropping::take(m_files, files, name ? m_crumbs[h.i].url : QUrl(), e);
    m_hot = action != DropAction::None ? h : Hit();
    update();
    DragLabel::put(this, p, action, name ? m_crumbs[h.i].name : QString());
}
void AddressBar::dragLeaveEvent(QDragLeaveEvent *)
{
    m_hot = {};
    update();
    DragLabel::end(this);
}
void AddressBar::dropEvent(QDropEvent *e)
{
    const DraggedFiles files = m_files->draggedFiles(*e);
    const QPoint p = e->position().toPoint();
    const Hit h = isEditing() || m_searching ? Hit() : hitTest(p);
    const QUrl folder = h.part == Name ? m_crumbs[h.i].url : QUrl();
    const DropAction action = Dropping::take(m_files, files, folder, e);
    dragLeaveEvent(nullptr);
    if (e->isAccepted())
        Q_EMIT filesDropped(files, folder, action, mapToGlobal(p));
}
void AddressBar::leaveEvent(QEvent *)
{
    m_hot = {};
    update();
}
void AddressBar::mouseMoveEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    if (m_down.part == Icon && (e->buttons() & Qt::LeftButton)) {
        if (!m_searching && (p - m_downAt).manhattanLength() >= QApplication::startDragDistance()) {
            m_down = {};
            DragLabel::drag(m_files, m_url, this); // can take long. This can be deleted
        }
        return;
    }
    const Hit h = hitTest(p);
    if (h == m_hot)
        return;
    m_hot = h;
    setCursor(h.part == Blank ? Qt::IBeamCursor : Qt::ArrowCursor);
    update();
}
void AddressBar::mousePressEvent(QMouseEvent *e)
{
    if (e->button() != Qt::LeftButton)
        return;
    m_downAt = e->position().toPoint();
    const Hit h = hitTest(m_downAt);
    switch (h.part) {
    case Root:
    case Chevron: openMenu(h); break;
    case Blank: edit(); break;
    default: m_down = h; update();
    }
}
void AddressBar::mouseReleaseEvent(QMouseEvent *e)
{
    const Hit down = m_down;
    m_down = {};
    update();
    // As for all buttons: a release on a different part does nothing.
    if (e->button() != Qt::LeftButton || down != hitTest(e->position().toPoint()))
        return;
    press(down);
}
void AddressBar::press(Hit h)
{
    if (h.part == Icon)
        edit();
    else if (h.part == Root || h.part == Chevron)
        openMenu(h);
    else if (h.part == Name && m_searching) // the results themselves
        Q_EMIT refresh();
    else if (h.part == Name)
        Q_EMIT navigate(m_crumbs[h.i].url);
    else if (h.part == History)
        openHistory(true);
    else if (h.part == Refresh && isChanged())
        accept(m_edit->text());
    else if (h.part == Refresh)
        m_busy ? Q_EMIT stop() : Q_EMIT refresh();
}
void AddressBar::tellParts()
{
    struct Told { Hit hit; QRect place; QString name; };
    QList<Told> all;
    if (!isEditing()) {
        all.append({{Root}, rootRect(), m_first > 0 ? QStringLiteral("Folders above") : QStringLiteral("Places")});
        for (int i = m_first; i < m_crumbs.size(); ++i) {
            all.append({{Name, i}, m_names[i], m_crumbs[i].name});
            if (!m_chevrons[i].isEmpty())
                all.append({{Chevron, i}, m_chevrons[i], QStringLiteral("Folders in %1").arg(m_crumbs[i].name)});
        }
    }
    all.append({{History}, historyRect(), QStringLiteral("Previous locations")});
    all.append({{Refresh}, refreshRect(), isChanged() ? QStringLiteral("Go") : m_busy ? QStringLiteral("Stop") : QStringLiteral("Refresh")});
    while (m_parts.size() < all.size()) {
        auto *b = new PartButton({}, this);
        b->setFocusPolicy(Qt::NoFocus);
        connect(b, &QAbstractButton::clicked, this, [this, i = m_parts.size()] { press(m_parts[i].first); });
        m_parts.append(std::pair{Hit(), b});
    }
    for (qsizetype i = 0; i < m_parts.size(); ++i) {
        PartButton *b = m_parts[i].second;
        b->setVisible(i < all.size()); // it stays, because a click can bring us here
        if (i >= all.size())
            continue;
        m_parts[i].first = all[i].hit;
        b->setGeometry(all[i].place);
        if (b->accessibleName() != all[i].name)
            b->setAccessibleName(all[i].name);
    }
    const QString name = m_searching ? m_crumbs.last().name : QStringLiteral("Address: %1").arg(m_files->toText(m_url));
    if (!m_url.isEmpty() && accessibleName() != name)
        setAccessibleName(name);
}
void AddressBar::contextMenuEvent(QContextMenuEvent *e)
{
    if (isEditing())
        return;
    QMenu m(this);
    m.addAction(QStringLiteral("Copy address"), this, [this] { QApplication::clipboard()->setText(m_files->toText(m_url)); });
    m.addAction(QStringLiteral("Edit address"), this, &AddressBar::edit);
    m.addAction(QStringLiteral("Delete history"), this, [this] { m_history.clear(); });
    m.exec(e->globalPos());
}

void AddressBar::openMenu(Hit h)
{
    m_open = h;
    m_hot = h;
    update();
    const QRect r = h.part == Root ? rootRect() : m_chevrons[h.i];
    if (h.part == Root && m_first > 0) {
        QList<Crumb> hidden(m_crumbs.begin(), m_crumbs.begin() + m_first);
        std::reverse(hidden.begin(), hidden.end());
        m_menu->setItems(hidden, {});
    } else {
        // The first chevron lists the top places, and the others a folder.
        const QUrl folder = h.part == Root ? QUrl() : m_crumbs[h.i].url;
        list(folder, h.part == Root ? m_crumbs.value(0).url : m_crumbs.value(h.i + 1).url);
    }
    // The menu starts 19 px left of the chevron, on the bottom border.
    m_menu->openAt(mapToGlobal(QPoint(qMax(0, r.x() - 19), Height - 1)), screen());
}

void AddressBar::list(const QUrl &folder, const QUrl &current)
{
    if (m_listTask)
        m_listTask->cancel();
    if (folder.isEmpty()) {
        m_menu->setItems({m_files->crumbs(Location::thisPc()).first(), m_files->crumbs(Location::network()).first(), m_files->crumbs(Location::recycleBin()).first()}, current);
        return;
    }
    if (Location::isVirtual(folder)) {
        m_menu->setItems(folder == Location::thisPc() ? m_files->places() : QList<Crumb>(), current);
        return;
    }
    m_menu->setMessage(QStringLiteral("Loading..."));
    m_listTask = m_files->list(folder, false, this);
    auto found = std::make_shared<QList<Crumb>>();
    connect(m_listTask, &Task::found, this, [found](const QList<FileInfo> &files) {
        for (const FileInfo &f : files)
            if (f.folder)
                found->append({f.name, f.url});
    });
    connect(m_listTask, &Task::done, this, [this, found, current](Task::End end, const QString &error) {
        if (!m_menu->isVisible())
            return;
        if (end == Task::End::Failed) {
            m_menu->setMessage(error);
            return;
        }
        // "File 2" comes before "File 10". The C locale cannot do this.
        std::sort(found->begin(), found->end(), [](const Crumb &a, const Crumb &b) { return Location::compareNames(a.name, b.name) < 0; });
        m_menu->setItems(*found, current);
    });
}

bool AddressBar::isEditing() const { return !m_edit->isHidden(); }

void AddressBar::edit()
{
    m_menu->hide();
    m_hot = {};
    m_folders->setFolder(Location::isVirtual(m_url) ? QUrl() : m_url);
    m_changed = false;
    m_shown = m_url;
    m_edit->setText(m_files->toText(m_url));
    m_edit->show();
    // A click on the arrow or on Go is no click outside, so the text keeps the focus.
    setFocusProxy(m_edit);
    setFocusPolicy(Qt::ClickFocus);
    m_edit->setFocus(Qt::ShortcutFocusReason);
    m_edit->selectAll();
    tellParts();
    update();
}
void AddressBar::openHistory(bool select)
{
    if (m_list->isVisible()) {
        m_list->hide();
        return;
    }
    if (!isEditing())
        edit();
    m_completer->popup()->hide();
    select ? m_edit->selectAll() : m_edit->end(false);
    if (!m_history.isEmpty())
        m_list->openAt(mapToGlobal(QPoint(1, Height)), Height, historyRect().right(), m_history, isChanged() ? QUrl() : m_url);
    update();
}
void AddressBar::showPlace(const Crumb &place)
{
    m_edit->setText(place.name);
    m_edit->selectAll();
    m_shown = place.url;
    m_changed = true;
    tellParts();
    update();
}
void AddressBar::cancelEdit()
{
    if (!isEditing())
        return;
    m_completer->popup()->hide();
    m_list->hide();
    m_changed = false;
    const bool focus = m_edit->hasFocus();
    setFocusPolicy(Qt::NoFocus);
    setFocusProxy(nullptr);
    m_edit->hide();
    tellParts();
    if (focus && parentWidget())
        parentWidget()->setFocus();
    update();
}
void AddressBar::suggest(const QString &text)
{
    if (m_list->isVisible()) { // it stays, and there is one list at a time
        m_list->clearRow();
        return;
    }
    if (text.isEmpty()) {
        m_completer->popup()->hide();
        return;
    }
    QStringList all = m_folders->find(text);
    all.sort(Qt::CaseInsensitive);
    m_suggestions.setStringList(all);
    if (all.isEmpty())
        m_completer->popup()->hide();
    else
        m_completer->complete(QRect(1 - EditTextX, 0, historyRect().right(), Height - 3));
}
void AddressBar::accept(const QString &text)
{
    const QUrl url = m_files->fromText(text, m_url);
    if (!url.isValid()) {
        Q_EMIT invalidText(text);
        return;
    }
    cancelEdit();
    Q_EMIT navigate(url);
}
bool AddressBar::eventFilter(QObject *o, QEvent *e)
{
    if (o == m_edit && e->type() == QEvent::KeyPress) {
        const int key = static_cast<QKeyEvent *>(e)->key();
        if (key == Qt::Key_Escape) {
            cancelEdit();
            return true;
        }
        if (key == Qt::Key_Down && static_cast<QKeyEvent *>(e)->modifiers() == Qt::AltModifier) {
            openHistory(true);
            return true;
        }
        if (key == Qt::Key_Return || key == Qt::Key_Enter) {
            accept(m_edit->text());
            return true;
        }
    }
    if (o == m_edit && e->type() == QEvent::FocusOut) {
        const auto reason = static_cast<QFocusEvent *>(e)->reason();
        if (reason == Qt::PopupFocusReason && m_list->isVisible())
            return true; // the list gives it the keys, so the cursor stays visible
        if (reason != Qt::PopupFocusReason && reason != Qt::ActiveWindowFocusReason && reason != Qt::MenuBarFocusReason)
            QMetaObject::invokeMethod(this, &AddressBar::cancelEdit, Qt::QueuedConnection);
    }
    return QWidget::eventFilter(o, e);
}
