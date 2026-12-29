#include "options.h"
#include "commands.h"
#include "glyphs.h"
#include <QCheckBox>
#include <QDialogButtonBox>
#include <QGridLayout>
#include <QLabel>
#include <QListWidget>
#include <QPainter>
#include <QPushButton>
#include <QTabWidget>
#include <QVBoxLayout>

OptionsDialog::OptionsDialog(QWidget *parent)
    : QDialog(parent)
    , m_tabs(new QTabWidget(this))
{
    setWindowTitle(QStringLiteral("Options"));
    auto *box = new QVBoxLayout(this);
    box->addWidget(m_tabs);
    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel, this);
    box->addWidget(buttons);
    connect(buttons, &QDialogButtonBox::accepted, this, &OptionsDialog::accept);
    connect(buttons, &QDialogButtonBox::rejected, this, &QDialog::reject);
}
void OptionsDialog::addPage(const QString &name, QWidget *page, std::function<void()> keep)
{
    m_tabs->addTab(page, name);
    m_keep.append(std::move(keep));
}
void OptionsDialog::accept()
{
    for (const auto &keep : m_keep)
        keep();
    QDialog::accept();
}

ViewPage::ViewPage(bool thumbnails, bool network)
    : m_never(new QCheckBox(QStringLiteral("&Always show icons, never thumbnails"), this))
    , m_network(new QCheckBox(QStringLiteral("Show thumbnails of files on the &network"), this))
{
    m_never->setChecked(!thumbnails);
    m_network->setChecked(network);
    m_network->setEnabled(thumbnails);
    connect(m_never, &QCheckBox::toggled, m_network, &QWidget::setDisabled);
    auto *box = new QVBoxLayout(this);
    box->addWidget(m_never);
    box->addWidget(m_network);
    box->addStretch();
}
bool ViewPage::thumbnails() const { return !m_never->isChecked(); }
bool ViewPage::network() const { return m_network->isChecked(); }

ToolbarPage::ToolbarPage(const Commands *commands, const QStringList &now, const QStringList &standard)
    : m_commands(commands)
    , m_all(new QListWidget(this))
    , m_chosen(new QListWidget(this))
{
    auto *grid = new QGridLayout(this);
    auto label = [this](const char *text, QWidget *of) {
        auto *l = new QLabel(QString::fromLatin1(text), this);
        l->setBuddy(of);
        return l;
    };
    auto button = [this](const char *text) {
        auto *b = new QPushButton(QString::fromLatin1(text), this);
        b->setAutoDefault(false); // Enter is OK
        return b;
    };
    m_add = button("&Add");
    m_remove = button("&Remove");
    m_up = button("Move &Up");
    m_down = button("Move &Down");
    auto *restore = button("Restore &defaults");
    auto column = [](std::initializer_list<QWidget *> widgets) {
        auto *c = new QVBoxLayout;
        c->addStretch();
        for (QWidget *w : widgets)
            c->addWidget(w);
        c->addStretch();
        return c;
    };
    grid->addWidget(label("&Commands:", m_all), 0, 0);
    grid->addWidget(label("&Quick Access Toolbar:", m_chosen), 0, 2);
    grid->addWidget(m_all, 1, 0);
    grid->addLayout(column({m_add, m_remove}), 1, 1);
    grid->addWidget(m_chosen, 1, 2);
    grid->addLayout(column({m_up, m_down}), 1, 3);
    grid->addWidget(restore, 2, 2, Qt::AlignLeft);
    // The order of Tab is the order of the work.
    const QList<QWidget *> order{m_all, m_add, m_remove, m_chosen, m_up, m_down, restore};
    for (int i = 1; i < order.size(); ++i)
        setTabOrder(order[i - 1], order[i]);

    for (const QString &id : m_commands->ids())
        m_all->addItem(item(id));
    m_all->setCurrentRow(0);
    fill(now);
    connect(m_add, &QPushButton::clicked, this, &ToolbarPage::add);
    connect(m_remove, &QPushButton::clicked, this, &ToolbarPage::remove);
    connect(m_all, &QListWidget::itemDoubleClicked, this, &ToolbarPage::add);
    connect(m_chosen, &QListWidget::itemDoubleClicked, this, &ToolbarPage::remove);
    connect(m_up, &QPushButton::clicked, this, [this] { move(-1); });
    connect(m_down, &QPushButton::clicked, this, [this] { move(1); });
    connect(restore, &QPushButton::clicked, this, [this, standard] { fill(standard); });
    for (QListWidget *l : {m_all, m_chosen}) {
        l->setMinimumSize(230, 260);
        connect(l, &QListWidget::currentRowChanged, this, &ToolbarPage::sync);
    }
    sync();
}
QListWidgetItem *ToolbarPage::item(const QString &id) const
{
    QPixmap symbol(16, 16);
    symbol.fill(Qt::transparent);
    QPainter p(&symbol);
    Glyphs::command(p, symbol.rect(), id, palette().color(QPalette::Text));
    p.end();
    auto *i = new QListWidgetItem(symbol, m_commands->find(id)->label());
    i->setData(Qt::UserRole, id);
    return i;
}
void ToolbarPage::fill(const QStringList &ids)
{
    m_chosen->clear();
    for (const QString &id : ids)
        if (m_commands->find(id))
            m_chosen->addItem(item(id));
    m_chosen->setCurrentRow(0);
    sync();
}
QStringList ToolbarPage::ids() const
{
    QStringList out;
    for (int r = 0; r < m_chosen->count(); ++r)
        out.append(m_chosen->item(r)->data(Qt::UserRole).toString());
    return out;
}
void ToolbarPage::add()
{
    const QListWidgetItem *from = m_all->currentItem();
    if (!from || ids().contains(from->data(Qt::UserRole).toString()))
        return;
    const int at = m_chosen->currentRow() + 1; // after the selected one, or the first
    m_chosen->insertItem(at, item(from->data(Qt::UserRole).toString()));
    m_chosen->setCurrentRow(at);
    sync();
}
void ToolbarPage::remove()
{
    delete m_chosen->takeItem(m_chosen->currentRow());
    sync();
}
void ToolbarPage::move(int by)
{
    const int to = m_chosen->currentRow() + by;
    m_chosen->insertItem(to, m_chosen->takeItem(m_chosen->currentRow()));
    m_chosen->setCurrentRow(to);
    sync();
}
void ToolbarPage::sync()
{
    const QListWidgetItem *from = m_all->currentItem();
    const int at = m_chosen->currentRow();
    m_add->setEnabled(from && !ids().contains(from->data(Qt::UserRole).toString()));
    m_remove->setEnabled(at >= 0);
    m_up->setEnabled(at > 0);
    m_down->setEnabled(at >= 0 && at < m_chosen->count() - 1);
}
QPushButton *ToolbarPage::button(const QString &text) const
{
    for (QPushButton *b : findChildren<QPushButton *>())
        if (QString(b->text()).remove(QLatin1Char('&')) == text)
            return b;
    return nullptr;
}
