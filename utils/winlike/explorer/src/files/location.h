// What is the same for each implementation of Files: the places that are not
// folders, and the order of names.
#pragma once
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
bool isVirtual(const QUrl &url); // one of these three
// One place has one URL, without a separator at the end. All URLs that the
// interface gives have this form, so the user interface can compare them.
QUrl normal(const QUrl &url);
// The order of names everywhere in the app: "File 2" before "File 10", in each
// language. Less than 0 if a is first.
int compareNames(const QString &a, const QString &b);
}
