#include "binlink.h"
#include <KConfig>
#include <KConfigGroup>
#include <Plasma/ContainmentActions>
#include <Plasma/PluginLoader>
#include <QAction>
#include <QDir>
#include <QElapsedTimer>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>
#include <sys/stat.h>

class TestTaskbar : public QObject
{
    Q_OBJECT
    QTemporaryDir m_home;
    QString m_desktop;
    QString path(const char *name) const { return m_desktop + QLatin1Char('/') + QLatin1String(name); }
    bool write(const char *name, const QByteArray &text)
    {
        QFile f(path(name));
        return f.open(QIODevice::WriteOnly) && f.write(text) == text.size();
    }
    QStringList files() const { return QDir(m_desktop).entryList(QDir::AllEntries | QDir::System | QDir::Hidden | QDir::NoDotAndDotDot); }
    // The entry of sean's explorer and the one of the program for the processes.
    void installPrograms()
    {
        const QString dir = m_home.path() + "/share/applications";
        QDir().mkpath(dir);
        for (const auto &[name, text] : {std::pair<const char *, QByteArray>{"sexplorer", "Name=sean's explorer\nMimeType=x-scheme-handler/winlike;\n"},
                 {"org.kde.plasma-systemmonitor", "Name=System Monitor\nIcon=utilities-system-monitor\n"}}) {
            QFile f(dir + '/' + name + ".desktop");
            QVERIFY(f.open(QIODevice::WriteOnly) && f.write("[Desktop Entry]\nType=Application\nExec=true\n" + text) > 0);
        }
    }

private Q_SLOTS:
    void initTestCase()
    {
        // Before the first use of KDE. Nothing here touches the real desktop.
        qputenv("HOME", m_home.path().toLocal8Bit());
        qputenv("XDG_DATA_HOME", (m_home.path() + "/share").toLocal8Bit());
        qputenv("XDG_CONFIG_HOME", (m_home.path() + "/config").toLocal8Bit());
        qputenv("XDG_CACHE_HOME", (m_home.path() + "/cache").toLocal8Bit());
        QVERIFY(QDir().mkpath(m_home.path() + "/config/menus"));
        QFile menu(m_home.path() + "/config/menus/applications.menu"); // KDE finds no program without one
        QVERIFY(menu.open(QIODevice::WriteOnly) && menu.write("<Menu><Name>All</Name><DefaultAppDirs/><Include><All/></Include></Menu>") > 0);
        menu.close();
        installPrograms();
        m_desktop = QStandardPaths::writableLocation(QStandardPaths::DesktopLocation);
        QVERIFY(m_desktop.startsWith(m_home.path()));
    }
    void link()
    {
        QVERIFY(BinLink::find(m_desktop).isEmpty()); // there is no folder yet
        QVERIFY(BinLink::remove(m_desktop));
        QVERIFY(BinLink::make(m_desktop));
        QCOMPARE(files(), QStringList("Recycle Bin - Shortcut.desktop"));
        QFile made(path("Recycle Bin - Shortcut.desktop"));
        QVERIFY(made.open(QIODevice::ReadOnly));
        const QByteArray text = made.readAll();
        QCOMPARE(text, QByteArray("[Desktop Entry]\nType=Link\nName=Recycle Bin\nURL=winlike:/recycle-bin\nIcon=user-trash\n"));
        QVERIFY(BinLink::make(m_desktop)); // no second one
        QCOMPARE(files().size(), 1);
        QVERIFY(QFile::rename(made.fileName(), path("my bin.desktop"))); // by the user
        QCOMPARE(BinLink::find(m_desktop), QStringList(path("my bin.desktop")));
        QVERIFY(BinLink::remove(m_desktop));
        QVERIFY(files().isEmpty());

        // Files of the user, which must stay.
        QVERIFY(write("Recycle Bin - Shortcut.desktop", "[Desktop Entry]\nType=Link\nURL=winlike:/this-pc\n"));
        QVERIFY(write("app.desktop", "[Desktop Entry]\nType=Application\nURL=winlike:/recycle-bin\n"));
        QVERIFY(write("note.txt", text));
        QVERIFY(write("large.desktop", text + QByteArray(5000, '#')));
        QVERIFY(QFile::link(path("note.txt"), path("sym.desktop")));
        QCOMPARE(::mkfifo(path("pipe.desktop").toLocal8Bit().constData(), 0600), 0);
        const QStringList before = files();
        QElapsedTimer t;
        t.start();
        QVERIFY(BinLink::find(m_desktop).isEmpty());
        QVERIFY(t.elapsed() < 1000); // the pipe does not stop us
        QVERIFY(BinLink::make(m_desktop));
        QVERIFY(QFile::exists(path("Recycle Bin - Shortcut (2).desktop")));
        QVERIFY(BinLink::remove(m_desktop));
        QCOMPARE(files(), before);
    }
    void noRight()
    {
        if (::geteuid() == 0)
            QSKIP("root can write in each folder");
        QVERIFY(QFile::setPermissions(m_desktop, QFileDevice::ReadOwner | QFileDevice::ExeOwner));
        const bool made = BinLink::make(m_desktop);
        QVERIFY(QFile::setPermissions(m_desktop, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner));
        QVERIFY(!made);
    }
    void menu()
    {
        std::unique_ptr<Plasma::ContainmentActions> m(Plasma::PluginLoader::self()->loadContainmentActions(nullptr, "winlike.taskbarmenu"));
        QVERIFY(m);
        KConfig config(QString(), KConfig::SimpleConfig);
        KConfigGroup group(&config, "x");
        group.writeEntry("first", "Mine");
        m->restore(group); // the settings of the menu of KDE
        KConfigGroup saved(&config, "y");
        m->save(saved);
        QCOMPARE(saved.readEntry("first"), QString("Mine"));
        auto texts = [&] {
            QStringList out;
            for (QAction *a : m->contextualActions())
                out.append(a->isSeparator() ? QString("-") : a->text());
            return out;
        };
        QCOMPARE(texts(), QStringList({"Mine", "Show Panel Configuration", "-", "System Monitor", "Show Desktop", "Recycle Bin on Desktop"}));
        // The tick, with a click as a person does it.
        auto bin = [&] { return m->contextualActions().last(); };
        QVERIFY(!bin()->isChecked());
        bin()->trigger();
        QCOMPARE(BinLink::find(m_desktop).size(), 1);
        QVERIFY(bin()->isChecked());
        QVERIFY(QFile::remove(BinLink::find(m_desktop).first())); // by the user
        QVERIFY(!bin()->isChecked());
        bin()->trigger();
        bin()->trigger();
        QVERIFY(BinLink::find(m_desktop).isEmpty());
    }
};
QTEST_MAIN(TestTaskbar)
#include "test-taskbar.moc"
