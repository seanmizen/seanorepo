#include "addressbar.h"
#include "crumbmenu.h"
#include "glyphs.h"
#include <KIO/ListJob>
#include <KUrlCompletion>
#include <QAbstractItemView>
#include <QApplication>
#include <QClipboard>
#include <QCollator>
#include <QCompleter>
#include <QContextMenuEvent>
#include <QLineEdit>
#include <QMenu>
#include <QMouseEvent>
#include <QPainter>
#include <QScreen>
#include <algorithm>
#include <memory>

// Measured on Windows 10 at 100% (docs/spec.md). All x values are from the
// left edge of the bar.
static constexpr int IconX = 5, RootX = 21, ChevronWidth = 14, PadLeft = 5, PadRight = 4;
static constexpr int HistoryWidth = 17, RefreshWidth = 19, BlankMin = 40, EditTextX = 25;

AddressBar::AddressBar(QWidget *parent)
    : QWidget(parent)
    , m_menu(new CrumbMenu(this))
    , m_edit(new QLineEdit(this))
    , m_completer(new QCompleter(&m_suggestions, this))
    , m_completion(new KUrlCompletion(KUrlCompletion::DirCompletion))
{
    setFixedHeight(Height);
    setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
    setMouseTracking(true);
    setAccessibleName(QStringLiteral("Address"));

    m_edit->setFrame(false);
    m_edit->setTextMargins(-2, 0, 0, 0); // QLineEdit adds 2 px of its own.
    m_edit->installEventFilter(this);
    m_edit->hide();
    m_completer->setCompletionMode(QCompleter::UnfilteredPopupCompletion);
    m_completer->setMaxVisibleItems(14);
    m_completer->setWidget(m_edit);
    connect(m_edit, &QLineEdit::textEdited, this, &AddressBar::suggest);
    connect(m_completer, qOverload<const QString &>(&QCompleter::activated), this, &AddressBar::accept);
    connect(m_completer, qOverload<const QString &>(&QCompleter::highlighted), m_edit, &QLineEdit::setText);
    // A slow place gives its names later.
    connect(m_completion, &KCompletion::matches, this, [this](const QStringList &) {
        if (isEditing())
            suggest(m_edit->text());
    });

    connect(m_menu, &CrumbMenu::chosen, this, &AddressBar::navigate);
    connect(m_menu, &CrumbMenu::closed, this, [this] {
        if (m_listJob)
            m_listJob->kill();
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
    if (m_listJob)
        m_listJob->kill();
    if (m_checkJob)
        m_checkJob->kill();
    delete m_completion;
}

void AddressBar::setPalette10(const Palette &p)
{
    m_pal = p;
    m_edit->setStyleSheet(QStringLiteral("QLineEdit{background:%1;color:%2;border:0;selection-background-color:%3;selection-color:#fff}")
                              .arg(p.band.name(), p.text.name(), p.selection.name()));
    m_completer->popup()->setStyleSheet(QStringLiteral("QAbstractItemView{background:%1;color:%2;border:1px solid #0078d7;selection-background-color:%3;selection-color:#fff}")
                                            .arg(p.band.name(), p.text.name(), p.selection.name()));
    update();
}

void AddressBar::setUrl(const QUrl &url)
{
    m_url = Location::normal(url);
    m_crumbs = Location::crumbs(m_url);
    const QString text = Location::toText(m_url);
    m_history.removeAll(text);
    m_history.prepend(text);
    while (m_history.size() > 25)
        m_history.removeLast();
    m_menu->hide();
    cancelEdit();
    checkSubfolders();
    layoutCrumbs();
}

// The last folder has a chevron only if it has subfolders.
void AddressBar::checkSubfolders()
{
    if (m_checkJob)
        m_checkJob->kill();
    m_lastHasSubfolders = m_url == Location::thisPc();
    if (Location::isVirtual(m_url))
        return;
    auto *job = KIO::listDir(m_url, KIO::HideProgressInfo, KIO::ListJob::ListFlags{});
    job->setUiDelegate(nullptr);
    m_checkJob = job;
    connect(job, &KIO::ListJob::entries, this, [this, job](KIO::Job *, const KIO::UDSEntryList &list) {
        const bool found = std::any_of(list.begin(), list.end(), [](const KIO::UDSEntry &e) {
            return e.isDir() && !e.stringValue(KIO::UDSEntry::UDS_NAME).startsWith(QLatin1Char('.'));
        });
        if (found && job == m_checkJob) {
            m_lastHasSubfolders = true;
            job->kill();
            layoutCrumbs();
        }
    });
}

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
        c[i] = i < n - 1 || m_lastHasSubfolders ? ChevronWidth : 0;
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
        Glyphs::folder(p, QRect(IconX + 1, 3, 16, 16));
    } else {
        Glyphs::folder(p, QRect(IconX, 3, 16, 16));
        const Hit active = m_open.part != None ? m_open : m_down.part != None ? m_down : m_hot;
        const bool pressed = m_open.part != None || m_down.part != None;

        const bool rootOpen = m_open.part == Root;
        if (active.part == Root)
            button(rootRect(), pressed);
        if (m_first > 0)
            Glyphs::overflow(p, centre(rootRect()), m_pal.glyph);
        else if (rootOpen)
            Glyphs::chevronDown(p, centre(rootRect()) - QPointF(0, 1), m_pal.glyph);
        else
            Glyphs::chevronRight(p, centre(rootRect()), m_pal.glyph);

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
                Glyphs::chevronDown(p, centre(m_chevrons[i]) - QPointF(0, 1), m_pal.glyph);
            else
                Glyphs::chevronRight(p, centre(m_chevrons[i]), m_pal.glyph);
        }
        if (m_hot.part == History)
            p.fillRect(historyRect(), m_pal.hover);
    }
    if (m_hot.part == Refresh)
        p.fillRect(refreshRect(), m_pal.hover);
    p.fillRect(QRect(refreshRect().left() - 1, 1, 1, Height - 2), m_pal.band.lightness() < 128 ? QColor(0x151515) : m_pal.border);
    Glyphs::chevronDownLarge(p, centre(historyRect()) + QPointF(-1, 1), m_pal.glyph);
    Glyphs::refresh(p, centre(refreshRect()), m_pal.glyph);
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
void AddressBar::leaveEvent(QEvent *)
{
    m_hot = {};
    update();
}
void AddressBar::mouseMoveEvent(QMouseEvent *e)
{
    const Hit h = hitTest(e->position().toPoint());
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
    const Hit h = hitTest(e->position().toPoint());
    switch (h.part) {
    case Root:
    case Chevron: openMenu(h); break;
    case Blank: edit(); break;
    case History: isEditing() && m_completer->popup()->isVisible() ? cancelEdit() : openHistory(); break;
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
    if (down.part == Name)
        Q_EMIT navigate(m_crumbs[down.i].url);
    else if (down.part == Refresh)
        Q_EMIT refresh();
}
void AddressBar::contextMenuEvent(QContextMenuEvent *e)
{
    if (isEditing())
        return;
    QMenu m(this);
    m.addAction(QStringLiteral("Copy address"), this, [this] { QApplication::clipboard()->setText(Location::toText(m_url)); });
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
    if (m_listJob)
        m_listJob->kill();
    if (folder.isEmpty()) {
        m_menu->setItems({{QStringLiteral("This PC"), Location::thisPc()}, {QStringLiteral("Network"), Location::network()}}, current);
        return;
    }
    if (Location::isVirtual(folder)) {
        m_menu->setItems(folder == Location::thisPc() ? Location::thisPcChildren() : QList<Crumb>(), current);
        return;
    }
    m_menu->setMessage(QStringLiteral("Loading..."));
    auto *job = KIO::listDir(folder, KIO::HideProgressInfo, KIO::ListJob::ListFlags{});
    job->setUiDelegate(nullptr);
    m_listJob = job;
    auto found = std::make_shared<QList<Crumb>>();
    connect(job, &KIO::ListJob::entries, this, [folder, found](KIO::Job *, const KIO::UDSEntryList &entries) {
        for (const KIO::UDSEntry &e : entries) {
            const QString name = e.stringValue(KIO::UDSEntry::UDS_NAME);
            if (!e.isDir() || name.startsWith(QLatin1Char('.')))
                continue;
            QUrl u = folder;
            u.setPath(folder.path() + (folder.path().endsWith(QLatin1Char('/')) ? QString() : QStringLiteral("/")) + name);
            found->append({name, u});
        }
    });
    connect(job, &KJob::result, this, [this, job, found, current] {
        if (job != m_listJob || !m_menu->isVisible())
            return;
        if (job->error()) {
            m_menu->setMessage(job->errorString());
            return;
        }
        // "File 2" comes before "File 10". The C locale cannot do this.
        const QLocale here;
        QCollator order(here.language() == QLocale::C ? QLocale(QLocale::English) : here);
        order.setNumericMode(true);
        order.setCaseSensitivity(Qt::CaseInsensitive);
        std::sort(found->begin(), found->end(), [&](const Crumb &a, const Crumb &b) { return order.compare(a.name, b.name) < 0; });
        m_menu->setItems(*found, current);
    });
}

bool AddressBar::isEditing() const { return !m_edit->isHidden(); }

void AddressBar::edit()
{
    m_menu->hide();
    m_hot = {};
    m_completion->setDir(Location::isVirtual(m_url) ? QUrl() : m_url);
    m_edit->setText(Location::toText(m_url));
    m_edit->show();
    m_edit->setFocus(Qt::ShortcutFocusReason);
    m_edit->selectAll();
    update();
}
void AddressBar::openHistory()
{
    edit();
    m_edit->end(false);
    m_suggestions.setStringList(m_history);
    m_completer->complete(QRect(1 - EditTextX, 0, historyRect().right(), Height - 3));
}
void AddressBar::cancelEdit()
{
    if (!isEditing())
        return;
    m_completer->popup()->hide();
    const bool focus = m_edit->hasFocus();
    m_edit->hide();
    if (focus && parentWidget())
        parentWidget()->setFocus();
    update();
}
void AddressBar::suggest(const QString &text)
{
    if (text.isEmpty()) {
        m_completer->popup()->hide();
        return;
    }
    m_completion->makeCompletion(text);
    QStringList all = m_completion->allMatches();
    all.sort(Qt::CaseInsensitive);
    m_suggestions.setStringList(all);
    if (all.isEmpty())
        m_completer->popup()->hide();
    else
        m_completer->complete(QRect(1 - EditTextX, 0, historyRect().right(), Height - 3));
}
void AddressBar::accept(const QString &text)
{
    const QUrl url = Location::fromText(text, m_url);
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
        if (key == Qt::Key_Return || key == Qt::Key_Enter) {
            accept(m_edit->text());
            return true;
        }
    }
    if (o == m_edit && e->type() == QEvent::FocusOut) {
        const auto reason = static_cast<QFocusEvent *>(e)->reason();
        if (reason != Qt::PopupFocusReason && reason != Qt::ActiveWindowFocusReason && reason != Qt::MenuBarFocusReason)
            QMetaObject::invokeMethod(this, &AddressBar::cancelEdit, Qt::QueuedConnection);
    }
    return QWidget::eventFilter(o, e);
}
