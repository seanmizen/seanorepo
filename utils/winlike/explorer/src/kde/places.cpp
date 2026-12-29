#include "places.h"
#include <QDir>
#include <QFile>
#include <QMutex>
#include <QSocketNotifier>
#include <QStandardPaths>
#include <QStorageInfo>
#include <QWaitCondition>
#include <thread>

struct Places::Link {
    QMutex lock;
    QWaitCondition came;
    QList<Answer> answers;
    Places *places; // null after its end

    void give(const Answer &a)
    {
        const QMutexLocker l(&lock);
        answers.append(a);
        came.wakeAll();
        if (places)
            QMetaObject::invokeMethod(places, &Places::take, Qt::QueuedConnection);
    }
};

Places::Places(QObject *parent, const QString &mounts)
    : QObject(parent)
    , m_mounts(mounts)
    , m_link(std::make_shared<Link>())
{
    m_link->places = this;
}
Places::~Places()
{
    const QMutexLocker l(&m_link->lock);
    m_link->places = nullptr;
}

QList<Crumb> Places::all()
{
    start();
    return known();
}
void Places::start()
{
    if (std::exchange(m_started, true))
        return;
    using S = QStandardPaths;
    const QString home = QDir::cleanPath(QDir::homePath());
    QSet<QString> seen{home, QString()}; // a personal folder can be the home folder itself
    QStringList paths;
    for (auto id : {S::DesktopLocation, S::DocumentsLocation, S::DownloadLocation, S::MusicLocation, S::PicturesLocation, S::MoviesLocation})
        if (const QString path = QDir::cleanPath(S::writableLocation(id)); !seen.contains(path)) {
            seen.insert(path);
            paths.append(path);
        }
    paths.append(home);
    for (const QString &path : paths)
        if (path != QLatin1String("/"))
            m_places.append({path, QFileInfo(path).fileName(), {}});
    m_places.append({QStringLiteral("/"), QStringLiteral("File system"), {}, State::Yes});
    for (const Place &p : std::as_const(m_places))
        if (p.state == State::Asked)
            ask(p);
    readMounts();

    const qsizetype asked = std::count_if(m_places.cbegin(), m_places.cend(), [](const Place &p) { return p.state == State::Asked; });
    QList<Answer> answers;
    {
        const QDeadlineTimer end(FirstWait);
        const QMutexLocker l(&m_link->lock);
        while (m_link->answers.size() < asked && m_link->came.wait(&m_link->lock, end)) {}
        answers = std::exchange(m_link->answers, {});
    }
    use(answers);
    m_told = known(); // the caller gets these, thus no signal

    // The kernel marks the file when a mount comes or goes.
    auto *file = new QFile(m_mounts, this);
    if (file->open(QIODevice::ReadOnly))
        connect(new QSocketNotifier(file->handle(), QSocketNotifier::Exception, this), &QSocketNotifier::activated, this, &Places::readMounts);
}

