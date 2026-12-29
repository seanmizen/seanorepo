// The disks of this computer, also those that are not mounted: their labels,
// their icons, mount and eject. Solid gives the facts.
//
// Solid asks a service of the system, and it can wait for the answer. Thus it
// has its own thread, and all() gives what is known now, as in places.h.
#pragma once
#include <QList>
#include <QObject>
#include <QString>
#include <memory>
class QThread;

class Disks : public QObject
{
    Q_OBJECT
public:
    explicit Disks(QObject *parent);
    ~Disks() override;

    struct Disk {
        QString id;   // of Solid
        QString path; // empty: it is not mounted
        QString name; // the label, or its size: "1.8 TiB Hard Drive"
        QString type, icon;
        bool ejects = false;
        bool empty = false; // an optical drive without a disc
        bool operator==(const Disk &) const = default;
    };
    // Solid also calls a disk "ignored" when it is not mounted at a place of the
    // user. Thus that answer says nothing about a disk that is not mounted.
    static bool isHidden(const QString &path, bool ignoredVolume, bool ignoredAccess)
    {
        return ignoredVolume || (ignoredAccess && !path.isEmpty() && path != QLatin1String("/"));
    }
    QList<Disk> all(); // the first call starts the thread
    int mount(const QString &id); // the number of the answer
    int eject(const QString &id); // the same
    enum class Answer { Good, Failed, Cancelled };

Q_SIGNALS:
    void changed();
    void answered(int number, Disks::Answer answer, const QString &path, const QString &error);

private:
    class Worker;
    struct Link; // what the thread and this object share
    int ask(const QString &id, bool mount);
    void take(const QList<Disk> &now);
    QList<Disk> m_disks;
    int m_next = 0;
    bool m_started = false;
    std::shared_ptr<Link> m_link;
    static constexpr int LastWait = 2000; // ms, only for a service that does not answer
    QThread *m_thread = nullptr;
};
