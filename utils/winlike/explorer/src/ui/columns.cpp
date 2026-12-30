#include "columns.h"
#include "filetable.h"
#include <QIntValidator>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QPushButton>
#include <algorithm>

namespace {
struct Known { int column; const char *id, *name; int width; };
// First the standard order of Windows, then the alphabet, as in its dialog.
// Windows does not have Group and Permissions.
const Known All[] = {
    {FileTable::Name, "name", "Name", 273},
    {FileTable::Modified, "modified", "Date modified", 144},
    {FileTable::Type, "type", "Type", 120},
    {FileTable::Size, "size", "Size", 80},
    {FileTable::Attributes, "attributes", "Attributes", 100},
    {FileTable::Accessed, "accessed", "Date accessed", 144},
    {FileTable::Created, "created", "Date created", 144},
    {FileTable::Extension, "extension", "File extension", 100},
    {FileTable::Folder, "folder", "Folder", 120},
    {FileTable::FolderPath, "folderPath", "Folder path", 240},
    {FileTable::Group, "group", "Group", 120},
    {FileTable::LinkTarget, "linkTarget", "Link target", 240},
    {FileTable::Owner, "owner", "Owner", 120},
    {FileTable::Permissions, "permissions", "Permissions", 100},
    {FileTable::TotalSize, "totalSize", "Total Size", 128},
    {FileTable::FreeSpace, "freeSpace", "Free Space", 128},
    {FileTable::Original, "original", "Original Location", 240},
    {FileTable::Deleted, "deleted", "Date Deleted", 144},
};
constexpr int ResultsNameWidth = 161, MinWidth = 30, MaxWidth = 9999;
const Known &known(int column)
{
    return *std::find_if(std::begin(All), std::end(All), [column](const Known &k) { return k.column == column; });
}
enum Role { ColumnRole = Qt::UserRole, WidthRole };
}

QString Columns::name(int column) { return QString::fromLatin1(known(column).name); }
QString Columns::id(int column) { return QString::fromLatin1(known(column).id); }
int Columns::fromId(const QString &id)
{
    for (const Known &k : All)
        if (id == QLatin1String(k.id))
            return k.column;
    return -1;
}
bool Columns::startsWithLargest(int c) { return c == FileTable::Modified || c == FileTable::Size || c == FileTable::Created || c == FileTable::Accessed || c == FileTable::TotalSize || c == FileTable::FreeSpace || c == FileTable::Deleted; }
static ColumnList shownFirst(ColumnList c)
{
    std::stable_partition(c.begin(), c.end(), [](const ColumnState &s) { return s.shown; });
    return c;
}
ColumnList Columns::standard(Set set)
{
    if (set == Set::ThisPc) // the only place with disks
        return {{FileTable::Name, 160, true}, {FileTable::Type, 200, true}, {FileTable::TotalSize, 128, true}, {FileTable::FreeSpace, 128, true}};
    if (set == Set::Bin) // the standard order of Windows. The widths are ours
        return {{FileTable::Name, 200, true}, {FileTable::Original, 200, true}, {FileTable::Deleted, 144, true}, {FileTable::Size, 80, true}, {FileTable::Type, 120, true}, {FileTable::Modified, 144, true}};
    const bool results = set == Set::Results;
    ColumnList out;
    for (const Known &k : All) {
        if (k.column >= FileTable::TotalSize) // only in This PC and in the bin
            continue;
        const bool usual = k.column <= FileTable::Type; // Name, Size, Modified, Type
        out.append({k.column, results && k.column == FileTable::Name ? ResultsNameWidth : k.width, usual || (results && k.column == FileTable::Folder)});
    }
    return shownFirst(out);
}
QStringList Columns::toText(const ColumnList &columns)
{
    QStringList out;
    for (const ColumnState &c : columns)
        out.append(QStringLiteral("%1:%2:%3").arg(id(c.column)).arg(c.width).arg(c.shown ? 1 : 0));
    return out;
}
ColumnList Columns::fromText(const QStringList &text, Set set)
{
    ColumnList rest = standard(set), out;
    if (text.isEmpty())
        return rest;
    for (const QString &t : text) {
        const QStringList part = t.split(QLatin1Char(':'));
        const int c = fromId(part.value(0));
        const auto it = std::find_if(rest.begin(), rest.end(), [c](const ColumnState &s) { return s.column == c; });
        if (it == rest.end())
            continue;
        out.append({c, qBound(MinWidth, part.value(1).toInt(), MaxWidth), c == FileTable::Name || part.value(2) == QLatin1String("1")});
        rest.erase(it);
    }
    for (ColumnState &c : rest) // a column that this version added
        c.shown = c.column == FileTable::Name;
    return shownFirst(out + rest);
}

