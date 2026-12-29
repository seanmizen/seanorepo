#include "location.h"
#include <QCollator>

QUrl Location::quickAccess() { return QUrl(QStringLiteral("winlike:/quick-access")); }
QUrl Location::thisPc() { return QUrl(QStringLiteral("winlike:/this-pc")); }
QUrl Location::network() { return QUrl(QStringLiteral("winlike:/network")); }
bool Location::isVirtual(const QUrl &url) { return url.scheme() == QLatin1String("winlike"); }

QUrl Location::normal(const QUrl &url)
{
    return url.adjusted(QUrl::NormalizePathSegments | QUrl::StripTrailingSlash);
}

static const QCollator &nameOrder()
{
    static const QCollator order = [] {
        // The C locale ignores the numeric mode, so it gets English.
        QCollator c(QLocale() == QLocale::c() || QLocale::system().name() == QLatin1String("C") ? QLocale(QLocale::English) : QLocale());
        c.setNumericMode(true);
        c.setCaseSensitivity(Qt::CaseInsensitive);
        return c;
    }();
    return order;
}
int Location::compareNames(const QString &a, const QString &b)
{
    const int r = nameOrder().compare(a, b);
    return r ? r : a.compare(b); // "a" and "A" can be two files
}
QCollatorSortKey Location::nameKey(const QString &name) { return nameOrder().sortKey(name); }
