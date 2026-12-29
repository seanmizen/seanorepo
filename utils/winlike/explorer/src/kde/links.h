// Links to folders, and drags of them.
//
// A link to a folder is a symbolic link, or a link file of the desktop if the
// two places are on different systems. KIO chooses. A link to Quick access,
// This PC or Network is a link file that holds the URL of location.h.
#pragma once
#include <QUrl>

// The place of location.h that this link file holds. Empty for all other files.
QUrl placeInLink(const QUrl &file);
