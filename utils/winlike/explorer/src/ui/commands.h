// Each action of the app is one Command in one list. The ribbon, the title bar
// buttons, the menus and the shortcuts read this list, and refer to a command
// by its id. Thus a customised layout is only a list of ids in a settings
// file.
//
// A command never refers to a folder view directly. It asks the window for the
// current one, so it needs no change when the window gets tabs.
#pragma once
#include <QAction>
#include <QHash>
#include <QKeySequence>
#include <QObject>
#include <QStringList>
#include <functional>

struct Command {
    QString id;   // "copy". It goes in settings files, so it never changes.
    QString text; // "Copy"
    QList<QKeySequence> keys;
    std::function<void()> run;
    std::function<bool()> enabled = [] { return true; };
    std::function<bool()> checked = {}; // empty: the command has no on/off state
    QString group = {}; // "Sort by": where the text alone is not clear
    QString label() const { return group.isEmpty() ? text : group + QStringLiteral(": ") + text; }
    // A screen reader reads the keys. The menu does not show them, as in
    // Windows, and only the open menu answers to them.
    void describe(QAction *a) const
    {
        a->setShortcuts(keys);
        a->setShortcutContext(Qt::WidgetShortcut);
        a->setShortcutVisibleInContextMenu(false);
    }
};

class Commands : public QObject
{
    Q_OBJECT
public:
    using QObject::QObject;
    void add(const Command &c)
    {
        Q_ASSERT(!m_all.contains(c.id));
        m_order.append(c.id);
        m_all.insert(c.id, c);
    }
    const Command *find(const QString &id) const
    {
        const auto it = m_all.constFind(id);
        return it == m_all.constEnd() ? nullptr : &*it;
    }
    const QStringList &ids() const { return m_order; }
    bool isEnabled(const QString &id) const { return find(id) && find(id)->enabled(); }
    bool run(const QString &id) const
    {
        if (!isEnabled(id))
            return false;
        find(id)->run();
        return true;
    }

Q_SIGNALS:
    void changed(); // the enabled or checked state of a command is different

private:
    QStringList m_order;
    QHash<QString, Command> m_all;
};
