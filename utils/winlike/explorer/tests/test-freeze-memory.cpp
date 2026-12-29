// Which calls of the interface Files stop the window, when the disk is slow.
#include "addressbar.h"
#include "filelist.h"
#include "filetable.h"
#include "folderview.h"
#include "freeze.h"
#include "mainwindow.h"
#include "memoryfiles.h"
#include "navpane.h"
#include "statusbar.h"
#include <QMenu>
#include <QScrollBar>
#include <QSettings>
#include <QTemporaryDir>
#include <QThread>
#include <ctime>

static const QString Docs = QStringLiteral("C:\\Users\\Ann\\Documents");

class TestFreezeMemory : public QObject
{
    Q_OBJECT
    QTemporaryDir m_settings;
    static QUrl u(const QString &p) { return MemoryFiles::u(p); }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_settings.isValid());
        QSettings::setPath(QSettings::NativeFormat, QSettings::UserScope, m_settings.path());
    }
    void helperFindsAStop()
    {
        const auto now = [] { return true; };
        const int over = Freeze::limit() + 60;
        QVERIFY(Freeze::longest([] {}, now) < Freeze::limit());
        // In the call itself.
        QVERIFY(Freeze::longest([&] { QThread::msleep(over); }, now) >= over - 5);
        QVERIFY(!Freeze::check("sleep", [&] { QThread::msleep(over); }, now).isEmpty());
        // Later, in the event loop.
        bool did = false;
        const auto later = [&] { QTimer::singleShot(30, qApp, [&] { QThread::msleep(over); did = true; }); };
        QVERIFY(Freeze::longest(later, [&] { return did; }) >= over - 5);
        // Work, and not only a wait. A busy computer gives the test less time, so
        // this counts the time of the processor.
        const auto work = [&] {
            const auto used = [] { timespec t; clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return t.tv_sec * 1000 + t.tv_nsec / 1000000; };
            const auto end = used() + over;
            while (used() < end) {}
        };
        QVERIFY(Freeze::longest(work, now) >= Freeze::limit());
        // Much work in small parts is good.
        int parts = 0;
        QTimer many;
        QObject::connect(&many, &QTimer::timeout, &many, [&] { QThread::msleep(10); ++parts; });
        const qint64 ms = Freeze::longest([&] { many.start(0); }, [&] { return parts >= 40; });
        QVERIFY2(ms >= 0 && ms < Freeze::limit(), qPrintable(QString::number(ms)));
        QCOMPARE(Freeze::longest([] {}, [] { return false; }, 50), -1);
    }

    // One call is already over the limit.
    void slowDisk()
    {
        MemoryFiles m;
        for (int i = 0; i < 5; ++i)
            m.put(Docs + QString("\\note %1.txt").arg(i), "pin");
        m.slowDisk = Freeze::limit() + 60;
        const auto calls = [&] { QStringList c = std::exchange(m.diskCalls, {}); c.removeDuplicates(); c.sort(); return c.join(u' '); };
        std::unique_ptr<MainWindow> w;
        ANSWERS("start", { w = std::make_unique<MainWindow>(&m, MainWindow::Theme::Dark); w->addView(Location::thisPc()); w->show(); },
                w->view()->url() == Location::thisPc());
        QCOMPARE(calls(), QString());
        FolderView *v = w->view();
        QEXPECT_FAIL("", "The types come from the disk on the main thread.", Continue);
        ANSWERS("open a folder", v->open(u(Docs)), v->count() == 5);
        QCOMPARE(calls(), QString("describe"));
        ANSWERS("sort by name", v->list()->sortByColumn(FileTable::Name, Qt::DescendingOrder), true);
        ANSWERS("sort by date", v->list()->sortByColumn(FileTable::Modified, Qt::AscendingOrder), true);
        ANSWERS("select, and the status bar", v->selectAll(), v->selectedItems().size() == 5 && !w->statusText().isEmpty());
        QCOMPARE(calls(), QString());
        QMenu file, folder;
        ANSWERS("menu of the folder", w->fillMenu(&folder, false, false), true);
        QCOMPARE(calls(), QString());
        v->selectName("note 1.txt");
        QEXPECT_FAIL("", "The programs for a file come from the disk on the main thread.", Continue);
        ANSWERS("menu of a file", w->fillMenu(&file, true, false), true);
        QCOMPARE(calls(), QString("openWithEntries"));
        NavPane *n = w->navPane();
        const int pc = int(n->shownNames().indexOf("This PC"));
        ANSWERS("click in the navigation pane", QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(pc).center()), v->url() == Location::thisPc());
        QCOMPARE(calls(), QString());
    }

    // The drives that answer late come into an open window.
    void latePlaces()
    {
        MemoryFiles m;
        const QList<Crumb> all = m.places();
        const QList<Crumb> few{all[0], all[1], all[3]}; // no C:
        m.setPlaces(few);
        m.put(Docs + "\\Sub\\a.txt");
        m.put("D:\\x\\b.txt");
        MainWindow w(&m, MainWindow::Theme::Dark);
        w.addView(u("D:\\"));
        w.resize(900, 260); // the pane must scroll
        w.show();
        NavPane *n = w.navPane();
        n->setPinned({});
        QTRY_COMPARE(w.view()->count(), 1);
        const auto row = [&](const char *name) { return int(n->shownNames().lastIndexOf(QString::fromLatin1(name))); };
        const auto y = [&](const char *name) { return n->rowRect(row(name)).y(); };
        QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->arrowRect(row("Documents")).center());
        QTRY_VERIFY(row("Sub") > 0); // an open row
        QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(row("Data (D:)")).center());
        QCOMPARE(n->currentRow(), row("Data (D:)"));
        struct Look : QObject { // the name of each row that was current at a paint
            NavPane *n;
            QStringList names;
            bool eventFilter(QObject *, QEvent *e) override
            {
                if (e->type() == QEvent::Paint)
                    names.append(n->shownNames().value(n->currentRow()));
                return false;
            }
        } look;
        look.n = n;
        n->viewport()->installEventFilter(&look);

        m.setPlaces(all);
        QCOMPARE(n->shownNames().mid(row("This PC")), QStringList({"This PC", "Desktop", "Documents", "Sub", "Local Disk (C:)", "Data (D:)", "Network", "Recycle Bin"}));
        QCOMPARE(n->currentRow(), row("Data (D:)"));
        QTest::qWait(50);
        look.names.removeDuplicates();
        QCOMPARE(look.names, QStringList("Data (D:)"));

        // A drive above the first row that the user sees comes and goes.
        w.resize(900, w.height() - n->viewport()->height() + 3 * n->rowRect(0).height());
        n->verticalScrollBar()->setValue(n->verticalScrollBar()->maximum());
        QVERIFY(n->verticalScrollBar()->value() > 0);
        QVERIFY(y("This PC") < 0);
        const int before = y("Local Disk (C:)");
        m.setPlaces({{"New", u("C:\\New")}, all[0], all[1], all[2], all[3]});
        QCOMPARE(y("Local Disk (C:)"), before);
        m.setPlaces(all);
        QCOMPARE(y("Local Disk (C:)"), before);

        // The current drive goes. Its row goes too, and the folder stays open.
        m.setPlaces({all[0], all[1], all[2]});
        QCOMPARE(row("Data (D:)"), -1);
        QCOMPARE(w.view()->url(), u("D:\\"));
        QTest::qWait(20);
    }
    void latePlacesInThePage()
    {
        MemoryFiles m;
        const QList<Crumb> all = m.places();
        m.setPlaces({all[0], all[3]});
        m.put("D:\\x\\b.txt");
        MainWindow w(&m, MainWindow::Theme::Dark);
        w.addView(Location::thisPc());
        w.show();
        FolderView *v = w.view();
        QCOMPARE(v->count(), 2);
        FileList *list = v->list();
        QCOMPARE(v->focusProxy(), list);
        list->setCurrentIndex(list->model()->index(0, 0)); // Data (D:) is after Desktop, in its own section
        list->setCurrentIndex(list->model()->index(1, 0));
        QCOMPARE(v->selectedItems().first().name, QString("Data (D:)"));
        const QString status = w.statusText();
        QVERIFY(status.contains('2'));
        m.setPlaces(all);
        QCOMPARE(v->count(), 4);
        QCOMPARE(v->selectedItems().size(), 1);
        QCOMPARE(v->selectedItems().first().name, QString("Data (D:)"));
        QCOMPARE(list->currentIndex().row(), 2);
        QVERIFY(w.statusText().contains('4'));
        // A place that the user did not select stays so.
        list->clearSelection();
        m.setPlaces({all[0], all[3]});
        QCOMPARE(list->currentIndex().row(), 1);
        QVERIFY(v->selectedItems().isEmpty());
        // The address of an open folder uses the new place.
        v->open(u("D:\\x"));
        QTRY_COMPARE(v->url(), u("D:\\x"));
        m.setPlaces({{"Desktop", all[0].url}, {"Films (D:)", all[3].url}});
        QCOMPARE(w.findChild<AddressBar *>()->crumbs().at(1).name, QString("Films (D:)"));
    }
};
QTEST_MAIN(TestFreezeMemory)
#include "test-freeze-memory.moc"
