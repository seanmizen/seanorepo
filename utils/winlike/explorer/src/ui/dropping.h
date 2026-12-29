// The same answer to a drag of files from each widget that takes one.
#pragma once
#include "files.h"
#include <QDropEvent>

namespace Dropping {
// What a drop here does, and the answer for the system.
//
// The answer is always "copy", also for a move and a link. We do the work, so
// the program that has the files must not delete one. Wayland has no "link".
inline DropAction take(Files *files, const DraggedFiles &what, const QUrl &folder, QDropEvent *e)
{
    DropAction a = files->dropAction(what, folder, e->modifiers());
    if (a == DropAction::Move && !(e->possibleActions() & Qt::MoveAction))
        a = DropAction::Copy; // the other program wants to keep them
    // The menu of the right button has a copy, also in the same folder.
    const bool yes = a != DropAction::None || (what.rightButton && files->dropAction(what, folder, Qt::ControlModifier) != DropAction::None);
    e->setDropAction(e->possibleActions() & Qt::CopyAction ? Qt::CopyAction : e->proposedAction());
    // Qt sends no moves after a refused enter.
    e->setAccepted(yes || e->type() == QEvent::DragEnter);
    return a;
}
}
