#include "disks.h"
#include <QEventLoop>
#include <QHash>
#include <QMutex>
#include <QSet>
#include <QThread>
#include <Solid/Device>
#include <Solid/DeviceNotifier>
#include <Solid/OpticalDrive>
#include <Solid/StorageAccess>
#include <Solid/StorageDrive>
#include <Solid/StorageVolume>

struct Disks::Link {
    QMutex lock;
    Disks *disks;             // null after its end
    Worker *worker = nullptr; // only while its thread runs
    QEventLoop *loop = nullptr;
};

// Lives in the thread. Solid keeps its own data for each thread.
class Disks::Worker : public QObject
{
public:
    explicit Worker(std::shared_ptr<Link> link)
        : m_link(std::move(link))
    {
        auto *n = Solid::DeviceNotifier::instance();
        connect(n, &Solid::DeviceNotifier::deviceAdded, this, &Worker::list);
        connect(n, &Solid::DeviceNotifier::deviceRemoved, this, &Worker::list);
    }
    void list()
    {
        QList<Disk> out;
        QSet<QString> drives; // the optical drives that have a disc with files
        for (const Solid::Device &d : Solid::Device::listFromType(Solid::DeviceInterface::StorageAccess)) {
            auto *access = d.as<Solid::StorageAccess>();
            const auto *volume = d.as<Solid::StorageVolume>();
            // Solid knows which ones the user must not see, a part for the start of the computer for example.
            if (!access || isHidden(access->isAccessible() ? access->filePath() : QString(), volume && volume->isIgnored(), access->isIgnored()))
                continue;
            if (!m_known.contains(d.udi())) { // the signal comes from this object, so we keep it
                m_known.insert(d.udi(), d);
                connect(access, &Solid::StorageAccess::accessibilityChanged, this, &Worker::list);
            }
            const Solid::Device up = driveOf(d);
            const auto *drive = up.as<Solid::StorageDrive>();
            const bool optical = up.is<Solid::OpticalDrive>(), loose = drive && (drive->isRemovable() || drive->isHotpluggable());
            if (optical)
                drives.insert(up.udi());
            out.append({d.udi(), access->isAccessible() ? access->filePath() : QString(), d.displayName(),
                        optical ? QStringLiteral("CD Drive") : loose ? QStringLiteral("USB Drive") : QStringLiteral("Local Disk"), d.icon(), optical || loose, false});
        }
        for (const Solid::Device &d : Solid::Device::listFromType(Solid::DeviceInterface::OpticalDrive))
            if (!drives.contains(d.udi()))
                out.append({d.udi(), {}, QStringLiteral("DVD Drive"), QStringLiteral("CD Drive"), QStringLiteral("drive-optical"), true, true});
        const QMutexLocker l(&m_link->lock);
        if (m_link->disks)
            QMetaObject::invokeMethod(m_link->disks, [to = m_link->disks, out] { to->take(out); }, Qt::QueuedConnection);
    }
    void work(int number, const QString &id, bool mount)
    {
        Solid::Device d(id);
        auto *access = d.as<Solid::StorageAccess>();
        Solid::Device up = driveOf(d);
        if (mount) {
            if (!access)
                answer(number, Answer::Failed, {}, QStringLiteral("There is no disc in the drive. Put a disc in it, then try again."));
            else if (access->isAccessible())
                answer(number, Answer::Good, access->filePath(), {});
            else
                run(number, d, access, &Solid::StorageAccess::setupDone, [access] { return access->setup(); });
        } else if (auto *drive = up.as<Solid::OpticalDrive>()) { // it unmounts the disc too
            run(number, up, drive, &Solid::OpticalDrive::ejectDone, [drive] { return drive->eject(); });
        } else if (access && access->isAccessible()) {
            run(number, d, access, &Solid::StorageAccess::teardownDone, [access] { return access->teardown(); });
        } else {
            answer(number, Answer::Good, {}, {});
        }
    }

private:
    static Solid::Device driveOf(Solid::Device d)
    {
        while (d.isValid() && !d.is<Solid::StorageDrive>())
            d = d.parent();
        return d;
    }
    template<typename Interface, typename Signal, typename Start>
    void run(int number, const Solid::Device &device, Interface *what, Signal done, Start start)
    {
        auto *once = new QObject(this); // `device` keeps `what` alive
        auto end = [this, once, number, device](Solid::ErrorType error, const QVariant &why) {
            if (!m_open.remove(number)) // two signals can tell the end
                return;
            const auto *access = device.template as<Solid::StorageAccess>();
            answer(number, error == Solid::NoError ? Answer::Good : error == Solid::UserCanceled ? Answer::Cancelled : Answer::Failed,
                   access ? access->filePath() : QString(), error == Solid::NoError ? QString() : textOf(error, why));
            once->deleteLater();
            list();
        };
        m_open.insert(number);
        connect(what, done, once, [end](Solid::ErrorType error, const QVariant &why, const QString &) { end(error, why); });
        if constexpr (std::is_same_v<Interface, Solid::StorageAccess>)
            connect(what, &Solid::StorageAccess::accessibilityChanged, once, [end] { end(Solid::NoError, {}); });
        if (!start() && m_open.remove(number)) {
            once->deleteLater();
            answer(number, Answer::Failed, {}, textOf(Solid::OperationFailed, {}));
        }
    }
    static QString textOf(Solid::ErrorType error, const QVariant &why)
    {
        if (error == Solid::DeviceBusy)
            return QStringLiteral("A program uses this disk. Close its files, then try again.");
        if (error == Solid::UnauthorizedOperation)
            return QStringLiteral("You do not have permission to use this disk.");
        const QString more = why.toString();
        return more.isEmpty() ? QStringLiteral("The disk did not answer as it should.") : more;
    }
    void answer(int number, Answer a, const QString &path, const QString &error)
    {
        const QMutexLocker l(&m_link->lock);
        if (m_link->disks)
            QMetaObject::invokeMethod(m_link->disks, [to = m_link->disks, number, a, path, error] { Q_EMIT to->answered(number, a, path, error); }, Qt::QueuedConnection);
    }
    std::shared_ptr<Link> m_link;
    QHash<QString, Solid::Device> m_known;
    QSet<int> m_open; // the work that did not end yet
};

