#include "draglabel.h"
#include "files.h"
#include "glyphs.h"
#include <QIcon>
#include <QLinearGradient>
#include <QPainter>
#include <QPixmap>

// Measured on Windows 10 at 100% (docs/spec.md). The pointer is at HotSpot in
// the box, and the label is at LabelAt from the pointer.
static constexpr int Box = 104, Shadow = 4, IconSize = 96, LabelHeight = 20, TextX = 20, TextEnd = 7;
static constexpr QPoint HotSpot(52, 93), LabelAt(11, 13);
static constexpr double BoxOpacity = 0.354, IconOpacity = 0.75;

static QPixmap iconOf(const QUrl &place)
{
    if (!Location::isVirtual(place))
        if (const QIcon theme = QIcon::fromTheme(QStringLiteral("folder")); !theme.isNull())
            return theme.pixmap(QSize(IconSize, IconSize), 1.0);
    QPixmap own(IconSize, IconSize);
    own.fill(Qt::transparent);
    QPainter p(&own);
    p.scale(IconSize / 16.0, IconSize / 16.0);
    Glyphs::ofPlace(p, QRect(0, 0, 16, 16), place);
    return own;
}
static QPixmap pictureOf(const QUrl &place)
{
    QPixmap out(Box + Shadow, Box + Shadow);
    out.fill(Qt::transparent);
    QPainter p(&out);
    p.setCompositionMode(QPainter::CompositionMode_Source); // no layer adds to the one below
    static constexpr int Shade[Shadow] = {69, 51, 26, 8}; // of 255, from the box outwards
    for (int i = Shadow - 1; i >= 0; --i)
        p.fillRect(QRect(Shadow, Shadow, Box - Shadow + i + 1, Box - Shadow + i + 1), QColor(0, 0, 0, Shade[i]));
    auto glass = [](uint rgb) {
        QColor c(rgb);
        c.setAlphaF(BoxOpacity);
        return c;
    };
    p.fillRect(QRect(0, 0, Box, Box), glass(0x99ddfc));
    p.fillRect(QRect(1, 1, Box - 2, Box - 2), glass(0xd2eefc));
    QLinearGradient g(0, 2, 0, Box - 2);
    g.setColorAt(0, glass(0xddf1fc));
    g.setColorAt(0.33, glass(0xc9ebfc));
    g.setColorAt(0.66, glass(0xc9ebfc));
    g.setColorAt(1, glass(0xade0fa));
    p.fillRect(QRect(2, 2, Box - 4, Box - 4), g);
    p.setCompositionMode(QPainter::CompositionMode_SourceOver);
    p.setOpacity(IconOpacity);
    p.drawPixmap((Box - IconSize) / 2, (Box - IconSize) / 2, iconOf(place));
    return out;
}

DragLabel::DragLabel(QWidget *window)
    : QWidget(window)
{
    setAttribute(Qt::WA_TransparentForMouseEvents); // it never takes the drop
    hide();
}
DragLabel *DragLabel::of(const QWidget *any) { return any->window()->findChild<DragLabel *>(Qt::FindDirectChildrenOnly); }
void DragLabel::drag(Files *files, const QUrl &place, QWidget *source)
{
    files->drag({place}, pictureOf(place), HotSpot, source);
}
void DragLabel::put(QWidget *over, QPoint at, const QString &verb, const QString &name)
{
    QWidget *window = over->window();
    DragLabel *l = of(over);
    if (!l)
        l = new DragLabel(window);
    l->m_verb = verb;
    l->m_name = name;
    const QSize size(TextX + l->fontMetrics().horizontalAdvance(l->text()) + TextEnd, LabelHeight);
    const QPoint to = over->mapTo(window, at) + LabelAt;
    // It is a part of the window, so it stays in it.
    l->setGeometry(QRect(QPoint(qMax(0, qMin(to.x(), window->width() - size.width())), qMin(to.y(), window->height() - size.height())), size));
    l->raise();
    l->show();
    l->update();
}
void DragLabel::end(QWidget *over)
{
    if (DragLabel *l = of(over))
        l->hide();
}
void DragLabel::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    p.fillRect(rect(), QColor(0x767676));
    p.fillRect(rect().adjusted(1, 1, -1, -1), Qt::white);
    Glyphs::linkArrow(p, {5, 5});
    const QRect text(TextX, 0, width(), height() - 1);
    p.setPen(QColor(0x0033cc));
    p.drawText(text, Qt::AlignVCenter | Qt::TextSingleLine, m_verb);
    p.setPen(QColor(0x000066));
    p.drawText(text.translated(fontMetrics().horizontalAdvance(m_verb), 0), Qt::AlignVCenter | Qt::TextSingleLine, m_name);
}
