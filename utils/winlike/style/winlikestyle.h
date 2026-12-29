// The "winlike" Qt style: menus as in Windows 10. Breeze draws all the rest.
//
// Each Qt program uses the style of the desktop, so one small plugin gives the
// same menu to the Explorer, Dolphin and the desktop.
#pragma once
#include <QProxyStyle>
#include <QStylePlugin>

class WinlikeStyle : public QProxyStyle
{
    Q_OBJECT
public:
    WinlikeStyle();
    using QProxyStyle::polish;
    using QProxyStyle::unpolish;
    void polish(QWidget *w) override;
    void unpolish(QWidget *w) override;
    int pixelMetric(PixelMetric m, const QStyleOption *o, const QWidget *w) const override;
    int styleHint(StyleHint h, const QStyleOption *o, const QWidget *w, QStyleHintReturn *r) const override;
    QSize sizeFromContents(ContentsType t, const QStyleOption *o, const QSize &s, const QWidget *w) const override;
    void drawControl(ControlElement e, const QStyleOption *o, QPainter *p, const QWidget *w) const override;
    void drawPrimitive(PrimitiveElement e, const QStyleOption *o, QPainter *p, const QWidget *w) const override;

protected:
    bool eventFilter(QObject *o, QEvent *e) override;
};

class WinlikeStylePlugin : public QStylePlugin
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QStyleFactoryInterface_iid FILE "winlike.json")
public:
    QStyle *create(const QString &key) override;
};
