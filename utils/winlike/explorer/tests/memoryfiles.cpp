#include "memoryfiles.h"
#include <QAction>
#include <QDropEvent>
#include <QElapsedTimer>
#include <QMimeData>
#include <QPixmap>
#include <QThread>
#include <QTimer>
#include <QWidget>
#include <algorithm>
#include <memory>

static const QChar Slash = u'\\';

QUrl MemoryFiles::u(const QString &path)
{
    QString p = QString(path).replace(Slash, u'/');
    QUrl url;
    url.setScheme(QStringLiteral("file"));
    if (p.startsWith(QStringLiteral("//"))) {
        url.setHost(p.section(u'/', 2, 2));
        p = u'/' + p.section(u'/', 3);
    } else {
        p.prepend(u'/');
    }
    url.setPath(p);
    return Location::normal(url);
}
QString MemoryFiles::pathOf(const QUrl &url)
{
    QString p = url.path().replace(u'/', Slash);
    if (!url.host().isEmpty())
        return QStringLiteral("\\\\") + url.host() + (p.size() > 1 ? p : QString());
    p = p.mid(1);
    return p.size() == 2 ? p + Slash : p; // "C:" alone is a different place
}
QString MemoryFiles::parentPath(const QString &path) const { return pathOf(parentOf(u(path))); }

MemoryFiles::MemoryFiles()
{
    m_places = {{QStringLiteral("Desktop"), u(QStringLiteral("C:\\Users\\Ann\\Desktop"))},
                {QStringLiteral("Documents"), u(QStringLiteral("C:\\Users\\Ann\\Documents"))},
                {QStringLiteral("Local Disk (C:)"), u(QStringLiteral("C:\\"))},
                {QStringLiteral("Data (D:)"), u(QStringLiteral("D:\\"))}};
    putFolder(QStringLiteral("C:\\Users\\Ann\\Desktop"));
    putFolder(QStringLiteral("C:\\Users\\Ann\\Documents"));
    putFolder(QStringLiteral("D:\\"));
}
void MemoryFiles::told(std::function<void(MemoryWatch *)> tell)
{
    m_watches.removeAll(nullptr);
    for (const QPointer<MemoryWatch> &w : QList(m_watches))
        if (w)
            tell(w);
}

static const QString BinPath = QStringLiteral("R:\\");
class MemoryWatch : public Watch
{
public:
    MemoryWatch(MemoryFiles *files, const QUrl &url, QObject *owner)
        : Watch(owner)
        , m_files(files)
        , m_url(url)
    {
        load();
    }
    void reload() override
    {
        Q_EMIT reset();
        load();
    }
    FileInfo folder() const override
    {
        FileInfo f;
        f.url = f.target = m_url;
        f.name = f.label = m_url.fileName();
        f.folder = true;
        return f;
    }
    void came(const FileInfo &f)
    {
        if (m_files->parentOf(f.url) == m_url && !m_task)
            Q_EMIT added({f});
    }
    void went(const QUrl &url)
    {
        if (m_files->parentOf(url) == m_url)
            Q_EMIT removed({url});
    }
    void renamed(const QUrl &from, const FileInfo &now)
    {
        if (m_files->parentOf(from) == m_url)
            Q_EMIT changed({{from, now}});
    }

private:
    void load()
    {
        if (m_task)
            m_task->cancel();
        m_task = m_files->list(m_url, true, this);
        connect(m_task, &Task::found, this, &Watch::added);
        connect(m_task, &Task::done, this, [this](Task::End end, const QString &error) {
            m_task = nullptr;
            if (end == Task::End::Failed)
                Q_EMIT failed(error);
            Q_EMIT done();
        });
    }
    MemoryFiles *m_files;
    QUrl m_url;
    QPointer<Task> m_task;
};

