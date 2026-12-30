#include "access.h"
#include "navpane.h"
#include <QAccessibleWidget>
#include <QHash>
#include <QPointer>

namespace {
// A row of the navigation pane. It is no widget, so it says all of this itself.
class RowAccess : public QAccessibleInterface, public QAccessibleActionInterface, public QAccessibleAttributesInterface
{
public:
    RowAccess(NavPane *pane, const NavNode *node)
        : m_pane(pane)
        , m_node(node)
    {
    }
    bool isValid() const override { return row() >= 0; }
    QObject *object() const override { return nullptr; }
    QAccessibleInterface *childAt(int, int) const override { return nullptr; }
    QAccessibleInterface *parent() const override { return QAccessible::queryAccessibleInterface(m_pane); }
    QAccessibleInterface *child(int) const override { return nullptr; }
    int childCount() const override { return 0; }
    int indexOfChild(const QAccessibleInterface *) const override { return -1; }
    QAccessible::Role role() const override { return QAccessible::TreeItem; }
    void setText(QAccessible::Text, const QString &) override {}
    QString text(QAccessible::Text t) const override { return t == QAccessible::Name && isValid() ? m_node->name : QString(); }
    QRect rect() const override
    {
        const int i = row();
        return i < 0 ? QRect() : QRect(m_pane->viewport()->mapToGlobal(m_pane->rowRect(i).topLeft()), m_pane->rowRect(i).size());
    }
    QAccessible::State state() const override
    {
        QAccessible::State s;
        const int i = row();
        if (i < 0) {
            s.invalid = true;
            return s;
        }
        s.focusable = s.selectable = true;
        s.selected = i == m_pane->currentRow();
        s.focused = m_pane->hasFocus() && i == m_pane->focusRow();
        s.expandable = !m_node->leaf;
        s.expanded = !m_node->leaf && m_node->expanded;
        s.collapsed = !m_node->leaf && !m_node->expanded;
        s.offscreen = !m_pane->rowRect(i).intersects(m_pane->viewport()->rect());
        return s;
    }
    void *interface_cast(QAccessible::InterfaceType t) override
    {
        if (t == QAccessible::ActionInterface)
            return static_cast<QAccessibleActionInterface *>(this);
        if (t == QAccessible::AttributesInterface)
            return static_cast<QAccessibleAttributesInterface *>(this);
        return nullptr;
    }
    QStringList actionNames() const override
    {
        QStringList out;
        if (isValid())
            out.append(pressAction());
        if (isValid() && !m_node->leaf)
            out.append(toggleAction());
        return out;
    }
    void doAction(const QString &name) override
    {
        if (const int i = row(); i >= 0)
            name == toggleAction() ? m_pane->toggleRow(i) : m_pane->openRow(i);
    }
    QStringList keyBindingsForAction(const QString &) const override { return {}; }
    QList<QAccessible::Attribute> attributeKeys() const override { return {QAccessible::Attribute::Level}; }
    QVariant attributeValue(QAccessible::Attribute a) const override
    {
        return a == QAccessible::Attribute::Level && isValid() ? QVariant(m_node->depth + 1) : QVariant();
    }

private:
    int row() const { return m_pane ? m_pane->rowOf(m_node) : -1; } // m_node can be gone. Then no row has it
    QPointer<NavPane> m_pane;
    const NavNode *m_node;
};

class PaneAccess : public QAccessibleWidget
{
public:
    explicit PaneAccess(NavPane *pane)
        : QAccessibleWidget(pane, QAccessible::Tree)
    {
    }
    ~PaneAccess() override
    {
        for (QAccessible::Id id : std::as_const(m_rows))
            QAccessible::deleteAccessibleInterface(id);
    }
    int childCount() const override { return pane()->rowCount(); }
    QAccessibleInterface *child(int i) const override
    {
        const NavNode *n = pane()->nodeAt(i);
        if (!n)
            return nullptr;
        if (m_rows.size() > childCount()) // some of them are closed or gone
            m_rows.removeIf([this](const auto &r) {
                const bool gone = pane()->rowOf(r.key()) < 0;
                if (gone)
                    QAccessible::deleteAccessibleInterface(r.value());
                return gone;
            });
        auto it = m_rows.find(n);
        if (it == m_rows.end())
            it = m_rows.insert(n, QAccessible::registerAccessibleInterface(new RowAccess(pane(), n)));
        return QAccessible::accessibleInterface(*it);
    }
    int indexOfChild(const QAccessibleInterface *c) const override
    {
        for (int i = 0; i < childCount(); ++i)
            if (child(i) == c)
                return i;
        return -1;
    }
    QAccessibleInterface *childAt(int x, int y) const override { return child(pane()->rowAt(pane()->viewport()->mapFromGlobal(QPoint(x, y)))); }
    QAccessibleInterface *focusChild() const override { return pane()->hasFocus() ? child(pane()->focusRow()) : nullptr; }

private:
    NavPane *pane() const { return static_cast<NavPane *>(widget()); }
    mutable QHash<const NavNode *, QAccessible::Id> m_rows;
};

QAccessibleInterface *make(const QString &type, QObject *o)
{
    if (!o || !o->isWidgetType())
        return nullptr;
    auto *w = static_cast<QWidget *>(o);
    if (type == QLatin1String("NavPane"))
        return new PaneAccess(static_cast<NavPane *>(w));
    for (auto [name, role] : {std::pair{"StatusBar", QAccessible::StatusBar}, {"TitleBar", QAccessible::TitleBar},
                              {"AddressRow", QAccessible::ToolBar}, {"AddressBar", QAccessible::Grouping}, {"FileHeader", QAccessible::Button}})
        if (type == QLatin1String(name))
            return new QAccessibleWidget(w, role);
    return nullptr;
}
}

void Access::install()
{
    static const bool once = [] {
        QAccessible::installFactory(make);
        return true;
    }();
    Q_UNUSED(once)
}
void Access::focusRow(NavPane *pane, int row)
{
    if (row < 0 || !pane->hasFocus() || !QAccessible::isActive())
        return;
    QAccessibleEvent e(pane, QAccessible::Focus);
    e.setChild(row);
    QAccessible::updateAccessibility(&e);
}
void Access::rowChanged(NavPane *pane, int row)
{
    if (row < 0 || !QAccessible::isActive())
        return;
    QAccessible::State s;
    s.expanded = true;
    QAccessibleStateChangeEvent e(pane, s);
    e.setChild(row);
    QAccessible::updateAccessibility(&e);
}
