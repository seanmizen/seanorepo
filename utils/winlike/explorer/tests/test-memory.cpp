// The user interface without KDE, on files in memory with the paths of Windows.
#include "addressbar.h"
#include "addressrow.h"
#include "crumbmenu.h"
#include "filelist.h"
#include "filetable.h"
#include "folderview.h"
#include "mainwindow.h"
#include "memoryfiles.h"
#include "navpane.h"
#include "results.h"
#include "search.h"
#include "titlebar.h"
#include <QApplication>
#include <QClipboard>
#include <QLineEdit>
#include <QMenu>
#include <QMessageBox>
#include <QSettings>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>

static const QString Ann = QStringLiteral("C:\\Users\\Ann"), Docs = Ann + QStringLiteral("\\Documents");

class TestMemory : public QObject
{
    Q_OBJECT
    QTemporaryDir m_settings;
    std::unique_ptr<MemoryFiles> m;
    static QUrl u(const QString &p) { return MemoryFiles::u(p); }
    std::unique_ptr<MainWindow> open(const QString &path)
    {
        auto w = std::make_unique<MainWindow>(m.get(), MainWindow::Theme::Dark);
        w->addView(u(path));
        w->show();
        return w;
    }
    static QStringList names(FolderView *v)
    {
        QStringList out;
        for (int r = 0; r < v->list()->model()->rowCount(); ++r)
            out << v->list()->names()->display(v->list()->model()->index(r, 0));
        return out;
    }
    static QStringList names(const QList<Crumb> &c)
    {
        QStringList out;
        for (const Crumb &x : c)
            out << x.name;
        return out;
    }
    static bool run(MainWindow *w, const char *id) { return w->commands()->run(QString::fromLatin1(id)); }
    static bool done(FolderView *v) { return v->isSearch() && !v->isSearching(); }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_settings.isValid());
        qputenv("XDG_CONFIG_HOME", m_settings.path().toUtf8());
        QSettings::setPath(QSettings::NativeFormat, QSettings::UserScope, m_settings.path());
    }
    void init()
    {
        m = std::make_unique<MemoryFiles>();
        m->put(Docs + "\\b.txt", QString(1025, u'x'));
        m->put(Docs + "\\a.tar", "needle\nno\nA Needle here");
        m->put(Docs + "\\desktop.ini", "needle", true);
        m->put(Docs + "\\Sub 10\\Deep\\needle.doc", "x");
        m->putFolder(Docs + "\\Sub 2");
        m->put("\\\\server\\share\\far.txt");
    }
    void cleanup()
    {
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        QTRY_COMPARE(m->running, 0); // no task stays
    }

    void windowsPaths_data()
    {
        QTest::addColumn<QString>("text");
        QTest::addColumn<QString>("path");
        QTest::addColumn<QStringList>("crumbs");
        QTest::newRow("place") << Docs + "\\Sub 2" << Docs + "\\Sub 2" << QStringList{"This PC", "Documents", "Sub 2"};
        QTest::newRow("drive") << "D:\\" << "D:\\" << QStringList{"This PC", "Data (D:)"};
        QTest::newRow("other slash") << "C:/Users" << "C:\\Users" << QStringList{"This PC", "Local Disk (C:)", "Users"};
        QTest::newRow("share") << "\\\\server\\share\\" << "\\\\server\\share" << QStringList{"Network", "server", "share"};
        QTest::newRow("quotes") << "\"C:\\Users\\Ann\"" << Ann << QStringList{"This PC", "Local Disk (C:)", "Users", "Ann"};
        QTest::newRow("this pc") << "this pc" << "This PC" << QStringList{"This PC"};
    }
    void windowsPaths()
    {
        QFETCH(QString, text);
        QFETCH(QString, path);
        QFETCH(QStringList, crumbs);
        const QUrl url = m->fromText(text, {});
        QCOMPARE(m->toText(url), path);
        QCOMPARE(names(m->crumbs(url)), crumbs);
        AddressRow r(m.get());
        r.resize(1084, AddressRow::Height);
        r.setState(url, {url}, 0);
        QCOMPARE(names(r.bar()->crumbs()), crumbs);
        r.bar()->edit();
        QCOMPARE(r.bar()->lineEdit()->text(), path);
        QSignalSpy spy(&r, &AddressRow::navigate);
        r.bar()->lineEdit()->setText(text);
        QTest::keyClick(r.bar()->lineEdit(), Qt::Key_Return);
        QCOMPARE(spy.takeFirst().at(0).toUrl(), url);
    }
    void typedPathGetsItsRealName()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->open(m->fromText("c:\\users\\ANN\\documents\\sub 2", {}));
        QTRY_COMPARE(w->view()->url(), u(Docs + "\\Sub 2"));
    }

    void listSortAndHidden()
    {
        auto w = open(Docs);
        QTRY_COMPARE(names(w->view()), QStringList({"Sub 2", "Sub 10", "a.tar", "b.txt"}));
        QCOMPARE(w->statusText(), QString("4 items"));
        QVERIFY(run(w.get(), "hidden"));
        QCOMPARE(names(w->view()), QStringList({"Sub 2", "Sub 10", "a.tar", "b.txt", "desktop.ini"}));
        QVERIFY(run(w.get(), "hidden"));
        auto *l = w->view()->list();
        l->sortByColumn(FileTable::Name, Qt::DescendingOrder);
        QCOMPARE(names(w->view()), QStringList({"b.txt", "a.tar", "Sub 10", "Sub 2"}));
        l->sortByColumn(FileTable::Type, Qt::DescendingOrder);
        QCOMPARE(names(w->view()), QStringList({"Sub 10", "Sub 2", "b.txt", "a.tar"}));
        l->sortByColumn(FileTable::Size, Qt::AscendingOrder);
        QCOMPARE(names(w->view()), QStringList({"Sub 2", "Sub 10", "a.tar", "b.txt"}));
        QCOMPARE(l->names()->display(l->model()->index(3, FileTable::Size)), QString("2 KB"));
        QCOMPARE(l->names()->display(l->model()->index(3, FileTable::Type)), QString("TXT File"));
        QCOMPARE(l->names()->display(l->model()->index(3, FileTable::Modified)), QString("02/01/2024 03:04"));
        QVERIFY(!w->grab().isNull());
    }
    // The type can cost a read of the file, so only rows that show get one.
    void typesOnlyWhenNecessary()
    {
        for (int i = 0; i < 2000; ++i)
            m->put(QStringLiteral("D:\\%1.x").arg(i));
        auto w = open("D:\\");
        QTRY_COMPARE(w->view()->count(), 2000);
        w->grab();
        w->view()->selectAll();
        QCOMPARE(w->view()->selectedItems().size(), 2000);
        QVERIFY2(m->described < 200, qPrintable(QString::number(m->described)));
    }
    void liveChangesKeepTheSelection()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("b.txt");
        m->put(Docs + "\\aa.txt");
        m->take(Docs + "\\a.tar");
        QCOMPARE(names(w->view()), QStringList({"Sub 2", "Sub 10", "aa.txt", "b.txt"}));
        QCOMPARE(w->view()->selectedItems().size(), 1);
        QCOMPARE(w->view()->selectedItems().first().name, QString("b.txt"));
        FileInfo f = w->view()->selectedItems().first();
        m->rename(f, "0.txt", w.get()); // from another place, not from the view
        QTRY_COMPARE(names(w->view()), QStringList({"Sub 2", "Sub 10", "0.txt", "aa.txt"}));
        QCOMPARE(w->view()->selectedItems().size(), 1);
        QCOMPARE(w->view()->selectedItems().first().name, QString("0.txt"));
    }

    void historyAndUp()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("Sub 10");
        QVERIFY(run(w.get(), "open"));
        QTRY_COMPARE(w->view()->url(), u(Docs + "\\Sub 10"));
        QVERIFY(run(w.get(), "back"));
        QTRY_COMPARE(w->view()->selectedItems().size(), 1);
        QCOMPARE(w->view()->selectedItems().first().name, QString("Sub 10"));
        w->view()->open(u("C:\\Users"));
        QTRY_COMPARE(w->view()->url(), u("C:\\Users"));
        QVERIFY(run(w.get(), "up"));
        QTRY_COMPARE(w->view()->url(), u("C:\\"));
        QCOMPARE(w->windowTitle(), QString("Local Disk (C:)"));
        QVERIFY(run(w.get(), "up"));
        QTRY_COMPARE(w->view()->url(), Location::thisPc());
        QCOMPARE(w->view()->count(), 4);
        QVERIFY(!w->commands()->isEnabled("up"));
        QVERIFY(run(w.get(), "back"));
        QTRY_COMPARE(w->view()->url(), u("C:\\"));
    }
    void missingFolder()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->open(u("E:\\none"));
        QMessageBox *box = nullptr;
        QTRY_VERIFY((box = w->findChild<QMessageBox *>()));
        QVERIFY(box->text().contains("E:\\none"));
        QCOMPARE(w->view()->url(), u(Docs));
        box->close();
    }

    void chevronAndSuggestions()
    {
        AddressRow r(m.get());
        r.resize(1084, AddressRow::Height);
        r.show();
        r.setState(u(Docs), {u(Docs)}, 0);
        AddressBar *b = r.bar();
        QTRY_VERIFY(!b->chevronRect(1).isEmpty());
        QTest::mouseClick(b, Qt::LeftButton, {}, b->chevronRect(1).center());
        QTRY_COMPARE(names(b->menu()->items()), QStringList({"Sub 2", "Sub 10"}));
        QSignalSpy spy(&r, &AddressRow::navigate);
        QTest::mouseClick(b->menu(), Qt::LeftButton, {}, b->menu()->itemRect(1).center());
        QCOMPARE(spy.takeFirst().at(0).toUrl(), u(Docs + "\\Sub 10"));
        b->edit();
        QTest::keyClicks(b->lineEdit(), Docs + "\\s");
        QTRY_COMPARE(b->suggestions(), QStringList({Docs + "\\Sub 10", Docs + "\\Sub 2"}));
    }
    void navigationPane()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        NavPane *n = w->navPane();
        n->setPinned({u(Docs)});
        QCOMPARE(n->shownNames(), QStringList({"Quick access", "Documents", "This PC", "Desktop", "Documents", "Local Disk (C:)", "Data (D:)", "Network"}));
        QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->arrowRect(1).center());
        QTRY_COMPARE(n->shownNames().mid(1, 3), QStringList({"Documents", "Sub 2", "Sub 10"}));
        QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(3).center());
        QTRY_COMPARE(w->view()->url(), u(Docs + "\\Sub 10"));
    }

    void namesThatWindowsRefuses()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("b.txt");
        QVERIFY(run(w.get(), "rename"));
        QLineEdit *edit = nullptr;
        QTRY_VERIFY((edit = w->view()->list()->viewport()->findChild<QLineEdit *>()));
        edit->setText("a:b");
        QTest::keyClick(edit, Qt::Key_Return);
        QMessageBox *box = nullptr;
        QTRY_VERIFY((box = w->findChild<QMessageBox *>()));
        QVERIFY(box->text().contains("< > |"));
        QVERIFY(m->has(Docs + "\\b.txt"));
        box->close();
    }
    void changesAndUndo()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        QVERIFY(!w->commands()->isEnabled("undo"));
        QVERIFY(run(w.get(), "newFolder"));
        QLineEdit *edit = nullptr;
        QTRY_VERIFY((edit = w->view()->list()->viewport()->findChild<QLineEdit *>()));
        edit->setText("Made");
        QTest::keyClick(edit, Qt::Key_Return);
        QTRY_VERIFY(m->has(Docs + "\\Made"));
        w->view()->selectName("a.tar");
        QVERIFY(run(w.get(), "cut"));
        QVERIFY(w->commands()->isEnabled("paste"));
        w->view()->open(u(Docs + "\\Made"));
        QTRY_COMPARE(w->view()->url(), u(Docs + "\\Made"));
        QVERIFY(run(w.get(), "paste"));
        QTRY_COMPARE(names(w->view()), QStringList({"a.tar"}));
        QVERIFY(!m->has(Docs + "\\a.tar"));
        w->view()->selectAll();
        QVERIFY(run(w.get(), "delete"));
        QTRY_COMPARE(w->view()->count(), 0);
        QVERIFY(run(w.get(), "undo"));
        QTRY_COMPARE(w->view()->count(), 1);
        QVERIFY(run(w.get(), "undo"));
        QTRY_VERIFY(m->has(Docs + "\\a.tar"));
    }
    void otherActions()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("b.txt");
        QVERIFY(run(w.get(), "copyPath"));
        QCOMPARE(QApplication::clipboard()->text(), Docs + "\\b.txt");
        for (const char *id : {"open", "properties", "terminal"})
            QVERIFY(run(w.get(), id));
        QCOMPARE(m->calls, QStringList({"shadow", "open " + Docs + "\\b.txt", "properties " + Docs + "\\b.txt", "terminal " + Docs}));
        w->view()->selectNone();
        QVERIFY(run(w.get(), "properties"));
        QCOMPARE(m->calls.last(), "properties " + Docs);
        // A failure is data, and the window shows it.
        m->failNext = "No program opens this.";
        w->view()->selectName("b.txt");
        QVERIFY(run(w.get(), "open"));
        QMessageBox *box = nullptr;
        QTRY_VERIFY((box = w->findChild<QMessageBox *>()));
        QCOMPARE(box->text(), QString("No program opens this."));
        box->close();
    }
    void menus()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        auto texts = [&](QMenu &menu) {
            QStringList out;
            for (QAction *x : menu.actions())
                out << (x->isSeparator() ? QStringLiteral("-") : x->text());
            return out.join(u'|');
        };
        w->view()->selectName("b.txt");
        QMenu file(w.get()), folder(w.get());
        w->fillMenu(&file, true, true);
        QCOMPARE(texts(file), QString("Open|Open with Notepad|-|Compress|-|Cut|Copy|Copy path|-|Delete|Rename|-|Properties"));
        file.actions().at(3)->trigger();
        QCOMPARE(m->calls.last(), "compress " + Docs + "\\b.txt");
        w->view()->selectName("Sub 2");
        w->fillMenu(&folder, true, false);
        QCOMPARE(texts(folder), QString("Open|Open in new window|-|Compress|-|Cut|Copy|-|Delete|Rename|-|Properties"));
    }

    void searchBothPanes()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->setSearch("needle");
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(names(w->view()), QStringList({"needle.doc"}));
        QCOMPARE(w->view()->list()->model()->index(0, FileTable::Folder).data().toString(), Docs + "\\Sub 10\\Deep");
        const TextResults *t = w->view()->textPane()->results();
        QCOMPARE(t->files(), 1);
        QCOMPARE(t->matches(), 2);
        QVERIFY(w->view()->textPane()->isVisible());
        w->view()->selectAll();
        QVERIFY(run(w.get(), "openFileLocation"));
        QTRY_COMPARE(w->view()->url(), u(Docs + "\\Sub 10\\Deep"));
        QTRY_COMPARE(w->view()->selectedItems().size(), 1);
    }
    void searchOnAShare()
    {
        auto w = open("\\\\server\\share");
        QTRY_COMPARE(w->view()->count(), 1);
        QCOMPARE(w->addressRow()->bar()->crumbs().first().name, QString("Network"));
        w->view()->setSearch("far");
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(names(w->view()), QStringList({"far.txt"}));
        QVERIFY(!w->view()->textPane()->isVisible());
    }
    void deleteAFolderFromTheResults()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->setSearch("e"); // Deep, needle.doc
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(names(w->view()), QStringList({"Deep", "needle.doc"}));
        w->view()->list()->setCurrentIndex(w->view()->list()->model()->index(0, 0));
        QVERIFY(run(w.get(), "delete"));
        QTRY_COMPARE(w->view()->count(), 0); // and the file in it
    }

    // To type or to delete never moves the focus. The keys go through the
    // shortcuts of the window, as real keys do.
    void searchBoxKeepsTheFocus_data()
    {
        QTest::addColumn<bool>("running");
        QTest::newRow("while a search runs") << true;
        QTest::newRow("after the search") << false;
    }
    void searchBoxKeepsTheFocus()
    {
        QFETCH(bool, running);
        for (int i = 0; i < 300; ++i)
            m->put(Docs + QStringLiteral("\\more\\needle %1.txt").arg(i), "needle");
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 5);
        w->view()->selectName("b.txt"); // Delete must not reach it
        w->activateWindow();
        m->batch = 10;
        m->delay = running ? 5 : 0;
        QLineEdit *box = w->addressRow()->search();
        QTest::mouseClick(box, Qt::LeftButton);
        QTRY_VERIFY(box->hasFocus());
        auto type = [&](const QString &t) {
            QTest::keyClicks(QApplication::focusWidget(), t); // no click
            QCOMPARE(QApplication::focusWidget(), box);
            QCOMPARE(box->text(), t);
            QCOMPARE(box->cursorPosition(), int(t.size()));
            if (running)
                QTRY_VERIFY(w->view()->isSearching() && w->view()->count() > 0);
            else
                QTRY_VERIFY(done(w->view()));
            QCOMPARE(w->view()->textPane()->isVisible(), true);
            QCOMPARE(QApplication::focusWidget(), box); // late rows and the panes
        };
        auto key = [&](Qt::Key k, Qt::KeyboardModifiers mod = {}) {
            QTest::keyClick(QApplication::focusWidget(), k, mod);
            QCoreApplication::processEvents();
            QCOMPARE(QApplication::focusWidget(), box);
        };
        auto isEmpty = [&] {
            QCOMPARE(box->text(), QString());
            QCOMPARE(box->cursorPosition(), 0);
            QVERIFY(!w->view()->isSearch());
            QVERIFY(!w->view()->textPane()->isVisible());
            QTest::qWait(30);
            QCOMPARE(QApplication::focusWidget(), box);
        };
        type("needle");
        for (int i = 5; i >= 0; --i) {
            key(Qt::Key_Backspace);
            QCOMPARE(box->text().size(), i);
        }
        isEmpty();
        key(Qt::Key_Backspace); // in an empty box: not Back, not Delete
        key(Qt::Key_Delete);
        isEmpty();
        type("needle");
        key(Qt::Key_A, Qt::ControlModifier);
        key(Qt::Key_Delete);
        isEmpty();
        type("needle");
        key(Qt::Key_A, Qt::ControlModifier);
        key(Qt::Key_X, Qt::ControlModifier);
        isEmpty();
        key(Qt::Key_V, Qt::ControlModifier);
        QCOMPARE(box->text(), QString("needle"));
        key(Qt::Key_A, Qt::ControlModifier);
        key(Qt::Key_Space); // only a space is no search, but it stays in the box
        QCOMPARE(box->text(), QString(" "));
        QCOMPARE(box->cursorPosition(), 1);
        QVERIFY(!w->view()->isSearch());
        key(Qt::Key_Backspace);
        type("needle");
        QCOMPARE(w->view()->url(), u(Docs));
        QVERIFY(m->has(Docs + "\\b.txt"));
    }
    void addressTextKeepsTheFocus()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->activateWindow();
        AddressBar *bar = w->addressRow()->bar();
        QLineEdit *box = bar->lineEdit();
        auto popup = [] { return QApplication::activePopupWidget(); };
        // The open list gets the keys, and gives them to the text.
        auto key = [&](Qt::Key k, Qt::KeyboardModifiers mod = {}) {
            QTest::keyClick(popup() ? popup() : QApplication::focusWidget(), k, mod);
            QCoreApplication::processEvents();
            QVERIFY(bar->isEditing());
            QCOMPARE(QApplication::focusWidget(), box);
        };
        auto isEmpty = [&] {
            QCOMPARE(box->text(), QString());
            QVERIFY(!popup());
            QTest::qWait(60); // late suggestions
            QVERIFY(!popup());
            QVERIFY(bar->isEditing());
            QCOMPARE(QApplication::focusWidget(), box);
        };
        auto type = [&](const QString &t, bool wait) {
            for (QChar c : t)
                QTest::keyClick(popup() ? popup() : QApplication::focusWidget(), c.toLatin1());
            QCOMPARE(box->text(), t);
            if (wait)
                QTRY_VERIFY(popup());
            QCOMPARE(QApplication::focusWidget(), box);
        };
        QVERIFY(run(w.get(), "address"));
        QTRY_VERIFY(box->hasFocus());
        key(Qt::Key_Delete); // all is selected, and the list is closed
        isEmpty();
        key(Qt::Key_Backspace);
        isEmpty();
        for (bool wait : {true, false}) { // the list open, and the list on its way
            type("C:\\U", wait);
            for (int i = 0; i < 4; ++i)
                key(Qt::Key_Backspace);
            isEmpty();
            type("C:\\U", wait);
            key(Qt::Key_A, Qt::ControlModifier);
            key(Qt::Key_Delete);
            isEmpty();
            type("C:\\U", wait);
            key(Qt::Key_A, Qt::ControlModifier);
            key(Qt::Key_X, Qt::ControlModifier);
            isEmpty();
        }
        type("D:\\", false);
        QCOMPARE(w->view()->url(), u(Docs));
    }

    // The rules of task.h, in the middle of a slow list.
    void endsInTheMiddle()
    {
        m->batch = 10;
        m->delay = 5;
        for (int i = 0; i < 500; ++i)
            m->put(QStringLiteral("D:\\f%1").arg(i));
        {   // close the window
            auto w = open("D:\\");
            QTRY_VERIFY(w->view()->count() > 0);
            QVERIFY(w->view()->count() < 500);
        }
        QCOMPARE(m->running, 0);
        {   // go to another folder: no old file comes
            auto w = open("D:\\");
            QTRY_VERIFY(w->view()->count() > 0);
            w->view()->open(u(Docs));
            QTRY_COMPARE(w->view()->url(), u(Docs));
            QTest::qWait(100);
            QCOMPARE(names(w->view()), QStringList({"Sub 2", "Sub 10", "a.tar", "b.txt"}));
            // Only the last of two requests counts.
            w->view()->open(u("D:\\"));
            w->view()->open(u("C:\\Users"));
            QTRY_COMPARE(w->view()->url(), u("C:\\Users"));
            QTest::qWait(50);
            QCOMPARE(w->view()->url(), u("C:\\Users"));
        }
        {   // close a view during a search
            auto w = open("D:\\");
            w->addView(u("D:\\"));
            QTRY_VERIFY(w->view()->count() > 0);
            w->view()->setSearch("f");
            w->view()->searchNow();
            QTRY_VERIFY(w->view()->count() > 0);
            QVERIFY(w->view()->isSearching());
            w->closeView(1);
        }
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        QCOMPARE(m->running, 0);
        // cancel() in the middle, and in a slot
        QObject owner;
        Task *t = m->list(u("D:\\"), false, &owner);
        int parts = 0, ends = 0;
        connect(t, &Task::found, this, [&] { ++parts == 3 ? t->cancel() : void(); });
        connect(t, &Task::done, this, [&] { ++ends; });
        QTRY_COMPARE(parts, 3);
        QTest::qWait(50);
        QCOMPARE(parts, 3);
        QCOMPARE(ends, 0);
    }
    void aChangeOutlivesItsWindow()
    {
        m->delay = 30;
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("a.tar");
        QVERIFY(run(w.get(), "delete"));
        w.reset();
        QTRY_VERIFY(!m->has(Docs + "\\a.tar"));
    }
    void twoSystemsAtOnce()
    {
        MemoryFiles other;
        other.put("D:\\only here.txt");
        auto a = open("D:\\");
        MainWindow b(&other, MainWindow::Theme::Dark);
        b.addView(u("D:\\"));
        b.show();
        QTRY_COMPARE(names(b.view()), QStringList({"only here.txt"}));
        QCOMPARE(a->view()->count(), 0);
    }
};
QTEST_MAIN(TestMemory)
#include "test-memory.moc"