FileInfo MemoryFiles::info(const Node &n) const
{
    FileInfo f;
    f.url = f.target = u(n.path);
    f.name = f.url.fileName();
    f.label = Location::shownName(f.name);
    f.folder = n.folder;
    f.hidden = n.hidden;
    f.size = quint64(n.text.size());
    f.modified = n.modified;
    f.created = n.modified.addDays(-1);
    f.accessed = n.modified.addDays(1);
    if (!n.target.isEmpty()) {
        f.link = true;
        f.target = n.target;
    }
    if (const auto it = m_deleted.constFind(f.url); it != m_deleted.constEnd())
        std::tie(f.original, f.deleted) = *it;
    return f;
}
void MemoryFiles::putFolder(const QString &path)
{
    if (has(path))
        return;
    if (const QString up = parentPath(path); up != path && !up.startsWith(QStringLiteral("\\\\")) && up.size() > 1)
        putFolder(up);
    const Node n{path, true, false, {}, QDateTime(QDate(2024, 1, 2), QTime(3, 4)), {}};
    m_nodes.insert(path.toLower(), n);
    told([&](MemoryWatch *w) { w->came(info(n)); });
}
void MemoryFiles::put(const QString &path, const QString &text, bool hidden)
{
    putFolder(parentPath(path));
    const Node n{path, false, hidden, text, QDateTime(QDate(2024, 1, 2), QTime(3, 4)), {}};
    m_nodes.insert(path.toLower(), n);
    told([&](MemoryWatch *w) { w->came(info(n)); });
}
void MemoryFiles::take(const QString &path)
{
    const QString p = path.toLower();
    m_nodes.removeIf([&](const std::pair<const QString &, Node &> &n) { return n.first == p || n.first.startsWith(p + Slash); });
    told([&](MemoryWatch *w) { w->went(u(path)); });
}
void MemoryFiles::move(const QString &from, const QString &to)
{
    const QString f = from.toLower();
    QList<Node> moved;
    for (auto it = m_nodes.begin(); it != m_nodes.end();) {
        if (it.key() == f || it.key().startsWith(f + Slash)) {
            Node n = *it;
            n.path = to + n.path.mid(from.size());
            moved.append(n);
            it = m_nodes.erase(it);
        } else {
            ++it;
        }
    }
    for (const Node &n : moved)
        m_nodes.insert(n.path.toLower(), n);
    if (moved.isEmpty())
        return;
    const FileInfo now = info(moved.first());
    if (parentPath(from).compare(parentPath(to), Qt::CaseInsensitive) == 0) {
        told([&](MemoryWatch *w) { w->renamed(u(from), now); });
    } else {
        told([&](MemoryWatch *w) { w->went(u(from)); });
        told([&](MemoryWatch *w) { w->came(now); });
    }
}

void MemoryFiles::disk(const char *call) const
{
    if (slowDisk > 0) {
        diskCalls << QString::fromLatin1(call);
        QThread::msleep(slowDisk);
    }
}
QList<FileInfo> MemoryFiles::computer() const
{
    static const auto folders = std::make_shared<const Section>(Section{QStringLiteral("folders"), QStringLiteral("Folders"), 1}),
                      disks = std::make_shared<const Section>(Section{QStringLiteral("disks"), QStringLiteral("Devices and drives"), 2});
    QList<FileInfo> out;
    for (const Crumb &c : m_places) {
        FileInfo f;
        f.url = f.target = c.url;
        f.name = c.name;
        f.label = Location::shownName(c.name);
        f.folder = f.place = true;
        const bool disk = c.name.contains(QStringLiteral(":)"));
        f.section = disk ? disks : folders;
        f.type = disk ? QStringLiteral("Local Disk") : QStringLiteral("System Folder");
        std::tie(f.total, f.free) = space.value(c.url);
        out.append(f);
    }
    return out;
}
void MemoryFiles::setPlaces(const QList<Crumb> &places)
{
    m_places = places;
    Q_EMIT placesChanged();
}
QList<QUrl> MemoryFiles::defaultPins() const { return {u(QStringLiteral("C:\\Users\\Ann\\Desktop")), u(QStringLiteral("C:\\Users\\Ann\\Documents"))}; }
QUrl MemoryFiles::parentOf(const QUrl &url) const { return url.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash); }
QString MemoryFiles::nameError(const QString &name) const
{
    static const QString Bad = QStringLiteral("\\/:*?\"<>|");
    const bool bad = std::any_of(name.begin(), name.end(), [](QChar c) { return Bad.contains(c); });
    return bad ? QStringLiteral("A file name cannot contain any of these characters: \\ / : * ? \" < > |") : QString();
}
QList<Crumb> MemoryFiles::pathCrumbs(const QUrl &url) const
{
    QList<Crumb> tail;
    QUrl at = url;
    while (true) {
        for (const Crumb &c : places())
            if (c.url == at)
                return crumbs(Location::thisPc()) + QList<Crumb>{c} + tail;
        const QUrl up = parentOf(at);
        if (up == at || at.fileName().isEmpty())
            return crumbs(Location::network()) + QList<Crumb>{{at.host(), at}} + tail;
        tail.prepend({at.fileName(), at});
        at = up;
    }
}
QUrl MemoryFiles::parsePath(const QString &text, const QUrl &current) const
{
    QString t = QString(text).replace(u'/', Slash).replace(QStringLiteral("%userprofile%"), QStringLiteral("C:\\Users\\Ann"), Qt::CaseInsensitive);
    if (t.startsWith(QStringLiteral("\\\\")) || (t.size() >= 2 && t[1] == u':'))
        return u(t);
    return current.isEmpty() ? QUrl() : u(pathOf(current) + Slash + t);
}

