#include "navpane.h"
#include "filelist.h"
#include "glyphs.h"
#include "location.h"
#include <KIO/ListJob>
#include <QMouseEvent>
#include <QPainter>
#include <QPointer>
#include <QScrollBar>

// Measured on Windows 10 at 100%: rows 24 high, 8 more between the groups.
static constexpr int RowHeight = 24, GroupGap = 8, TopPad = 6, Indent = 8;

NavPane::NavPane(QWidget *parent)
    : QAbstractScrollArea(parent)
{
    m_root.depth = -1;
    m_quick = addChild(&m_root, QStringLiteral("Quick access"), {});
    m_quick->expanded = m_quick->loaded = true;
    m_pc = addChild(&m_root, QStringLiteral("This PC"), Location::thisPc());
    for (const Crumb &c : Location::thisPcChildren())
        addChild(m_pc, c.name, c.url);
    m_pc->expanded = m_pc->loaded = true;
    addChild(&m_root, QStringLiteral("Network"), Location::network())->leaf = true;
    setFrameShape(QFrame::NoFrame);
    setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    setMouseTracking(true);
    viewport()->setMouseTracking(true);
    setFocusPolicy(Qt::NoFocus);
    usePlainStyle(this);
    layoutRows();
}
NavPane::~NavPane() = default;

NavNode *NavPane::addChild(NavNode *parent, const QString &name, const QUrl &url)
{
    auto n = std::make_unique<NavNode>();
    n->name = name;
    n->url = url;
    n->parent = parent;
    n->depth = parent->depth + 1;
    parent->children.push_back(std::move(n));
    return parent->children.back().get();
}
void NavPane::setPinned(const QList<QUrl> &urls)
{
    m_hot = -1;
    m_quick->children.clear();
    for (const QUrl &u : urls)
        addChild(m_quick, Location::crumbs(u).last().name, u);
    layoutRows();
}
void NavPane::setCurrent(const QUrl &url)
{
    m_current = Location::normal(url);
    viewport()->update();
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
    for (int i = 0; i < m_rows.size(); ++i) {
        const NavNode *n = m_rows[i].node;
        const QRect r = rowRect(i);
        if (!r.intersects(viewport()->rect()))
            continue;
        const bool on = !n->url.isEmpty() && n->parent != m_quick && Location::normal(n->url) == m_current;
        if (on || m_hot == i)
            p.fillRect(r, on ? m_pal->rowSelected : m_pal->rowHover);
        if (m_inside && !n->leaf) { // Windows shows the arrows only below the pointer
            const QPointF c = QPointF(arrowRect(i).center()) + QPointF(0.5, 0.5);
            n->expanded ? Glyphs::chevronDown(p, c, m_pal->detail) : Glyphs::chevronRight(p, c, m_pal->detail);
        }
        const int x = 24 + n->depth * Indent;
        if (n->depth == 0)
            Glyphs::place(p, QRect(x, r.y() + 4, 16, 16), i == 0 ? 0 : n == m_pc ? 1 : 2);
        else
            Glyphs::folder(p, QRect(x, r.y() + 4, 16, 16));
        p.setPen(m_pal->name);
        const QRect text(x + 21, r.y(), r.width() - x - 25, RowHeight);
        p.drawText(text, Qt::AlignVCenter, fontMetrics().elidedText(n->name, Qt::ElideRight, text.width()));
    }
}
void NavPane::load(NavNode *n)
{
    n->loaded = true;
    // The tree can change while the job runs, so the job keeps a URL only.
    const QUrl url = n->url;
    auto names = std::make_shared<QStringList>();
    auto *job = KIO::listDir(url, KIO::HideProgressInfo, KIO::ListJob::ListFlags{});
    job->setUiDelegate(nullptr);
    connect(job, &KIO::ListJob::entries, this, [names](KIO::Job *, const KIO::UDSEntryList &list) {
        for (const KIO::UDSEntry &e : list) {
            const QString name = e.stringValue(KIO::UDSEntry::UDS_NAME);
            if (e.isDir() && !name.startsWith(QLatin1Char('.')))
                names->append(name);
        }
    });
    connect(job, &KJob::result, this, [this, names, url] {
        std::sort(names->begin(), names->end(), [](const QString &a, const QString &b) { return Location::compareNames(a, b) < 0; });
        auto fill = [&](auto &self, NavNode *node) -> void {
            if (node->url == url && node->loaded && node->children.empty()) {
                for (const QString &name : *names) {
                    QUrl child = url;
                    child.setPath(url.path() + (url.path().endsWith(QLatin1Char('/')) ? QString() : QStringLiteral("/")) + name);
                    addChild(node, name, child);
                }
                node->leaf = names->isEmpty();
                return;
            }
            for (const auto &c : node->children)
                self(self, c.get());
        };
        fill(fill, &m_root);
        layoutRows();
    });
}
void NavPane::toggle(NavNode *n)
{
    if (n->leaf)
        return;
    n->expanded = !n->expanded;
    if (n->expanded && !n->loaded)
        load(n);
    layoutRows();
}
void NavPane::mouseMoveEvent(QMouseEvent *e)
{
    const int i = rowAt(e->position().toPoint());
    if (i != m_hot) {
        m_hot = i;
        viewport()->update();
    }
}
void NavPane::mousePressEvent(QMouseEvent *e)
{
    const QPoint p = e->position().toPoint();
    const int i = rowAt(p);
    if (e->button() != Qt::LeftButton || i < 0)
        return;
    NavNode *n = m_rows[i].node;
    if (arrowRect(i).contains(p) || n->url.isEmpty())
        toggle(n);
    else
        Q_EMIT navigate(n->url);
}
void NavPane::mouseDoubleClickEvent(QMouseEvent *e)
{
    const int i = rowAt(e->position().toPoint());
    if (e->button() == Qt::LeftButton && i >= 0)
        toggle(m_rows[i].node);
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
