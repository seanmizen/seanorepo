// Links to folders, and drags of them.
//
// A link to a folder is a symbolic link, or a link file of the desktop if the
// two places are on different systems. KIO chooses. A link to Quick access,
// This PC or Network is a link file that holds the URL of location.h.
#pragma once
#include "fileinfo.h"
#include <QUrl>
#include <memory>
class Files;
namespace KIO { class CopyJob; }

// The place of location.h that this link file holds. Empty for all other files.
QUrl placeInLink(const QUrl &file);
// Two folders with one name become one, but a folder does not go into itself.
void joinFolders(KIO::CopyJob *job, const QUrl &folder, const Files &files);
// Puts each file that this job makes in `folder` in the list, but not the ones below it.
void noteFiles(KIO::CopyJob *job, const QUrl &folder, const std::shared_ptr<QList<FileInfo>> &made);
