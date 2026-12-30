// The link to the Recycle Bin on the desktop. It is a normal file, and the user
// can delete it, rename it or make it with a drag. So nothing keeps the state:
// each question looks at the folder.
#pragma once
#include <QString>
#include <QStringList>

namespace BinLink
{
QStringList find(const QString &desktop); // the paths of all links to the bin
bool make(const QString &desktop); // true if a link is there after it
bool remove(const QString &desktop); // removes each link to the bin, and no other file
}
