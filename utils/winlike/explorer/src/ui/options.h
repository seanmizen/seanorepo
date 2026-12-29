// The Options window. Each page is a widget and a function that keeps its
// choices. To add a page, call addPage().
#pragma once
#include <QDialog>
#include <QStringList>
#include <functional>
class QCheckBox;
class Commands;
class QListWidget;
class QListWidgetItem;
class QPushButton;
class QTabWidget;

class OptionsDialog : public QDialog
{
    Q_OBJECT
public:
    explicit OptionsDialog(QWidget *parent);
    void addPage(const QString &name, QWidget *page, std::function<void()> keep); // OK runs `keep`
    void accept() override;

private:
    QTabWidget *m_tabs;
    QList<std::function<void()>> m_keep;
};

// What the files show.
class ViewPage : public QWidget
{
public:
    ViewPage(bool thumbnails, bool network);
    bool thumbnails() const;
    bool network() const;

private:
    QCheckBox *m_never, *m_network;
};

// The commands of the quick access toolbar: which ones, and their order.
class ToolbarPage : public QWidget
{
    Q_OBJECT
public:
    ToolbarPage(const Commands *commands, const QStringList &now, const QStringList &standard);
    QStringList ids() const;
    // For the tests.
    QListWidget *all() const { return m_all; }
    QListWidget *chosen() const { return m_chosen; }
    QPushButton *button(const QString &text) const;

private:
    QListWidgetItem *item(const QString &id) const;
    void fill(const QStringList &ids);
    void add();
    void remove();
    void move(int by);
    void sync();
    const Commands *m_commands;
    QListWidget *m_all, *m_chosen;
    QPushButton *m_add, *m_remove, *m_up, *m_down;
};
