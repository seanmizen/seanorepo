// The row below the ribbon: Back, Forward, Recent, Up, the address bar, a
// divider that the user can drag, and the search box.
#pragma once
#include "palette.h"
#include <QUrl>
#include <QWidget>

class AddressBar;
class QLineEdit;

class AddressRow : public QWidget
{
    Q_OBJECT
public:
    static constexpr int Height = 35;

    explicit AddressRow(QWidget *parent = nullptr);
    AddressBar *bar() const { return m_bar; }
    QLineEdit *search() const { return m_search; }
    QRect dividerRect() const;
    void setUrl(const QUrl &url); // the folder is open: a new step in the history
    void setPalette10(const Palette &p);

public Q_SLOTS:
    void back() { go(m_at - 1); }
    void forward() { go(m_at + 1); }
    void up();

Q_SIGNALS:
    void navigate(const QUrl &url);
    void searchChanged(const QString &text);

protected:
    void paintEvent(QPaintEvent *) override;
    void resizeEvent(QResizeEvent *) override;
    void mouseMoveEvent(QMouseEvent *) override;
    void mousePressEvent(QMouseEvent *) override;
    void mouseReleaseEvent(QMouseEvent *) override;
    void leaveEvent(QEvent *) override;

private:
    void go(int step);
    int buttonAt(QPoint p) const;
    bool enabled(int button) const;
    QRect searchRect() const;
    AddressBar *m_bar;
    QLineEdit *m_search;
    QList<QUrl> m_steps;
    int m_at = -1, m_searchWidth = 266, m_hot = -1;
    bool m_drag = false;
    Palette m_pal = Palette::dark();
};
