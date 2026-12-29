#include "guard.h"
#include <QElapsedTimer>
#include <QFile>
#include <QTextStream>
#include <dirent.h>
#include <fcntl.h>
#include <mntent.h>
#include <sys/stat.h>
#include <unistd.h>

static bool isFile(const struct stat &s, qint64 atMost) { return S_ISREG(s.st_mode) && s.st_size <= atMost; }
bool Guard::isFile(const QString &path, qint64 atMost)
{
    struct stat s;
    return stat(QFile::encodeName(path).constData(), &s) == 0 && ::isFile(s, atMost);
}

static QString hiddenList(const QString &folder) { return folder + QStringLiteral("/.hidden"); }
bool Guard::hiddenListIsSafe(const QString &folder)
{
    struct stat s;
    return stat(QFile::encodeName(hiddenList(folder)).constData(), &s) != 0 || ::isFile(s, HiddenListSize);
}
QSet<QString> Guard::hiddenNames(const QString &folder)
{
    // The file can change after a check, so open it without a wait, and check
    // what is open.
    const int fd = open(QFile::encodeName(hiddenList(folder)).constData(), O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC);
    if (fd < 0)
        return {};
    QSet<QString> out;
    struct stat s;
    QFile file;
    if (fstat(fd, &s) == 0 && ::isFile(s, HiddenListSize) && file.open(fd, QIODevice::ReadOnly, QFileDevice::DontCloseHandle)) {
        QTextStream lines(file.read(HiddenListSize));
        while (!lines.atEnd())
            if (const QString name = lines.readLine(); !name.isEmpty())
                out.insert(name);
    }
    close(fd);
    return out;
}

// Exactly one file in this folder gives this text, and the text gives its bytes.
static bool isExact(const QByteArray &folder, const QString &name)
{
    DIR *d = opendir(folder.constData());
    if (!d)
        return false;
    int same = 0;
    bool exact = false;
    const QByteArray bytes = QFile::encodeName(name);
    while (const dirent *e = readdir(d))
        if (const QByteArray raw(e->d_name); raw == bytes || QFile::decodeName(raw) == name) {
            ++same;
            exact = exact || raw == bytes;
        }
    closedir(d);
    return exact && same == 1;
}
QString Guard::nameProblem(const QUrl &url)
{
    const QString path = url.path();
    if (!path.contains(QChar::ReplacementCharacter))
        return {};
    QString folder = QStringLiteral("/"), bad;
    for (const QString &name : path.split(QLatin1Char('/'), Qt::SkipEmptyParts)) {
        // Only a local disk can tell which bytes a name has.
        if (name.contains(QChar::ReplacementCharacter) && !(url.isLocalFile() && isExact(QFile::encodeName(folder), name))) {
            bad = name;
            break;
        }
        folder += name + QLatin1Char('/');
    }
    return bad.isEmpty() ? QString()
                         : QStringLiteral("The name '%1' has characters that are not valid text. This program cannot tell it from a different file, so it does nothing with it. "
                                          "Give the file a new name in a terminal, then try again.")
                               .arg(bad);
}

static bool isNetwork(const QByteArray &type)
{
    static const QSet<QByteArray> known{"nfs", "nfs4", "cifs", "smb3", "smbfs", "ncpfs", "afs", "ceph", "9p", "davfs", "glusterfs", "autofs"};
    // Most of the others that a program gives are a network. These are not.
    static const QSet<QByteArray> local{"fuse.mergerfs", "fuse.encfs", "fuse.gocryptfs", "fuse.cryfs", "fuse.bindfs", "fuse.unionfs", "fuse.fuse-overlayfs"};
    return known.contains(type) || (type.startsWith("fuse.") && !local.contains(type));
}
QSet<QString> Guard::networkMounts()
{
    // A search asks for each folder.
    static QSet<QString> all;
    static QString from;
    static QElapsedTimer age;
    if (age.isValid() && age.elapsed() < 2000 && from == mountList)
        return all;
    all.clear();
    from = mountList;
    age.start();
    if (FILE *f = setmntent(QFile::encodeName(mountList).constData(), "re")) {
        while (const mntent *m = getmntent(f)) // it decodes "\040"
            if (isNetwork(m->mnt_type))
                all.insert(QFile::decodeName(m->mnt_dir));
        endmntent(f);
    }
    return all;
}
