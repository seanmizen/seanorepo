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

static QString thisPcName() { return QStringLiteral("This PC"); }
static QString networkName() { return QStringLiteral("Network"); }

QList<Crumb> Files::crumbs(const QUrl &input) const
{
    const QUrl url = Location::normal(input);
    if (url == Location::thisPc())
        return {{thisPcName(), url}};
    if (url == Location::network())
        return {{networkName(), url}};
    return pathCrumbs(url);
}
QString Files::toText(const QUrl &url) const
{
    return url == Location::thisPc() ? thisPcName() : url == Location::network() ? networkName() : pathText(url);
}
QUrl Files::fromText(const QString &raw, const QUrl &current) const
{
    QString t = raw.trimmed();
    if (t.size() >= 2 && t.front() == t.back() && (t.front() == QLatin1Char('"') || t.front() == QLatin1Char('\'')))
        t = t.mid(1, t.size() - 2);
    if (t.isEmpty())
        return {};
    if (t.compare(thisPcName(), Qt::CaseInsensitive) == 0)
        return Location::thisPc();
    if (t.compare(networkName(), Qt::CaseInsensitive) == 0)
        return Location::network();
    return parsePath(t, Location::isVirtual(current) || !current.isValid() ? QUrl() : current);
}
