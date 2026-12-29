// Where a folder is in the tree that the address bar shows.
//
// As in Windows, the top is "This PC". It holds the personal folders
// (Documents, Downloads, ...), the home folder, the file system and the
// mounted drives. Network places are below "Network". The text state always
// shows the real path.
#include "kdefiles.h"
#include "disks.h"
#include "guard.h"
#include "places.h"
#include "ripgrep.h"
#include <QDir>
#include <QStandardPaths>

using Location::normal;
static QUrl local(const QString &path) { return QUrl::fromLocalFile(path); }

// The sections of This PC, in one table.
QList<FileInfo> KdeFiles::computer() const
{
    struct Look { std::shared_ptr<const Section> section; QString type, icon; };
    auto make = [](const char *id, const char *title, int order) { return std::make_shared<const Section>(Section{QString::fromLatin1(id), QString::fromLatin1(title), order}); };
    static const QHash<Places::Kind, Look> looks{
        {Places::Kind::Folder, {make("folders", "Folders", 1), QStringLiteral("System Folder"), {}}},
        {Places::Kind::Disk, {make("disks", "Devices and drives", 2), QStringLiteral("Local Disk"), QStringLiteral("drive-harddisk")}},
        {Places::Kind::NetworkDisk, {make("network", "Network locations", 3), QStringLiteral("Network Drive"), QStringLiteral("folder-remote")}},
    };
    // The folders of the user have a symbol on them. The path can differ for each user.
    QHash<QString, QString> special;
    for (const auto &[where, icon] : {std::pair{QStandardPaths::DocumentsLocation, "folder-documents"}, {QStandardPaths::DownloadLocation, "folder-download"},
             {QStandardPaths::MusicLocation, "folder-music"}, {QStandardPaths::PicturesLocation, "folder-pictures"}, {QStandardPaths::MoviesLocation, "folder-videos"}})
        special.insert(QStandardPaths::writableLocation(where), QString::fromLatin1(icon));
    special.remove(QDir::homePath()); // a user can have no such folder
    const QList<Disks::Disk> disks = m_disks->all();
    QList<FileInfo> out;
    for (const Places::Item &i : m_places->items()) {
        const Look &look = *looks.constFind(i.kind);
        FileInfo f;
        f.url = f.target = i.crumb.url;
        f.name = i.crumb.name;
        f.label = Location::shownName(f.name);
        f.folder = f.place = true;
        f.section = look.section;
        f.type = look.type;
        const QString icon = look.icon.isEmpty() ? special.value(i.path) : look.icon;
        f.icon = icon.isEmpty() ? QIcon() : QIcon::fromTheme(icon);
        f.total = i.total;
        f.free = i.free;
        const auto disk = std::find_if(disks.cbegin(), disks.cend(), [&](const Disks::Disk &d) { return d.path == i.path; });
        if (i.kind == Places::Kind::Disk && disk != disks.cend()) {
            if (i.path != QLatin1String("/")) { // that one is "File system"
                f.name = disk->name;
                f.label = Location::shownName(f.name);
            }
            f.type = disk->type;
            f.ejects = disk->ejects;
            f.own = disk->id;
            if (const QIcon icon = QIcon::fromTheme(disk->icon); !icon.isNull())
                f.icon = icon;
        }
        out.append(f);
    }
    for (const Disks::Disk &d : disks) {
        if (!d.path.isEmpty())
            continue;
        FileInfo f; // it has no target, so the user cannot open it as a folder yet
        f.url.setScheme(QStringLiteral("disk"));
        f.url.setPath(d.id);
        f.name = d.name;
        f.label = Location::shownName(d.name);
        f.folder = f.place = true;
        f.section = looks.constFind(Places::Kind::Disk)->section;
        f.type = d.type;
        f.icon = QIcon::fromTheme(d.icon, QIcon::fromTheme(QStringLiteral("drive-harddisk")));
        f.ejects = d.ejects;
        f.note = d.empty ? QStringLiteral("No disc") : QStringLiteral("Not mounted");
        f.own = d.id;
        out.append(f);
    }
    return out;
}
void KdeFiles::refreshComputer() { m_places->askSpace(); }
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
    // A network share can be mounted as a folder.
    return folder.isLocalFile() && !m_places->isOnNetwork(folder.toLocalFile()) && !Ripgrep::program().isEmpty();
}
Task *KdeFiles::searchText(const TextQuery &query, QObject *owner) { return new Ripgrep(query, owner); }
