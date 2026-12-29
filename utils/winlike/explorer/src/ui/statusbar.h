// The status bar: the number of items, and the two view buttons of Windows.
#pragma once
#include "palette.h"
#include <QRadioButton>
#include <QStringList>

// A radio button, as in Windows, so a screen reader reads its name and state.
class ViewButton : public QRadioButton
{
    Q_OBJECT
public:
    enum class Picture { Details, LargeIcons };
    ViewButton(Picture picture, const QString &name, const QString &tip, QWidget *parent);
    const WindowPalette *pal = &WindowPalette::dark();
    void setOn(bool on);
    QSize sizeHint() const override { return {22, 23}; }

protected:
    void paintEvent(QPaintEvent *) override;
    void focusInEvent(QFocusEvent *e) override;
    bool hitButton(const QPoint &p) const override { return rect().contains(p); }
    void nextCheckState() override {} // the command changes the state

private:
    Picture m_picture;
};

class StatusBar : public QWidget
{
    Q_OBJECT
public:
    explicit StatusBar(QWidget *parent);
    void setPalette10(const WindowPalette &p);
    void setParts(const QStringList &parts);
    QStringList parts() const { return m_parts; }
    ViewButton *details() const { return m_details; }
    ViewButton *largeIcons() const { return m_large; }

    // The only place with positions. The buttons hold on to the right edge, and
    // the texts share the space that they leave.
    struct Text { QRect place; QString shown; };
    struct Layout { QRect details, largeIcons; QList<Text> texts; };
    Layout layoutFor(int width) const;

protected:
    void paintEvent(QPaintEvent *) override;
    void resizeEvent(QResizeEvent *) override;

private:
    const WindowPalette *m_pal = &WindowPalette::dark();
    QStringList m_parts;
    ViewButton *m_details, *m_large;
};
