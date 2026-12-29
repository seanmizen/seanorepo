// Which calls of the interface Files stop the window, when the disk is slow.
#include "filelist.h"
#include "filetable.h"
#include "folderview.h"
#include "freeze.h"
#include "mainwindow.h"
#include "memoryfiles.h"
#include "navpane.h"
#include "statusbar.h"
#include <QMenu>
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
        const int over = Freeze::Limit + 60;
        QVERIFY(Freeze::longest([] {}, now) < Freeze::Limit);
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
        QVERIFY(Freeze::longest(work, now) >= Freeze::Limit);
        // Much work in small parts is good.
        int parts = 0;
        QTimer many;
        QObject::connect(&many, &QTimer::timeout, &many, [&] { QThread::msleep(10); ++parts; });
        const qint64 ms = Freeze::longest([&] { many.start(0); }, [&] { return parts >= 40; });
        QVERIFY2(ms >= 0 && ms < Freeze::Limit, qPrintable(QString::number(ms)));
        QCOMPARE(Freeze::longest([] {}, [] { return false; }, 50), -1);
    }

    // One call is already over the limit.
    void slowDisk()
    {
        MemoryFiles m;
        for (int i = 0; i < 5; ++i)
            m.put(Docs + QString("\\note %1.txt").arg(i), "pin");
        m.slowDisk = Freeze::Limit + 60;
        const auto calls = [&] { QStringList c = std::exchange(m.diskCalls, {}); c.removeDuplicates(); c.sort(); return c.join(u' '); };
        std::unique_ptr<MainWindow> w;
        QEXPECT_FAIL("", "The places come from the disk on the main thread.", Continue);
        ANSWERS("start", { w = std::make_unique<MainWindow>(&m, MainWindow::Theme::Dark); w->addView(Location::thisPc()); w->show(); },
                w->view()->url() == Location::thisPc());
        QCOMPARE(calls(), QString("places"));
        FolderView *v = w->view();
        QEXPECT_FAIL("", "The places and the types come from the disk on the main thread.", Continue);
        ANSWERS("open a folder", v->open(u(Docs)), v->count() == 5);
        QCOMPARE(calls(), QString("describe places"));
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
        QEXPECT_FAIL("", "The places come from the disk on the main thread.", Continue);
        ANSWERS("click in the navigation pane", QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(pc).center()), v->url() == Location::thisPc());
        QCOMPARE(calls(), QString("places"));
    }
};
QTEST_MAIN(TestFreezeMemory)
#include "test-freeze-memory.moc"