class MemorySuggestions : public Suggestions
{
public:
    MemorySuggestions(MemoryFiles *files, QObject *owner)
        : Suggestions(owner)
        , m_files(files)
    {
    }
    void setFolder(const QUrl &folder) override { m_folder = folder; }
    QStringList find(const QString &text) override
    {
        // The answer comes late, as from a slow place.
        if (m_text != text) {
            m_text = text;
            m_known = false;
            QTimer::singleShot(20, this, [this, text] {
                if (m_text != text)
                    return;
                m_known = true;
                Q_EMIT more();
            });
        }
        QStringList out;
        const qsizetype cut = text.lastIndexOf(Slash) + 1;
        const QUrl folder = m_files->fromText(text.left(cut), m_folder);
        if (m_known && folder.isValid())
            for (const FileInfo &f : m_files->children(folder))
                if (f.folder && f.name.startsWith(text.mid(cut), Qt::CaseInsensitive))
                    out << text.left(cut) + f.name;
        return out;
    }

private:
    MemoryFiles *m_files;
    QUrl m_folder;
    QString m_text;
    bool m_known = false;
};
Suggestions *MemoryFiles::suggestions(QObject *owner) { return new MemorySuggestions(this, owner); }

namespace {
class MemoryTask : public Task
{
public:
    MemoryTask(MemoryFiles *files, QObject *owner, bool read, std::function<bool(Task *)> step)
        : Task(owner)
        , m_files(files)
        , m_error(std::exchange(files->failNext, {}))
    {
        ++files->running;
        // The timer of a change is not a child, so the change goes on alone.
        m_timer = new QTimer(read ? static_cast<QObject *>(this) : files);
        m_timer->setInterval(files->delay);
        const QPointer<MemoryTask> here(this);
        connect(m_timer, &QTimer::timeout, m_timer, [here, timer = m_timer, step, error = m_error] {
            const bool ended = !error.isEmpty() || step(here);
            if (!ended || !timer) // or a slot cancelled it
                return;
            timer->deleteLater();
            timer->stop();
            if (here)
                here->finish(error.isEmpty() ? End::Good : End::Failed, error);
        });
        m_timer->start();
    }
    ~MemoryTask() override { --m_files->running; }

protected:
    void stop() override { delete m_timer; }

private:
    MemoryFiles *m_files;
    QString m_error;
    QPointer<QTimer> m_timer;
};
}
Task *MemoryFiles::start(QObject *owner, bool read, std::function<bool(Task *)> step) { return new MemoryTask(this, owner, read, step); }
Task *MemoryFiles::change(QObject *owner, std::function<QList<FileInfo>()> work)
{
    return start(owner, false, [work](Task *t) {
        const QPointer<Task> task(t);
        const QList<FileInfo> files = work();
        if (task && !files.isEmpty())
            Q_EMIT task->found(files);
        return true;
    });
}

