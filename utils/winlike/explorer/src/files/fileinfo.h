// Plain data about files. No code here reads a disk.
#pragma once
#include <QDateTime>
#include <QIcon>
#include <QList>
#include <QString>
#include <QUrl>
#include <QVariant>
#include <memory>
#include <utility>

// A part of a folder with its own header, "Devices and drives". The system
// decides which ones there are, and the interface only shows them.
struct Section {
    QString id; // goes in settings, so it never changes
    QString title;
    int order = 0;
};

struct FileInfo {
    QUrl url;
    QString name;  // what a rename changes
    QString label; // what the user sees. Usually it is the name. Made with Location::shownName()
    bool folder = false, hidden = false, link = false;
    QUrl target; // where a link or a shortcut goes. Else it is the url
    quint64 size = 0;
    // In UTC, because the local time costs time for each file. Invalid if the
    // system does not know.
    QDateTime modified, created, accessed;
    std::shared_ptr<const Section> section; // null in a normal folder. All files of a folder have one, or none has
    // An item of This PC or of Quick access. It belongs to the system, so no
    // command moves, removes or renames it. A disk that is not mounted has no
    // target, and Files::open() gives it.
    bool place = false;
    QString note; // why it does not open at once: "Not mounted". It shows below the name, and the icon is pale
    QUrl original;    // only in the Recycle Bin: where the file was. Files::restore() puts it back there
    QDateTime deleted; // and when it went
    bool ejects = false; // Files::eject() can take it out
    quint64 total = 0, free = 0;            // the space of a disk. Total 0: this is no disk, or nobody knows yet
    // Empty until Files::describe() fills them, because that costs time for each file.
    QString type; // "PNG image"
    QIcon icon;
    QString attributes; // the letters of Windows: R read-only, H hidden, D folder, L link
    QString owner, group;
    QString permissions; // as "ls -l" shows them: "-rwxr-xr-x". Empty if the place does not give them
    QString linkTo; // the place of a link, as text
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