// The places of the controls are those of Windows, without its title bar. The
// look is the style of the desktop.
ColumnDialog::ColumnDialog(const ColumnList &columns, int current, QWidget *parent)
    : QDialog(parent)
    , m_list(new QListWidget(this))
    , m_width(new QLineEdit(this))
{
    setWindowTitle(QStringLiteral("Choose Details"));
    setFixedSize(339, 418);
    auto label = [this](const QString &text, const QRect &r) {
        auto *l = new QLabel(text, this);
        l->setWordWrap(r.height() > 20);
        l->setGeometry(r);
        return l;
    };
    auto button = [this](const char *text, int x, int y) {
        auto *b = new QPushButton(QString::fromLatin1(text), this);
        b->setGeometry(x, y, 75, 23);
        b->setAutoDefault(false);
        return b;
    };
    label(QStringLiteral("Select the details that you want to display for the items in this folder."), {11, 10, 315, 32});
    label(QStringLiteral("Details:"), {11, 42, 200, 18})->setBuddy(m_list);
    m_list->setGeometry(11, 63, 233, 262);
    m_up = button("Move Up", 254, 64);
    m_down = button("Move Down", 254, 92);
    m_show = button("Show", 254, 120);
    m_hide = button("Hide", 254, 147);
    label(QStringLiteral("Width of selected column (in pixels):"), {11, 340, 200, 18})->setBuddy(m_width);
    m_width->setGeometry(213, 338, 31, 23);
    m_width->setValidator(new QIntValidator(1, MaxWidth, this));
    auto *line = new QFrame(this);
    line->setFrameShape(QFrame::HLine);
    line->setGeometry(11, 371, 317, 2);
    auto *ok = button("OK", 169, 385), *cancel = button("Cancel", 254, 385);
    ok->setDefault(true);
    connect(ok, &QPushButton::clicked, this, &QDialog::accept);
    connect(cancel, &QPushButton::clicked, this, &QDialog::reject);

    for (const ColumnState &c : columns) {
        auto *i = new QListWidgetItem(Columns::name(c.column), m_list);
        i->setData(ColumnRole, c.column);
        i->setData(WidthRole, c.width);
        i->setCheckState(c.shown ? Qt::Checked : Qt::Unchecked);
        if (c.column == FileTable::Name) // a file always shows its name
            i->setFlags(i->flags() & ~Qt::ItemIsUserCheckable);
        if (c.column == current)
            m_list->setCurrentItem(i);
    }
    if (m_list->currentRow() < 0)
        m_list->setCurrentRow(0);
    connect(m_up, &QPushButton::clicked, this, [this] { move(-1); });
    connect(m_down, &QPushButton::clicked, this, [this] { move(1); });
    connect(m_show, &QPushButton::clicked, this, [this] { setShown(true); });
    connect(m_hide, &QPushButton::clicked, this, [this] { setShown(false); });
    connect(m_list, &QListWidget::currentRowChanged, this, &ColumnDialog::sync);
    connect(m_list, &QListWidget::itemChanged, this, &ColumnDialog::sync);
    connect(m_width, &QLineEdit::textEdited, this, [this](const QString &t) {
        if (t.toInt() > 0)
            m_list->currentItem()->setData(WidthRole, t.toInt());
    });
    sync();
    m_list->setFocus();
}
void ColumnDialog::sync()
{
    const QListWidgetItem *i = m_list->currentItem();
    if (!i)
        return;
    const bool fixed = i->data(ColumnRole).toInt() == FileTable::Name, on = i->checkState() == Qt::Checked;
    m_up->setEnabled(m_list->currentRow() > 0);
    m_down->setEnabled(m_list->currentRow() < m_list->count() - 1);
    m_show->setEnabled(!fixed && !on);
    m_hide->setEnabled(!fixed && on);
    if (const QString w = QString::number(i->data(WidthRole).toInt()); m_width->text().toInt() != w.toInt())
        m_width->setText(w);
}
void ColumnDialog::move(int by)
{
    const int row = m_list->currentRow();
    QListWidgetItem *i = m_list->takeItem(row);
    m_list->insertItem(row + by, i);
    m_list->setCurrentItem(i);
    sync();
}
void ColumnDialog::setShown(bool on) { m_list->currentItem()->setCheckState(on ? Qt::Checked : Qt::Unchecked); }
ColumnList ColumnDialog::columns() const
{
    ColumnList out;
    for (int r = 0; r < m_list->count(); ++r) {
        const QListWidgetItem *i = m_list->item(r);
        out.append({i->data(ColumnRole).toInt(), qBound(MinWidth, i->data(WidthRole).toInt(), MaxWidth), i->checkState() == Qt::Checked});
    }
    return shownFirst(out);
}
QPushButton *ColumnDialog::button(const QString &text) const
{
    for (QPushButton *b : findChildren<QPushButton *>())
        if (b->text() == text)
            return b;
    return nullptr;
}