QList<FileInfo> MemoryFiles::children(const QUrl &folder) const
{
    QList<FileInfo> out;
    for (const Node &n : m_nodes)
        if (const QUrl url = u(n.path); url != folder && parentOf(url) == folder)
            out.append(info(n));
    return out;
}
Task *MemoryFiles::look(const QUrl &url, QWidget *owner)
{
    const auto it = m_nodes.constFind(pathOf(url).toLower());
    if (it == m_nodes.constEnd()) {
        failNext = QStringLiteral("There is no such file.");
        return start(owner, true, {});
    }
    return start(owner, true, [f = info(*it)](Task *t) {
        Q_EMIT t->found({f});
        return true;
    });
}
Task *MemoryFiles::list(const QUrl &folder, bool hidden, QObject *owner)
{
    if (!has(pathOf(folder)) && failNext.isEmpty())
        failNext = QStringLiteral("There is no such folder.");
    auto all = std::make_shared<QList<FileInfo>>(children(folder));
    if (!hidden)
        all->removeIf([](const FileInfo &f) { return f.hidden; });
    return start(owner, true, [this, all](Task *t) {
        const QList<FileInfo> part = all->mid(0, batch);
        all->remove(0, part.size());
        const bool last = all->isEmpty();
        if (!part.isEmpty())
            Q_EMIT t->found(part);
        return last;
    });
}
Watch *MemoryFiles::watch(const QUrl &folder, QWidget *owner)
{
    putFolder(BinPath);
    auto *w = new MemoryWatch(this, folder == Location::recycleBin() ? u(BinPath) : folder, owner);
    m_watches.append(w);
    return w;
}
bool MemoryFiles::describe(FileInfo &file) const
{
    ++const_cast<MemoryFiles *>(this)->described;
    file.type = file.folder ? QStringLiteral("File folder") : file.name.section(u'.', -1).toUpper() + QStringLiteral(" File");
    file.owner = QStringLiteral("Ann");
    file.group = QStringLiteral("staff");
    file.permissions = file.folder ? QStringLiteral("drwxr-xr-x") : QStringLiteral("-rw-r--r--");
    file.linkTo = file.link ? toText(file.target) : QString();
    file.attributes = file.hidden ? QStringLiteral("H") : QString();
    return !contents.contains(file.name);
}
Task *MemoryFiles::readDetails(const QList<FileInfo> &files, QObject *owner) const
{
    QStringList names;
    QList<FileInfo> all = files;
    for (FileInfo &f : all) {
        names << f.name;
        f.type = contents.value(f.name, f.type);
        QPixmap red(16, 16);
        red.fill(Qt::red);
        f.icon = red;
    }
    read << names;
    QElapsedTimer since;
    since.start();
    return const_cast<MemoryFiles *>(this)->start(owner, true, [all, since, wait = detailsDelay](Task *t) {
        if (since.elapsed() < wait)
            return false;
        Q_EMIT t->found(all);
        return true;
    });
}
bool MemoryFiles::isRemote(const QUrl &url) const { return !url.host().isEmpty(); }
Task *MemoryFiles::searchText(const TextQuery &q, QObject *owner)
{
    QList<TextMatch> all;
    const QString top = pathOf(q.folder).toLower();
    for (const Node &n : m_nodes) {
        if (!n.path.toLower().startsWith(top) || (n.hidden && !q.hidden))
            continue;
        const QStringList lines = n.text.split(u'\n');
        for (int i = 0; i < lines.size() && all.size() < q.lines; ++i)
            if (const qsizetype at = lines[i].indexOf(q.text, 0, Qt::CaseInsensitive); at >= 0)
                all.append({info(n), i + 1, lines[i], {{int(at), int(q.text.size())}}});
    }
    return start(owner, true, [all](Task *t) {
        if (!all.isEmpty())
            Q_EMIT t->lines(all);
        return true;
    });
}

