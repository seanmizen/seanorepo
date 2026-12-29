// The places of This PC, with disks that are slow or never answer.
#include "folderview.h"
#include "freeze.h"
#include "kdefiles.h"
#include "mainwindow.h"
#include "navpane.h"
#include "places.h"
#include "slowdisk.h"
#include <QApplication>
#include <QDir>
#include <QProcess>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <sys/mount.h>

static const QByteArray RealMounts = "/proc/self/mountinfo";

class TestPlaces : public QObject
{
    Q_OBJECT
    QTemporaryDir m_home;
    QString m_mounts, m_disk;
    static QUrl u(const QString &p) { return QUrl::fromLocalFile(p); }
    static QStringList names(const QList<Crumb> &c)
    {
        QStringList out;
        for (const Crumb &x : c)
            out << x.name;
        return out;
    }
    // "path type", for each mount.
    void mounts(const QByteArrayList &lines)
    {
        QFile f(m_mounts);
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write("20 1 8:1 / / rw - ext4 /dev/sda1 rw\n");
        int id = 30;
        for (const QByteArray &l : lines) {
            ++id;
            f.write(QByteArray::number(id) + " 20 0:" + QByteArray::number(id) + " / " + l.split(' ')[0] + " rw shared:1 - " + l.split(' ')[1] + " src rw\n");
        }
    }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_home.isValid());
        qputenv("HOME", m_home.path().toUtf8());
        for (const char *v : {"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"})
            qputenv(v, (m_home.path() + QStringLiteral("/.") + QString::fromLatin1(v)).toUtf8());
        for (const char *d : {"Desktop", "Documents/Sub", "Music", "disk"})
            QVERIFY(QDir(m_home.path()).mkpath(QLatin1String(d)));
        m_mounts = m_home.path() + "/mountinfo";
        m_disk = m_home.path() + "/disk";
        // These drives are there, for the program.
        for (const char *d : {"/mnt/a", "/mnt/b c", "/media/dead", "/mnt/late"})
            SlowDisk::replace(d, m_disk.toUtf8());
    }
    void cleanup() { SlowDisk::fast(); }

    void normalComputer()
    {
        mounts({"/mnt/a ext4", "/mnt/b\\040c vfat", "/boot vfat", "/mnt/auto autofs", "/mnt/gone ext4"});
        Places p(nullptr, m_mounts);
        QSignalSpy changed(&p, &Places::changed);
        const QStringList all = names(p.all());
        const QString home = QFileInfo(m_home.path()).fileName();
        QTest::qWait(100);
        QCOMPARE(names(p.all()), QStringList({"Desktop", "Documents", "Music", home, "File system", "a", "b c"}));
        // With the sanitizers a thread can need longer than the first wait.
        if (Freeze::Factor == 1) {
            QCOMPARE(all, names(p.all()));
            QCOMPARE(changed.count(), 0);
        }
    }
    void deadDrive()
    {
        mounts({"/mnt/a ext4", "/media/dead nfs4", "/mnt/late ext4"});
        SlowDisk::slow("/media/dead", SlowDisk::Never);
        SlowDisk::slow("/mnt/late", 400);
        SlowDisk::forgetCalls();
        Places p(nullptr, m_mounts);
        QSignalSpy changed(&p, &Places::changed);
        ANSWERS("the places", p.all(), true);
        QTRY_VERIFY(names(p.all()).contains("a"));
        QVERIFY(!names(p.all()).contains("late"));
        QTRY_COMPARE(names(p.all()).mid(names(p.all()).indexOf("File system")), QStringList({"File system", "a", "late"}));
        QVERIFY(changed.count() >= 1);
        const auto told = changed.count();
        // The dead one comes back, at its place in the list.
        SlowDisk::fast();
        QTRY_COMPARE(names(p.all()).mid(names(p.all()).indexOf("File system")), QStringList({"File system", "a", "dead", "late"}));
        QCOMPARE(changed.count(), told + 1);
        QVERIFY(SlowDisk::mainCalls().isEmpty());
    }
    void deadPersonalFolder()
    {
        mounts({});
        SlowDisk::slow((m_home.path() + "/Documents").toUtf8(), SlowDisk::Never);
        Places p(nullptr, m_mounts);
        ANSWERS("the places", p.all(), true);
        QVERIFY(names(p.all()).contains("Documents")); // we know its name
        QTRY_VERIFY(!names(p.all()).contains("Pictures")); // there is none
        QVERIFY(names(p.all()).contains("Music"));
    }
    void driveComesAndGoes()
    {
        mounts({"/media/dead nfs"});
        SlowDisk::slow("/media/dead", SlowDisk::Never);
        Places p(nullptr, m_mounts);
        QSignalSpy changed(&p, &Places::changed);
        p.all();
        QTest::qWait(100);
        changed.clear();
        mounts({"/media/dead nfs", "/mnt/a ext4"});
        p.readMounts();
        QTRY_VERIFY(names(p.all()).contains("a"));
        QCOMPARE(changed.count(), 1);
        mounts({"/media/dead nfs"});
        p.readMounts();
        QVERIFY(!names(p.all()).contains("a"));
        QCOMPARE(changed.count(), 2);
        // The answer of a drive that is gone changes nothing.
        mounts({});
        p.readMounts();
        SlowDisk::fast();
        QTest::qWait(100);
        QVERIFY(!names(p.all()).contains("dead"));
        QCOMPARE(changed.count(), 2);
    }
    // Needs a computer that lets the test mount a drive.
    void kernelTellsOfADrive()
    {
        const QByteArray point = "/mnt/sexplorer-test";
        if (!QDir().mkpath(point) || ::mount("none", point.constData(), "tmpfs", 0, "size=64k") != 0)
            QSKIP("no right to mount a drive");
        ::umount(point.constData());
        Places p(nullptr);
        QVERIFY(!names(p.all()).contains("sexplorer-test"));
        QCOMPARE(::mount("none", point.constData(), "tmpfs", 0, "size=64k"), 0);
        QTRY_VERIFY(names(p.all()).contains("sexplorer-test"));
        QCOMPARE(::umount(point.constData()), 0);
        QTRY_VERIFY(!names(p.all()).contains("sexplorer-test"));
        QVERIFY(QDir().rmdir(point));
    }
    void networkDisk()
    {
        mounts({"/mnt/a nfs4", "/mnt/a/inner ext4", "/mnt/b\\040c cifs", "/mnt/late ext4"});
        Places p(nullptr, m_mounts);
        QVERIFY(p.isOnNetwork("/mnt/a"));
        QVERIFY(p.isOnNetwork("/mnt/a/x/y"));
        QVERIFY(!p.isOnNetwork("/mnt/a/inner/x"));
        QVERIFY(!p.isOnNetwork("/mnt/ab"));
        QVERIFY(p.isOnNetwork("/mnt/b c/x"));
        QVERIFY(!p.isOnNetwork("/mnt/late"));
        QVERIFY(!p.isOnNetwork("/"));
        // A link into a network disk.
        const QString link = m_home.path() + "/link";
        QVERIFY(QFile::link(m_disk, link));
        mounts({m_disk.toUtf8() + " nfs"});
        p.readMounts();
        QVERIFY(!p.isOnNetwork(link + "/x")); // not known yet
        QVERIFY(QDir(m_disk).mkpath("x"));
        p.learn(link + "/x");
        QTRY_VERIFY(p.isOnNetwork(link + "/x"));
    }
    void windowWithADeadDrive()
    {
        mounts({"/media/dead nfs4", "/mnt/a ext4"});
        SlowDisk::replace(RealMounts, m_mounts.toUtf8());
        SlowDisk::slow("/media/dead", SlowDisk::Never);
        SlowDisk::slow((m_home.path() + "/Music").toUtf8(), SlowDisk::Never);
        SlowDisk::forgetCalls();
        KdeFiles files;
        std::unique_ptr<MainWindow> w;
        ANSWERS("start", { w = std::make_unique<MainWindow>(&files, MainWindow::Theme::Dark); w->addView(Location::thisPc()); w->show(); },
                w->view()->url() == Location::thisPc());
        QTRY_VERIFY(w->navPane()->shownNames().contains("a"));
        QVERIFY(w->navPane()->shownNames().contains("Music"));
        QVERIFY(!w->navPane()->shownNames().contains("dead"));
        FolderView *v = w->view();
        ANSWERS("open a good folder", v->open(u(m_home.path() + "/Documents")), v->count() == 1);
        QVERIFY(files.canSearchText(u(m_home.path() + "/Documents")));
        ANSWERS("is it a network disk", files.canSearchText(u("/media/dead/x")), true);
        QVERIFY(!files.canSearchText(u("/media/dead/x")));
        const QByteArrayList calls = SlowDisk::mainCalls();
        QVERIFY2(calls.isEmpty(), calls.join(", ").constData());
    }
    // The window closes while a disk does not answer.
    void exit_data()
    {
        QTest::addColumn<QString>("folder");
        QTest::newRow("This PC") << QString();
        QTest::newRow("the folder above it") << m_home.path();
        QTest::newRow("the dead folder") << m_home.path() + "/Music";
    }
    void exit()
    {
        QFETCH(QString, folder);
        QProcess p;
        p.start(QCoreApplication::applicationFilePath(), {"--window", m_home.path() + "/Music", folder});
        QVERIFY(p.waitForStarted());
        QVERIFY(p.waitForReadyRead(15000)); // "closing"
        QElapsedTimer t;
        t.start();
        const bool ended = p.waitForFinished(8000);
        qInfo("exit: %lld ms", t.elapsed());
        if (!ended)
            p.kill();
        QVERIFY(ended);
        QCOMPARE(p.exitStatus(), QProcess::NormalExit);
        QCOMPARE(p.exitCode(), 0);
        QVERIFY(t.elapsed() < 1000 * Freeze::Factor);
    }
};

// The program of main.cpp, with a dead folder. It closes its window after a time.
static int window(int argc, char **argv)
{
    SlowDisk::slow(argv[2], SlowDisk::Never);
    QApplication app(argc, argv);
    KdeFiles files;
    auto *w = new MainWindow(&files, MainWindow::Theme::Dark);
    w->setAttribute(Qt::WA_DeleteOnClose);
    w->addView(argv[3][0] ? QUrl::fromLocalFile(QString::fromUtf8(argv[3])) : Location::thisPc());
    w->show();
    QTimer::singleShot(700, w, [w] {
        fputs("closing\n", stdout);
        fflush(stdout);
        w->close();
    });
    return app.exec();
}
int main(int argc, char **argv)
{
    if (argc > 3 && qstrcmp(argv[1], "--window") == 0)
        return window(argc, argv);
    QApplication app(argc, argv);
    TestPlaces t;
    return QTest::qExec(&t, argc, argv);
}
#include "test-places.moc"
