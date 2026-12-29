// The search: names and text, on real files.
#include "addressbar.h"
#include "addressrow.h"
#include "filetable.h"
#include "kdefiles.h"
#include "filelist.h"
#include "folderview.h"
#include "mainwindow.h"
#include "results.h"
#include "search.h"
#include <QApplication>
#include <QClipboard>
#include <QDir>
#include <QElapsedTimer>
#include <QLineEdit>
#include <QMenu>
#include <QMimeData>
#include <QSignalSpy>
#include <QSplitter>
#include <QTemporaryDir>
#include <QTest>

static const QString Odd = QStringLiteral("- new\nline needle.txt");

class TestSearch : public QObject
{
    Q_OBJECT
    KdeFiles m_files;
    QTemporaryDir m_home;
    QString m_dir;
    static QUrl u(const QString &p) { return QUrl::fromLocalFile(p); }
    static void write(const QString &p, const QByteArray &text)
    {
        QVERIFY(QDir().mkpath(QFileInfo(p).path()));
        QFile f(p);
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write(text);
    }
    std::unique_ptr<MainWindow> open()
    {
        auto w = std::make_unique<MainWindow>(&m_files, MainWindow::Theme::Dark);
        w->addView(u(m_dir));
        w->show();
        if (!QTest::qWaitFor([&] { return w->view()->count() > 0; }))
            qFatal("The folder did not open.");
        return w;
    }
    static QStringList names(FolderView *v)
    {
        QStringList out;
        for (int r = 0; r < v->list()->model()->rowCount(); ++r)
            out << v->list()->model()->index(r, 0).data(FileTable::FileRole).value<FileInfo>().name;
        return out;
    }
    static QStringList lines(FolderView *v)
    {
        QStringList out;
        const auto *m = v->textPane()->results();
        auto walk = [&](auto &self, const QModelIndex &p) -> void {
            for (int r = 0; r < m->rowCount(p); ++r) {
                const QModelIndex i = m->index(r, 0, p);
                const int n = i.data(TextResults::LineRole).toInt();
                if (i.data(TextResults::KindRole).toInt() != TextResults::Folder)
                    out << (n ? QStringLiteral("%1:%2").arg(n).arg(i.data().toString()) : i.data().toString());
                self(self, i);
            }
        };
        walk(walk, {});
        return out;
    }
    static void type(MainWindow *w, const QString &t)
    {
        w->addressRow()->search()->setFocus();
        w->addressRow()->search()->selectAll();
        QTest::keyClicks(w->addressRow()->search(), t);
    }
    static bool done(FolderView *v) { return v->isSearch() && !v->isSearching(); }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_home.isValid());
        qputenv("HOME", m_home.path().toUtf8());
        for (const char *v : {"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"})
            qputenv(v, (m_home.path() + QStringLiteral("/.") + QString::fromLatin1(v)).toUtf8());
        QVERIFY2(m_files.canSearchText(u("/")), "These tests need ripgrep.");
    }
    void init()
    {
        static int n = 0;
        m_dir = m_home.path() + QStringLiteral("/t%1").arg(++n);
        write(m_dir + "/needle.txt", "one\n   a Needle here\n");
        write(m_dir + "/Sub/Deep/my needle 2.txt", "nothing\n");
        write(m_dir + "/Sub/other.txt", "x\ny needle and needle\n");
        write(m_dir + "/" + Odd, "odd needle\n");
        write(m_dir + "/.hidden needle", "needle\n");
        write(m_dir + "/.gitignore", "other.txt\n");
        QVERIFY(QFile::link(m_dir, m_dir + "/Sub/loop"));
    }

    void nameRules_data()
    {
        QTest::addColumn<QString>("name");
        QTest::addColumn<QString>("text");
        QTest::addColumn<bool>("yes");
        QTest::newRow("part") << "MyFile.txt" << "file" << true;
        QTest::newRow("two words") << "red big car" << "car red" << true;
        QTest::newRow("one word missing") << "red car" << "car blue" << false;
        QTest::newRow("star") << "a.txt" << "*.txt" << true;
        QTest::newRow("star, full name") << "a.txt.bak" << "*.txt" << false;
        QTest::newRow("question") << "a1.c" << "a?.c" << true;
        QTest::newRow("brackets are text") << "a[1].c" << "[1]" << true;
        QTest::newRow("spaces only") << "a b" << "  " << false;
    }
    void nameRules()
    {
        QFETCH(QString, name);
        QFETCH(QString, text);
        QFETCH(bool, yes);
        QCOMPARE(Search::matches(name, text), yes);
    }

    void namesAndText()
    {
        auto w = open();
        type(w.get(), "needle");
        QTRY_VERIFY(done(w->view()));
        QStringList n = names(w->view());
        n.sort();
        QCOMPARE(n, QStringList({Odd, "my needle 2.txt", "needle.txt"}));
        QStringList t = lines(w->view());
        QCOMPARE(t.size(), 6); // 3 files, and a line in each
        QVERIFY(t.contains("2:a Needle here"));
        QVERIFY(t.contains("2:y needle and needle")); // .gitignore has no effect
        QVERIFY(t.contains("1:odd needle"));
        QVERIFY(t.contains(Location::shownName(Odd)));
        QVERIFY(w->view()->textPane()->isVisible());
        QCOMPARE(w->view()->textPane()->title(), QString("Text in files: 3 lines in 3 files"));
        QCOMPARE(w->windowTitle(), QString("needle - Search Results in ") + QFileInfo(m_dir).fileName());
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty()) {
            w->resize(1086, 633);
            QTest::qWait(50);
            w->grab().save(d + "/search.png");
        }
        // An upper-case letter makes the text search exact.
        type(w.get(), "Needle");
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(lines(w->view()), QStringList({"needle.txt", "2:a Needle here"}));
    }
    void matchPositions()
    {
        write(m_dir + "/u.txt", "\t\u00e9\u00e9 zebra zebra " + QByteArray(1000, 'x') + "\n" + QByteArray(2000, ' ') + QByteArray(1000, 'y') + " zebra\n");
        Search s(&m_files);
        QList<TextMatch> all;
        connect(&s, &Search::textFound, this, [&](const QList<TextMatch> &m) { all += m; });
        s.start(u(m_dir), "zebra", false);
        QTRY_VERIFY(!s.isRunning());
        QCOMPARE(all.size(), 2);
        QCOMPARE(all[0].at.size(), 2);
        for (const TextMatch &m : all) {
            QVERIFY(m.text.size() <= Search::MaxText);
            QVERIFY(!m.at.isEmpty());
            for (auto [a, n] : m.at)
                QCOMPARE(m.text.mid(a, n), QString("zebra"));
        }
    }
    void textThatLooksLikeAnOption()
    {
        write(m_dir + "/o.txt", "use --files now\nand .* too\n");
        auto w = open();
        type(w.get(), "--files");
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(lines(w->view()), QStringList({"o.txt", "1:use --files now"}));
        type(w.get(), ".*"); // text, not a pattern
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(lines(w->view()), QStringList({"o.txt", "2:and .* too"}));
    }
    void hiddenItems()
    {
        auto w = open();
        type(w.get(), "hidden");
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(w->view()->count(), 0);
        w->commands()->run("hidden");
        QTRY_COMPARE(names(w->view()), QStringList({".hidden needle"}));
        w->commands()->run("hidden");
    }

    void streamsAndStops()
    {
        for (int d = 0; d < 150; ++d)
            for (int f = 0; f < 4; ++f)
                write(m_dir + QStringLiteral("/big/d%1/pin%2").arg(d).arg(f), "pin\n");
        Search s(&m_files);
        QSignalSpy names(&s, &Search::namesFound), text(&s, &Search::textFound);
        s.start(u(m_dir), "pin", false);
        QTRY_VERIFY(!s.isRunning());
        QVERIFY(names.count() > 10); // in parts, not all at the end
        int total = 0;
        for (const auto &a : names)
            total += int(a.at(0).value<QList<FileInfo>>().size());
        QCOMPARE(total, 600);
        // Stop in the middle: nothing comes after it.
        names.clear();
        // It stops in the signal itself, because a quick search ends before a test
        // that looks from time to time sees it.
        bool ran = false;
        connect(&s, &Search::namesFound, this, [&] {
            ran = s.isRunning();
            s.stop();
        }, Qt::SingleShotConnection);
        s.start(u(m_dir), "pin", false);
        QTRY_VERIFY(names.count() > 0);
        QVERIFY(ran);
        QVERIFY(!s.isRunning());
        names.clear();
        text.clear();
        QTest::qWait(400);
        QCOMPARE(names.count(), 0);
        QCOMPARE(text.count(), 0);
    }
    void limitOfLines()
    {
        for (int f = 0; f < 30; ++f)
            write(m_dir + QStringLiteral("/many/f%1").arg(f), QByteArray("pin\n").repeated(300));
        Search s(&m_files);
        int n = 0;
        connect(&s, &Search::textFound, this, [&](const QList<TextMatch> &m) { n += int(m.size()); });
        s.start(u(m_dir), "pin", false);
        QTRY_VERIFY(!s.isRunning());
        QCOMPARE(n, int(Search::MaxMatches));
        QVERIFY(s.isFull());
    }
    void newTextReplacesTheOld()
    {
        for (int d = 0; d < 150; ++d)
            write(m_dir + QStringLiteral("/big/d%1/pin").arg(d), "pin\n");
        auto w = open();
        type(w.get(), "pin");
        QTRY_VERIFY(names(w->view()).contains("pin"));
        type(w.get(), "other");
        QTRY_VERIFY(done(w->view()));
        QTest::qWait(300);
        QCOMPARE(names(w->view()), QStringList({"other.txt"}));
        QCOMPARE(lines(w->view()), QStringList());
    }
    void newFolderEndsIt()
    {
        auto w = open();
        type(w.get(), "needle");
        QTRY_VERIFY(done(w->view()));
        w->view()->open(u(m_dir + "/Sub"));
        QTRY_COMPARE(w->view()->url(), u(m_dir + "/Sub"));
        QVERIFY(!w->view()->isSearch());
        QCOMPARE(w->addressRow()->search()->text(), QString());
        QVERIFY(!w->view()->textPane()->isVisible());
        QTRY_COMPARE(w->view()->count(), 3); // Deep, loop, other.txt
        // Back opens the search again, and Back again closes it.
        w->commands()->run("back");
        QCOMPARE(w->addressRow()->search()->text(), QString("needle"));
        QTRY_COMPARE(w->view()->count(), 3);
        QTRY_VERIFY(done(w->view()));
        w->commands()->run("back");
        QVERIFY(!w->view()->isSearch());
        QCOMPARE(w->view()->url(), u(m_dir));
        QVERIFY(!w->commands()->isEnabled("back"));
    }
    void escAndClearCloseIt()
    {
        auto w = open();
        QTRY_VERIFY(w->view()->count() > 0);
        const QStringList before = names(w->view());
        type(w.get(), "needle");
        QTRY_VERIFY(done(w->view()));
        QTest::keyClick(w->addressRow()->search(), Qt::Key_Escape);
        QVERIFY(!w->view()->isSearch());
        QCOMPARE(names(w->view()), before);
        type(w.get(), "needle");
        QTRY_VERIFY(done(w->view()));
        w->view()->list()->setFocus();
        QTest::keyClick(w->view()->list(), Qt::Key_Escape);
        QVERIFY(!w->view()->isSearch());
        QCOMPARE(w->addressRow()->search()->text(), QString());
        type(w.get(), "n");
        QTest::keyClick(w->addressRow()->search(), Qt::Key_Backspace);
        QVERIFY(!w->view()->isSearch());
    }
    void deleteTheTextKeepsTheFocus()
    {
        auto w = open();
        w->activateWindow();
        QLineEdit *box = w->addressRow()->search();
        QTest::mouseClick(box, Qt::LeftButton);
        QTRY_VERIFY(box->hasFocus());
        for (bool wait : {false, true}) {
            QTest::keyClicks(QApplication::focusWidget(), "needle");
            if (wait)
                QTRY_VERIFY(done(w->view()));
            for (int i = 0; i < 6; ++i)
                QTest::keyClick(QApplication::focusWidget(), Qt::Key_Backspace);
            QCOMPARE(box->text(), QString());
            QVERIFY(!w->view()->isSearch());
            QTest::qWait(300);
            QCOMPARE(QApplication::focusWidget(), box);
        }
    }
    void refreshIsStopDuringASearch()
    {
        for (int d = 0; d < 300; ++d)
            write(m_dir + QStringLiteral("/big/d%1/pin").arg(d), "pin\n");
        auto w = open();
        AddressBar *bar = w->addressRow()->bar();
        type(w.get(), "pin");
        QVERIFY(bar->isBusy());
        // Click at the first result, because the search is quick.
        connect(w->view()->list()->model(), &QAbstractItemModel::rowsInserted, bar,
                [bar] { QTest::mouseClick(bar, Qt::LeftButton, {}, bar->refreshRect().center()); }, Qt::ConnectionType(Qt::QueuedConnection | Qt::SingleShotConnection));
        QTRY_VERIFY(!w->view()->isSearching());
        QVERIFY(!bar->isBusy());
        const int n = w->view()->count();
        QVERIFY(n > 0 && n < 300);
        QTest::qWait(200);
        QCOMPARE(w->view()->count(), n);
        QTest::mouseClick(bar, Qt::LeftButton, {}, bar->refreshRect().center()); // now it is Refresh
        QTRY_COMPARE(w->view()->count(), 300);
    }

    void stopBeforeItStarts()
    {
        auto w = open();
        type(w.get(), "needle");
        QTRY_VERIFY(done(w->view()));
        type(w.get(), "other");
        w->view()->stopSearch();
        QTest::qWait(400);
        QCOMPARE(w->view()->count(), 0); // not the rows of "needle"
        QCOMPARE(lines(w->view()), QStringList());
    }
    void twoViewsSearchApart()
    {
        auto w = open();
        type(w.get(), "needle");
        QTRY_VERIFY(done(w->view()));
        w->addView(u(m_dir + "/Sub"));
        QTRY_COMPARE(w->view()->url(), u(m_dir + "/Sub"));
        QCOMPARE(w->addressRow()->search()->text(), QString());
        type(w.get(), "other");
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(names(w->view()), QStringList({"other.txt"}));
        w->setCurrentView(0);
        QCOMPARE(w->addressRow()->search()->text(), QString("needle"));
        QCOMPARE(w->view()->count(), 3);
        w->setCurrentView(1);
        QCOMPARE(w->addressRow()->search()->text(), QString("other"));
        QCOMPARE(names(w->view()), QStringList({"other.txt"}));
    }

    void commandsOnResults()
    {
        auto w = open();
        FolderView *v = w->view();
        type(w.get(), "other");
        QTRY_VERIFY(done(v));
        QVERIFY(!w->commands()->isEnabled("newFolder"));
        v->selectAll();
        QMenu m;
        w->fillMenu(&m, true, false);
        QStringList texts;
        for (QAction *x : m.actions())
            texts << x->text();
        QCOMPARE(texts.indexOf("Open file location"), 1);
        QVERIFY(w->commands()->run("copy"));
        QCOMPARE(QApplication::clipboard()->mimeData()->urls(), QList<QUrl>{u(m_dir + "/Sub/other.txt")});
        // Rename in the list.
        QVERIFY(w->commands()->run("rename"));
        QLineEdit *edit = nullptr;
        QTRY_VERIFY((edit = v->list()->viewport()->findChild<QLineEdit *>()));
        QTest::keyClicks(edit, "other3");
        edit->setText("other3.txt");
        QTest::keyClick(edit, Qt::Key_Return);
        QTRY_VERIFY(QFileInfo::exists(m_dir + "/Sub/other3.txt"));
        QTRY_COMPARE(names(v), QStringList({"other3.txt"}));
        v->selectAll();
        QVERIFY(w->commands()->run("openFileLocation"));
        QTRY_COMPARE(v->url(), u(m_dir + "/Sub"));
        QTRY_COMPARE(v->selectedItems().size(), 1);
        QCOMPARE(v->selectedItems().first().name, QString("other3.txt"));
    }
    void deleteAResult()
    {
        auto w = open();
        type(w.get(), "other");
        QTRY_VERIFY(done(w->view()));
        w->view()->selectAll();
        QVERIFY(w->commands()->run("delete"));
        QTRY_VERIFY(!QFileInfo::exists(m_dir + "/Sub/other.txt"));
        QTRY_COMPARE(w->view()->count(), 0);
    }
    void commandsOnTextLines()
    {
        auto w = open();
        FolderView *v = w->view();
        type(w.get(), "y needle");
        QTRY_VERIFY(done(v));
        QCOMPARE(lines(v), QStringList({"other.txt", "2:y needle and needle"}));
        v->textPane()->list()->setFocus();
        w->activateWindow();
        QTRY_VERIFY(v->textPane()->list()->hasFocus());
        v->selectAll();
        QCOMPARE(v->selectedItems().size(), 1); // two rows, one file
        QVERIFY(w->commands()->run("copy"));
        QCOMPARE(QApplication::clipboard()->mimeData()->urls(), QList<QUrl>{u(m_dir + "/Sub/other.txt")});
        QVERIFY(w->commands()->run("openFileLocation"));
        QTRY_COMPARE(v->url(), u(m_dir + "/Sub"));
    }

    void paneIsBelowTheNames()
    {
        auto w = open();
        w->resize(1086, 633);
        type(w.get(), "needle");
        QTRY_VERIFY(done(w->view()));
        FolderView *v = w->view();
        auto *names = v->findChild<QSplitter *>()->widget(0);
        QCOMPARE(v->textPane()->width(), v->width());
        QCOMPARE(names->width(), v->width());
        QVERIFY(v->textPane()->y() > names->geometry().bottom());
        QCOMPARE(v->textPane()->height(), 200);
    }
    void paneHeightIsRemembered()
    {
        int set = 0;
        {
            auto w = open();
            w->resize(1086, 633);
            type(w.get(), "needle");
            QTRY_VERIFY(done(w->view()));
            auto *split = w->view()->findChild<QSplitter *>();
            QWidget *h = split->handle(1);
            const int before = w->view()->textPane()->height();
            QTest::mousePress(h, Qt::LeftButton, {}, h->rect().center());
            QTest::mouseMove(h, h->rect().center() - QPoint(0, 80));
            QTest::mouseRelease(h, Qt::LeftButton, {}, h->rect().center());
            set = w->view()->textPane()->height();
            QVERIFY(qAbs(set - before - 80) <= 2); // the handle is wider than its line
        }
        auto w = open();
        w->resize(1086, 633);
        QCOMPARE(w->view()->textPaneHeight(), set);
        type(w.get(), "needle");
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(w->view()->textPane()->height(), set);
    }
    void withoutRipgrep()
    {
        const QByteArray path = qgetenv("PATH");
        qputenv("PATH", "/nowhere");
        auto w = open();
        type(w.get(), "needle");
        QTRY_VERIFY(done(w->view()));
        const int n = w->view()->count();
        const bool pane = w->view()->textPane()->isVisible();
        qputenv("PATH", path);
        QCOMPARE(n, 3);
        QVERIFY(!pane);
        QVERIFY(!m_files.canSearchText(QUrl("smb://nas/share")));
    }
    void nothingFound()
    {
        auto w = open();
        type(w.get(), "zzzz");
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(w->statusText(), QString("0 items"));
    }
};
QTEST_MAIN(TestSearch)
#include "test-search.moc"