static QString pathsOf(const QList<FileInfo> &files)
{
    QStringList out;
    for (const FileInfo &f : files)
        out << MemoryFiles::pathOf(f.url);
    return out.join(u'|');
}
Task *MemoryFiles::open(const FileInfo &file, QWidget *owner)
{
    if (const QUrl target = m_nodes.value(pathOf(file.url).toLower()).target; !target.isEmpty())
        return change(owner, [target] {
            FileInfo f;
            f.url = f.target = target;
            f.folder = true;
            return QList<FileInfo>{f};
        });
    calls << QStringLiteral("open ") + pathOf(file.url);
    return change(owner, [] { return QList<FileInfo>(); });
}
Task *MemoryFiles::openTerminal(const QUrl &folder, QWidget *owner)
{
    calls << QStringLiteral("terminal ") + pathOf(folder);
    return change(owner, [] { return QList<FileInfo>(); });
}
Task *MemoryFiles::eject(const FileInfo &disk, QWidget *owner)
{
    calls << QStringLiteral("eject ") + disk.name;
    return change(owner, [] { return QList<FileInfo>(); });
}
QList<QAction *> MemoryFiles::openWithEntries(const QList<FileInfo> &, QWidget *, QObject *owner)
{
    disk("openWithEntries");
    return {new QAction(QStringLiteral("Open with Notepad"), owner)};
}
QList<QAction *> MemoryFiles::otherEntries(const QList<FileInfo> &files, QWidget *, QObject *owner)
{
    auto line = [owner] {
        auto *a = new QAction(owner);
        a->setSeparator(true);
        return a;
    };
    auto *zip = new QAction(QStringLiteral("Compress"), owner);
    connect(zip, &QAction::triggered, this, [this, files] { calls << QStringLiteral("compress ") + pathsOf(files); });
    return {line(), line(), zip, line()};
}
void MemoryFiles::showProperties(const QList<FileInfo> &files, QWidget *) { calls << QStringLiteral("properties ") + pathsOf(files); }

