// The columns of the Details view: which ones show, their order and widths, and
// the two ways to change them: the menu of the header, and "Choose Details".
//
// Windows has about 300 columns. We offer only those that Files can fill.
#pragma once
#include <QDialog>
#include <QList>
#include <QStringList>
class QLineEdit;
class QListWidget;
class QPushButton;

struct ColumnState {
    int column; // FileTable::Column
    int width;
    bool shown;
    bool operator==(const ColumnState &) const = default;
};
using ColumnList = QList<ColumnState>; // each column one time, in the order on the screen. The shown ones are first

namespace Columns {
QString name(int column);
bool startsWithLargest(int column); // the first click sorts from high to low
enum class Set { Folder, Results, ThisPc, Bin };
ColumnList standard(Set set);
// For the settings: "name:273:1". Text that is not valid has no effect.
QStringList toText(const ColumnList &columns);
ColumnList fromText(const QStringList &text, Set set);
QString id(int column); // it goes in settings files, so it never changes
int fromId(const QString &id); // -1: there is none
}

class ColumnDialog : public QDialog
{
    Q_OBJECT
public:
    ColumnDialog(const ColumnList &columns, int current, QWidget *parent);
    ColumnList columns() const;
    // For the tests.
    QListWidget *list() const { return m_list; }
    QLineEdit *width() const { return m_width; }
    QPushButton *button(const QString &text) const;

private:
    void sync();
    void move(int by);
    void setShown(bool on);
    QListWidget *m_list;
    QLineEdit *m_width;
    QPushButton *m_up, *m_down, *m_show, *m_hide;
};
