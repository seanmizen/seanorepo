#include "binlink.h"
#include <QDir>
#include <QFile>

// The same text as a drag of the bin from sean's explorer.
static const QByteArray Url = "URL=winlike:/recycle-bin";
static const QByteArray Text = "[Desktop Entry]\nType=Link\nName=Recycle Bin\n" + Url + "\nIcon=user-trash\n";

QStringList BinLink::find(const QString &desktop)
{
    QStringList out;
    // Without the filter System, a pipe is not in the list. It would stop us.
    for (const QFileInfo &i : QDir(desktop).entryInfoList({QStringLiteral("*.desktop")}, QDir::Files | QDir::Hidden)) {
        if (i.isSymLink() || !i.isFile() || i.size() > 4096)
            continue;
        QFile f(i.filePath());
        if (!f.open(QIODevice::ReadOnly))
            continue;
        const QByteArrayList lines = f.read(4096).split('\n');
        if (lines.contains("Type=Link") && lines.contains(Url))
            out.append(i.filePath());
    }
    return out;
}
bool BinLink::make(const QString &desktop)
{
    if (!find(desktop).isEmpty())
        return true;
    if (!QDir().mkpath(desktop))
        return false;
    for (int n = 1; n < 100; ++n) {
        const QString name = n == 1 ? QStringLiteral("Recycle Bin - Shortcut.desktop") : QStringLiteral("Recycle Bin - Shortcut (%1).desktop").arg(n);
        QFile f(desktop + QLatin1Char('/') + name);
        if (!f.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
            if (QFileInfo(f).exists() || QFileInfo(f).isSymLink())
                continue; // a different file has the name
            return false;
        }
        if (f.write(Text) == Text.size() && f.flush())
            return true;
        f.remove(); // the disk is full
        return false;
    }
    return false;
}
bool BinLink::remove(const QString &desktop)
{
    bool good = true;
    for (const QString &path : find(desktop))
        good = QFile::remove(path) && good;
    return good;
}