Task *MemoryFiles::makeFolder(const QUrl &folder, const QString &name, QWidget *owner)
{
    const QString path = pathOf(u(pathOf(folder) + Slash + name));
    return change(owner, [this, path] {
        putFolder(path);
        m_undo.append([this, path] { take(path); });
        Q_EMIT undoChanged();
        return QList<FileInfo>();
    });
}
QList<FileInfo> MemoryFiles::templates() const
{
    FileInfo text, letter;
    text.label = QStringLiteral("Text Document");
    text.name = QStringLiteral("New Text Document.txt");
    letter.label = QStringLiteral("Letter & envelope");
    letter.name = QStringLiteral("Letter & envelope.odt");
    letter.url = u(QStringLiteral("C:\\Templates\\Letter & envelope.odt"));
    return {text, letter};
}
Task *MemoryFiles::makeFile(const QUrl &folder, const FileInfo &from, const QString &name, QWidget *owner)
{
    calls << QStringLiteral("makeFile ") + from.label;
    const QString path = pathOf(u(pathOf(folder) + Slash + name));
    return change(owner, [this, path] {
        put(path);
        m_undo.append([this, path] { take(path); });
        Q_EMIT undoChanged();
        return QList<FileInfo>();
    });
}
Task *MemoryFiles::rename(const FileInfo &file, const QString &name, QWidget *owner)
{
    const QString from = pathOf(file.url), to = pathOf(u(parentPath(from) + Slash + name));
    return change(owner, [this, from, to] {
        move(from, to);
        m_undo.append([this, from, to] { move(to, from); });
        Q_EMIT undoChanged();
        return QList<FileInfo>{info(m_nodes.value(to.toLower()))};
    });
}
Task *MemoryFiles::renameAll(const QList<FileInfo> &files, const QStringList &names, QWidget *owner)
{
    QList<std::pair<QString, QString>> moves;
    for (qsizetype i = 0; i < files.size(); ++i)
        moves.append({pathOf(files[i].url), pathOf(u(parentPath(pathOf(files[i].url)) + Slash + names[i]))});
    return change(owner, [this, moves] {
        QList<FileInfo> out;
        for (const auto &[from, to] : moves) {
            move(from, to);
            out.append(info(m_nodes.value(to.toLower())));
        }
        m_undo.append([this, moves] {
            for (const auto &[from, to] : moves)
                move(to, from);
        });
        Q_EMIT undoChanged();
        return out;
    });
}
Task *MemoryFiles::askRename(const QList<FileInfo> &files, QWidget *owner)
{
    calls << QStringLiteral("askRename ") + pathsOf(files);
    return change(owner, [] { return QList<FileInfo>(); });
}
Task *MemoryFiles::remove(const QList<FileInfo> &files, bool permanently, QWidget *owner)
{
    calls << (permanently ? QStringLiteral("delete ") : QStringLiteral("bin ")) + pathsOf(files);
    return change(owner, [this, files, permanently] {
        for (const FileInfo &f : files) {
            const Node n = m_nodes.value(pathOf(f.url).toLower());
            take(n.path);
            if (permanently)
                continue;
            const QString there = BinPath + f.name;
            m_deleted.insert(u(there), {f.url, QDateTime(QDate(2026, 5, 6), QTime(7, 8))});
            n.folder ? putFolder(there) : put(there, n.text, n.hidden);
            m_undo.append([this, n, there] {
                take(there);
                n.folder ? putFolder(n.path) : put(n.path, n.text, n.hidden);
            });
        }
        Q_EMIT undoChanged();
        return QList<FileInfo>();
    });
}
Task *MemoryFiles::restore(const QList<FileInfo> &files, QWidget *owner)
{
    calls << QStringLiteral("restore ") + pathsOf(files);
    return change(owner, [this, files] {
        for (const FileInfo &f : files)
            move(pathOf(f.url), pathOf(f.original));
        return QList<FileInfo>();
    });
}
Task *MemoryFiles::thumbnails(const QList<FileInfo> &files, int pixels, bool, QObject *owner)
{
    QStringList names;
    for (const FileInfo &f : files)
        names << f.name;
    pictured << names;
    auto left = std::make_shared<QList<FileInfo>>(files);
    return new MemoryTask(this, owner, true, [left, pixels](Task *task) {
        if (left->isEmpty())
            return true;
        const FileInfo f = left->takeFirst();
        if (f.name.endsWith(QLatin1String(".png"))) {
            QImage red(pixels, pixels / 2, QImage::Format_ARGB32_Premultiplied);
            red.fill(Qt::red);
            Q_EMIT task->picture(f.url, red);
        }
        return false;
    });
}
Task *MemoryFiles::emptyBin(QWidget *owner)
{
    calls << QStringLiteral("emptyBin");
    return change(owner, [this] {
        for (const FileInfo &f : children(u(BinPath)))
            take(pathOf(f.url));
        return QList<FileInfo>();
    });
}
void MemoryFiles::putInClipboard(const QList<FileInfo> &files, bool cut)
{
    m_clipboard = pathsOf(files).split(u'|');
    m_cut = cut;
    Q_EMIT clipboardChanged();
}
static FileInfo madeAt(const QString &path)
{
    FileInfo f;
    f.url = MemoryFiles::u(path);
    f.name = f.url.fileName();
    return f;
}
Task *MemoryFiles::paste(const QUrl &folder, QWidget *owner)
{
    return change(owner, [this, folder, from = m_clipboard, cut = m_cut] {
        QList<FileInfo> made;
        for (const QString &p : from) {
            const Node n = m_nodes.value(p.toLower());
            const QString to = pathOf(u(pathOf(folder) + Slash + u(p).fileName()));
            made << madeAt(to);
            if (cut) {
                move(p, to);
                m_undo.append([this, p, to] { move(to, p); });
            } else {
                put(to, n.text, n.hidden);
                m_undo.append([this, to] { take(to); });
            }
        }
        Q_EMIT undoChanged();
        return made;
    });
}
// A link is a file, as the ".lnk" file of Windows.
Task *MemoryFiles::makeLinks(const QList<QUrl> &places, const QUrl &folder, QWidget *owner)
{
    return change(owner, [this, places, folder] {
        QList<FileInfo> made;
        for (const QUrl &place : places) {
            const QString base = pathOf(u(pathOf(folder) + Slash + crumbs(place).last().name + QStringLiteral(" - Shortcut")));
            QString path = base;
            for (int n = 2; has(path); ++n)
                path = base + QStringLiteral(" (%1)").arg(n);
            put(path);
            made << madeAt(path);
            m_nodes[path.toLower()].target = place;
            m_undo.append([this, path] { take(path); });
        }
        Q_EMIT undoChanged();
        return made;
    });
}
QMimeData *MemoryFiles::dragData(const QList<QUrl> &places)
{
    auto *data = new QMimeData;
    data->setData(QStringLiteral("test/places"), QUrl::toStringList(places).join(u'\n').toUtf8());
    return data;
}
// No drag of the system starts. The tests send the drop events.
void MemoryFiles::drag(const QList<QUrl> &places, const QPixmap &picture, const QPoint &hotSpot, QWidget *)
{
    QStringList names;
    for (const QUrl &u : places)
        names << toText(u);
    calls << QStringLiteral("drag ") + names.join(u'|');
    dragPicture = picture;
    dragHotSpot = hotSpot;
}
QList<QUrl> MemoryFiles::draggedPlaces(const QDropEvent &event) const
{
    return QUrl::fromStringList(QString::fromUtf8(event.mimeData()->data(QStringLiteral("test/places"))).split(u'\n', Qt::SkipEmptyParts));
}
Task *MemoryFiles::transfer(const QList<QUrl> &files, const QUrl &folder, DropAction action, QWidget *owner)
{
    static const char *const names[] = {"none ", "move ", "copy ", "link "};
    QStringList paths;
    for (const QUrl &u : files)
        paths << toText(u);
    calls << QLatin1String(names[int(action)]) + paths.join(u'|') + QStringLiteral(" > ") + toText(folder);
    if (action == DropAction::Link)
        return makeLinks(files, folder, owner);
    return change(owner, [this, paths, folder, action] {
        QList<FileInfo> made;
        for (const QString &p : paths) {
            const Node n = m_nodes.value(p.toLower());
            const QString to = pathOf(u(pathOf(folder) + Slash + u(p).fileName()));
            made << madeAt(to);
            if (action == DropAction::Move) {
                move(p, to);
                m_undo.append([this, p, to] { move(to, p); });
            } else {
                put(to, n.text, n.hidden);
                m_undo.append([this, to] { take(to); });
            }
        }
        Q_EMIT undoChanged();
        return made;
    });
}
void MemoryFiles::dragFiles(const DraggedFiles &files, const QPixmap &picture, const QPoint &hotSpot, QWidget *)
{
    QStringList names;
    for (const QUrl &u : files.urls)
        names << toText(u);
    calls << (files.rightButton ? QStringLiteral("drag files with the right button ") : QStringLiteral("drag files ")) + names.join(u'|');
    lastDrag = files;
    dragPicture = picture;
    dragHotSpot = hotSpot;
}
QMimeData *MemoryFiles::filesData(const QList<QUrl> &files, const QByteArray &more)
{
    auto *data = new QMimeData;
    data->setData(QStringLiteral("test/files"), QUrl::toStringList(files).join(u'\n').toUtf8());
    data->setData(QStringLiteral("test/more"), more);
    return data;
}
const QObject *MemoryFiles::dataOf(const QDropEvent &event) const { return event.mimeData(); }
DraggedFiles MemoryFiles::draggedFiles(const QDropEvent &event) const
{
    const QList<QUrl> urls = QUrl::fromStringList(QString::fromUtf8(event.mimeData()->data(QStringLiteral("test/files"))).split(u'\n', Qt::SkipEmptyParts));
    QSet<QUrl> parents;
    for (const QUrl &u : urls)
        parents.insert(Location::normal(parentOf(u)));
    DraggedFiles out(urls, parents);
    out.oneFolder = event.mimeData()->data(QStringLiteral("test/more")).contains("folder");
    out.rightButton = event.mimeData()->data(QStringLiteral("test/more")).contains("right");
    return out;
}
void MemoryFiles::undo()
{
    m_undo.takeLast()();
    Q_EMIT undoChanged();
}