// Runs in its own thread. It must not touch this object.
void Places::ask(const Place &p)
{
    std::thread([link = m_link, path = p.path, name = p.name, mount = p.mount] {
        Answer a{path, name, mount, QFileInfo(path).isDir(), false, {}};
        if (a.yes && !mount.isEmpty()) {
            const QStorageInfo v(path);
            a.yes = v.isValid() && v.isReady() && v.bytesTotal() > 0;
            if (const QString label = v.displayName(); a.yes && label != v.rootPath())
                a.name = label;
        }
        link->give(a);
    }).detach();
}
void Places::learn(const QString &folder)
{
    // A network disk needs no question, and it is the one that can be dead.
    if (isOnNetwork(folder) || m_learning.contains(folder))
        return;
    m_learning.insert(folder);
    if (m_goesTo.size() > 500)
        m_goesTo.clear();
    std::thread([link = m_link, folder] { link->give({folder, {}, {}, false, true, QFileInfo(folder).canonicalFilePath()}); }).detach();
}
void Places::take()
{
    QList<Answer> answers;
    {
        const QMutexLocker l(&m_link->lock);
        answers = std::exchange(m_link->answers, {});
    }
    use(answers);
    tellIfChanged();
}
void Places::use(const QList<Answer> &answers)
{
    for (const Answer &a : answers) {
        if (a.link) {
            m_learning.remove(a.path);
            if (!a.goesTo.isEmpty())
                m_goesTo.insert(a.path, a.goesTo);
            continue;
        }
        // The answer of a drive that is gone fits no place.
        for (Place &p : m_places)
            if (p.path == a.path && p.mount == a.mount && p.state == State::Asked) {
                p.name = a.name;
                p.state = a.yes ? State::Yes : State::No;
            }
    }
}
QList<Crumb> Places::known() const
{
    QList<Crumb> out;
    for (const Place &p : m_places)
        if (p.state == State::Yes || (p.state == State::Asked && p.mount.isEmpty()))
            out.append({p.name, Location::normal(QUrl::fromLocalFile(p.path))});
    return out;
}
void Places::tellIfChanged()
{
    if (const QList<Crumb> now = known(); now != m_told) {
        m_told = now;
        Q_EMIT changed();
    }
}

// A space in a path is "\040" in the list.
static QString pathOf(const QByteArray &field)
{
    QByteArray out;
    for (qsizetype i = 0; i < field.size(); ++i) {
        bool octal = false;
        if (const int c = field[i] == '\\' ? field.mid(i + 1, 3).toInt(&octal, 8) : 0; octal) {
            out += char(c);
            i += 3;
        } else {
            out += field[i];
        }
    }
    return QFile::decodeName(out);
}
void Places::readMounts()
{
    QFile file(m_mounts);
    if (!file.open(QIODevice::ReadOnly))
        return;
    m_types.clear();
    QList<Place> drives;
    // "36 35 98:0 / /mnt/a rw,noatime master:1 - ext4 /dev/sda1 rw"
    for (const QByteArray &line : file.readAll().split('\n')) {
        const qsizetype dash = line.indexOf(" - ");
        const QList<QByteArray> before = line.left(dash).split(' ');
        if (dash < 0 || before.size() < 5)
            continue;
        const QString path = pathOf(before[4]);
        const QByteArray type = line.mid(dash + 3).split(' ').first();
        m_types.insert(path, type); // the last one is on top
        // A question to autofs mounts the drive.
        if (type == "autofs" || (!path.startsWith(QLatin1String("/media/")) && !path.startsWith(QLatin1String("/run/media/")) && !path.startsWith(QLatin1String("/mnt/"))))
            continue;
        if (std::any_of(m_places.cbegin(), m_places.cend(), [&](const Place &p) { return p.mount.isEmpty() && p.path == path; }))
            continue; // the home folder can be a drive
        drives.removeIf([&](const Place &p) { return p.path == path; });
        drives.append({path, path.section(QLatin1Char('/'), -1), before[0] + ' ' + before[2]});
    }
    // A drive that stays keeps its answer, also when it has none yet.
    for (Place &d : drives) {
        const auto old = std::find_if(m_places.cbegin(), m_places.cend(), [&](const Place &p) { return p.path == d.path && p.mount == d.mount; });
        if (old != m_places.cend())
            d = *old;
        else
            ask(d);
    }
    m_places.removeIf([](const Place &p) { return !p.mount.isEmpty(); });
    m_places.append(drives);
    if (!m_told.isEmpty()) // not during start()
        tellIfChanged();
}

bool Places::isOnNetwork(const QString &folder)
{
    start();
    static const QSet<QByteArray> network{"nfs", "nfs4", "cifs", "smb3", "smbfs"};
    return network.contains(m_types.value(mountOf(folder)));
}
QString Places::mountOf(const QString &folder)
{
    start();
    for (QString p = m_goesTo.value(folder, QDir::cleanPath(folder));; p = p.left(qMax(qsizetype(1), p.lastIndexOf(QLatin1Char('/')))))
        if (p.size() <= 1 || m_types.contains(p))
            return p;
}
