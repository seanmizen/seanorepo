// What is the same for each implementation of Files: the places that are not
// folders, and the order of names.
#pragma once
#include <QCollatorSortKey>
#include <QList>
#include <QString>
#include <QUrl>

// One step of a path, as the address bar shows it.
struct Crumb {
    QString name;
    QUrl url;
    bool operator==(const Crumb &) const = default;
};

namespace Location {
QUrl quickAccess();
QUrl thisPc();
QUrl network();
QUrl recycleBin();
bool isVirtual(const QUrl &url); // one of these four
// One place has one URL, without a separator at the end. All URLs that the
// interface gives have this form, so the user interface can compare them.
QUrl normal(const QUrl &url);
// The order of names everywhere in the app: "File 2" before "File 10", in each
// language. Less than 0 if a is first.
int compareNames(const QString &a, const QString &b);
// One typed name for many files, as Windows does it: "x (1).txt", "x (2).txt",
// "x (1).jpg". Each file keeps its extension, and each extension has its own
// numbers. "x (7)" starts at 7. No name in `used` comes back. The first file is
// the one that has the editor, so its extension leaves the typed text.
struct NamedFile { QString name; bool folder = false; };
QStringList numberedNames(const QString &typed, const QList<NamedFile> &files, const QStringList &used);
// The same order, for many names: make each key one time, then compare the keys.
// Two different names can have equal keys.
QCollatorSortKey nameKey(const QString &name);
// The name for the screen. A character that the user cannot see, or that turns
// the text around, becomes a mark: "[U+202E]". A name without one stays as it
// is. Never use the result as a name of a file.
QString shownName(const QString &name);
// The same for a message, which can have more than one line.
QString shownText(const QString &text);
}
