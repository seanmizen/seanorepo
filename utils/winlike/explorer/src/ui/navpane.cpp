#include "helddrag.h"
#include "navpane.h"
#include "access.h"
#include "draglabel.h"
#include "dropping.h"
#include "filelist.h"
#include "glyphs.h"
#include <QApplication>
#include <QDropEvent>
#include <QMenu>
#include <QMouseEvent>
#include <QPainter>
#include <QScrollBar>
#include <algorithm>
#include <functional>

// Measured on Windows 10 at 100%: rows 24 high, 8 more between the groups.
static constexpr int RowHeight = 24, GroupGap = 8, TopPad = 6, Indent = 8;
// The insert line of a drag, from x and up to the right edge. The part of a row
// that means "between two rows" is our choice.
static constexpr int LineLeft = 32, LineRight = 6, LineZone = 6;

NavPane::NavPane(Files *files, QWidget *parent)
    : QAbstractScrollArea(parent)
    , m_files(files)
{
    m_root.depth = -1;
    m_quick = addChild(&m_root, m_files->toText(Location::quickAccess()), Location::quickAccess());
    m_quick->expanded = m_quick->loaded = true;
    m_pc = addChild(&m_root, m_files->toText(Location::thisPc()), Location::thisPc());
    setChildren(m_pc, m_files->places());
    m_pc->expanded = m_pc->loaded = true;
    addChild(&m_root, m_files->toText(Location::network()), Location::network())->leaf = true;
    setFrameShape(QFrame::NoFrame);
    setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    setMouseTracking(true);
    viewport()->setMouseTracking(true);
    setFocusPolicy(Qt::ClickFocus);
    setAcceptDrops(true);
    Access::install();
    setAccessibleName(QStringLiteral("Navigation pane"));
    usePlainStyle(this);
    layoutRows();
    m_openTimer.setSingleShot(true);
    m_openTimer.setInterval(OpenDelay);
    connect(&m_openTimer, &QTimer::timeout, this, [this] {
        if (NavNode *n = std::exchange(m_waiting, nullptr))
            toggle(n);
    });
    connect(m_files, &Files::placesChanged, this, &NavPane::showPlaces);
}
NavPane::~NavPane() = default;

