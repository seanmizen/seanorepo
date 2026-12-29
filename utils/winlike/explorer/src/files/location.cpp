#include "location.h"
#include <QCollator>
#include <QHash>
#include <QRegularExpression>
#include <QSet>
#include <algorithm>

QUrl Location::quickAccess() { return QUrl(QStringLiteral("winlike:/quick-access")); }
QUrl Location::thisPc() { return QUrl(QStringLiteral("winlike:/this-pc")); }
QUrl Location::network() { return QUrl(QStringLiteral("winlike:/network")); }
QUrl Location::recycleBin() { return QUrl(QStringLiteral("winlike:/recycle-bin")); }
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

// Needs a mark. `before` and `after` are the characters beside it, or 0.
static bool isUnseen(char32_t before, char32_t c, char32_t after)
{
    if (c >= 0x20 && c < 0x7f)
        return false;
    switch (QChar::category(c)) {
    case QChar::Other_Control:
    case QChar::Separator_Line:
    case QChar::Separator_Paragraph:
        return true;
    case QChar::Other_Format:
        // Persian, the languages of India and emoji use the two joiners.
        if (c == 0x200c || c == 0x200d)
            return before < 0x80 || after < 0x80;
        // These are signs that show, for example before a number.
        return !((c >= 0x600 && c <= 0x605) || c == 0x6dd || c == 0x70f || c == 0x890 || c == 0x891 || c == 0x8e2 || c == 0x110bd || c == 0x110cd);
    default:
        // Letters without a shape.
        return c == 0x34f || c == 0x115f || c == 0x1160 || c == 0x3164 || c == 0xffa0;
    }
}
static QString marked(const QString &text, bool lines)
{
    // Almost each name has only simple letters, and a folder can have 40,000.
    if (std::all_of(text.begin(), text.end(), [](QChar c) { return c.unicode() >= 0x20 && c.unicode() < 0x7f; }))
        return text;
    const QList<uint> all = text.toUcs4();
    QString out;
    for (qsizetype i = 0; i < all.size(); ++i) {
        const char32_t c = all[i];
        if (!(lines && c == U'\n') && isUnseen(i ? all[i - 1] : 0, c, i + 1 < all.size() ? all[i + 1] : 0))
            out += QStringLiteral("[U+%1]").arg(QString::number(c, 16).toUpper(), 4, QLatin1Char('0'));
        else
            out += QChar::fromUcs4(c);
    }
    return out;
}
QString Location::shownName(const QString &name) { return marked(name, false); }
QString Location::shownText(const QString &text) { return marked(text, true); }
QCollatorSortKey Location::nameKey(const QString &name) { return nameOrder().sortKey(name); }

// The part after the last dot. A folder has none, and ".profile" is all name.
static QString extension(const QString &name, bool folder)
{
    const qsizetype dot = folder ? -1 : name.lastIndexOf(QLatin1Char('.'));
    return dot > 0 ? name.mid(dot) : QString();
}
QStringList Location::numberedNames(const QString &typed, const QList<NamedFile> &files, const QStringList &used)
{
    if (files.isEmpty())
        return {};
    QString base = typed.chopped(extension(typed, files.first().folder).size());
    int first = 1;
    static const QRegularExpression number(QStringLiteral("^(.+) \\((\\d{1,8})\\)$"));
    if (const auto m = number.match(base); m.hasMatch()) {
        base = m.captured(1);
        first = m.captured(2).toInt();
    }
    QSet<QString> taken; // "A" and "a" are two files here, but one in Windows
    for (const QString &name : used)
        taken.insert(name.toLower());
    QHash<QString, int> next;
    QStringList out;
    for (const NamedFile &f : files) {
        const QString end = extension(f.name, f.folder);
        if (!next.contains(end.toLower()))
            next.insert(end.toLower(), first);
        int &n = next[end.toLower()];
        QString name;
        do
            name = QStringLiteral("%1 (%2)%3").arg(base, QString::number(n++), end);
        while (taken.contains(name.toLower()));
        taken.insert(name.toLower());
        out.append(name);
    }
    return out;
}
