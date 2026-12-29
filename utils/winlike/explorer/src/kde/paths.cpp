// Where a folder is in the tree that the address bar shows.
//
// As in Windows, the top is "This PC". It holds the personal folders
// (Documents, Downloads, ...), the home folder, the file system and the
// mounted drives. Network places are below "Network". The text state always
// shows the real path.
#include "kdefiles.h"
#include "guard.h"
#include "ripgrep.h"
#include <KFileSystemType>
#include <QDir>
#include <QSet>
#include <QStandardPaths>
#include <QStorageInfo>

using Location::normal;
static QUrl local(const QString &path) { return QUrl::fromLocalFile(path); }

QList<Crumb> KdeFiles::places() const
{
    using S = QStandardPaths;
    QList<Crumb> out;
    QSet<QString> seen;
    const QString home = QDir::homePath();
    auto add = [&](const QString &name, const QString &path) {
        const QString clean = QDir::cleanPath(path);
        if (path.isEmpty() || seen.contains(clean) || !QFileInfo(clean).isDir())
            return;
        seen.insert(clean);
        out.append({name, normal(local(clean))});
    };
    seen.insert(QDir::cleanPath(home)); // A personal folder can be the home folder itself.
    for (auto id : {S::DesktopLocation, S::DocumentsLocation, S::DownloadLocation, S::MusicLocation,
                    S::PicturesLocation, S::MoviesLocation}) {
        const QString path = S::writableLocation(id);
        add(QFileInfo(path).fileName(), path);
    }
    seen.remove(QDir::cleanPath(home));
    add(QFileInfo(home).fileName(), home);
    add(QStringLiteral("File system"), QStringLiteral("/"));
    for (const QStorageInfo &v : QStorageInfo::mountedVolumes()) {
        const QString m = v.rootPath();
        if (v.isValid() && v.isReady() && (m.startsWith(QLatin1String("/media/")) || m.startsWith(QLatin1String("/run/media/")) || m.startsWith(QLatin1String("/mnt/"))))
            add(v.displayName() == m ? QFileInfo(m).fileName() : v.displayName(), m);
    }
    return out;
}
QList<QUrl> KdeFiles::defaultPins() const
{
    QList<QUrl> pins;
    for (auto l : {QStandardPaths::DesktopLocation, QStandardPaths::DownloadLocation, QStandardPaths::DocumentsLocation, QStandardPaths::PicturesLocation})
        pins.append(local(QStandardPaths::writableLocation(l)));
    return pins;
}

QList<Crumb> KdeFiles::pathCrumbs(const QUrl &url) const
{
    QList<Crumb> out;
    QUrl base;
    if (url.isLocalFile()) {
        // The longest place that holds the path: ~/Documents wins over ~.
        const QString path = url.path();
        Crumb best;
        qsizetype length = -1;
        for (const Crumb &c : places()) {
            const QString p = c.url.path();
            const bool holds = p == QLatin1String("/") || path == p || path.startsWith(p + QLatin1Char('/'));
            if (holds && p.size() > length) {
                best = c;
                length = p.size();
            }
        }
        out = crumbs(Location::thisPc());
        out.append(best);
        base = best.url;
    } else {
        base = url;
        base.setPath(QStringLiteral("/"));
        out = crumbs(Location::network());
        out.append({url.host().isEmpty() ? url.scheme() : url.host(), base});
    }
    QString path = base.path();
    const QStringList rest = url.path().mid(path.size()).split(QLatin1Char('/'), Qt::SkipEmptyParts);
    for (const QString &part : rest) {
        if (!path.endsWith(QLatin1Char('/')))
            path += QLatin1Char('/');
        path += part;
        QUrl u = base;
        u.setPath(path);
        out.append({part, u});
    }
    return out;
}

QString KdeFiles::pathText(const QUrl &url) const { return url.isLocalFile() ? url.toLocalFile() : url.toString(QUrl::RemovePassword); }

QString KdeFiles::shownPath(const QUrl &url) const
{
    if (Location::isVirtual(url) || url.isLocalFile())
        return Location::shownName(toText(url));
    if (url.scheme() == QLatin1String("smb")) // as Windows writes it. parsePath() reads it too
        return Location::shownName(QStringLiteral("\\\\") + (url.host() + url.path()).replace(QLatin1Char('/'), QLatin1Char('\\')));
    return Location::shownName(url.toDisplayString(QUrl::RemoveUserInfo));
}

QUrl KdeFiles::parsePath(const QString &t, const QUrl &current) const
{
    if (t.startsWith(QLatin1String("\\\\")))
        return normal(QUrl(QStringLiteral("smb:") + QString(t).replace(QLatin1Char('\\'), QLatin1Char('/'))));
    if (t == QLatin1String("~") || t.startsWith(QLatin1String("~/")))
        return normal(local(QDir::homePath() + t.mid(1)));
    if (t.startsWith(QLatin1Char('/')))
        return normal(local(t));
    if (t.contains(QLatin1String("://")) || t.startsWith(QLatin1String("file:/"))) {
        const QUrl u(t);
        return u.isValid() ? normal(u) : QUrl();
    }
    return current.isEmpty() ? QUrl() : normal(childOf(current, t));
}
QUrl childOf(const QUrl &folder, const QString &name)
{
    QUrl u = folder;
    const QString path = folder.path();
    u.setPath(path + (path.endsWith(QLatin1Char('/')) ? QString() : QStringLiteral("/")) + name);
    return u;
}
QUrl KdeFiles::parentOf(const QUrl &url) const { return url.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash); }
QString KdeFiles::nameError(const QString &name) const
{
    const bool bad = name.contains(QLatin1Char('/')) || name == QLatin1String(".") || name == QLatin1String("..");
    return bad ? QStringLiteral("A file name cannot contain '/'.") : QString();
}

bool KdeFiles::isRemote(const QUrl &url) const { return !url.isLocalFile(); }
bool KdeFiles::canOpenTerminal(const QUrl &folder) const { return folder.isLocalFile(); }
bool KdeFiles::canSearchIn(const FileInfo &folder) const
{
    // A share that is mounted as a folder is a different place. A search goes in
    // only if it starts there, and then it does not ask for the first folder.
    const QString path = folder.url.toLocalFile();
    return path.isEmpty() || !(Ripgrep::systemFolders().contains(path) || Guard::networkMounts().contains(path));
}
bool KdeFiles::canSearchText(const QUrl &folder) const
{
    if (!folder.isLocalFile() || Ripgrep::program().isEmpty())
        return false;
    const auto fs = KFileSystemType::fileSystemType(folder.toLocalFile()); // a network share can be mounted as a folder
    return fs != KFileSystemType::Nfs && fs != KFileSystemType::Smb;
}
Task *KdeFiles::searchText(const TextQuery &query, QObject *owner) { return new Ripgrep(query, owner); }
