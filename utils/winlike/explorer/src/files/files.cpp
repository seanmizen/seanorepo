#include "files.h"
#include <algorithm>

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
                                  {QStringLiteral("Network"), Location::network()},
                                  {QStringLiteral("Recycle Bin"), Location::recycleBin()}};
    return all;
}

QList<Crumb> Files::places() const
{
    QList<Crumb> out;
    for (const FileInfo &f : computer())
        if (!f.target.isEmpty())
            out.append({f.name, f.target});
    return out;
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
DropAction Files::dropAction(const DraggedFiles &files, const QUrl &input, Qt::KeyboardModifiers keys) const
{
    const QUrl folder = Location::normal(input);
    if (files.isEmpty() || folder.isEmpty() || Location::isVirtual(folder))
        return DropAction::None;
    const bool ctrl = keys & Qt::ControlModifier, shift = keys & Qt::ShiftModifier;
    if ((keys & Qt::AltModifier) || (ctrl && shift))
        return files.all.contains(folder) ? DropAction::None : DropAction::Link;
    // A folder cannot go into itself, or into a folder that it holds.
    for (QUrl u = folder; !u.isEmpty();) {
        if (files.all.contains(u))
            return DropAction::None;
        const QUrl up = Location::normal(parentOf(u));
        if (up == u)
            break;
        u = up;
    }
    if (ctrl)
        return DropAction::Copy;
    const bool here = files.from.size() == 1 && files.from.contains(folder);
    if (here)
        return DropAction::None;
    // A copy is the safe answer if one of the files is on a different drive.
    const bool same = std::all_of(files.from.cbegin(), files.from.cend(), [&](const QUrl &from) { return sameDrive(from, folder); });
    return shift || same ? DropAction::Move : DropAction::Copy;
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
