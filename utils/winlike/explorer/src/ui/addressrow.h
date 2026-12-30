// The row below the ribbon: Back, Forward, Recent, Up, the address bar, a
// divider that the user can drag, and the search box.
#pragma once
#include "palette.h"
#include <QUrl>
#include <QWidget>
#include <array>

class AddressBar;
class Files;
class PartButton;
class QLineEdit;

class AddressRow : public QWidget
{
    Q_OBJECT
public:
    static constexpr int Height = 35;

    explicit AddressRow(Files *files, QWidget *parent = nullptr);
    AddressBar *bar() const { return m_bar; }
    QLineEdit *search() const { return m_search; }
    QRect dividerRect() const;
    QRect clearRect() const; // empty if the search box has no text
    // The row holds no history. Each folder view has its own, so that tabs work.
    void placesChanged(); // the same folder can have other crumbs now
    void setState(const QUrl &url, const QList<QUrl> &steps, int at, bool searching = false);
    QWidgetList stops() const; // for Tab, in its order
    void setSearch(const QString &text); // the text of the view that is shown now
    void setPalette10(const Palette &p);

Q_SIGNALS:
    void navigate(const QUrl &url);
    void step(int index); // Back, Forward and the Recent menu
    void up();
    void searchChanged(const QString &text); // by the user, not by setSearch
    void searchNow();                        // Enter
    void searchLeft();                       // Esc

protected:
    bool eventFilter(QObject *o, QEvent *e) override;
    void paintEvent(QPaintEvent *) override;
    void resizeEvent(QResizeEvent *) override;
    void mouseMoveEvent(QMouseEvent *) override;
    void mousePressEvent(QMouseEvent *) override;
    void mouseReleaseEvent(QMouseEvent *) override;
    void leaveEvent(QEvent *) override;

private:
    int buttonAt(QPoint p) const;
    bool enabled(int button) const;
    void press(int button);
    void tellButtons(); // the state of each one
    QRect searchRect() const;
    Files *m_files;
    AddressBar *m_bar;
    QLineEdit *m_search;
    std::array<PartButton *, 4> m_buttons;
    QList<QUrl> m_steps;
    int m_at = -1, m_searchWidth = 266, m_hot = -1;
    QUrl m_url;
    bool m_drag = false, m_overClear = false;
    Palette m_pal = Palette::dark();
};
