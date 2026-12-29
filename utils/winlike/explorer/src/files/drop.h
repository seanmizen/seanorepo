// What a drop of files does. One rule for each target: the file list, the
// navigation pane and the address bar.
#pragma once
#include <QList>
#include <QSet>
#include <QUrl>

enum class DropAction { None, Move, Copy, Link };

struct DraggedFiles {
    DraggedFiles() = default;
    // `parents` are the folders that hold the files.
    DraggedFiles(const QList<QUrl> &files, const QSet<QUrl> &parents)
        : urls(files)
        , all(files.cbegin(), files.cend())
        , from(parents)
    {
    }
    QList<QUrl> urls;
    // The same, for a quick answer: a drag asks at each move, with 40,000 files too.
    QSet<QUrl> all, from;
    bool oneFolder = false;   // Quick access can take it. Only our own drags can tell
    bool rightButton = false; // the drop shows a menu
    bool isEmpty() const { return urls.isEmpty(); }
};