NavNode *NavPane::addChild(NavNode *parent, const QString &name, const QUrl &url)
{
    auto n = std::make_unique<NavNode>();
    n->name = Location::shownName(name);
    n->url = url;
    n->parent = parent;
    n->depth = parent->depth + 1;
    parent->children.push_back(std::move(n));
    return parent->children.back().get();
}
static bool holds(const NavNode *top, const NavNode *n)
{
    return top == n || std::any_of(top->children.begin(), top->children.end(), [n](const auto &c) { return holds(c.get(), n); });
}
// A folder that stays keeps its node, thus its open rows.
void NavPane::setChildren(NavNode *parent, const QList<Crumb> &places)
{
    auto old = std::exchange(parent->children, {});
    for (const Crumb &c : places) {
        const auto it = std::find_if(old.begin(), old.end(), [&](const auto &n) { return n && n->url == c.url; });
        if (it != old.end()) {
            (*it)->name = c.name;
            parent->children.push_back(std::move(*it));
        } else {
            addChild(parent, c.name, c.url)->leaf = Location::isVirtual(c.url);
        }
    }
    for (NavNode **n : {&m_chosen, &m_arrived})
        if (*n && !holds(&m_root, *n))
            *n = nullptr;
}
void NavPane::setPinned(const QList<QUrl> &urls)
{
    QList<Crumb> pins;
    for (const QUrl &u : urls) {
        const QUrl url = Location::normal(u);
        pins.append({m_files->crumbs(url).last().name, url});
    }
    setChildren(m_quick, pins);
    m_down = -1;
    layoutRows();
}
bool NavPane::showsBin() const { return m_root.children.back()->url == Location::recycleBin(); }
void NavPane::setShowsBin(bool on)
{
    if (on == showsBin())
        return;
    QList<Crumb> top;
    for (const auto &n : m_root.children)
        top.append({n->name, n->url});
    if (on)
        top.append(m_files->crumbs(Location::recycleBin()).last());
    else
        top.removeLast();
    setChildren(&m_root, top);
    m_down = m_hot = m_dropRow = -1;
    layoutRows();
}
int NavPane::rowOf(const NavNode *n) const
{
    const auto it = std::find_if(m_rows.cbegin(), m_rows.cend(), [n](const Row &r) { return n && r.node == n; });
    return it == m_rows.cend() ? -1 : int(it - m_rows.cbegin());
}
// A drive came or went, maybe while the user looks at the pane or uses it. The
// rows that the user sees stay where they are.
void NavPane::showPlaces()
{
    const auto nodeAt = [this](int row) { return row < 0 ? nullptr : m_rows[row].node; };
    const NavNode *down = nodeAt(m_down), *drop = nodeAt(m_dropRow), *hot = nodeAt(m_hot);
    QList<std::pair<const NavNode *, int>> seen; // from the top, because the first can go
    for (int i = 0; i < m_rows.size(); ++i)
        if (const int y = rowRect(i).y(); y >= 0)
            seen.append({m_rows[i].node, y});

    setChildren(m_pc, m_files->places());
    QList<Crumb> pins; // the name of a drive can be a different one now
    for (const QUrl &u : pinned())
        pins.append({m_files->crumbs(u).last().name, u});
    setChildren(m_quick, pins);
    layoutRows();
    m_down = rowOf(down);
    m_dropRow = rowOf(drop);
    m_hot = rowOf(hot);
    for (const auto &[node, y] : std::as_const(seen))
        if (const int row = rowOf(node); row >= 0) {
            verticalScrollBar()->setValue(m_rows[row].y - y);
            break;
        }
}
QList<QUrl> NavPane::pinned() const
{
    QList<QUrl> out;
    for (const auto &n : m_quick->children)
        out.append(n->url);
    return out;
}
QList<QUrl> NavPane::withPin(QList<QUrl> pins, const QUrl &url, int at)
{
    qsizetype to = at < 0 ? pins.size() : at;
    if (const qsizetype old = pins.indexOf(Location::normal(url)); old >= 0) {
        pins.removeAt(old);
        to -= old < to;
    }
    pins.insert(to, Location::normal(url));
    return pins;
}
void NavPane::setCurrent(const QUrl &url)
{
    const QUrl now = Location::normal(url);
    if (now == m_current) // the window can tell the same place again while a click waits for its folder
        return;
    m_current = now;
    if (m_chosen && m_chosen->url != now) // the folder came from somewhere else
        m_chosen = nullptr;
    m_arrived = m_chosen;
    m_reach.clear();
    viewport()->update();
}
void NavPane::stay()
{
    m_chosen = m_arrived;
    viewport()->update();
}
int NavPane::currentRow() const
{
    int first = -1, pin = -1;
    for (int i = 0; i < m_rows.size(); ++i) {
        const NavNode *n = m_rows[i].node;
        if (n == m_chosen)
            return i;
        if (n->url != m_current)
            continue;
        int &found = n != m_quick && holds(m_quick, n) ? pin : first;
        found = found < 0 ? i : found;
    }
    return first >= 0 ? first : pin;
}
void NavPane::setPalette10(const WindowPalette &p)
{
    m_pal = &p;
    setStyleSheet(QStringLiteral("NavPane{background:%1;border:0}").arg(p.nav.name()) + scrollBarStyle(p));
    viewport()->update();
}
void NavPane::layoutRows()
{
    m_rows.clear();
    int y = TopPad;
    auto walk = [&](auto &self, const NavNode *n) -> void {
        for (const auto &c : n->children) {
            m_rows.append({c.get(), y});
            y += RowHeight;
            if (c->expanded)
                self(self, c.get());
            if (c->depth == 0)
                y += GroupGap;
        }
    };
    walk(walk, &m_root);
    m_hot = -1;
    m_waiting = nullptr;
    m_openTimer.stop();
    verticalScrollBar()->setPageStep(viewport()->height());
    verticalScrollBar()->setSingleStep(RowHeight);
    verticalScrollBar()->setRange(0, qMax(0, y - viewport()->height()));
    viewport()->update();
}
void NavPane::resizeEvent(QResizeEvent *) { layoutRows(); }
QStringList NavPane::shownNames() const
{
    QStringList out;
    for (const Row &r : m_rows)
        out.append(r.node->name);
    return out;
}
QRect NavPane::rowRect(int i) const { return {0, m_rows[i].y - verticalScrollBar()->value(), viewport()->width(), RowHeight}; }
QRect NavPane::arrowRect(int i) const { return {6 + m_rows[i].node->depth * Indent, rowRect(i).y(), 16, RowHeight}; }
int NavPane::rowAt(QPoint p) const
{
    for (int i = 0; i < m_rows.size(); ++i)
        if (rowRect(i).contains(p))
            return i;
    return -1;
}
void NavPane::paintEvent(QPaintEvent *)
{
    QPainter p(viewport());
    p.fillRect(viewport()->rect(), m_pal->nav);
    const int current = currentRow();
    for (int i = 0; i < m_rows.size(); ++i) {
        const NavNode *n = m_rows[i].node;
        const QRect r = rowRect(i);
        if (!r.intersects(viewport()->rect()))
            continue;
        const bool drop = m_dropRow == i, hot = m_hot == i;
        if (drop || (i == current && hasFocus() && !hot)) {
            p.fillRect(r, m_pal->navOnEdge);
            p.fillRect(r.adjusted(1, 1, -1, -1), m_pal->navOn);
        } else if (i == current) {
            p.fillRect(r, hot ? m_pal->navHotEdge : m_pal->navOffEdge);
            p.fillRect(r.adjusted(1, 1, -1, -1), hot ? m_pal->navHot : m_pal->navOff);
        } else if (hot) {
            p.fillRect(r, m_pal->rowHover);
        }
        if (current < 0 && i == 0 && hasFocus()) { // no row is the open folder, but the focus must be visible
            p.setPen(m_pal->navOnEdge);
            p.drawRect(r.adjusted(0, 0, -1, -1));
        }
        if (m_inside && !n->leaf) { // Windows shows the arrows only below the pointer
            const QPointF c = QPointF(arrowRect(i).center()) + QPointF(0.5, 0.5);
            n->expanded ? Glyphs::chevronDown(p, c, m_pal->detail) : Glyphs::chevronRight(p, c, m_pal->detail);
        }
        const int x = 24 + n->depth * Indent;
        Glyphs::ofPlace(p, QRect(x, r.y() + 4, 16, 16), n->url);
        if (isPin(n))
            Glyphs::pin(p, {r.right() - 13, r.y() + 7});
        p.setPen(m_pal->name);
        const QRect text(x + 21, r.y(), r.width() - x - (isPin(n) ? 40 : 25), RowHeight);
        p.drawText(text, Qt::AlignVCenter, fontMetrics().elidedText(n->name, Qt::ElideRight, text.width()));
    }
    if (m_insertY >= 0) { // 2 px, and at each end two columns that are higher
        const int y = m_insertY - verticalScrollBar()->value(), right = viewport()->width() - LineRight;
        p.fillRect(QRect(LineLeft, y, right - LineLeft, 2), Qt::black);
        for (int i : {0, 1}) {
            p.fillRect(QRect(LineLeft + i, y - 2 + i, 1, 6 - 2 * i), Qt::black);
            p.fillRect(QRect(right - 1 - i, y - 2 + i, 1, 6 - 2 * i), Qt::black);
        }
    }
}
void NavPane::load(NavNode *n)
{
    n->loaded = true;
    // The tree can change while the task runs, so the task keeps a URL only.
    const QUrl url = n->url;
    auto found = std::make_shared<QList<FileInfo>>();
    Task *task = m_files->list(url, false, this);
    connect(task, &Task::found, this, [found](const QList<FileInfo> &files) {
        for (const FileInfo &f : files)
            if (f.folder)
                found->append(f);
    });
    connect(task, &Task::done, this, [this, found, url] {
        std::sort(found->begin(), found->end(), [](const FileInfo &a, const FileInfo &b) { return Location::compareNames(a.name, b.name) < 0; });
        auto fill = [&](auto &self, NavNode *node) -> void {
            if (node->url == url && node->loaded && node->children.empty()) {
                for (const FileInfo &f : *found)
                    addChild(node, f.name, f.url);
                node->leaf = found->isEmpty();
                return;
            }
            for (const auto &c : node->children)
                self(self, c.get());
        };
        fill(fill, &m_root);
        layoutRows();
        reach();
        HeldDrag::of(this)->again(); // the row below a drag can be a different one
    });
}
void NavPane::expandToCurrent()
{
    m_reach = m_current;
    reach();
}
// One step on the way to m_reach. A folder that must load first calls it again.
void NavPane::reach()
{
    if (m_reach.isEmpty())
        return;
    QList<QUrl> way{m_reach}; // from the folder up
    while (!Location::isVirtual(way.last())) {
        const QUrl up = Location::normal(m_files->parentOf(way.last()));
        if (up.isEmpty() || way.contains(up))
            break;
        way.append(up);
    }
    // The row that is nearest to it. Quick access is a list of its own.
    NavNode *best = nullptr;
    qsizetype left = way.size();
    auto look = [&](auto &self, NavNode *n) -> void {
        if (const qsizetype at = way.indexOf(n->url); at >= 0 && at < left) {
            best = n;
            left = at;
        }
        for (const auto &c : n->children)
            self(self, c.get());
    };
    for (const auto &c : m_root.children)
        if (c.get() != m_quick)
            look(look, c.get());
    if (!best) {
        m_reach.clear();
        return;
    }
    for (NavNode *n = left ? best : best->parent; n != &m_root; n = n->parent)
        n->expanded = true;
    if (left == 0) {
        m_chosen = m_arrived = best;
        m_reach.clear();
    } else if (!best->loaded) {
        load(best);
    } else if (best->leaf || !best->children.empty()) { // for example a hidden folder: the tree does not have it
        m_reach.clear();
    }
    layoutRows();
    if (left == 0) {
        showRow(rowOf(best));
        Access::focusRow(this, rowOf(best));
    }
}
void NavPane::toggle(NavNode *n)
{
    if (n->leaf)
        return;
    n->expanded = !n->expanded;
    if (n->expanded && !n->loaded)
        load(n);
    layoutRows();
    Access::rowChanged(this, rowOf(n));
}
void NavPane::focusInEvent(QFocusEvent *)
{
    viewport()->update();
    Access::focusRow(this, focusRow());
}
void NavPane::showRow(int i)
{
    const QRect r = rowRect(i);
    if (r.top() < 0 || r.bottom() >= viewport()->height())
        verticalScrollBar()->setValue(verticalScrollBar()->value() + (r.top() < 0 ? r.top() : r.bottom() - viewport()->height() + 1));
}
void NavPane::go(int i)
{
    m_chosen = m_rows[i].node;
    if (m_chosen->url == m_current)
        m_arrived = m_chosen;
    viewport()->update();
    Access::focusRow(this, i);
    Q_EMIT navigate(QUrl(m_chosen->url)); // a copy, because a slot can change the rows
}
void NavPane::mouseMoveEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    if (m_down >= 0 && (e->buttons() & Qt::LeftButton)) {
        const NavNode *n = m_rows[m_down].node;
        if ((p - m_downAt).manhattanLength() < QApplication::startDragDistance() || (n->depth > 0 && !isPin(n)))
            return;
        m_down = -1;
        DragLabel::drag(m_files, n->url, viewport()); // can take long. This can be deleted
        return;
    }
    const int i = rowAt(p);
    if (i != m_hot) {
        m_hot = i;
        viewport()->update();
    }
}
// The arrow works at the press, and the row at the release, because the press
// can start a drag.
void NavPane::mousePressEvent(QMouseEvent *e)
{
    m_downAt = e->position().toPoint();
    const int i = rowAt(m_downAt);
    m_down = -1;
    if (e->button() != Qt::LeftButton || i < 0)
        return;
    if (arrowRect(i).contains(m_downAt) && !m_rows[i].node->leaf)
        toggle(m_rows[i].node);
    else
        m_down = i;
}
void NavPane::mouseReleaseEvent(QMouseEvent *e)
{
    const int down = std::exchange(m_down, -1);
    if (e->button() == Qt::LeftButton && down >= 0 && down == rowAt(e->position().toPoint()))
        go(down);
}
void NavPane::mouseDoubleClickEvent(QMouseEvent *e)
{
    const int i = rowAt(e->position().toPoint());
    if (e->button() == Qt::LeftButton && i >= 0)
        toggle(m_rows[i].node);
}
void NavPane::keyPressEvent(QKeyEvent *e)
{
    const int i = currentRow(), last = int(m_rows.size()) - 1;
    NavNode *n = i < 0 ? nullptr : m_rows[i].node;
    int to = -1;
    switch (e->key()) {
    case Qt::Key_Up: to = qMax(0, i - 1); break;
    case Qt::Key_Down: to = qMin(last, i + 1); break;
    case Qt::Key_Home: to = 0; break;
    case Qt::Key_End: to = last; break;
    case Qt::Key_Return:
    case Qt::Key_Enter:
        if (const int row = focusRow(); row >= 0)
            go(row);
        return;
    case Qt::Key_Plus:
    case Qt::Key_Minus:
        if (n && n->expanded != (e->key() == Qt::Key_Plus))
            toggle(n);
        return;
    case Qt::Key_Right:
        if (n && !n->expanded)
            toggle(n);
        else if (n && !n->children.empty())
            to = i + 1;
        break;
    case Qt::Key_Left:
        if (n && n->expanded)
            toggle(n);
        else
            for (int r = 0; n && r < i; ++r)
                if (m_rows[r].node == n->parent)
                    to = r;
        break;
    default: QAbstractScrollArea::keyPressEvent(e); return;
    }
    if (to < 0 || to == i)
        return;
    showRow(to);
    go(to);
}

