// Checks before we trust a disk that a different person can have filled.
//
// Each check that opens something opens only a normal file or a folder. To open
// a pipe can wait for ever, and a device can have no end.
#pragma once
#include <QHash>
#include <QSet>
#include <QString>
#include <QUrl>

namespace Guard {
// A normal file, or a link to one, that is not larger than this.
bool isFile(const QString &path, qint64 atMost);

// The names that the file ".hidden" of this folder hides, as KDE reads it.
constexpr qint64 HiddenListSize = 1024 * 1024;
QSet<QString> hiddenNames(const QString &folder);
// True if KDE can read that file, or if there is none.
bool hiddenListIsSafe(const QString &folder);

// A name on a Linux disk is bytes, and KDE keeps it as text. If the bytes are
// not UTF-8, two files can have the same URL, and a URL can be that of a
// different file. This tells why no command can use the URL. Empty: it can.
QString nameProblem(const QUrl &url);

// The network shares that are mounted as folders. To ask a share itself can
// wait for ever, so this reads the list of the kernel.
QSet<QString> networkMounts();
inline QString mountList = QStringLiteral("/proc/self/mounts"); // a test gives its own
}
