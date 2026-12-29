// The contents of This PC: the personal folders, the file system and the
// mounted drives.
//
// A question to a disk that does not answer (a network disk, for example) waits
// for ever, and nothing can stop it. Thus:
// - The main thread never asks a disk. all() gives what is known now, and
//   changed() tells when more is known.
// - Each place has its own thread, so a dead one does not hold up the others.
// - No thread is ever joined, so the program can end while one waits.
#pragma once
#include "location.h"
#include <QHash>
#include <QObject>
#include <QSet>
#include <memory>

class Places : public QObject
{
    Q_OBJECT
public:
    // The kernel answers a read of its list of mounts at once, also with a dead disk.
    explicit Places(QObject *parent, const QString &mounts = QStringLiteral("/proc/self/mountinfo"));
    ~Places() override;

    // The first call asks the disks, and waits for them for FirstWait at most, so
    // that a normal computer shows all places at once. After that:
    // - A personal folder that did not answer is there, because we know its name.
    // - A drive that did not answer is not there.
    static constexpr int FirstWait = 15; // ms
    enum class Kind { Folder, Disk, NetworkDisk };
    struct Item {
        QString path;
        Crumb crumb;
        Kind kind;
        quint64 total = 0, free = 0; // 0: not known yet
        bool operator==(const Item &) const = default;
    };
    QList<Item> items();
    QList<Crumb> all();
    void askSpace(); // again, of each disk. A disk that still owes an answer gets no second question
    void readMounts(); // the computer tells us about each change, so only the tests need it

    // Does this folder come from a network disk? learn() finds where the links in
    // its path go. Until then we use the path as it is.
    bool isOnNetwork(const QString &folder);
    void learn(const QString &folder);
    // Where the drive of this folder is mounted, from the list of the kernel.
    QString mountOf(const QString &folder);

Q_SIGNALS:
    void changed();

private:
    enum class State { Asked, Yes, No };
    struct Place {
        QString path, name;
        QByteArray mount; // its line in the list of mounts. Empty: a personal folder
        State state = State::Asked;
        bool asking = false;
        quint64 total = 0, free = 0;
        bool isDisk() const { return !mount.isEmpty() || path == QLatin1String("/"); }
    };
    struct Answer {
        QString path, name;
        QByteArray mount;
        bool yes = false;
        quint64 total = 0, free = 0;
        bool link = false; // the answer for learn()
        QString goesTo;
    };
    struct Link; // what the threads and this object share
    void start();
    void ask(Place &p);
    void take(); // the answers that are here
    void use(const QList<Answer> &answers);
    QList<Item> known() const;
    void tellIfChanged();

    QString m_mounts;
    QList<Place> m_places;
    QHash<QString, QByteArray> m_types; // of the file system, by mount point
    QHash<QString, QString> m_goesTo;
    QSet<QString> m_learning; // one thread for each folder at most
    QList<Item> m_told;
    bool m_started = false;
    std::shared_ptr<Link> m_link;
};
