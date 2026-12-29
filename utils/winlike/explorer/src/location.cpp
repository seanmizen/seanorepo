#include "location.h"
#include <QCollator>
#include <QDir>
#include <QSet>
#include <QStandardPaths>
#include <QStorageInfo>

static QUrl local(const QString &path) { return QUrl::fromLocalFile(path); }

QUrl Location::thisPc() { return QUrl(QStringLiteral("winlike:/this-pc")); }
QUrl Location::network() { return QUrl(QStringLiteral("winlike:/network")); }
bool Location::isVirtual(const QUrl &url) { return url.scheme() == QLatin1String("winlike"); }

QUrl Location::normal(const QUrl &url)
{
    return url.adjusted(QUrl::NormalizePathSegments | QUrl::StripTrailingSlash);
}

QList<Crumb> Location::thisPcChildren()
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

QList<Crumb> Location::crumbs(const QUrl &input)
{
    const QUrl url = normal(input);
    const Crumb pc{QStringLiteral("This PC"), thisPc()};
    const Crumb net{QStringLiteral("Network"), network()};
    if (url == thisPc())
        return {pc};
    if (url == network())
        return {net};

    QList<Crumb> out;
    QUrl base;
    if (url.isLocalFile()) {
        // The longest place that holds the path: ~/Documents wins over ~.
        const QString path = url.path();
        Crumb best;
        qsizetype length = -1;
        for (const Crumb &c : thisPcChildren()) {
            const QString p = c.url.path();
            const bool holds = p == QLatin1String("/") || path == p || path.startsWith(p + QLatin1Char('/'));
            if (holds && p.size() > length) {
                best = c;
                length = p.size();
            }
        }
        out = {pc, best};
        base = best.url;
    } else {
        base = url;
        base.setPath(QStringLiteral("/"));
        out = {net, {url.host().isEmpty() ? url.scheme() : url.host(), base}};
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

QString Location::toText(const QUrl &url)
{
    if (url == thisPc())
        return QStringLiteral("This PC");
    if (url == network())
        return QStringLiteral("Network");
    return url.isLocalFile() ? url.toLocalFile() : url.toString(QUrl::RemovePassword);
}

QUrl Location::fromText(const QString &raw, const QUrl &current)
{
    QString t = raw.trimmed();
    if (t.size() >= 2 && t.front() == t.back() && (t.front() == QLatin1Char('"') || t.front() == QLatin1Char('\'')))
        t = t.mid(1, t.size() - 2);
    if (t.isEmpty())
        return {};
    if (t.compare(QLatin1String("This PC"), Qt::CaseInsensitive) == 0)
        return thisPc();
    if (t.compare(QLatin1String("Network"), Qt::CaseInsensitive) == 0)
        return network();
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
    if (isVirtual(current) || !current.isValid())
        return {};
    QUrl u = current;
    u.setPath(current.path() + QLatin1Char('/') + t);
    return normal(u);
}

int Location::compareNames(const QString &a, const QString &b)
{
    static const QCollator order = [] {
        // The C locale ignores the numeric mode, so it gets English.
        QCollator c(QLocale() == QLocale::c() || QLocale::system().name() == QLatin1String("C") ? QLocale(QLocale::English) : QLocale());
        c.setNumericMode(true);
        c.setCaseSensitivity(Qt::CaseInsensitive);
        return c;
    }();
    const int r = order.compare(a, b);
    return r ? r : a.compare(b); // "a" and "A" are two files on Linux
}