// The order of Windows, without the entries that have no use here (Pin to
// Start, Options).
void NavPane::fillMenu(QMenu *menu, int row)
{
    const NavNode *n = m_rows[row].node;
    const QUrl url = n->url;
    const QList<QUrl> pins = pinned();
    QAction *open = menu->addAction(n->expanded ? QStringLiteral("Collapse") : QStringLiteral("Expand"), this, [this, row, url] {
        if (row < m_rows.size() && m_rows[row].node->url == url) // the tree can change below an open menu
            toggle(m_rows[row].node);
    });
    open->setEnabled(!n->leaf);
    menu->setDefaultAction(open);
    menu->addSeparator();
    if (n == m_quick) {
        QAction *pin = menu->addAction(QStringLiteral("Pin current folder to Quick access"), this, [this] { Q_EMIT pinsChanged(withPin(pinned(), m_current)); });
        pin->setEnabled(!m_current.isEmpty() && !Location::isVirtual(m_current) && !pins.contains(m_current));
    }
    menu->addAction(QStringLiteral("Open in new window"), this, [this, url] { Q_EMIT openInNewWindow(url); });
    if (pins.contains(url))
        menu->addAction(QStringLiteral("Unpin from Quick access"), this, [this, url] {
            QList<QUrl> now = pinned();
            now.removeAll(url);
            Q_EMIT pinsChanged(now);
        });
    else if (!Location::isVirtual(url))
        menu->addAction(QStringLiteral("Pin to Quick access"), this, [this, url] { Q_EMIT pinsChanged(withPin(pinned(), url)); });
    if (Location::isVirtual(url))
        return;
    // The tree knows only the name of a folder, so these two look first.
    auto put = [&](const QString &text, std::function<void(const QList<FileInfo> &)> use) {
        menu->addSeparator();
        menu->addAction(text, this, [this, url, use] { connect(m_files->look(url, this), &Task::found, this, use); });
    };
    put(QStringLiteral("Copy"), [this](const QList<FileInfo> &f) { m_files->putInClipboard(f, false); });
    put(QStringLiteral("Properties"), [this](const QList<FileInfo> &f) { m_files->showProperties(f, this); });
}
void NavPane::contextMenuEvent(QContextMenuEvent *e)
{
    const bool keys = e->reason() == QContextMenuEvent::Keyboard;
    const int i = keys ? currentRow() : rowAt(e->pos());
    if (i < 0) {
        if (!keys)
            Q_EMIT emptyPartMenuWanted(e->globalPos());
        return;
    }
    QMenu m(this);
    fillMenu(&m, i);
    m.exec(keys ? viewport()->mapToGlobal(rowRect(i).center()) : e->globalPos());
}

