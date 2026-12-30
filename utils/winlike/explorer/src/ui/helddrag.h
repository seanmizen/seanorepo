// A drag that stays at one place. The system tells only of moves. This remembers
// the last one, scrolls a list while the pointer is at its edge, and tells the
// list again when other rows are below the pointer.
#pragma once
#include <QBasicTimer>
#include <QDropEvent>
#include <QObject>
#include <QPoint>
#include <QPointer>
#include <memory>
class QAbstractScrollArea;

class HeldDrag : public QObject
{
    Q_OBJECT
public:
    static constexpr int Edge = 11, Pause = 50; // px and ms. DD_DEFSCROLLINSET, and DD_DEFSCROLLDELAY and -INTERVAL of Windows
    static HeldDrag *of(QAbstractScrollArea *list); // each list has one
    void at(const QDropEvent *e, const QObject *data); // each enter and move, with Files::dataOf()
    void end(); // the drag left, or it dropped
    void again();

protected:
    void timerEvent(QTimerEvent *) override;

private:
    explicit HeldDrag(QAbstractScrollArea *list);
    QPoint direction() const;
    QAbstractScrollArea *m_list;
    std::unique_ptr<QDropEvent> m_last;
    QPointer<const QObject> m_data; // of m_last. The system can delete it
    QBasicTimer m_timer;
};
