// A slow or a dead disk, for the tests. No mount and no root are necessary.
//
// slowdisk.cpp defines the functions of the C library that ask the disk about a
// path. The program has them, thus Qt and KDE use them too. A call for a path
// below a slow folder waits, and then goes to the C library. All other calls go
// there at once.
#pragma once
#include <QByteArray>
#include <QByteArrayList>

namespace SlowDisk {
constexpr int Never = -1; // until fast()
void slow(const QByteArray &folder, int ms); // one more folder
void fast(); // no folder is slow now. The calls that wait end
// Calls of the main thread for a slow folder, "stat /slow/a".
QByteArrayList mainCalls();
void forgetCalls();
void replace(const QByteArray &file, const QByteArray &with); // an open() of the first gives the second
}
