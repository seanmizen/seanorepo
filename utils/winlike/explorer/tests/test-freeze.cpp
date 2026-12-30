// Which actions stop the window, with the real files of KDE. First on a normal
// disk with a large folder, then on a slow one.
#include "filelist.h"
#include "filetable.h"
#include "folderview.h"
#include "freeze.h"
#include "kdefiles.h"
#include "mainwindow.h"
#include "navpane.h"
#include "slowdisk.h"
#include <QImage>
#include <QDir>
#include <QMenu>
#include <QMimeDatabase>
#include <QTemporaryDir>

class TestFreeze : public QObject
{
    Q_OBJECT
    static constexpr int Many = 10000;
    QTemporaryDir m_home;
    QString m_big, m_slow;
    static QUrl u(const QString &p) { return QUrl::fromLocalFile(p); }
    // Also waits for the work that the action left for later.
    static void logCalls()
    {
        for (qsizetype n = -1; n != SlowDisk::mainCalls().size();) {
            n = SlowDisk::mainCalls().size();
            QTest::qWait(300);
        }
        for (const QByteArray &c : SlowDisk::mainCalls())
            qInfo("  %s", c.constData());
        SlowDisk::forgetCalls();
    }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_home.isValid());
        qputenv("HOME", m_home.path().toUtf8());
        for (const char *v : {"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"})
            qputenv(v, (m_home.path() + QStringLiteral("/.") + QString::fromLatin1(v)).toUtf8());
        m_big = m_home.path() + "/big";
        m_slow = m_home.path() + "/Documents";
        for (const QString &d : {m_big, m_slow, m_slow + "/Sub", m_home.path() + "/Desktop"})
            QVERIFY(QDir().mkpath(d));
        static const char *const ends[] = {"txt", "pdf", "csv", "png", "zip"};
        for (int i = 0; i < Many; ++i)
            QVERIFY(QFile(m_big + QStringLiteral("/note %1.%2").arg(i * 7919 % Many).arg(QLatin1String(ends[i % 5]))).open(QIODevice::WriteOnly));
        for (int i = 0; i < 5; ++i) {
            QFile f(m_slow + QStringLiteral("/note %1.txt").arg(i));
            QVERIFY(f.open(QIODevice::WriteOnly));
            f.write("pin\n");
        }
    }
    void cleanup() { SlowDisk::fast(); }

    void largeFolder()
    {
        KdeFiles files;
        std::unique_ptr<MainWindow> w;
        ANSWERS("start", { w = std::make_unique<MainWindow>(&files, MainWindow::Theme::Dark); w->addView(Location::thisPc()); w->show(); },
                w->view()->url() == Location::thisPc());
        FolderView *v = w->view();
        ANSWERS("open a folder with 10,000 files", v->open(u(m_big)), v->count() == Many);
        ANSWERS("sort by date", v->list()->sortByColumn(FileTable::Modified, Qt::AscendingOrder), true);
        ANSWERS("sort by name", v->list()->sortByColumn(FileTable::Name, Qt::DescendingOrder), true);
        ANSWERS("sort by type", v->list()->sortByColumn(FileTable::Type, Qt::AscendingOrder), true);
        v->list()->sortByColumn(FileTable::Name, Qt::AscendingOrder);
        ANSWERS("select all, and the status bar", v->selectAll(), v->selectedItems().size() == Many && !w->statusText().isEmpty());
        v->selectNone();
        v->selectName("note 1.zip");
        QMenu file, folder;
        ANSWERS("menu of the folder", w->fillMenu(&folder, false, false), true);
        ANSWERS("menu of a file", w->fillMenu(&file, true, false), true);
        ANSWERS("search in names and text", v->setSearch("note 1"), v->isSearch() && !v->isSearching() && v->count() > 1000);
        NavPane *n = w->navPane();
        const int row = int(n->shownNames().lastIndexOf("Desktop"));
        ANSWERS("click in the navigation pane", QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(row).center()),
                v->url() == u(m_home.path() + "/Desktop"));
    }

    // Each call for the folder waits longer than the limit. The log has the calls
    // of the main thread. KDE makes some of them itself.
    void slowDisk()
    {
        KdeFiles files;
        SlowDisk::slow(m_slow.toUtf8(), Freeze::limit() + 60);
        std::unique_ptr<MainWindow> w;
        ANSWERS("start", { w = std::make_unique<MainWindow>(&files, MainWindow::Theme::Dark); w->addView(Location::thisPc()); w->show(); },
                w->view()->url() == Location::thisPc());
        QVERIFY(SlowDisk::mainCalls().isEmpty());
        FolderView *v = w->view();
        QEXPECT_FAIL("", "The watch of KDE uses the disk on the main thread.", Continue);
        ANSWERS("open a folder", v->open(u(m_slow)), v->count() == 6);
        logCalls();
        ANSWERS("sort by date", v->list()->sortByColumn(FileTable::Modified, Qt::AscendingOrder), true);
        ANSWERS("select, and the status bar", v->selectAll(), v->selectedItems().size() == 6);
        v->selectName("note 1.txt");
        QMenu file, folder;
        ANSWERS("menu of the folder", w->fillMenu(&folder, false, false), true);
        QVERIFY(SlowDisk::mainCalls().isEmpty());
        QEXPECT_FAIL("", "KDE looks at the folder for its menu entries.", Continue);
        ANSWERS("menu of a file", w->fillMenu(&file, true, false), true);
        logCalls();
        QEXPECT_FAIL("", "The search looks up its folder and each result on the main thread.", Continue);
        ANSWERS("search", v->setSearch("pin"), v->isSearch() && !v->isSearching());
        logCalls();
    }
    // The pictures of the files, from a disk that is slow.
    void slowThumbnails()
    {
        const QString dir = m_home.path() + "/Pictures";
        QVERIFY(QDir().mkpath(dir));
        QImage picture(300, 200, QImage::Format_RGB32);
        picture.fill(Qt::green);
        for (int i = 0; i < 4; ++i)
            QVERIFY(picture.save(dir + QStringLiteral("/p%1.png").arg(i)));
        KdeFiles files;
        MainWindow w(&files, MainWindow::Theme::Dark);
        w.addView(u(dir));
        w.show();
        FolderView *v = w.view();
        QTRY_COMPARE(v->count(), 4);
        QTest::qWait(500);
        SlowDisk::slow(dir.toUtf8(), Freeze::limit() + 60);
        SlowDisk::forgetCalls();
        ANSWERS("large icons with thumbnails", w.commands()->run(QStringLiteral("viewLargeIcons")), v->list()->hasThumbnail(u(dir + "/p3.png")));
        logCalls();
    }
    // The names do not tell these types. A plain icon shows at once, and the correct one
    // comes later.
    void slowTypes()
    {
        // A small theme, because the pictures of Breeze need a plugin that a computer can lack.
        const QString icons = m_home.path() + "/icons", sizes = icons + "/test/16";
        QVERIFY(QDir().mkpath(sizes));
        QImage dot(16, 16, QImage::Format_RGB32);
        dot.fill(Qt::red);
        for (const char *n : {"user-trash", "text-x-generic", "image-png"})
            QVERIFY(dot.save(sizes + QStringLiteral("/%1.png").arg(QLatin1String(n))));
        QFile theme(icons + "/test/index.theme");
        QVERIFY(theme.open(QIODevice::WriteOnly) && theme.write("[Icon Theme]\nName=test\nDirectories=16\n[16]\nSize=16\n") > 0);
        theme.close();
        QIcon::setThemeSearchPaths({icons});
        QIcon::setThemeName(QStringLiteral("test"));
        const QString dir = m_home.path() + "/types", place = dir + "/place.desktop";
        QVERIFY(QDir().mkpath(dir));
        QImage picture(8, 8, QImage::Format_RGB32);
        picture.fill(Qt::green);
        QVERIFY(picture.save(dir + "/picture", "PNG"));
        QVERIFY(QFile::link(dir + "/picture", dir + "/link"));
        for (const auto &[path, text] : {std::pair{place, "[Desktop Entry]\nType=Link\nName=x\nURL=winlike:/this-pc\nIcon=user-trash\n"}, std::pair{dir + "/note.txt", "x"}}) {
            QFile f(path);
            QVERIFY(f.open(QIODevice::WriteOnly) && f.write(text) > 0);
        }
        KdeFiles files;
        QWidget owner;
        QList<FileInfo> all;
        bool listed = false;
        Task *t = files.list(u(dir), false, &owner);
        connect(t, &Task::found, this, [&](const QList<FileInfo> &f) { all += f; });
        connect(t, &Task::done, this, [&] { listed = true; });
        QTRY_VERIFY(listed);
        QCOMPARE(all.size(), 4);
        SlowDisk::slow(dir.toUtf8(), 60); // KDE asks many times for each file. The list of calls tells who waited
        SlowDisk::forgetCalls();
        FileTable table(&files, false, nullptr);
        table.set(all);
        const auto row = [&](const char *name) {
            for (int r = 0; r < table.rowCount(); ++r)
                if (table.at(r).name == QLatin1String(name))
                    return r;
            return -1;
        };
        const auto type = [&](const char *name) { return table.index(row(name), FileTable::Type).data().toString(); };
        const auto icon = [&](const char *name) { return table.index(row(name), FileTable::Name).data(Qt::DecorationRole).value<QIcon>().name(); };
        const QString png = QMimeDatabase().mimeTypeForName("image/png").comment(), text = QMimeDatabase().mimeTypeForName("text/plain").comment();
        ANSWERS("types of a slow disk", {
            for (const char *n : {"picture", "link", "place.desktop", "note.txt"}) {
                type(n);
                icon(n);
            }
            QCOMPARE(type("note.txt"), text);
            QCOMPARE(type("picture"), QString());
            QCOMPARE(icon("picture"), QString("text-x-generic"));
        }, type("picture") == png && type("link") == png && icon("picture") == QLatin1String("image-png") && table.at(row("place.desktop")).icon.name() == QLatin1String("user-trash"));
        QVERIFY(type("place.desktop") != text);
        QCOMPARE(SlowDisk::mainCalls(), QByteArrayList());
        ANSWERS("sort by the place of a link", table.sort(FileTable::LinkTarget, Qt::AscendingOrder), true);
        // Open the link to a place, and a file that no program can open.
        QUrl found;
        bool ended = false;
        FileInfo link = table.at(row("place.desktop"));
        ANSWERS("open a link", {
            Task *o = files.open(link, &owner);
            connect(o, &Task::found, this, [&](const QList<FileInfo> &f) { found = f.first().url; });
            connect(o, &Task::done, this, [&] { ended = true; });
        }, ended);
        QCOMPARE(found, Location::thisPc());
        QCOMPARE(SlowDisk::mainCalls(), QByteArrayList());
        // A stop is immediate, also on a disk that never answers.
        SlowDisk::slow(dir.toUtf8(), SlowDisk::Never);
        int late = 0;
        for (Task *o : {files.open(link, &owner), files.readDetails(all, &owner)}) {
            connect(o, &Task::found, this, [&] { ++late; });
            connect(o, &Task::done, this, [&] { ++late; });
            QTest::qWait(50);
            QElapsedTimer time;
            time.start();
            o->cancel();
            QVERIFY(time.elapsed() < Freeze::limit() / 2);
        }
        SlowDisk::fast();
        QTest::qWait(200);
        QCOMPARE(late, 0);
    }
};
QTEST_MAIN(TestFreeze)
#include "test-freeze.moc"
