// The menu that a chevron opens: the subfolders of one folder.
//
// This is not a QMenu, for two reasons. Its size and colours must match
// Windows 10, where it stays light in dark mode. And when it is open, the
// pointer can move to another chevron, which then opens its own menu.
#pragma once
#include "location.h"
#include <QWidget>

class CrumbMenu : public QWidget
{
    Q_OBJECT
public:
    explicit CrumbMenu(QWidget *parent);
    void setItems(const QList<Crumb> &items, const QUrl &current);
    void setMessage(const QString &text); // "Loading", or an error
    const QList<Crumb> &items() const { return m_items; }
    bool isBold(int i) const { return m_items.value(i).url == m_current; }
    QRect itemRect(int i) const;
    void openAt(QPoint global, QScreen *screen);

Q_SIGNALS:
    void chosen(const QUrl &url);
    void pointerOutside(QPoint global);
    void step(int direction); // Left or Right arrow key
    void closed();

protected:
    void paintEvent(QPaintEvent *) override;
    void mouseMoveEvent(QMouseEvent *) override;
    void mousePressEvent(QMouseEvent *) override;
    void mouseReleaseEvent(QMouseEvent *) override;
    void wheelEvent(QWheelEvent *) override;
    void keyPressEvent(QKeyEvent *) override;
    void hideEvent(QHideEvent *) override;

private:
    int itemAt(QPoint p) const;
    int visibleCount() const;
    void select(int i);
    void fit();
    QList<Crumb> m_items;
    QUrl m_current;
    QString m_message, m_typed;
    qint64 m_typedAt = 0;
    int m_hot = -1, m_top = 0, m_limit = 1000;
};
