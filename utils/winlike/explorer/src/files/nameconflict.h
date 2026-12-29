// Two files want one name, and only the user knows which one stays. Plain data.
#pragma once
#include <QDateTime>
#include <QString>

struct NameConflict {
    QString name; // each text is for the screen
    QString from, to; // the folders
    quint64 newSize = 0, oldSize = 0;
    QDateTime newTime, oldTime; // invalid if the system does not know
    bool more = false; // there are more files, so an answer can be for all of them
};
struct ConflictAnswer {
    enum What { Cancel, Replace, Skip, KeepBoth } what = Cancel; // Cancel stops all the work
    bool forAll = false;
};
