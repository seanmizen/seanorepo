// What the user sees during a drag of a place or of files: the picture at the pointer, and
// the label that tells what a drop does.
//
// The picture goes to the system with the drag. The label is a part of our
// window, because the system cannot change a picture during a drag.
#pragma once
#include "drop.h"
#include "fileinfo.h"
#include <QUrl>
#include <QWidget>
class Files;

class DragLabel : public QWidget
{
    Q_OBJECT
public:
    // Runs until the drag ends. The source can be deleted during that time.
    static void drag(Files *files, const QUrl &place, QWidget *source);
    static void dragFiles(Files *files, const QList<FileInfo> &what, bool rightButton, QWidget *source);
    enum Sign { Link, Move, Copy, Forbidden };
    // "Create link in " and "Alpha", for the pointer at `at` in `over`.
    static void put(QWidget *over, QPoint at, const QString &verb, const QString &name = {}, Sign sign = Link);
    // "Move to Alpha". Without a label for None.
    static void put(QWidget *over, QPoint at, DropAction action, const QString &folder);
    static void end(QWidget *over);
    static DragLabel *of(const QWidget *any); // of its window. Null if there is none yet
    QString text() const { return m_verb + m_name; }

protected:
    void paintEvent(QPaintEvent *) override;

private:
    explicit DragLabel(QWidget *window);
    QString m_verb, m_name;
    Sign m_sign = Link;
};
