#include "draglabel.h"
#include "files.h"
#include "glyphs.h"
#include <QIcon>
#include <QLinearGradient>
#include <QPainter>
#include <QPixmap>
#include <functional>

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
static QPixmap pictureOf(const std::function<void(QPainter &)> &paint)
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
    p.translate((Box - IconSize) / 2, (Box - IconSize) / 2);
    paint(p);
    return out;
}
// The first files, one behind the other, and how many files there are.
static void paintFiles(QPainter &p, const QList<FileInfo> &files)
{
    constexpr int Most = 3, Step = 4;
    const int shown = int(qMin(qsizetype(Most), files.size()));
    for (int i = shown - 1; i >= 0; --i) {
        const FileInfo &f = files[i];
        const QPixmap icon = f.folder || f.icon.isNull() ? iconOf(f.url) : f.icon.pixmap(QSize(IconSize, IconSize), 1.0);
        p.drawPixmap(QRect(QPoint((IconSize - icon.width()) / 2 - Step * i, (IconSize - icon.height()) / 2 - Step * i), icon.size()), icon);
    }
    if (files.size() < 2)
        return;
    p.setOpacity(1);
    const QString count = QString::number(files.size());
    QRect box(0, 0, qMax(15, p.fontMetrics().horizontalAdvance(count) + 8), 15);
    box.moveCenter(QPoint(IconSize / 2 - 1, IconSize / 2 - 1));
    p.fillRect(box.adjusted(-1, -1, 1, 1), Qt::white);
    p.fillRect(box, QColor(0x0074cc));
    p.setPen(Qt::white);
    p.drawText(box, Qt::AlignCenter, count);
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
    files->drag({place}, pictureOf([&](QPainter &p) { p.drawPixmap(0, 0, iconOf(place)); }), HotSpot, source);
}
void DragLabel::dragFiles(Files *files, const QList<FileInfo> &what, bool rightButton, QWidget *source)
{
    QList<QUrl> urls;
    QSet<QUrl> from;
    for (const FileInfo &f : what) {
        urls.append(f.url);
        from.insert(Location::normal(files->parentOf(f.url)));
    }
    DraggedFiles all(urls, from);
    all.oneFolder = what.size() == 1 && what.first().folder;
    all.rightButton = rightButton;
    QList<FileInfo> first = what.mid(0, 3);
    for (FileInfo &f : first)
        if (!f.folder && f.icon.isNull())
            files->describe(f);
    files->dragFiles(all, pictureOf([&](QPainter &p) { paintFiles(p, first + what.mid(first.size())); }), HotSpot, source);
}
void DragLabel::put(QWidget *over, QPoint at, DropAction action, const QString &folder)
{
    switch (action) {
    case DropAction::None: end(over); return;
    case DropAction::Move: put(over, at, QStringLiteral("Move to "), folder, Move); return;
    case DropAction::Copy: put(over, at, QStringLiteral("Copy to "), folder, Copy); return;
    case DropAction::Link: put(over, at, QStringLiteral("Create link in "), folder, Link); return;
    }
}
void DragLabel::put(QWidget *over, QPoint at, const QString &verb, const QString &name, Sign sign)
{
    QWidget *window = over->window();
    DragLabel *l = of(over);
    if (!l)
        l = new DragLabel(window);
    l->m_verb = verb;
    l->m_name = name;
    l->m_sign = sign;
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
    switch (m_sign) {
    case Link: Glyphs::linkArrow(p, {5, 5}); break;
    case Move: Glyphs::moveArrow(p); break;
    case Copy: Glyphs::plus(p); break;
    case Forbidden: Glyphs::forbidden(p); break;
    }
    const QRect text(TextX, 0, width(), height() - 1);
    p.setPen(QColor(m_sign == Forbidden ? 0xcc0000 : 0x0033cc));
    p.drawText(text, Qt::AlignVCenter | Qt::TextSingleLine, m_verb);
    p.setPen(QColor(0x000066));
    p.drawText(text.translated(fontMetrics().horizontalAdvance(m_verb), 0), Qt::AlignVCenter | Qt::TextSingleLine, m_name);
}
