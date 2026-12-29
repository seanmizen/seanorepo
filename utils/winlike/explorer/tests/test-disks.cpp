// The disks of This PC, on a computer that Solid reads from a file: a disk of the
// system, one that is not mounted, a USB stick, a hidden part and an empty
// optical drive.
#include "disks.h"
#include "filelist.h"
#include "folderview.h"
#include "kdefiles.h"
#include "mainwindow.h"
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>

class TestDisks : public QObject
{
    Q_OBJECT
    QTemporaryDir m_home;
    static QString udi(const char *name) { return QStringLiteral("/org/kde/solid/fakehw/") + QLatin1String(name); }
    static const Disks::Disk *find(const QList<Disks::Disk> &all, const char *name)
    {
        const auto it = std::find_if(all.begin(), all.end(), [&](const Disks::Disk &d) { return d.id == udi(name); });
        return it == all.end() ? nullptr : &*it;
    }
    static FileInfo item(const Files &files, const QString &name)
    {
        for (const FileInfo &f : files.computer())
            if (f.name == name)
                return f;
        return {};
    }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_home.isValid());
        qputenv("HOME", m_home.path().toUtf8());
        for (const char *v : {"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"})
            qputenv(v, (m_home.path() + QStringLiteral("/.") + QString::fromLatin1(v)).toUtf8());
        QVERIFY(QDir(m_home.path()).mkpath("films/Old"));
        auto device = [](const char *id, const char *parent, const QList<std::pair<const char *, QString>> &more) {
            QString s = QStringLiteral("<device udi=\"%1\">").arg(udi(id));
            if (*parent)
                s += QStringLiteral("<property key=\"parent\">%1</property>").arg(udi(parent));
            for (const auto &[key, value] : more)
                s += QStringLiteral("<property key=\"%1\">%2</property>").arg(QLatin1String(key), value);
            return s + QStringLiteral("</device>\n");
        };
        auto drive = [&](const char *id, bool loose) {
            const QString yes = loose ? "true" : "false";
            return device(id, "", {{"interfaces", "StorageDrive,Block"}, {"name", id}, {"bus", loose ? "usb" : "sata"}, {"driveType", "disk"}, {"isRemovable", yes}, {"isHotpluggable", yes}});
        };
        auto volume = [&](const char *id, const char *parent, const char *label, const QString &path, bool open, bool hidden = false) {
            return device(id, parent, {{"interfaces", "StorageAccess,StorageVolume,Block"}, {"name", *label ? label : id}, {"label", label}, {"usage", "filesystem"}, {"fsType", "ext4"},
                                       {"size", "1000000000000"}, {"isIgnored", hidden ? "true" : "false"}, {"isMounted", open ? "true" : "false"}, {"mountPoint", path}});
        };
        QFile f(m_home.path() + "/computer.xml");
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write((QStringLiteral("<?xml version=\"1.0\"?>\n<machine>\n") + drive("inside", false) + volume("system", "inside", "", "/", true) + volume("films", "inside", "Films", m_home.path() + "/films", false)
                 + volume("boot", "inside", "EFI", "/boot/efi", true, true) + drive("stick", true) + volume("stick1", "stick", "Holiday", "/media/stick", true)
                 + device("dvd", "", {{"interfaces", "OpticalDrive,StorageDrive,Block"}, {"name", "dvd"}, {"driveType", "cdrom"}, {"isRemovable", "true"}, {"isHotpluggable", "false"}}) + QStringLiteral("</machine>\n"))
                    .toUtf8());
        qputenv("SOLID_FAKEHW", f.fileName().toUtf8());
    }
    void whatTheUserSees()
    {
        Disks d(nullptr);
        QSignalSpy changed(&d, &Disks::changed);
        QVERIFY(d.all().isEmpty()); // it does not wait
        QTRY_COMPARE(changed.count(), 1);
        const QList<Disks::Disk> all = d.all();
        QVERIFY(!find(all, "boot"));
        QVERIFY(find(all, "films") && find(all, "system") && find(all, "stick1") && find(all, "dvd"));
        QCOMPARE(all.size(), 4);
        QCOMPARE(find(all, "films")->name, QString("Films"));
        QCOMPARE(find(all, "films")->path, QString());
        QVERIFY(!find(all, "films")->ejects);
        QCOMPARE(find(all, "system")->path, QString("/"));
        QVERIFY(find(all, "stick1")->ejects);
        QCOMPARE(find(all, "stick1")->type, QString("USB Drive"));
        QCOMPARE(find(all, "dvd")->type, QString("CD Drive"));
    }
    // What Solid says about real disks. The made-up computer cannot say it.
    void whichDisksHide()
    {
        QVERIFY(!Disks::isHidden({}, false, true)); // not mounted
        QVERIFY(!Disks::isHidden("/", false, true));
        QVERIFY(!Disks::isHidden("/media/ann/Films", false, false));
        QVERIFY(Disks::isHidden("/boot/efi", false, true));
        QVERIFY(Disks::isHidden({}, true, true)); // swap
    }
    void mountAndEject()
    {
        Disks d(nullptr);
        d.all();
        QTRY_COMPARE(d.all().size(), 4);
        QSignalSpy answers(&d, &Disks::answered);
        const int first = d.mount(udi("films"));
        QTRY_COMPARE(answers.count(), 1);
        QCOMPARE(answers[0][0].toInt(), first);
        QCOMPARE(answers[0][1].value<Disks::Answer>(), Disks::Answer::Good);
        QCOMPARE(answers[0][2].toString(), m_home.path() + "/films");
        QTRY_COMPARE(find(d.all(), "films")->path, m_home.path() + "/films");
        d.mount(udi("films")); // it is mounted already
        QTRY_COMPARE(answers.count(), 2);
        QCOMPARE(answers[1][1].value<Disks::Answer>(), Disks::Answer::Good);
        d.mount(udi("dvd")); // no disc
        QTRY_COMPARE(answers.count(), 3);
        QCOMPARE(answers[2][1].value<Disks::Answer>(), Disks::Answer::Failed);
        QVERIFY(answers[2][3].toString().contains("no disc"));
        d.eject(udi("stick1"));
        QTRY_COMPARE(answers.count(), 4);
        QCOMPARE(answers[3][1].value<Disks::Answer>(), Disks::Answer::Good);
        QTRY_COMPARE(find(d.all(), "stick1")->path, QString());
        d.mount("/none"); // it went
        QTRY_COMPARE(answers.count(), 5);
        QCOMPARE(answers[4][1].value<Disks::Answer>(), Disks::Answer::Failed);
    }
    void theEndWaitsForNothing()
    {
        for (int i = 0; i < 20; ++i) {
            QElapsedTimer t;
            t.start();
            {
                Disks d(nullptr);
                d.all();
                if (i % 2)
                    QTest::qWait(5);
                d.mount(udi("films"));
            }
            QVERIFY2(t.elapsed() < 500, qPrintable(QString::number(t.elapsed())));
        }
        QTest::qWait(50); // no late answer finds a dead object
    }
    void openMountsTheDisk()
    {
        KdeFiles files;
        MainWindow w(&files, MainWindow::Theme::Dark);
        w.addView(Location::thisPc());
        w.show();
        FolderView *v = w.view();
        QTRY_VERIFY(!item(files, "Films").isNull());
        const FileInfo films = item(files, "Films");
        QVERIFY(films.place && films.target.isEmpty());
        QCOMPARE(films.note, QString("Not mounted"));
        QCOMPARE(item(files, "DVD Drive").note, QString("No disc"));
        QVERIFY(item(files, "File system").note.isEmpty());
        QVERIFY(item(files, "File system").target == QUrl::fromLocalFile("/"));
        for (const Crumb &c : files.places()) // the address bar shows only what opens now
            QVERIFY(c.name != "Films");
        FileList *l = v->list();
        auto choose = [&](const QString &name) {
            for (int r = 0; r < l->model()->rowCount(); ++r)
                if (l->model()->index(r, 0).data().toString() == name)
                    l->setCurrentIndex(l->model()->index(r, 0));
        };
        QTRY_VERIFY((choose("Films"), v->selectedItems().size() == 1 && v->selectedItems().first().name == "Films"));
        for (const char *id : {"cut", "copy", "delete", "rename", "properties", "pin", "openInNewWindow", "eject"})
            QVERIFY2(!w.commands()->isEnabled(id), id);
        QVERIFY(w.commands()->isEnabled("open"));
        v->openSelected();
        QTRY_COMPARE(v->url(), QUrl::fromLocalFile(m_home.path() + "/films"));
        QTRY_COMPARE(v->count(), 1);
        // A drive without a disc says so, and the window stays.
        v->open(Location::thisPc());
        QSignalSpy failed(v, &FolderView::failed);
        QTRY_VERIFY((choose("DVD Drive"), v->selectedItems().size() == 1));
        QVERIFY(w.commands()->isEnabled("eject"));
        v->openSelected();
        QTRY_COMPARE(failed.count(), 1);
        QCOMPARE(v->url(), Location::thisPc());
        for (QWidget *m : QApplication::topLevelWidgets())
            if (m != &w)
                m->close();
    }
};
QTEST_MAIN(TestDisks)
#include "test-disks.moc"
