// Plain data about files. No code here reads a disk.
#pragma once
#include <QDateTime>
#include <QIcon>
#include <QList>
#include <QString>
#include <QUrl>
#include <QVariant>
#include <utility>

struct FileInfo {
    QUrl url;
    QString name;  // what a rename changes
    QString label; // what the user sees. Usually it is the name
    bool folder = false, hidden = false, link = false;
    QUrl target; // where a link or a shortcut goes. Else it is the url
    quint64 size = 0;
    QDateTime modified;
    // Empty until Files::describe() fills them, because that can read the file.
    QString type; // "PNG image"
    QIcon icon;
    // For the implementation that made this value. The user interface keeps it
    // and gives it back, and never reads it.
    QVariant own;

    bool isNull() const { return url.isEmpty(); }
};

// One line of text in a file.
struct TextMatch {
    FileInfo file;
    int line = 0;
    QString text;
    QList<std::pair<int, int>> at; // start and length of each match in the text
};
