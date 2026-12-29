// The title bar of Windows 10: the folder icon, the quick access buttons, the
// title and the caption buttons. The buttons are a list of command ids, which
// the user can change.
#pragma once
#include "palette.h"
#include <QStringList>
#include <QWidget>

class Commands;
class QMenu;

class TitleBar : public QWidget
{
    Q_OBJECT
public:
    static constexpr int Height = 30;
    TitleBar(Commands *commands, QWidget *parent);
    void setTitle(const QString &t) { m_title = t; update(); }
    void setPalette10(const WindowPalette &p) { m_pal = &p; update(); }
    QStringList buttons() const { return m_ids; }
    void setButtons(const QStringList &ids);
    static QStringList standardButtons() { return {QStringLiteral("properties"), QStringLiteral("newFolder")}; }
    void fillCustomiseMenu(QMenu *menu);
    QRect buttonRect(int i) const; // a quick access button
    QRect moreRect() const;        // the arrow that opens the customise menu
    QRect captionRect(int i) const; // 0 minimise, 1 maximise, 2 close

Q_SIGNALS:
    void buttonsChanged(const QStringList &ids); // by the user
    void moreCommandsWanted();

protected:
    void paintEvent(QPaintEvent *) override;
    void mousePressEvent(QMouseEvent *e) override;
    void mouseMoveEvent(QMouseEvent *e) override;
    void mouseReleaseEvent(QMouseEvent *e) override;
    void mouseDoubleClickEvent(QMouseEvent *e) override;
    void leaveEvent(QEvent *) override;
    bool event(QEvent *e) override;

private:
    enum { None = -1, Icon = -2, More = -3, Min = 1000, Max, Close };
    int partAt(QPoint p) const;
    void windowMenu(QPoint global);
    void customiseMenu(QPoint global);
    void toggleMaximised();
    Commands *m_commands;
    const WindowPalette *m_pal = &WindowPalette::dark();
    QStringList m_ids;
    QString m_title;
    int m_hot = None, m_down = None;
    QPoint m_pressAt;
};
