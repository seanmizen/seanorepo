// What the user sees during a drag of a place: the picture at the pointer, and
// the label that tells what a drop does.
//
// The picture goes to the system with the drag. The label is a part of our
// window, because the system cannot change a picture during a drag.
#pragma once
#include <QUrl>
#include <QWidget>
class Files;

class DragLabel : public QWidget
{
    Q_OBJECT
public:
    // Runs until the drag ends. The source can be deleted during that time.
    static void drag(Files *files, const QUrl &place, QWidget *source);
    // "Create link in " and "Alpha", for the pointer at `at` in `over`.
    static void put(QWidget *over, QPoint at, const QString &verb, const QString &name = {});
    static void end(QWidget *over);
    static DragLabel *of(const QWidget *any); // of its window. Null if there is none yet
    QString text() const { return m_verb + m_name; }

protected:
    void paintEvent(QPaintEvent *) override;

private:
    explicit DragLabel(QWidget *window);
    QString m_verb, m_name;
};
