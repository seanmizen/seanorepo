// Where a folder is in the tree that the address bar shows.
//
// As in Windows, the top is "This PC". It holds the personal folders
// (Documents, Downloads, ...), the home folder, the file system and the
// mounted drives. Network places are below "Network". The text state always
// shows the real path.
#pragma once
#include <QList>
#include <QString>
#include <QUrl>

struct Crumb {
    QString name;
    QUrl url;
    bool operator==(const Crumb &) const = default;
};

namespace Location {
QUrl thisPc();
QUrl network();
bool isVirtual(const QUrl &url);
QList<Crumb> crumbs(const QUrl &url);
QList<Crumb> thisPcChildren();
// The text state: "/home/a/Documents" for a local folder, else the full URL.
QString toText(const QUrl &url);
// Accepts paths, ~, file://, smb:// and other URLs, \\server\share, and a path
// relative to `current`. Gives an invalid URL if it does not understand.
QUrl fromText(const QString &text, const QUrl &current);
QUrl normal(const QUrl &url);
// The order of names everywhere in the app: "File 2" before "File 10", in each
// language. Less than 0 if a is first.
int compareNames(const QString &a, const QString &b);
}
