#include "helddrag.h"
#include <QAbstractScrollArea>
#include <QCoreApplication>
#include <QDragMoveEvent>
#include <QScrollBar>

HeldDrag::HeldDrag(QAbstractScrollArea *list)
    : QObject(list)
    , m_list(list)
{
}
HeldDrag *HeldDrag::of(QAbstractScrollArea *list)
{
    auto *held = list->findChild<HeldDrag *>(Qt::FindDirectChildrenOnly);
    return held ? held : new HeldDrag(list);
}
void HeldDrag::at(const QDropEvent *e, const QObject *data)
{
    m_last = std::make_unique<QDragMoveEvent>(e->position().toPoint(), e->possibleActions(), e->mimeData(), e->buttons(), e->modifiers());
    m_data = data;
    if (direction().isNull())
        m_timer.stop();
    else if (!m_timer.isActive())
        m_timer.start(Pause, this);
}
void HeldDrag::end()
{
    m_last.reset();
    m_timer.stop();
}
void HeldDrag::again()
{
    if (!m_last || !m_data)
        return;
    const std::unique_ptr<QDropEvent> e(m_last->clone()); // the list gives it back to at()
    e->ignore();
    QCoreApplication::sendEvent(m_list->viewport(), e.get());
}
QPoint HeldDrag::direction() const
{
    const QPoint at = m_last->position().toPoint();
    const QSize size = m_list->viewport()->size();
    auto step = [](int at, int length) { return at < Edge ? -1 : at >= length - Edge ? 1 : 0; };
    return {step(at.x(), size.width()), step(at.y(), size.height())};
}
void HeldDrag::timerEvent(QTimerEvent *)
{
    QScrollBar *x = m_list->horizontalScrollBar(), *y = m_list->verticalScrollBar();
    const QPoint before(x->value(), y->value()), way = direction();
    x->setValue(before.x() + way.x() * x->singleStep());
    y->setValue(before.y() + way.y() * y->singleStep());
    if (QPoint(x->value(), y->value()) != before)
        again();
}
