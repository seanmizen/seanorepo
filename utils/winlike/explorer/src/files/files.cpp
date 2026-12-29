#include "files.h"

void Task::cancel()
{
    if (m_ended)
        return;
    m_ended = true;
    disconnect(this, nullptr, nullptr, nullptr);
    stop();
    deleteLater();
}
void Task::finish(End end, const QString &error)
{
    if (m_ended)
        return;
    m_ended = true;
    deleteLater(); // first, because a slot can delete the owner, and this too
    Q_EMIT done(end, error);
}

// The places that are not folders, with their names.
static const QList<Crumb> &virtualPlaces()
{
    static const QList<Crumb> all{{QStringLiteral("Quick access"), Location::quickAccess()},
                                  {QStringLiteral("This PC"), Location::thisPc()},
                                  {QStringLiteral("Network"), Location::network()}};
    return all;
}

QList<Crumb> Files::crumbs(const QUrl &input) const
{
    const QUrl url = Location::normal(input);
    for (const Crumb &c : virtualPlaces())
        if (c.url == url)
            return {c};
    QList<Crumb> out = pathCrumbs(url);
    for (Crumb &c : out)
        c.name = Location::shownName(c.name);
    return out;
}
QString Files::toText(const QUrl &url) const
{
    for (const Crumb &c : virtualPlaces())
        if (c.url == url)
            return c.name;
    return pathText(url);
}
QUrl Files::fromText(const QString &raw, const QUrl &current) const
{
    QString t = raw.trimmed();
    if (t.size() >= 2 && t.front() == t.back() && (t.front() == QLatin1Char('"') || t.front() == QLatin1Char('\'')))
        t = t.mid(1, t.size() - 2);
    if (t.isEmpty())
        return {};
    // A link to one of these places holds its URL.
    for (const Crumb &c : virtualPlaces())
        if (t.compare(c.name, Qt::CaseInsensitive) == 0 || t == c.url.toString())
            return c.url;
    return parsePath(t, Location::isVirtual(current) || !current.isValid() ? QUrl() : current);
}