Disks::Disks(QObject *parent)
    : QObject(parent)
    , m_link(std::make_shared<Link>())
{
    m_link->disks = this;
}
Disks::~Disks()
{
    {
        const QMutexLocker l(&m_link->lock);
        m_link->disks = nullptr;
        if (m_link->worker)
            QMetaObject::invokeMethod(m_link->worker, [loop = m_link->loop] { loop->quit(); }, Qt::QueuedConnection);
    }
    // The data of Solid for this thread goes last, and it uses D-Bus. The program
    // must not end before that, so an own signal from the thread is too early.
    // After a service that does not answer we leave the thread as it is.
    if (m_thread && m_thread->wait(LastWait))
        delete m_thread;
}
QList<Disks::Disk> Disks::all()
{
    if (std::exchange(m_started, true))
        return m_disks;
    m_thread = QThread::create([link = m_link] {
        Worker w(link);
        QEventLoop loop;
        {
            const QMutexLocker l(&link->lock);
            if (!link->disks)
                return;
            link->worker = &w;
            link->loop = &loop;
        }
        w.list();
        loop.exec();
        const QMutexLocker l(&link->lock);
        link->worker = nullptr;
    });
    m_thread->start();
    return m_disks;
}
void Disks::take(const QList<Disk> &now)
{
    if (now == m_disks)
        return;
    m_disks = now;
    Q_EMIT changed();
}
int Disks::mount(const QString &id) { return ask(id, true); }
int Disks::eject(const QString &id) { return ask(id, false); }
int Disks::ask(const QString &id, bool mount)
{
    const int number = ++m_next;
    const QMutexLocker l(&m_link->lock);
    if (m_link->worker)
        QMetaObject::invokeMethod(m_link->worker, [w = m_link->worker, number, id, mount] { w->work(number, id, mount); }, Qt::QueuedConnection);
    else
        QMetaObject::invokeMethod(this, [this, number] { Q_EMIT answered(number, Answer::Failed, {}, QStringLiteral("The list of disks is not ready. Try again.")); }, Qt::QueuedConnection);
    return number;
}