// The edge of a pinned row means "between two rows". Its middle means "in this
// folder". The row "Quick access" itself takes a pin at the end.
NavPane::Drop NavPane::dropAt(QPoint p, bool canPin) const
{
    Drop d;
    const int y = p.y() + verticalScrollBar()->value();
    int pin = 0, end = -1;
    auto between = [&](int at) {
        if (!canPin || d.insertY >= 0 || y < at - LineZone || y >= at + LineZone)
            return;
        d.insertY = at;
        d.pinAt = pin;
    };
    for (const Row &r : m_rows) {
        if (r.node == m_quick || !holds(m_quick, r.node))
            continue;
        end = r.y + RowHeight;
        if (isPin(r.node)) {
            between(r.y);
            ++pin;
        }
    }
    if (end >= 0)
        between(end);
    if (d.insertY >= 0)
        return d;
    const int i = rowAt(p);
    if (i < 0)
        return d;
    const NavNode *n = m_rows[i].node;
    if (n == m_quick && canPin) {
        d.row = i;
        d.pinAt = int(m_quick->children.size());
    } else if (!Location::isVirtual(n->url)) {
        d.row = i;
        d.folder = n->url;
    }
    return d;
}
void NavPane::dragEnterEvent(QDragEnterEvent *e) { dragMoveEvent(e); }
void NavPane::openSoon(QPoint p)
{
    const int i = rowAt(p);
    NavNode *n = i < 0 || m_rows[i].node->leaf || m_rows[i].node->expanded ? nullptr : m_rows[i].node;
    if (n == m_waiting)
        return;
    m_waiting = n;
    n ? m_openTimer.start() : m_openTimer.stop();
}
void NavPane::dragMoveEvent(QDragMoveEvent *e)
{
    const QPoint p = e->position().toPoint();
    HeldDrag::of(this)->at(e, m_files->dataOf(*e));
    openSoon(p);
    if (const DraggedFiles files = m_files->draggedFiles(*e); !files.isEmpty()) {
        filesOver(e, files);
        return;
    }
    const QList<QUrl> places = m_files->draggedPlaces(*e);
    const Drop d = places.isEmpty() ? Drop() : dropAt(p, !places.contains(Location::quickAccess()));
    m_dropRow = d.row;
    m_insertY = d.insertY;
    m_hot = -1;
    viewport()->update();
    if (d.pinAt < 0 && d.folder.isEmpty()) {
        DragLabel::end(this);
        // Qt sends no moves after a refused enter.
        e->setAccepted(e->type() == QEvent::DragEnter && !places.isEmpty());
        return;
    }
    e->setDropAction(Qt::CopyAction);
    e->accept();
    if (d.pinAt >= 0)
        DragLabel::put(viewport(), p, QStringLiteral("Pin to Quick access"));
    else
        DragLabel::put(viewport(), p, QStringLiteral("Create link in "), m_rows[d.row].node->name);
}
void NavPane::endDrop()
{
    m_dropRow = m_insertY = -1;
    HeldDrag::of(this)->end();
    m_waiting = nullptr;
    m_openTimer.stop();
    DragLabel::end(this);
    viewport()->update();
}
void NavPane::dragLeaveEvent(QDragLeaveEvent *) { endDrop(); }
// Quick access takes one folder. Each other row takes the files, or nothing.
void NavPane::filesOver(QDropEvent *e, const DraggedFiles &files)
{
    const QPoint p = e->position().toPoint();
    const Drop d = dropAt(p, files.oneFolder);
    const DropAction action = Dropping::take(m_files, files, d.folder, e);
    const int row = d.row >= 0 ? d.row : rowAt(p);
    const bool quick = row >= 0 && m_rows[row].node == m_quick, pin = d.pinAt >= 0;
    if (pin)
        e->accept();
    if (e->type() == QEvent::Drop) {
        endDrop();
        if (pin)
            Q_EMIT pinsChanged(withPin(pinned(), files.urls.first(), d.pinAt));
        else if (e->isAccepted())
            Q_EMIT filesDropped(files, d.folder, action, viewport()->mapToGlobal(p));
        return;
    }
    m_dropRow = pin || quick || action != DropAction::None ? (d.insertY >= 0 ? -1 : row) : -1;
    m_insertY = d.insertY;
    m_hot = -1;
    viewport()->update();
    if (pin || (quick && d.insertY < 0))
        DragLabel::put(viewport(), p, QStringLiteral("Pin to Quick access"), {}, pin ? DragLabel::Link : DragLabel::Forbidden);
    else
        DragLabel::put(viewport(), p, action, row >= 0 ? m_rows[row].node->name : QString());
}
void NavPane::dropEvent(QDropEvent *e)
{
    if (const DraggedFiles files = m_files->draggedFiles(*e); !files.isEmpty()) {
        filesOver(e, files);
        return;
    }
    const QList<QUrl> places = m_files->draggedPlaces(*e);
    const Drop d = places.isEmpty() ? Drop() : dropAt(e->position().toPoint(), !places.contains(Location::quickAccess()));
    endDrop();
    if (d.pinAt < 0 && d.folder.isEmpty())
        return;
    e->setDropAction(Qt::CopyAction);
    e->accept();
    if (d.pinAt >= 0)
        Q_EMIT pinsChanged(withPin(pinned(), places.first(), d.pinAt));
    else
        Q_EMIT linksWanted(places, d.folder);
}
bool NavPane::viewportEvent(QEvent *e)
{
    if (e->type() == QEvent::Enter || e->type() == QEvent::Leave) {
        m_inside = e->type() == QEvent::Enter;
        m_hot = -1;
        viewport()->update();
    }
    return QAbstractScrollArea::viewportEvent(e);
}
