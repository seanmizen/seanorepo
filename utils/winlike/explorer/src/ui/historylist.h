// The list of previous locations, below the address bar.
//
// The text field of the bar keeps the focus. The list gets the keys while it is
// open, uses those that move in it, and gives all others to the text field.
// Measured on Windows 10 at 100% (docs/spec.md, "History list").
#pragma once
#include "location.h"
#include "palette.h"
#include <QListView>

class QLineEdit;
class QStandardItemModel;

class HistoryList : public QListView
{
    Q_OBJECT
public:
    static constexpr int RowHeight = 16, MaxRows = 14;

    HistoryList(QLineEdit *edit, QWidget *parent);
    void setPalette10(const Palette &p);
    void openAt(QPoint global, int above, int width, const QList<Crumb> &places, const QUrl &current); // above: the height of the bar
    void clearRow(); // the user types, so no row is current
    int row() const { return currentIndex().isValid() ? currentIndex().row() : -1; }
    Crumb place(int row) const;

Q_SIGNALS:
    void moved(const Crumb &place);  // with a key. The pointer does not change the text
    void chosen(const Crumb &place); // with a click
    void entered(); // Enter: go to the text
    void cancelled(); // Esc
    void closed();

protected:
    void keyPressEvent(QKeyEvent *e) override;
    bool event(QEvent *e) override;
    void mousePressEvent(QMouseEvent *) override {} // a row works when the button goes up
    void mouseMoveEvent(QMouseEvent *e) override;
    void mouseReleaseEvent(QMouseEvent *e) override;
    void wheelEvent(QWheelEvent *e) override;
    void hideEvent(QHideEvent *e) override;

private:
    void go(int row);
    QLineEdit *m_edit;
    QStandardItemModel *m_rows;
    QPoint m_pointer; // the last place of the pointer
    bool m_pointerKnown = false;
};
