// The user interface without KDE, on files in memory with the paths of Windows.
#include "helddrag.h"
#include "addressbar.h"
#include "addressrow.h"
#include "historylist.h"
#include "columns.h"
#include "crumbmenu.h"
#include "draglabel.h"
#include "filelist.h"
#include "filetable.h"
#include "folderview.h"
#include "mainwindow.h"
#include "memoryfiles.h"
#include "navpane.h"
#include "options.h"
#include "results.h"
#include "search.h"
#include "selectionbox.h"
#include "statusbar.h"
#include "titlebar.h"
#include "conflictdialog.h"
#include <QDragLeaveEvent>
#include <QInputDialog>
#include <QCheckBox>
#include <QLabel>
#include <QAccessible>
#include <QActionGroup>
#include <QApplication>
#include <QClipboard>
#include <QCompleter>
#include <QHelpEvent>
#include <QStyledItemDelegate>
#include <QTextDocumentFragment>
#include <QToolTip>
#include <QDropEvent>
#include <QElapsedTimer>
#include <QHeaderView>
#include <QLineEdit>
#include <QListWidget>
#include <QMenu>
#include <QMessageBox>
#include <QMimeData>
#include <QPainter>
#include <QPushButton>
#include <QScopeGuard>
#include <QScrollBar>
#include <QSettings>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>
#include <QTimer>

static const QString Ann = QStringLiteral("C:\\Users\\Ann"), Docs = Ann + QStringLiteral("\\Documents");

class TestMemory : public QObject
{
    Q_OBJECT
    QTemporaryDir m_settings;
    std::unique_ptr<MemoryFiles> m;
    static QUrl u(const QString &p) { return MemoryFiles::u(p); }
    std::unique_ptr<MainWindow> open(const QString &path, bool dark = true)
    {
        auto w = std::make_unique<MainWindow>(m.get(), dark ? MainWindow::Theme::Dark : MainWindow::Theme::Light);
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
    static QString texts(const QMenu &menu)
    {
        QStringList out;
        for (QAction *x : menu.actions())
            out << (x->isSeparator() ? QStringLiteral("-") : x->text());
        return out.join(u'|');
    }
    static void near(const QColor &got, const QColor &want, int by = 3)
    {
        const int d = qMax(qAbs(got.red() - want.red()), qMax(qAbs(got.green() - want.green()), qAbs(got.blue() - want.blue())));
        QVERIFY2(d <= by, qPrintable(got.name() + " is not " + want.name()));
    }
    // Takes a picture. Only the border can let the desktop through.
    static void shot(QWidget *w, const char *name)
    {
        const QImage im = w->grab().toImage();
        for (int x = 1; x < im.width() - 1; ++x)
            for (int y = 1; y < im.height() - 1; ++y)
                if (im.pixelColor(x, y).alpha() != 255)
                    QFAIL(qPrintable(QString("%1: the desktop shows at %2,%3").arg(QString::fromLatin1(name)).arg(x).arg(y)));
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty())
            im.save(d + u'/' + QString::fromLatin1(name) + ".png");
    }
    // A step of a drag, as the system sends it. True if the widget takes it.
    static bool send(QWidget *to, QEvent::Type type, QPoint at, const QList<QUrl> &places)
    {
        const std::unique_ptr<QMimeData> data(MemoryFiles::dragData(places));
        const Qt::DropActions all = Qt::CopyAction | Qt::LinkAction;
        std::unique_ptr<QDropEvent> e;
        if (type == QEvent::DragEnter)
            e = std::make_unique<QDragEnterEvent>(at, all, data.get(), Qt::LeftButton, Qt::NoModifier);
        else if (type == QEvent::DragMove)
            e = std::make_unique<QDragMoveEvent>(at, all, data.get(), Qt::LeftButton, Qt::NoModifier);
        else
            e = std::make_unique<QDropEvent>(QPointF(at), all, data.get(), Qt::LeftButton, Qt::NoModifier);
        if (type == QEvent::Drop) // Qt gives a drop only to the widget that the drag entered
            send(to, QEvent::DragEnter, at, places);
        e->ignore();
        QApplication::sendEvent(to, e.get());
        return e->isAccepted();
    }

    // The same for files.
    static bool sendFiles(QWidget *to, QEvent::Type type, QPoint at, const QList<QUrl> &files, Qt::KeyboardModifiers keys = {}, const QByteArray &more = {},
                          Qt::DropActions possible = Qt::CopyAction | Qt::MoveAction, Qt::DropAction *answer = nullptr)
    {
        const std::unique_ptr<QMimeData> data(MemoryFiles::filesData(files, more));
        if (type == QEvent::Drop)
            sendFiles(to, QEvent::DragEnter, at, files, keys, more, possible);
        std::unique_ptr<QDropEvent> e;
        if (type == QEvent::DragEnter)
            e = std::make_unique<QDragEnterEvent>(at, possible, data.get(), Qt::LeftButton, keys);
        else if (type == QEvent::DragMove)
            e = std::make_unique<QDragMoveEvent>(at, possible, data.get(), Qt::LeftButton, keys);
        else
            e = std::make_unique<QDropEvent>(QPointF(at), possible, data.get(), Qt::LeftButton, keys);
        e->ignore();
        QApplication::sendEvent(to, e.get());
        if (answer)
            *answer = e->dropAction();
        return e->isAccepted();
    }

    static QList<int> chosen(FileList *l)
    {
        QList<int> out;
        for (const QModelIndex &i : l->selectionModel()->selectedRows())
            out << i.row();
        std::sort(out.begin(), out.end());
        return out;
    }
    // A drag with the left button, in small steps. It stays pressed.
    static void dragTo(FileList *l, QPoint from, QPoint to, Qt::KeyboardModifiers keys = {})
    {
        QWidget *v = l->viewport();
        QTest::mousePress(v, Qt::LeftButton, keys, from);
        for (int i = 1; i <= 8; ++i)
            moveTo(l, from + (to - from) * i / 8, keys);
    }
    static void moveTo(FileList *l, QPoint to, Qt::KeyboardModifiers keys = {})
    {
        QMouseEvent e(QEvent::MouseMove, to, l->viewport()->mapToGlobal(to), Qt::NoButton, Qt::LeftButton, keys);
        QApplication::sendEvent(l->viewport(), &e);
    }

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
        for (const char *key : {"columns", "resultsColumns", "resultsView", "view", "titleBar", "sort", "pinned"}) // a test that fails keeps the others right
            QSettings("sexplorer", "sexplorer").remove(QLatin1String(key));
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        QTRY_COMPARE(m->running, 0); // no task stays
    }

    // The files change below a pointer that stands still.
    void theHighlightStaysBelowThePointer()
    {
        for (int n = 10; n < 60; ++n)
            m->put(Docs + QStringLiteral("\\file %1.txt").arg(n));
        auto w = open(Docs);
        FileList *l = w->view()->list();
        QTRY_COMPARE(w->view()->count(), 54);
        const int row = l->model()->rowCount() - 52; // a.tar
        auto name = [&](int r) { return l->model()->index(r, 0).data().toString(); };
        QCOMPARE(name(row), QString("a.tar"));
        const QRect r = l->rowRect(l->model()->index(row, 0));
        const QPoint at(r.right() - 3, r.center().y());
        auto lit = [&](QPoint p) { return l->viewport()->grab().toImage().pixelColor(p) == l->viewport()->grab().toImage().pixelColor(at); };
        QMouseEvent e(QEvent::MouseMove, at, l->viewport()->mapToGlobal(at), Qt::NoButton, Qt::NoButton, Qt::NoModifier);
        QApplication::sendEvent(l->viewport(), &e);
        QTRY_COMPARE(l->hotRow(), row);
        QVERIFY(!lit(at + QPoint(0, 21)));

        auto now = [&] { l->viewport()->grab(); return l->hotRow(); };
        auto *owner = w.get();
        const auto file = [&](int i) { return l->model()->index(i, 0).data(FileTable::FileRole).value<FileInfo>(); };
        m->rename(file(row), "zz.tar", owner); // goes to the end
        QTRY_VERIFY(name(row) != QString("a.tar"));
        QCOMPARE(now(), row);
        m->remove({file(row)}, true, owner); // the next file takes its place
        QTRY_COMPARE(l->model()->rowCount(), 53);
        QCOMPARE(now(), row);
        l->verticalScrollBar()->setValue(21 * 3);
        QCOMPARE(now(), row + 3);
        l->verticalScrollBar()->setValue(0);
        QEvent leave(QEvent::Leave);
        QApplication::sendEvent(l->viewport(), &leave);
        QCOMPARE(now(), -1);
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
    // Each line is an answer of Windows 10.
    void oneNameForManyFiles()
    {
        auto go = [](const QString &typed, const QStringList &files, QStringList used = {}) {
            QList<Location::NamedFile> all;
            for (QString f : files) {
                const bool folder = f.endsWith(u'/');
                all.append({folder ? f.chopped(1) : f, folder});
                used << all.last().name;
            }
            return Location::numberedNames(typed, all, used).join(u'|');
        };
        QCOMPARE(go("x.txt", {"a.txt", "b.txt", "c.jpg", "d.tar.gz", "e/"}), QString("x (1).txt|x (2).txt|x (1).jpg|x (1).gz|x (1)"));
        QCOMPARE(go("x.png", {"a.txt", "b.txt", "c.jpg"}), QString("x (1).txt|x (2).txt|x (1).jpg"));
        QCOMPARE(go("x.txt", {"a.txt", "b.txt", "c.jpg"}, {"x (2).txt", "x (3).jpg"}), QString("x (1).txt|x (3).txt|x (1).jpg"));
        QCOMPARE(go("x (7).txt", {"a.txt", "b.txt", "c.jpg"}), QString("x (7).txt|x (8).txt|x (7).jpg"));
        // Not measured.
        QCOMPARE(go("v1.2", {"a/", "b/"}), QString("v1.2 (1)|v1.2 (2)"));
        QCOMPARE(go("x", {"README", ".profile", "A.TXT", "b.txt"}, {"X (1).txt"}), QString("x (1)|x (2)|x (2).TXT|x (3).txt"));
        QCOMPARE(go("%1 %3.txt", {"a.txt"}), QString("%1 %3 (1).txt"));
    }
    void thumbnails()
    {
        const QString dir = "D:\\Pictures";
        for (int i = 0; i < 400; ++i)
            m->put(dir + QStringLiteral("\\p%1.png").arg(i, 3, 10, QLatin1Char('0')), "x");
        m->put(dir + "\\a.txt", "text");
        m->put(dir + "\\b.png", ""); // empty: no picture, and nobody asks
        auto w = open(dir);
        FolderView *v = w->view();
        FileList *l = v->list();
        QTRY_COMPARE(v->count(), 402);
        l->grab();
        QTest::qWait(150);
        QVERIFY(m->pictured.isEmpty()); // small icons
        QVERIFY(run(w.get(), "viewLargeIcons"));
        QTRY_VERIFY(l->hasThumbnail(u(dir + "\\p000.png")));
        const QStringList first = m->pictured.value(0);
        QVERIFY2(first.size() > 5 && first.size() < 100, qPrintable(QString::number(first.size()))); // only what the user sees
        QVERIFY(first.contains("a.txt") && !first.contains("b.png"));
        QTRY_VERIFY(l->hasThumbnail(u(dir + u'\\' + first.last())));
        shot(w.get(), "thumbnails");
        // The whole picture, in the middle: this one is twice as wide as high.
        const QRect cell = l->visualRect(l->model()->index(2, 0));
        const QImage seen = l->viewport()->grab().toImage();
        const int x = cell.center().x(), top = cell.y() + l->layout().pictureAt.y(), size = l->look().picture;
        QCOMPARE(seen.pixelColor(x, top + size / 2), QColor(Qt::red));
        QVERIFY(seen.pixelColor(x, top + size / 8) != QColor(Qt::red));
        // The text file has none, and nobody asks again.
        QTest::qWait(200);
        const qsizetype calls = m->pictured.size();
        l->viewport()->update();
        QTest::qWait(200);
        QCOMPARE(m->pictured.size(), calls);
        // A jump asks for the new ones, not for all between.
        l->scrollToBottom();
        QTRY_VERIFY(l->hasThumbnail(u(dir + "\\p399.png")));
        QVERIFY(!l->hasThumbnail(u(dir + "\\p200.png")));
        l->scrollToTop();
        QTest::qWait(200);
        QVERIFY(!m->pictured.last().contains("p000.png")); // the list kept it
        // Another folder in the middle of the work: no answer comes for the first one.
        m->delay = 20;
        l->verticalScrollBar()->setValue(l->verticalScrollBar()->maximum() / 2);
        l->grab();
        QTRY_VERIFY(m->running > 0);
        v->open(u(Docs));
        QTRY_COMPARE(v->url(), u(Docs));
        QTRY_COMPARE(m->running, 0);
        m->delay = 0;
        v->setThumbnails(false, false);
        v->open(u(dir));
        QTRY_COMPARE(v->count(), 402);
        m->pictured.clear();
        l->grab();
        QTest::qWait(150);
        QVERIFY(m->pictured.isEmpty());
        QVERIFY(!l->hasThumbnail(u(dir + "\\p000.png")));
    }
    // Windows hides the bin in the pane.
    void whereTheBinIs()
    {
        auto w = open(Docs);
        auto tick = [&](const char *text) -> int {
            QMenu menu;
            w->fillNavMenu(&menu);
            for (QAction *a : menu.actions())
                if (a->text() == QLatin1String(text))
                    return a->isChecked();
            return -1;
        };
        QCOMPARE(tick("Show Recycle Bin"), 0);
        QVERIFY(run(w.get(), "navBin"));
        QCOMPARE(w->navPane()->shownNames().last(), QString("Recycle Bin"));
        QCOMPARE(tick("Show Recycle Bin"), 1);
        QCOMPARE(open(Docs)->navPane()->shownNames().last(), QString("Recycle Bin")); // a new window too
        // Its row goes while it is the current row.
        const int row = w->navPane()->shownNames().size() - 1;
        QTest::mouseClick(w->navPane()->viewport(), Qt::LeftButton, {}, w->navPane()->rowRect(row).center());
        QTRY_COMPARE(w->view()->url(), Location::recycleBin());
        QVERIFY(run(w.get(), "navBin"));
        QCOMPARE(w->navPane()->shownNames().last(), QString("Network"));
        w->navPane()->grab();
    }
    void recycleBin()
    {
        const QString dir = "C:\\del";
        m->putFolder(dir + "\\sub");
        for (const char *n : {"a.txt", "b.txt", "c.txt"})
            m->put(dir + "\\" + n, "text");
        auto w = open(dir);
        FolderView *v = w->view();
        QTRY_COMPARE(v->count(), 4);
        for (const char *id : {"restore", "restoreAll", "emptyBin"})
            QVERIFY2(!w->commands()->isEnabled(id), id);
        QVERIFY(run(w.get(), "selectAll"));
        QVERIFY(run(w.get(), "delete"));
        QTRY_COMPARE(v->count(), 0);

        v->open(Location::recycleBin());
        QTRY_COMPARE(v->count(), 4);
        QCOMPARE(v->title(), QString("Recycle Bin"));
        FileList *l = v->list();
        QStringList heads;
        for (const ColumnState &c : l->columns())
            if (c.shown)
                heads << Columns::name(c.column);
        QCOMPARE(heads, QStringList({"Name", "Original Location", "Date Deleted", "Size", "Type", "Date modified"}));
        QCOMPARE(l->model()->index(1, FileTable::Original).data().toString(), dir);
        QVERIFY(l->model()->index(1, FileTable::Deleted).data().toString().startsWith("06/05/2026"));
        shot(w.get(), "bin");
        // Nothing here opens, changes its name or takes a new file.
        v->selectName("sub");
        l->setCurrentIndex(l->model()->index(0, 0));
        for (const char *id : {"rename", "copy", "newFolder", "paste", "pin", "openInNewWindow", "terminal"})
            QVERIFY2(!w->commands()->isEnabled(id), id);
        m->calls.clear();
        QTest::keyClick(l, Qt::Key_Return);
        QCOMPARE(v->url(), Location::recycleBin());
        QVERIFY(m->calls.value(0).startsWith("properties "));
        QMenu one, none;
        w->fillMenu(&one, true, false);
        QCOMPARE(texts(one), QString("Restore|-|Cut|-|Delete|-|Properties"));
        w->fillMenu(&none, false, false);
        QVERIFY2(texts(none).contains("|-|Empty Recycle Bin|Restore all items|-|"), qPrintable(texts(none)));
        // Other places can change now, and the bin stays.
        Q_EMIT m->placesChanged();
        QCOMPARE(v->count(), 4);

        l->setCurrentIndex(l->model()->index(1, 0));
        QVERIFY(run(w.get(), "restore"));
        QTRY_COMPARE(v->count(), 3);
        QVERIFY(m->has(dir + "\\a.txt"));
        l->setCurrentIndex(l->model()->index(1, 0));
        m->calls.clear();
        QVERIFY(run(w.get(), "delete")); // for ever, because it is in the bin
        QTRY_COMPARE(v->count(), 2);
        QVERIFY(m->calls.value(0).startsWith("delete "));
        QVERIFY(run(w.get(), "restoreAll"));
        QTRY_COMPARE(v->count(), 0);
        QVERIFY(m->has(dir + "\\c.txt") && m->has(dir + "\\sub") && !m->has(dir + "\\b.txt"));
        QVERIFY(!w->commands()->isEnabled("emptyBin"));
        v->open(u(dir));
        QTRY_COMPARE(v->count(), 3);
        v->selectName("c.txt");
        QVERIFY(run(w.get(), "delete"));
        QTRY_COMPARE(v->count(), 2);
        v->open(Location::recycleBin());
        QTRY_COMPARE(v->count(), 1);
        QVERIFY(run(w.get(), "emptyBin"));
        QTRY_COMPARE(v->count(), 0);
    }
    void replaceOrSkip()
    {
        auto w = open(Docs);
        NameConflict c;
        c.name = "<b>a.txt";
        c.from = "C:\\from";
        c.to = "D:\\to";
        c.newSize = 2048;
        c.oldSize = 10;
        c.oldTime = QDateTime(QDate(2024, 1, 2), QTime(3, 4));
        c.newTime = c.oldTime.addDays(1);
        c.more = true;
        QList<ConflictAnswer> got;
        auto ask = [&] {
            QVERIFY(m->onConflict);
            m->onConflict(c, w.get(), [&](ConflictAnswer a) { got << a; });
        };
        ask();
        QPointer<ConflictDialog> d = w->findChild<ConflictDialog *>();
        QVERIFY(d && d->isVisible());
        shot(d, "conflict");
        QCOMPARE(d->focusWidget(), d->button(ConflictAnswer::Replace));
        QStringList said;
        for (QLabel *l : d->findChildren<QLabel *>())
            said << l->text();
        QVERIFY2(said.contains("The destination already has a file named \"<b>a.txt\""), qPrintable(said.join(u'|')));
        d->forAll()->setChecked(true);
        d->button(ConflictAnswer::KeepBoth)->click();
        QTRY_VERIFY(!d);
        QCOMPARE(got.size(), 1); // one answer, and none when the window goes
        QCOMPARE(got[0].what, ConflictAnswer::KeepBoth);
        QVERIFY(got[0].forAll);
        c.more = false;
        ask();
        d = w->findChild<ConflictDialog *>();
        QVERIFY(!d->forAll()->isVisible());
        QTest::keyClick(d, Qt::Key_Escape);
        QTRY_COMPARE(got.size(), 2);
        QCOMPARE(got[1].what, ConflictAnswer::Cancel);
    }
    void newMenu()
    {
        const QString dir = "C:\\made";
        m->putFolder(dir);
        m->put(dir + "\\new text document.txt"); // one name in Windows
        auto w = open(dir);
        QTRY_COMPARE(w->view()->count(), 1);
        QMenu menu;
        w->fillMenu(&menu, false, false);
        QMenu *make = nullptr;
        for (QAction *a : menu.actions())
            if (a->text() == QLatin1String("New"))
                make = a->menu();
        QVERIFY(make && make->isEnabled());
        QCOMPARE(texts(*make), QString("Folder|Shortcut|-|Text Document|Letter && envelope"));
        auto editor = [&] { return w->view()->list()->viewport()->findChild<QLineEdit *>(); };
        make->actions()[3]->trigger();
        QTRY_VERIFY(editor());
        QCOMPARE(editor()->text(), QString("New Text Document (2).txt"));
        QTRY_COMPARE(editor()->selectedText(), QString("New Text Document (2)"));
        QTest::keyClick(editor(), Qt::Key_Escape);
        QVERIFY(m->has(dir + "\\New Text Document (2).txt"));
        QVERIFY(run(w.get(), "undo"));
        QTRY_VERIFY(!m->has(dir + "\\New Text Document (2).txt"));
        // A shortcut asks for the place.
        for (const char *text : {"C:\\Users", "no such file"}) {
            make->actions()[1]->trigger();
            QInputDialog *d = nullptr;
            QTRY_VERIFY((d = w->findChild<QInputDialog *>()));
            d->setTextValue(QString::fromLatin1(text));
            d->accept();
            QTRY_VERIFY(!w->findChild<QInputDialog *>());
        }
        QTRY_COMPARE(w->view()->count(), 2);
        QMessageBox *box = nullptr;
        QTRY_VERIFY((box = w->findChild<QMessageBox *>()));
        QVERIFY(box->text().contains("no such file"));
        box->close();
        // This PC holds no new files.
        w->view()->open(Location::thisPc());
        QMenu pc;
        w->fillMenu(&pc, false, false);
        for (QAction *a : pc.actions())
            QVERIFY(a->text() != QLatin1String("New") || !a->isEnabled());
    }
    void renameManyAndTab()
    {
        const QString dir = "C:\\names";
        m->putFolder(dir);
        for (const char *n : {"a.txt", "b.txt", "c.txt", "d.txt", "e.txt"})
            m->put(dir + "\\" + n);
        auto w = open(dir);
        FolderView *v = w->view();
        QTRY_COMPARE(v->count(), 5);
        FileList *l = v->list();
        QPointer<QLineEdit> old;
        auto editor = [&]() -> QLineEdit * {
            for (auto *e : l->viewport()->findChildren<QLineEdit *>())
                if (e != old && e->isVisible())
                    return e;
            return nullptr;
        };
        auto type = [&](const QString &text, Qt::Key key, Qt::KeyboardModifiers with = {}) {
            QLineEdit *e = editor();
            if (!text.isNull())
                e->setText(text);
            old = e;
            QTest::keyClick(e, key, with);
        };
        // Tab: the next file, and from the last one to the first.
        v->selectName("d.txt");
        QVERIFY(run(w.get(), "rename"));
        QTRY_VERIFY(editor());
        type("d2.txt", Qt::Key_Tab);
        QTRY_VERIFY(editor());
        QCOMPARE(editor()->text(), QString("e.txt"));
        QTRY_VERIFY(m->has(dir + "\\d2.txt"));
        type({}, Qt::Key_Tab);
        QTRY_VERIFY(editor());
        QCOMPARE(editor()->text(), QString("a.txt"));
        type({}, Qt::Key_Backtab, Qt::ShiftModifier);
        QTRY_VERIFY(editor());
        QCOMPARE(editor()->text(), QString("e.txt"));
        type("", Qt::Key_Tab); // no name: no change
        QTRY_VERIFY(editor());
        QCOMPARE(editor()->text(), QString("a.txt"));
        type({}, Qt::Key_Escape);
        QVERIFY(m->has(dir + "\\e.txt"));

        // Many: the numbers start at the file with the editor.
        l->selectAll();
        l->selectionModel()->setCurrentIndex(l->model()->index(2, 0), QItemSelectionModel::NoUpdate);
        QVERIFY(run(w.get(), "rename"));
        QTRY_VERIFY(editor());
        QCOMPARE(editor()->text(), QString("c.txt"));
        QCOMPARE(v->selectedItems().size(), 5);
        type("x.txt", Qt::Key_Return);
        QTRY_COMPARE(names(v), QStringList({"x (1).txt", "x (2).txt", "x (3).txt", "x (4).txt", "x (5).txt"}));
        QCOMPARE(l->currentIndex().data().toString(), QString("x (1).txt"));
        QCOMPARE(v->selectedItems().size(), 5);
        QVERIFY(run(w.get(), "undo"));
        QTRY_COMPARE(names(v), QStringList({"a.txt", "b.txt", "c.txt", "d2.txt", "e.txt"}));

        // Tab after many waits for the new names.
        l->selectAll();
        l->selectionModel()->setCurrentIndex(l->model()->index(0, 0), QItemSelectionModel::NoUpdate);
        QVERIFY(run(w.get(), "rename"));
        QTRY_VERIFY(editor());
        type("y.txt", Qt::Key_Tab);
        QTRY_VERIFY(editor());
        QCOMPARE(editor()->text(), QString("y (2).txt"));
        QCOMPARE(v->selectedItems().size(), 1);
        type("one.txt", Qt::Key_Return); // only this one now
        QTRY_VERIFY(m->has(dir + "\\one.txt"));
        QVERIFY(m->has(dir + "\\y (1).txt") && m->has(dir + "\\y (3).txt"));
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
        w->view()->selectName("b.txt");
        QMenu file(w.get()), folder(w.get());
        w->fillMenu(&file, true, true);
        QCOMPARE(texts(file), QString("Open|Open with Notepad|-|Compress|-|Cut|Copy|Copy path|-|Delete|Rename|-|Properties"));
        file.actions().at(3)->trigger();
        QCOMPARE(m->calls.last(), "compress " + Docs + "\\b.txt");
        w->view()->selectName("Sub 2");
        w->fillMenu(&folder, true, false);
        QCOMPARE(texts(folder), QString("Open|Open in new window|Pin to Quick access|-|Compress|-|Cut|Copy|-|Delete|Rename|-|Properties"));
    }

    // The rows of the navigation pane, and the state of each.
    void currentRowIsTheClickedRow()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->activateWindow();
        NavPane *n = w->navPane();
        n->setPinned({u(Docs)});
        QCOMPARE(n->shownNames().mid(0, 5), QStringList({"Quick access", "Documents", "This PC", "Desktop", "Documents"}));
        QCOMPARE(n->currentRow(), 4); // no click: the row of the tree
        for (int row : {1, 4, 0, 2, 1}) {
            QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(row).center());
            const QUrl url = row == 0 ? Location::quickAccess() : row == 2 ? Location::thisPc() : u(Docs);
            QTRY_COMPARE(w->view()->url(), url);
            QCOMPARE(n->currentRow(), row);
        }
        w->view()->open(u("D:\\")); // from another place
        QTRY_COMPARE(w->view()->url(), u("D:\\"));
        QCOMPARE(n->shownNames().at(n->currentRow()), QString("Data (D:)"));
        QVERIFY(run(w.get(), "back"));
        QTRY_COMPARE(w->view()->url(), u(Docs));
        QCOMPARE(n->currentRow(), 4); // only a click makes the row in Quick access current
        QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(1).center());
        QCOMPARE(n->currentRow(), 1);
        w->view()->open(u("D:\\"));
        QTRY_COMPARE(w->view()->url(), u("D:\\"));
        w->view()->open(u(Docs)); // as a link does
        QTRY_COMPARE(w->view()->url(), u(Docs));
        QCOMPARE(n->currentRow(), 4);
        QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(1).center());
        n->setPinned({}); // the clicked row goes
        QCOMPARE(n->shownNames().at(n->currentRow()), QString("Documents"));
        n->setPinned({u(Docs + "\\Sub 2")}); // a folder that only Quick access shows
        w->view()->open(u(Docs + "\\Sub 2"));
        QTRY_COMPARE(w->view()->url(), u(Docs + "\\Sub 2"));
        QCOMPARE(n->currentRow(), 1);
    }
    // One click changes the current row one time, also when the folder is slow.
    void currentRowDoesNotFlicker()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        NavPane *n = w->navPane();
        n->setPinned({u(Docs), u("C:\\Users\\Ann\\Desktop")});
        QCOMPARE(n->shownNames().mid(0, 6), QStringList({"Quick access", "Documents", "Desktop", "This PC", "Desktop", "Documents"}));
        struct Look : QObject { // each row that was current at a paint
            NavPane *n;
            QList<int> rows;
            bool eventFilter(QObject *, QEvent *e) override
            {
                if (e->type() == QEvent::Paint && (rows.isEmpty() || rows.last() != n->currentRow()))
                    rows.append(n->currentRow());
                return false;
            }
        } look;
        look.n = n;
        n->viewport()->installEventFilter(&look);
        m->delay = 60;
        const auto click = [&](int row) { QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(row).center()); };
        for (int row : {1, 2, 1, 5, 4, 1}) {
            look.rows.clear();
            click(row);
            QCOMPARE(n->currentRow(), row); // at once
            QTRY_COMPARE(w->view()->url(), row == 1 || row == 5 ? u(Docs) : u("C:\\Users\\Ann\\Desktop"));
            QTest::qWait(80);
            QCOMPARE(look.rows, QList<int>({row}));
        }
        // A search in the old folder closes when the new folder opens.
        w->view()->setSearch("b");
        look.rows.clear();
        click(2);
        QTRY_COMPARE(w->view()->url(), u("C:\\Users\\Ann\\Desktop"));
        QTest::qWait(80);
        QCOMPARE(look.rows, QList<int>({2}));
        // The folder does not open: the row before the click is current again.
        m->failNext = "No.";
        click(1);
        QCOMPARE(n->currentRow(), 1);
        QMessageBox *box = nullptr;
        QTRY_VERIFY((box = w->findChild<QMessageBox *>()));
        box->close();
        QCOMPARE(n->currentRow(), 2);
        QCOMPARE(w->view()->url(), u("C:\\Users\\Ann\\Desktop"));
    }
    void currentRowColours_data()
    {
        QTest::addColumn<bool>("dark");
        QTest::addColumn<QStringList>("colours"); // fill and edge: focus here, pointer on it, focus in the files
        QTest::newRow("dark") << true << QStringList{"#626262", "#383838", "#777777", "#383838", "#333333", "#1d1d1d"};
        QTest::newRow("light") << false << QStringList{"#cde8ff", "#cde8ff", "#cce8ff", "#99d1ff", "#d9d9d9", "#d9d9d9"};
    }
    void currentRowColours()
    {
        QFETCH(bool, dark);
        QFETCH(QStringList, colours);
        auto w = open(Docs, dark);
        QTRY_COMPARE(w->view()->count(), 4);
        w->activateWindow();
        NavPane *n = w->navPane();
        n->setPinned({u(Docs)});
        QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(1).center());
        QTRY_COMPARE(w->view()->count(), 4);
        QTRY_VERIFY(n->hasFocus());
        QStringList got;
        auto read = [&] {
            const QImage im = n->viewport()->grab().toImage();
            const QRect r = n->rowRect(1);
            got << im.pixelColor(r.x() + 3, r.y() + 3).name() << im.pixelColor(r.x(), r.y() + 5).name();
            QCOMPARE(im.pixelColor(r.right(), r.y() + 5).name(), got.last());
            QCOMPARE(im.pixelColor(r.x() + 5, r.y()).name(), got.last());
            QCOMPARE(im.pixelColor(r.x() + 5, r.bottom()).name(), got.last());
        };
        const QPoint away = n->rowRect(4).center();
        QTest::mouseMove(n->viewport(), away);
        read();
        QTest::mouseMove(n->viewport(), n->rowRect(1).center());
        read();
        QTest::mouseMove(n->viewport(), away);
        w->view()->setFocus();
        QTRY_VERIFY(w->view()->list()->hasFocus());
        read();
        QCOMPARE(got, colours);
        shot(w.get(), dark ? "nav-dark" : "nav-light");
    }
    void keysInTheNavigationPane()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->activateWindow();
        NavPane *n = w->navPane();
        n->setPinned({u(Docs)});
        QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(0).center());
        QTRY_VERIFY(n->hasFocus());
        QTest::keyClick(n, Qt::Key_Down);
        QTRY_COMPARE(w->view()->url(), u(Docs));
        QCOMPARE(n->currentRow(), 1);
        QTest::keyClick(n, Qt::Key_Right);
        QTRY_COMPARE(n->shownNames().mid(1, 3), QStringList({"Documents", "Sub 2", "Sub 10"}));
        QTest::keyClick(n, Qt::Key_Left);
        QCOMPARE(n->shownNames().at(2), QString("This PC"));
        QTest::keyClick(n, Qt::Key_Left);
        QTRY_COMPARE(w->view()->url(), Location::quickAccess());
        QVERIFY(n->hasFocus());
    }
    // This PC is a list as each folder, but its items belong to the system.
    void thisPcIsAFolder()
    {
        m->space.insert(u("C:\\"), {1000ull << 30, 50ull << 30});
        m->space.insert(u("D:\\"), {2000ull << 30, 703ull << 30});
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->open(Location::thisPc());
        QCOMPARE(w->view()->kind(), FolderView::Kind::ThisPc);
        QVERIFY(m->calls.contains("refresh the disks"));
        FileList *l = w->view()->list();
        QCOMPARE(l->look(), Looks::Tiles);
        QCOMPARE(w->view()->count(), 4);
        w->resize(1086, 633);
        shot(w.get(), "this-pc-tiles");
        // None of these can touch Documents or a disk, by a command or by its function.
        for (int row = 0; row < 4; ++row) {
            l->setCurrentIndex(l->model()->index(row, 0));
            QCOMPARE(w->view()->selectedItems().size(), 1);
            for (const char *id : {"cut", "delete", "deletePermanently", "rename", "newFolder", "paste"})
                QVERIFY2(!w->commands()->isEnabled(id), id);
            for (const char *id : {"open", "copy", "properties", "selectAll", "invertSelection", "refresh", "pin"})
                QVERIFY2(w->commands()->isEnabled(id) || (QLatin1String(id) == "pin" && w->commands()->isEnabled("unpin")), id);
        }
        l->selectAll();
        m->calls.clear();
        w->view()->remove(true);
        w->view()->remove(false);
        w->view()->copy(true);
        w->view()->rename();
        QVERIFY2(m->calls.isEmpty(), qPrintable(m->calls.join(u'\n')));
        QVERIFY(!l->findChild<QLineEdit *>());
        // Its menus.
        auto texts = [&](bool onFile) {
            QMenu menu;
            w->fillMenu(&menu, onFile, false);
            QStringList out;
            for (const QAction *a : menu.actions())
                out << (a->isSeparator() ? QString("-") : a->text());
            return out;
        };
        l->setCurrentIndex(l->model()->index(3, 0));
        const QStringList disk = texts(true);
        for (const char *no : {"Cut", "Delete", "Rename"})
            QVERIFY2(!disk.contains(QLatin1String(no)), no);
        QVERIFY(disk.contains("Open") && disk.contains("Copy") && disk.contains("Properties"));
        // The order: by its own columns.
        QVERIFY(w->commands()->isEnabled("sortFree") && !w->commands()->isEnabled("sortDate"));
        QVERIFY(run(w.get(), "sortFree"));
        QVERIFY(run(w.get(), "sortDown"));
        QCOMPARE(l->model()->index(2, 0).data().toString(), QString("Data (D:)"));
        // The view is remembered for This PC alone.
        QVERIFY(run(w.get(), "viewDetails"));
        shot(w.get(), "this-pc-details");
        w->view()->open(u(Docs));
        QTRY_COMPARE(w->view()->url(), u(Docs));
        QVERIFY(run(w.get(), "viewLargeIcons"));
        auto later = open(Docs);
        QTRY_COMPARE(later->view()->url(), u(Docs));
        QCOMPARE(later->view()->look(), Looks::LargeIcons);
        QVERIFY(!later->commands()->isEnabled("sortFree"));
        later->view()->open(Location::thisPc());
        QCOMPARE(later->view()->look(), Looks::Details);
        QCOMPARE(later->view()->look(FolderView::Kind::QuickAccess), Looks::Tiles);
        // Enter opens a disk, and Back comes here again with no current row.
        l = later->view()->list();
        l->setCurrentIndex(l->model()->index(2, 0));
        const QUrl to = later->view()->selectedItems().first().target;
        Q_EMIT l->activated(l->currentIndex());
        QTRY_COMPARE(later->view()->url(), to);
        QVERIFY(run(later.get(), "back"));
        QTRY_COMPARE(later->view()->url(), Location::thisPc());
        QVERIFY(later->view()->selectedItems().isEmpty());
    }
    void dragsFromThisPcMakeLinks()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->open(Location::thisPc());
        FileList *l = w->view()->list();
        l->grab();
        const QPoint at = l->visualRect(l->model()->index(1, 0)).topLeft() + QPoint(20, 20);
        m->calls.clear();
        QTest::mousePress(l->viewport(), Qt::LeftButton, {}, at);
        for (int i = 1; i < 5; ++i) {
            QMouseEvent e(QEvent::MouseMove, at + QPoint(i * 8, 0), l->viewport()->mapToGlobal(at + QPoint(i * 8, 0)), Qt::NoButton, Qt::LeftButton, {});
            QApplication::sendEvent(l->viewport(), &e);
        }
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, {}, at + QPoint(32, 0));
        QCOMPARE(m->calls.filter("drag files").size(), 0);
        QCOMPARE(m->calls.filter("drag ").size(), 1);
        // A drop on the empty part does nothing, and on an item it goes there.
        QVERIFY(!sendFiles(l->viewport(), QEvent::DragMove, {l->viewport()->width() - 20, l->viewport()->height() - 20}, {u(Docs + "\\a.tar")}));
        QVERIFY(sendFiles(l->viewport(), QEvent::DragEnter, l->visualRect(l->model()->index(0, 0)).center(), {u(Docs + "\\a.tar")}));
    }
    void quickAccessIsAPlace()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->open(Location::quickAccess());
        QCOMPARE(w->windowTitle(), QString("Quick access"));
        QCOMPARE(w->view()->count(), int(w->pinned().size()));
        QVERIFY(!w->commands()->isEnabled("up"));
        QCOMPARE(m->toText(Location::quickAccess()), QString("Quick access"));
        QCOMPARE(m->fromText("quick access", {}), Location::quickAccess());
        QCOMPARE(m->fromText(Location::quickAccess().toString(), u(Docs)), Location::quickAccess()); // what a link holds
    }

    void pinsFromMenusStay()
    {
        const QUrl sub = u(Docs + "\\Sub 2");
        {
            auto w = open(Docs), other = open(Docs);
            QTRY_COMPARE(w->view()->count(), 4);
            const QList<QUrl> first = w->pinned();
            w->view()->selectName("Sub 2");
            QVERIFY(!w->commands()->isEnabled("unpin"));
            QVERIFY(run(w.get(), "pin"));
            QCOMPARE(w->pinned(), first + QList<QUrl>{sub});
            QCOMPARE(other->navPane()->pinned(), w->pinned()); // each window shows it
            QVERIFY(!w->commands()->isEnabled("pin"));
            w->view()->selectName("b.txt");
            QVERIFY(!w->commands()->isEnabled("pin")); // a file
        }
        {
            auto w = open(Docs);
            QTRY_COMPARE(w->view()->count(), 4);
            NavPane *n = w->navPane();
            QCOMPARE(n->pinned().last(), sub);
            const int row = int(n->pinned().size());
            QMenu quick, pin, disk;
            n->fillMenu(&quick, 0);
            QCOMPARE(texts(quick), QString("Collapse|-|Pin current folder to Quick access|Open in new window"));
            n->fillMenu(&pin, row);
            QCOMPARE(texts(pin), QString("Expand|-|Open in new window|Unpin from Quick access|-|Copy|-|Properties"));
            pin.actions().at(3)->trigger();
            QVERIFY(!w->pinned().contains(sub));
            pin.actions().last()->trigger(); // Properties
            QTRY_COMPARE(m->calls.last(), "properties " + Docs + "\\Sub 2");
            pin.actions().at(5)->trigger();
            QTRY_VERIFY(m->clipboardHasFiles());
            n->fillMenu(&disk, int(n->shownNames().indexOf("Local Disk (C:)")));
            QCOMPARE(texts(disk), QString("Expand|-|Open in new window|Pin to Quick access|-|Copy|-|Properties"));
            w->view()->open(sub);
            QTRY_COMPARE(w->view()->url(), sub);
            QVERIFY(!quick.actions().at(2)->isEnabled()); // it was a pinned folder
            QMenu again;
            n->fillMenu(&again, 0);
            again.actions().at(2)->trigger();
            QCOMPARE(w->pinned().last(), sub);
            w->navPane()->pinsChanged({});
        }
        auto w = open(Docs);
        QCOMPARE(w->pinned(), QList<QUrl>()); // the user removed all: they do not come back
    }

    // What each drag starts, and what each target does with it.
    void dragsStart()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        NavPane *n = w->navPane();
        n->setPinned({u(Docs)});
        auto pull = [](QWidget *from, QPoint at) {
            QTest::mousePress(from, Qt::LeftButton, {}, at);
            for (int i : {1, 15, 30}) {
                QMouseEvent e(QEvent::MouseMove, QPointF(at + QPoint(i, 0)), from->mapToGlobal(QPointF(at + QPoint(i, 0))), Qt::NoButton, Qt::LeftButton, {});
                QApplication::sendEvent(from, &e);
            }
            QTest::mouseRelease(from, Qt::LeftButton, {}, at + QPoint(30, 0));
        };
        m->calls.clear();
        AddressBar *bar = w->addressRow()->bar();
        pull(bar, bar->iconRect().center());
        pull(n->viewport(), n->rowRect(0).center());
        pull(n->viewport(), n->rowRect(1).center());
        QCOMPARE(m->calls, QStringList({"drag " + Docs, "drag Quick access", "drag " + Docs}));
        QCOMPARE(w->view()->url(), u(Docs)); // a drag is no click
        QVERIFY(!bar->isEditing());
        QCOMPARE(m->dragHotSpot, QPoint(52, 93));
        const QImage im = m->dragPicture.toImage();
        QCOMPARE(im.size(), QSize(108, 108));
        // On the background of each theme, as the captures.
        auto on = [&](QPoint p, const QColor &back) {
            QImage one(1, 1, QImage::Format_RGB32);
            one.fill(back);
            QPainter(&one).drawImage(QPoint(0, 0), im, QRect(p, QSize(1, 1)));
            return one.pixelColor(0, 0);
        };
        near(on({14, 0}, 0x202020), 0x4b636e);
        near(on({14, 0}, Qt::white), 0xdbf3fe);
        near(on({14, 104}, 0x202020), 0x171717);
        near(on({14, 104}, Qt::white), 0xbababa);
        near(on({2, 101}, 0x202020), 0x52646d);
        near(on({2, 101}, Qt::white), 0xe2f4fd);
        QTest::mouseClick(bar, Qt::LeftButton, {}, bar->iconRect().center()); // but a click is a click
        QVERIFY(bar->isEditing());
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty())
            im.save(d + "/drag-picture.png");
    }
    void dropsInTheNavigationPane()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        const QUrl desk = u(Ann + "\\Desktop"), docs = u(Docs), sub = u(Docs + "\\Sub 2");
        w->navPane()->pinsChanged({desk, docs});
        NavPane *n = w->navPane();
        QWidget *v = n->viewport();
        auto at = [&](int row, int y) { return QPoint(90, n->rowRect(row).y() + y); };
        auto label = [&] { return DragLabel::of(w.get()) && DragLabel::of(w.get())->isVisible() ? DragLabel::of(w.get())->text() : QString(); };

        QVERIFY(send(v, QEvent::DragEnter, at(0, 12), {sub}));
        QCOMPARE(label(), QString("Pin to Quick access"));
        QCOMPARE(n->insertLine(), -1);
        QVERIFY(send(v, QEvent::DragMove, at(1, 1), {sub})); // above the first pin
        QCOMPARE(label(), QString("Pin to Quick access"));
        QCOMPARE(n->insertLine(), n->rowRect(1).y());
        const QImage im = v->grab().toImage();
        const int y = n->insertLine();
        for (int x : {32, 33, 100, v->width() - 7})
            QCOMPARE(im.pixelColor(x, y).name(), QString("#000000"));
        QCOMPARE(im.pixelColor(32, y - 2).name(), QString("#000000"));
        QVERIFY(im.pixelColor(34, y - 1).name() != "#000000");
        QVERIFY(im.pixelColor(31, y).name() != "#000000");
        // The label: from the pointer, 11 right and 13 down.
        QCOMPARE(DragLabel::of(w.get())->pos(), v->mapTo(w.get(), at(1, 1)) + QPoint(11, 13));
        QCOMPARE(DragLabel::of(w.get())->height(), 20);
        shot(w.get(), "drag-pin");
        QVERIFY(send(v, QEvent::DragMove, at(1, 12), {sub}));
        QCOMPARE(label(), QString("Create link in Desktop"));
        QCOMPARE(n->insertLine(), -1);
        QCOMPARE(v->grab().toImage().pixelColor(3, n->rowRect(1).y() + 3).name(), QString("#626262"));
        shot(w.get(), "drag-link-nav");
        QVERIFY(!send(v, QEvent::DragMove, at(3, 12), {sub})); // This PC is no folder
        QCOMPARE(label(), QString());
        QVERIFY(!send(v, QEvent::DragMove, at(0, 12), {Location::quickAccess()})); // nothing goes in itself
        QVERIFY(!send(v, QEvent::DragMove, at(0, 12), {})); // a drag of another program
        // Esc: the system ends the drag, and the widget gets only a leave.
        send(v, QEvent::DragMove, at(1, 1), {sub});
        QDragLeaveEvent leave;
        QApplication::sendEvent(v, &leave);
        QCOMPARE(label(), QString());
        QCOMPARE(n->insertLine(), -1);
        QCOMPARE(w->pinned(), QList<QUrl>({desk, docs}));

        QVERIFY(send(v, QEvent::Drop, at(2, 0), {sub})); // between the two
        QCOMPARE(w->pinned(), QList<QUrl>({desk, sub, docs}));
        QVERIFY(send(v, QEvent::Drop, at(3, 23), {desk})); // below the last one
        QCOMPARE(w->pinned(), QList<QUrl>({sub, docs, desk}));
        QVERIFY(send(v, QEvent::Drop, at(1, 0), {docs}));
        QCOMPARE(w->pinned(), QList<QUrl>({docs, sub, desk}));
        QVERIFY(send(v, QEvent::Drop, at(0, 12), {docs})); // on "Quick access": the end
        QCOMPARE(w->pinned(), QList<QUrl>({sub, desk, docs}));
        QCOMPARE(open(Docs)->pinned(), w->pinned()); // after a restart too
        QVERIFY(send(v, QEvent::Drop, at(2, 12), {sub}));
        QTRY_VERIFY(m->has(Ann + "\\Desktop\\Sub 2 - Shortcut"));
    }
    void filesStartADrag()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        FileList *l = w->view()->list();
        QWidget *v = l->viewport();
        auto name = [&](int r) { return l->visualRect(l->model()->index(r, 0)).topLeft() + QPoint(30, 10); };
        auto pull = [&](int r, int far, Qt::MouseButton b, Qt::KeyboardModifiers keys = {}) {
            m->calls.clear();
            QTest::mousePress(v, b, keys, name(r));
            for (int i : {1, far}) {
                QMouseEvent e(QEvent::MouseMove, QPointF(name(r) + QPoint(i, 0)), v->mapToGlobal(QPointF(name(r) + QPoint(i, 0))), Qt::NoButton, b, keys);
                QApplication::sendEvent(v, &e);
            }
            const QStringList out = m->calls.filter("drag");
            QTest::mouseRelease(v, b, keys, name(r) + QPoint(far, 0));
            return out;
        };
        const QStringList all = names(w->view());
        auto path = [&](int r) { return Docs + '\\' + all[r]; };
        QCOMPARE(pull(0, 3, Qt::LeftButton), QStringList()); // a click with a small move
        QCOMPARE(chosen(l), QList<int>{0});
        QCOMPARE(pull(2, 40, Qt::LeftButton), QStringList("drag files " + path(2)));
        QCOMPARE(chosen(l), QList<int>{2});
        QVERIFY(!m->lastDrag.oneFolder);
        QCOMPARE(m->lastDrag.from, QSet<QUrl>{u(Docs)});
        QCOMPARE(pull(0, 40, Qt::RightButton), QStringList("drag files with the right button " + path(0)));
        QVERIFY(m->lastDrag.oneFolder);
        // All selected files go, also with Ctrl, and they stay selected.
        for (const Qt::KeyboardModifiers keys : {Qt::KeyboardModifiers(), Qt::KeyboardModifiers(Qt::ControlModifier)}) {
            l->selectAll();
            QCOMPARE(pull(1, 40, Qt::LeftButton, keys), QStringList("drag files " + path(0) + "|" + path(1) + "|" + path(2) + "|" + path(3)));
            QCOMPARE(chosen(l), QList<int>({0, 1, 2, 3}));
        }
        const QImage im = m->dragPicture.toImage();
        QCOMPARE(im.pixelColor(45, 45).name(), QString("#0074cc")); // the count
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty())
            im.save(d + "/drag-files.png");
        // The empty part of a row starts a box, and no drag.
        l->clearSelection();
        m->calls.clear();
        dragTo(l, {l->visualRect(l->model()->index(1, 0)).right() - 5, name(1).y()}, {30, name(3).y()});
        QVERIFY(m->calls.filter("drag").isEmpty() && !l->selectionBox().isEmpty());
        QTest::mouseRelease(v, Qt::LeftButton, {}, {30, name(3).y()});
    }
    void newFilesAreSelected()
    {
        for (const char *n : {"\\Desktop\\one.txt", "\\Desktop\\two.txt", "\\Desktop\\Things\\x.txt"})
            m->put(Ann + QLatin1String(n), "n");
        const QList<QUrl> from{u(Ann + "\\Desktop\\one.txt"), u(Ann + "\\Desktop\\two.txt")};
        auto w = open(Docs);
        FolderView *v = w->view();
        QTRY_COMPARE(v->count(), 4);
        auto picked = [&] {
            QStringList out;
            for (const FileInfo &f : v->selectedItems())
                out << f.name;
            out.sort();
            return out.join(u'|');
        };
        QWidget *area = v->list()->viewport();
        const QPoint empty(area->width() - 20, area->height() - 20);
        v->selectName("b.txt");
        QCOMPARE(picked(), QString("b.txt"));
        QVERIFY(sendFiles(area, QEvent::Drop, empty, from, Qt::ControlModifier));
        QTRY_COMPARE(v->count(), 6);
        QTRY_COMPARE(picked(), QString("one.txt|two.txt"));
        QCOMPARE(v->list()->currentIndex().data(FileTable::FileRole).value<FileInfo>().name, QString("one.txt"));
        // A drop into a folder that is not open selects nothing.
        QVERIFY(sendFiles(area, QEvent::Drop, v->list()->rowRect(v->list()->model()->index(0, 0)).center(), from, Qt::ControlModifier));
        QTRY_VERIFY(m->has(Docs + "\\Sub 2\\two.txt"));
        QTRY_COMPARE(m->running, 0);
        QCOMPARE(picked(), QString("one.txt|two.txt"));
        // A paste. If the user selects a different file before the end, that one stays.
        FileInfo thing;
        thing.url = u(Ann + "\\Desktop\\Things\\x.txt");
        thing.name = "x.txt";
        m->putInClipboard({thing}, false);
        QVERIFY(run(w.get(), "paste"));
        QTRY_COMPARE(picked(), QString("x.txt"));
        m->remove(v->selectedItems(), true, w.get());
        QTRY_COMPARE(v->count(), 6);
        QVERIFY(run(w.get(), "paste"));
        v->selectName("b.txt");
        QTRY_COMPARE(v->count(), 7);
        QTRY_COMPARE(m->running, 0);
        QCOMPARE(picked(), QString("b.txt"));
    }
    // The pointer stands still at an edge, so the system sends no more moves.
    void aDragScrollsAtTheEdges()
    {
        for (int n = 100; n < 200; ++n)
            m->put(Docs + QStringLiteral("\\dir %1\\x.txt").arg(n));
        m->put(Ann + "\\Desktop\\one.txt", "n");
        auto w = open(Docs);
        FileList *l = w->view()->list();
        QTRY_COMPARE(w->view()->count(), 104);
        QWidget *v = l->viewport();
        QScrollBar *bar = l->verticalScrollBar();
        const std::unique_ptr<QMimeData> data(MemoryFiles::filesData({u(Ann + "\\Desktop\\one.txt")}, {}));
        auto to = [&](QEvent::Type type, QPoint at) {
            QDragEnterEvent enter(at, Qt::CopyAction | Qt::MoveAction, data.get(), Qt::LeftButton, Qt::NoModifier);
            QDragMoveEvent move(at, Qt::CopyAction | Qt::MoveAction, data.get(), Qt::LeftButton, Qt::NoModifier);
            QApplication::sendEvent(v, type == QEvent::DragEnter ? &enter : &move);
        };
        const int x = l->visualRect(l->model()->index(0, 0)).left() + 40, h = v->height();
        to(QEvent::DragEnter, {x, h / 2});
        to(QEvent::DragMove, {x, h - HeldDrag::Edge - 1});
        QTest::qWait(HeldDrag::Pause * 4);
        QCOMPARE(bar->value(), 0);
        to(QEvent::DragMove, {x, h - 3});
        const int row = l->dropRow().row();
        QTRY_VERIFY(bar->value() > 200);
        to(QEvent::DragMove, {x, h / 2}); // away from the edge
        const int at = bar->value();
        QTest::qWait(HeldDrag::Pause * 4);
        QCOMPARE(bar->value(), at);
        to(QEvent::DragMove, {x, h - 3});
        QTRY_COMPARE(bar->value(), bar->maximum());
        // The row that lights is the one below the pointer now.
        QCOMPARE(l->dropRow().row(), l->indexAt({x, h - 3}).data(FileTable::FileRole).value<FileInfo>().folder ? l->indexAt({x, h - 3}).row() : -1);
        QVERIFY(l->dropRow().row() != row);
        to(QEvent::DragMove, {x, 2});
        QTRY_COMPARE(bar->value(), 0);
        QCOMPARE(l->dropRow().row(), 0);
        to(QEvent::DragMove, {x, h - 3});
        QTRY_VERIFY(bar->value() > 0);
        QDragLeaveEvent leave;
        QApplication::sendEvent(v, &leave);
        const int end = bar->value();
        QTest::qWait(HeldDrag::Pause * 4);
        QCOMPARE(bar->value(), end);
    }
    void aDragOpensAFolderInTheNavigationPane()
    {
        m->put(Ann + "\\Desktop\\one.txt", "n");
        auto w = open(Docs);
        NavPane *n = w->findChild<NavPane *>();
        const int docs = int(n->shownNames().lastIndexOf("Documents"));
        QVERIFY(docs > 0 && !n->shownNames().contains("Sub 2"));
        const QList<QUrl> from{u(Ann + "\\Desktop\\one.txt")};
        const QPoint on = n->rowRect(docs).center(), other = n->rowRect(docs - 1).center();
        QElapsedTimer t;
        sendFiles(n->viewport(), QEvent::DragEnter, on, from);
        QTest::qWait(NavPane::OpenDelay / 2);
        sendFiles(n->viewport(), QEvent::DragMove, other, from); // the time starts again
        sendFiles(n->viewport(), QEvent::DragMove, on, from);
        t.start();
        QTest::qWait(NavPane::OpenDelay / 2);
        sendFiles(n->viewport(), QEvent::DragMove, on + QPoint(3, 0), from); // a small move on the same row does not
        QVERIFY(!n->shownNames().contains("Sub 2"));
        QTRY_VERIFY(n->shownNames().contains("Sub 2"));
        QVERIFY2(t.elapsed() >= NavPane::OpenDelay * 9 / 10 && t.elapsed() < NavPane::OpenDelay * 14 / 10, qPrintable(QString::number(t.elapsed())));
        QTest::qWait(NavPane::OpenDelay * 5 / 4);
        QVERIFY(n->shownNames().contains("Sub 2")); // it does not close again
        const qsizetype rows = n->shownNames().size();
        sendFiles(n->viewport(), QEvent::DragMove, other, from);
        QDragLeaveEvent leave;
        QApplication::sendEvent(n->viewport(), &leave);
        QTest::qWait(NavPane::OpenDelay * 5 / 4);
        QCOMPARE(n->shownNames().size(), rows);
    }
    void dropsOfFiles()
    {
        m->put(Ann + "\\Desktop\\new.txt", "n");
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        FileList *l = w->view()->list();
        QWidget *v = l->viewport();
        const QUrl from = u(Ann + "\\Desktop\\new.txt"), inside = w->view()->list()->model()->index(2, 0).data(FileTable::FileRole).value<FileInfo>().url;
        auto row = [&](int r) { return l->rowRect(l->model()->index(r, 0)).center(); };
        const QPoint empty(v->width() - 20, v->height() - 20);
        auto label = [&] { return DragLabel::of(w.get()) && DragLabel::of(w.get())->isVisible() ? DragLabel::of(w.get())->text() : QString(); };
        const QEvent::Type move = QEvent::DragMove;
        sendFiles(v, QEvent::DragEnter, row(0), {from});
        QVERIFY(sendFiles(v, move, row(0), {from}));
        QCOMPARE(label(), QString("Move to Sub 2"));
        QCOMPARE(l->dropRow().row(), 0);
        shot(w.get(), "drop-move");
        QVERIFY(sendFiles(v, move, row(0), {from}, Qt::ControlModifier));
        QCOMPARE(label(), QString("Copy to Sub 2"));
        shot(w.get(), "drop-copy");
        QVERIFY(sendFiles(v, move, row(0), {from}, Qt::AltModifier));
        QCOMPARE(label(), QString("Create link in Sub 2"));
        QVERIFY(sendFiles(v, move, row(2), {from})); // a file is a part of the folder
        QCOMPARE(label(), QString("Move to Documents"));
        QVERIFY(!l->dropRow().isValid());
        // The other program never hears of a move, and one that keeps its files gets a copy.
        Qt::DropAction answer = Qt::IgnoreAction;
        QVERIFY(sendFiles(v, move, empty, {from}, Qt::ShiftModifier, {}, Qt::CopyAction | Qt::MoveAction, &answer));
        QCOMPARE(answer, Qt::CopyAction);
        QVERIFY(sendFiles(v, move, empty, {from}, {}, {}, Qt::CopyAction));
        QCOMPARE(label(), QString("Copy to Documents"));
        // Where a drop does nothing.
        QVERIFY(!sendFiles(v, move, empty, {inside}));
        QCOMPARE(label(), QString());
        QVERIFY(!sendFiles(v, move, row(0), {u(Docs + "\\Sub 2")}, Qt::ControlModifier));
        m->calls.clear();
        QVERIFY(!sendFiles(v, QEvent::Drop, empty, {inside}));
        QVERIFY(!sendFiles(v, QEvent::Drop, row(0), {u(Docs + "\\Sub 2")}));
        QCOMPARE(m->calls, QStringList());
        // A drop, and Undo.
        QVERIFY(sendFiles(v, QEvent::Drop, empty, {from}));
        QCOMPARE(m->calls.first(), "move " + Ann + "\\Desktop\\new.txt > " + Docs);
        QTRY_COMPARE(w->view()->count(), 5);
        QCOMPARE(label(), QString());
        QVERIFY(run(w.get(), "undo"));
        QTRY_COMPARE(w->view()->count(), 4);
        QVERIFY(m->has(Ann + "\\Desktop\\new.txt"));
        // The address bar: the name of a folder, and nothing else.
        AddressBar *bar = w->addressRow()->bar();
        w->view()->open(u(Docs + "\\Sub 2"));
        QTRY_COMPARE(names(bar->crumbs()).last(), QString("Sub 2"));
        const int last = int(bar->crumbs().size()) - 1, docs = last - 1;
        QVERIFY(sendFiles(bar, QEvent::DragEnter, bar->nameRect(docs).center(), {from}));
        QCOMPARE(label(), QString("Move to Documents"));
        shot(w.get(), "drop-address");
        QVERIFY(!sendFiles(bar, move, bar->nameRect(last).center(), {u(Docs + "\\Sub 2\\a.txt")})); // it is there already
        QVERIFY(!sendFiles(bar, move, {bar->width() - 80, 10}, {from}));
        QCOMPARE(label(), QString());
        m->calls.clear();
        QVERIFY(sendFiles(bar, QEvent::Drop, bar->nameRect(docs).center(), {from}, Qt::ControlModifier));
        QCOMPARE(m->calls.first(), "copy " + Ann + "\\Desktop\\new.txt > " + Docs);
    }
    void filesInTheNavigationPane()
    {
        m->put("D:\\far.txt");
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        const QUrl desk = u(Ann + "\\Desktop"), sub = u(Docs + "\\Sub 2"), far = u("D:\\far.txt");
        w->navPane()->pinsChanged({desk});
        NavPane *n = w->navPane();
        QWidget *v = n->viewport();
        auto at = [&](int row, int y) { return QPoint(90, n->rowRect(row).y() + y); };
        auto label = [&] { return DragLabel::of(w.get())->isVisible() ? DragLabel::of(w.get())->text() : QString(); };
        sendFiles(v, QEvent::DragEnter, at(0, 12), {far});
        QVERIFY(!sendFiles(v, QEvent::DragMove, at(0, 12), {far})); // Quick access takes no file, and tells it in red
        QCOMPARE(label(), QString("Pin to Quick access"));
        shot(w.get(), "drop-forbidden");
        QVERIFY(sendFiles(v, QEvent::DragMove, at(1, 1), {far})); // no line between the pins for a file
        QCOMPARE(n->insertLine(), -1);
        QCOMPARE(label(), QString("Copy to Desktop")); // a different drive
        QVERIFY(!sendFiles(v, QEvent::DragMove, at(2, 12), {far})); // This PC
        QCOMPARE(label(), QString());
        m->calls.clear();
        QVERIFY(!sendFiles(v, QEvent::Drop, at(0, 12), {far}));
        QVERIFY(!sendFiles(v, QEvent::Drop, at(2, 12), {far}));
        QCOMPARE(m->calls, QStringList());
        QVERIFY(sendFiles(v, QEvent::Drop, at(1, 12), {far}));
        QCOMPARE(m->calls.first(), "copy D:\\far.txt > " + Ann + "\\Desktop");
        // One folder of our own list becomes a pin.
        QVERIFY(sendFiles(v, QEvent::DragEnter, at(0, 12), {sub}, {}, "folder"));
        QCOMPARE(label(), QString("Pin to Quick access"));
        QVERIFY(sendFiles(v, QEvent::Drop, at(1, 0), {sub}, {}, "folder"));
        QCOMPARE(w->pinned(), QList<QUrl>({sub, desk}));
    }
    void menuOfTheRightButton()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        FileList *l = w->view()->list();
        const QUrl file = l->model()->index(2, 0).data(FileTable::FileRole).value<FileInfo>().url;
        const QPoint sub = l->rowRect(l->model()->index(0, 0)).center(), empty(l->viewport()->width() - 20, l->viewport()->height() - 20);
        QStringList seen;
        auto drop = [&](QPoint at, const char *choose) {
            m->calls.clear();
            seen.clear();
            if (!sendFiles(l->viewport(), QEvent::Drop, at, {file}, {}, "right"))
                return false;
            if (!m->calls.isEmpty()) // nothing happens before the user chooses
                return false;
            QTimer::singleShot(0, this, [&] {
                auto *menu = w->findChild<QMenu *>("dropMenu");
                if (!menu)
                    return;
                for (QAction *a : menu->actions())
                    seen << (a == menu->defaultAction() ? "*" : "") + a->text();
                shot(menu, "drop-menu");
                for (QAction *a : menu->actions())
                    if (a->text() == QLatin1String(choose))
                        a->trigger();
                menu->close();
            });
            QTest::qWait(100);
            return true;
        };
        const QStringList want{"Copy here", "*Move here", "Create shortcuts here", "", "Cancel"};
        QVERIFY(drop(sub, "Cancel"));
        QCOMPARE(seen, want);
        QCOMPARE(m->calls, QStringList());
        QVERIFY(drop(empty, "Move here")); // it is there already
        QCOMPARE(seen, want);
        QCOMPARE(m->calls, QStringList());
        QVERIFY(drop(empty, "Create shortcuts here"));
        QVERIFY(m->calls.first().startsWith("link "));
        QVERIFY(drop(sub, "Copy here"));
        QVERIFY(m->calls.first().startsWith("copy "));
        QVERIFY(drop(sub, "Move here"));
        QVERIFY(m->calls.first().startsWith("move "));
        QTRY_VERIFY(m->has(Docs + "\\Sub 2\\" + m->toText(file).section('\\', -1)));
    }
    void dropsInTheFilesMakeLinks()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        FileList *l = w->view()->list();
        QWidget *v = l->viewport();
        auto row = [&](int r) { return l->rowRect(l->model()->index(r, 0)).center(); };
        auto label = [&] { return DragLabel::of(w.get())->isVisible() ? DragLabel::of(w.get())->text() : QString(); };
        const QUrl desk = u(Ann + "\\Desktop");
        QVERIFY(send(v, QEvent::DragEnter, row(0), {desk}));
        QCOMPARE(label(), QString("Create link in Sub 2"));
        QCOMPARE(l->dropRow().row(), 0);
        shot(w.get(), "drag-link-files");
        QVERIFY(send(v, QEvent::DragMove, row(2), {desk})); // a file is part of the folder
        QCOMPARE(label(), QString("Create link in Documents"));
        QVERIFY(!l->dropRow().isValid());
        QVERIFY(!send(v, QEvent::DragMove, row(0), {}));
        QCOMPARE(label(), QString());

        const QPoint empty(v->width() - 20, v->height() - 20);
        for (int i = 0; i < 2; ++i)
            QVERIFY(send(v, QEvent::Drop, empty, {desk}));
        QTRY_VERIFY(m->has(Docs + "\\Desktop - Shortcut (2)"));
        QVERIFY(m->has(Docs + "\\Desktop - Shortcut"));
        QVERIFY(send(v, QEvent::Drop, empty, {Location::quickAccess()}));
        QTRY_VERIFY(m->has(Docs + "\\Quick access - Shortcut"));
        QVERIFY(run(w.get(), "undo"));
        QTRY_VERIFY(!m->has(Docs + "\\Quick access - Shortcut"));
        QVERIFY(send(v, QEvent::Drop, row(0), {Location::quickAccess()}));
        QTRY_VERIFY(m->has(Docs + "\\Sub 2\\Quick access - Shortcut"));
        // A link to a place opens in this window.
        w->view()->open(u(Docs + "\\Sub 2"));
        QTRY_COMPARE(w->view()->count(), 1);
        w->view()->selectAll();
        QVERIFY(run(w.get(), "open"));
        QTRY_COMPARE(w->view()->url(), Location::quickAccess());
        // The window shows an error of the system.
        m->failNext = "The disk is full.";
        w->navPane()->linksWanted({desk}, u(Docs));
        QMessageBox *box = nullptr;
        QTRY_VERIFY((box = w->findChild<QMessageBox *>()));
        QCOMPARE(box->text(), QString("The disk is full."));
        box->close();
    }

    void headerMenu()
    {
        auto w = open(Docs), other = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        FileList *l = w->view()->list();
        auto shown = [](const FileList *of) {
            QStringList out;
            for (int v = 0; v < of->header()->count(); ++v)
                if (!of->header()->isSectionHidden(of->header()->logicalIndex(v)))
                    out << of->model()->headerData(of->header()->logicalIndex(v), Qt::Horizontal).toString();
            return out;
        };
        const QStringList usual{"Name", "Date modified", "Type", "Size"};
        QCOMPARE(shown(l), usual);
        auto choose = [&](const QString &name) {
            QMenu menu;
            l->fillHeaderMenu(&menu, FileTable::Modified);
            for (QAction *a : menu.actions())
                if (a->text() == name)
                    a->trigger();
        };
        QMenu menu;
        l->fillHeaderMenu(&menu, FileTable::Modified);
        QCOMPARE(texts(menu), QString("Size Column to Fit|Size All Columns to Fit|-|Name|Date modified|Type|Size|Date created|-|More..."));
        QVERIFY(menu.actions().at(3)->isChecked() && !menu.actions().at(3)->isEnabled());
        QVERIFY(menu.actions().at(4)->isChecked() && menu.actions().at(4)->isEnabled());
        QVERIFY(!menu.actions().at(7)->isChecked());
        choose("Date created");
        QCOMPARE(shown(l), usual + QStringList{"Date created"});
        QCOMPARE(l->names()->display(l->model()->index(3, FileTable::Created)), QString("01/01/2024 03:04"));
        choose("Type");
        QCOMPARE(shown(l), QStringList({"Name", "Date modified", "Size", "Date created"}));
        QVERIFY(l->model()->rowCount() == 4);
        // To fit: the longest text and its space.
        l->header()->resizeSection(FileTable::Modified, 50);
        choose("Size Column to Fit");
        QCOMPARE(l->columnWidth(FileTable::Modified), qMax(l->fontMetrics().horizontalAdvance("02/01/2024 03:04") + 15, l->fontMetrics().horizontalAdvance("Date modified") + 26));
        l->header()->resizeSection(FileTable::Size, 300);
        QVERIFY(w->commands()->run("fitColumns"));
        QVERIFY(l->columnWidth(FileTable::Size) < 100);
        // The user moves and resizes a column.
        l->header()->moveSection(l->header()->visualIndex(FileTable::Created), 1);
        l->header()->resizeSection(FileTable::Created, 177);
        const QStringList now{"Name", "Date created", "Date modified", "Size"};
        QCOMPARE(shown(l), now);
        auto later = open(Docs);
        QCOMPARE(shown(later->view()->list()), now);
        QCOMPARE(later->view()->list()->columnWidth(FileTable::Created), 177);
        // The results of a search have their own.
        QCOMPARE(later->view()->resultsList()->columns(), Columns::standard(Columns::Set::Results));
    }
    void sortByEachColumn()
    {
        m->put(Docs + "\\c.aaa", "x");
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 5);
        FileList *l = w->view()->list();
        ColumnList all = l->columns();
        for (ColumnState &c : all)
            c.shown = true;
        l->setColumns(all);
        for (int n = 1; n <= int(all.size()); ++n) {
            const int c = n % int(all.size()); // Name is the first order, so it comes last here
            QHeaderView *h = l->header();
            QSignalSpy spy(l, &FileList::sorted);
            QTest::mouseClick(h->viewport(), Qt::LeftButton, {}, {h->sectionViewportPosition(c) + 12, 10});
            QCOMPARE(spy.count(), 1);
            QCOMPARE(h->sortIndicatorSection(), c);
            QCOMPARE(h->sortIndicatorOrder(), Columns::startsWithLargest(c) ? Qt::DescendingOrder : Qt::AscendingOrder);
            QVERIFY(!Columns::id(c).isEmpty() && Columns::fromId(Columns::id(c)) == c);
        }
        l->sortByColumn(FileTable::Extension, Qt::AscendingOrder);
        QCOMPARE(names(w->view()), QStringList({"Sub 2", "Sub 10", "c.aaa", "a.tar", "b.txt"}));
        // The order stays, and goes with its column.
        QVERIFY(run(w.get(), "sortSize"));
        QVERIFY(run(w.get(), "sortDown"));
        auto later = open(Docs);
        QTRY_COMPARE(names(later->view()).value(0), QString("b.txt"));
        for (ColumnState &c : all)
            c.shown = c.column != FileTable::Size;
        l->setColumns(all);
        QCOMPARE(l->header()->sortIndicatorSection(), int(FileTable::Name));
    }
    void chooseDetails()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        FileList *l = w->view()->list();
        auto dialog = [&] {
            w->commands()->run("chooseColumns");
            return w->findChild<ColumnDialog *>();
        };
        ColumnDialog *d = dialog();
        QVERIFY(d && d->isVisible());
        QStringList all;
        for (int r = 0; r < d->list()->count(); ++r)
            all << d->list()->item(r)->text();
        QCOMPARE(all, QStringList({"Name", "Date modified", "Type", "Size", "Attributes", "Date accessed", "Date created", "File extension", "Folder", "Folder path", "Group", "Link target", "Owner", "Permissions"}));
        auto state = [&] {
            QString s;
            for (const char *b : {"Move Up", "Move Down", "Show", "Hide"})
                s += d->button(b)->isEnabled() ? '1' : '0';
            return s + ' ' + d->width()->text();
        };
        QCOMPARE(state(), QString("0100 273")); // Name, as the capture
        d->list()->setCurrentRow(1);
        QCOMPARE(state(), QString("1101 144"));
        shot(d, "columns-dialog");
        d->button("Hide")->click();
        QCOMPARE(state(), QString("1110 144"));
        d->list()->setCurrentRow(12); // Owner
        QCOMPARE(state(), QString("1110 120"));
        d->button("Show")->click();
        for (int i = 0; i < 11; ++i)
            d->button("Move Up")->click();
        d->width()->selectAll();
        QTest::keyClicks(d->width(), "99");
        d->button("OK")->click();
        QCOMPARE(Columns::toText(l->columns()).mid(0, 4), QStringList({"name:273:1", "owner:99:1", "type:120:1", "size:80:1"}));
        QCOMPARE(l->columnWidth(FileTable::Owner), 99);
        QVERIFY(l->isColumnHidden(FileTable::Modified));
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        const ColumnList before = l->columns();
        d = dialog();
        d->list()->setCurrentRow(1);
        d->button("Hide")->click();
        d->button("Cancel")->click();
        QCOMPARE(l->columns(), before);
        QCOMPARE(open(Docs)->view()->list()->columns(), before);
    }
    void columnsFromBadSettings()
    {
        QCOMPARE(Columns::fromText({}, Columns::Set::Folder), Columns::standard(Columns::Set::Folder));
        const ColumnList c = Columns::fromText({"size:5:1", "none:3:1", "", "size:80:0", "name:200:0", "owner"}, Columns::Set::Folder);
        QCOMPARE(c.size(), Columns::standard(Columns::Set::Folder).size()); // each one time
        QCOMPARE(c[0], (ColumnState{FileTable::Size, 30, true}));
        QCOMPARE(c[1], (ColumnState{FileTable::Name, 200, true})); // always
        QVERIFY(!c[2].shown);
    }

    void emptyFolder()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        FileList *l = w->view()->list();
        QCOMPARE(l->message(), QString("This folder is empty.")); // it shows only without rows
        m->delay = 60;
        w->view()->open(u(Docs + "\\Sub 2"));
        QTRY_COMPARE(w->view()->url(), u(Docs + "\\Sub 2"));
        QCOMPARE(l->message(), QString()); // not known yet
        QTRY_COMPARE(l->message(), QString("This folder is empty."));
        shot(w.get(), "empty");
        const QImage im = l->viewport()->grab().toImage();
        bool ink = false;
        for (int x = 0; x < im.width(); ++x)
            for (int y = 14; y < 36; ++y)
                ink = ink || im.pixelColor(x, y).lightness() > 200;
        QVERIFY(ink);
    }

    void searchLooks_data()
    {
        QTest::addColumn<bool>("dark");
        QTest::newRow("dark") << true;
        QTest::newRow("light") << false;
    }
    // The numbers of docs/spec.md, from the left and the top of the list.
    void searchLooks()
    {
        QFETCH(bool, dark);
        const QFont font = QApplication::font();
        QFont own(QStringList{"Segoe UI", "Selawik", "Open Sans"});
        own.setPixelSize(12);
        QApplication::setFont(own);
        const auto back = qScopeGuard([&] { QApplication::setFont(font); });
        m->put("D:\\Alpha\\Needle one.txt", QString(36, u'x'));
        m->put("D:\\Alpha\\Beta\\needle two.txt", QString(2000, u'x'));
        m->put("D:\\Alpha\\Gamma\\third needle.txt");
        auto w = open("D:\\Alpha", dark);
        w->resize(1086, 633);
        QTRY_COMPARE(w->view()->count(), 3);
        QLineEdit *box = w->addressRow()->search();
        QVERIFY(w->addressRow()->clearRect().isEmpty());
        w->activateWindow();
        box->setFocus();
        QTRY_VERIFY(box->hasFocus());
        QTest::keyClicks(box, "needle");
        QTRY_VERIFY(w->view()->count() == 3 && done(w->view()));
        QVERIFY(w->view()->look() == Looks::Content);
        AddressBar *bar = w->addressRow()->bar();
        QCOMPARE(names(bar->crumbs()), QStringList({"Search Results in Alpha"}));
        QVERIFY(!bar->chevronRect(0).isEmpty());
        QVERIFY(w->commands()->isEnabled("up"));

        FileList *l = w->view()->list();
        // The first row starts at 7. A highlight starts one line higher.
        QCOMPARE(l->visualRect(l->model()->index(0, 0)), QRect(14, 6, l->viewport()->width() - 14, 49));
        QCOMPARE(l->visualRect(l->model()->index(1, 0)).y(), 54);
        auto image = [&] { return l->viewport()->grab(l->look() == Looks::Content ? QRect(0, 7, -1, -1) : QRect(0, 0, -1, -1)).toImage(); };
        auto is = [](const QImage &im, int x, int y, QRgb c) { near(im.pixelColor(x, y), QColor(c), 2); };
        const int right = l->viewport()->width();
        QImage im = image();
        shot(w.get(), dark ? "content-new-dark" : "content-new-light");
        // Bright for 2 s, then a fade of 1.5 s.
        is(im, 100, 4, 0xffab00);
        is(im, 100, 6, dark ? 0xa68c0d : 0xffe566);
        for (int y : {47, 95}) {
            is(im, 18, y, 0xdcdcdc);
            is(im, right - 11, y, 0xdcdcdc);
            is(im, 17, y, dark ? 0x202020 : 0xffffff);
            is(im, right - 10, y, dark ? 0x202020 : 0xffffff);
        }
        is(im, 100, 143, dark ? 0x202020 : 0xffffff); // no line after the last row
        QTRY_COMPARE(l->names()->markAge >= FileDelegate::MarkHold + FileDelegate::MarkFade, true);
        im = image();
        is(im, 100, 4, 0xfffd00);
        is(im, 100, 24, 0xfffd00);
        is(im, 100, 6, dark ? 0x636316 : 0xffffb2);
        is(im, 100, 3, dark ? 0x202020 : 0xffffff);
        is(im, 100, 25, dark ? 0x202020 : 0xffffff);
        l->selectionModel()->select(l->model()->index(1, 0), QItemSelectionModel::ClearAndSelect | QItemSelectionModel::Rows);
        im = image();
        is(im, 14, 60, dark ? 0x3c3c3c : 0x99d1ff);
        is(im, 15, 60, dark ? 0x777777 : 0xcce8ff);
        is(im, right - 1, 60, dark ? 0x3c3c3c : 0x99d1ff);
        is(im, 30, 47, dark ? 0xadadad : 0x84bcea); // on the line of the row above
        shot(w.get(), dark ? "content-dark" : "content-light");

        // Details: with the button of the status bar. The choice stays.
        QVERIFY(!w->commands()->find("viewDetails")->checked());
        auto *status = w->childAt(w->detailsButton().center());
        QTest::mouseClick(status, Qt::LeftButton, {}, status->mapFrom(w.get(), w->detailsButton().center()));
        QVERIFY(w->view()->look() == Looks::Details);
        QVERIFY(w->commands()->find("viewDetails")->checked());
        QCOMPARE(l->viewport()->y() - l->y(), 31);
        int x = 0;
        for (auto [c, width] : {std::pair{FileTable::Name, 161}, {FileTable::Modified, 144}, {FileTable::Type, 120}, {FileTable::Size, 80}, {FileTable::Folder, 120}}) {
            QCOMPARE(l->columnViewportPosition(c), x);
            QCOMPARE(l->columnWidth(c), width);
            x += width;
        }
        l->clearSelection();
        im = image();
        is(im, 50, 3, 0xfffd00);
        is(im, 50, 18, 0xfffd00);
        is(im, 50, 4, dark ? 0x636316 : 0xffffb2);
        is(im, 50, 2, dark ? 0x202020 : 0xffffff);
        is(im, 50, 19, dark ? 0x202020 : 0xffffff);
        shot(w.get(), dark ? "details-dark" : "details-light");
        // The cross ends the search. The folder keeps its Details view.
        QVERIFY(box->hasFocus());
        QTest::mouseClick(w->addressRow(), Qt::LeftButton, {}, w->addressRow()->clearRect().center());
        QVERIFY(!w->view()->isSearch());
        QVERIFY(box->hasFocus());
        QCOMPARE(names(bar->crumbs()), QStringList({"This PC", "Data (D:)", "Alpha"}));
        QVERIFY(w->commands()->isEnabled("viewContent")); // a folder has it too
        w->view()->setSearch("zzz");
        QTRY_VERIFY(done(w->view()));
        QVERIFY(w->view()->look() == Looks::Details);
        QCOMPARE(w->view()->list()->message(), QString("No items match your search."));
        auto later = open("D:\\Alpha");
        QTRY_COMPARE(later->view()->count(), 3);
        QVERIFY(later->view()->look() == Looks::Details);
        QVERIFY(later->view()->look(FolderView::Kind::Results) == Looks::Details);
        later->view()->setSearch("needle");
        QVERIFY(later->view()->list()->look() == Looks::Details);
        QVERIFY(run(later.get(), "viewContent"));
        QVERIFY(later->view()->list()->look() == Looks::Content);
    }
    void searchStepIsNoFolder()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->setSearch("needle");
        QTRY_VERIFY(done(w->view()));
        // A click on the step searches again.
        m->put(Docs + "\\needle new.txt");
        AddressBar *bar = w->addressRow()->bar();
        QTest::mouseClick(bar, Qt::LeftButton, {}, bar->nameRect(0).center());
        QTRY_VERIFY(done(w->view()));
        QVERIFY(w->view()->isSearch());
        QTRY_COMPARE(w->view()->count(), 2);
        // A rename in the Content view.
        w->view()->list()->setCurrentIndex(w->view()->list()->model()->index(0, 0));
        QVERIFY(run(w.get(), "rename"));
        QLineEdit *edit = nullptr;
        QTRY_VERIFY((edit = w->view()->list()->viewport()->findChild<QLineEdit *>()));
        QTRY_VERIFY2(edit->x() > 80 && edit->height() <= 24, qPrintable(QString("%1 %2").arg(edit->x()).arg(edit->height())));
        QTest::keyClick(edit, Qt::Key_Escape);
        // A drop on the results: only a folder can take it.
        QVERIFY(!send(w->view()->list()->viewport(), QEvent::DragMove, {300, 200}, {u("D:\\")}));
        QTest::keyClick(w->addressRow()->search(), Qt::Key_Escape); // one time
        QVERIFY(!w->view()->isSearch());
        QCOMPARE(names(bar->crumbs()), QStringList({"This PC", "Documents"}));
    }
    void marksInNames_data()
    {
        QTest::addColumn<QString>("name");
        QTest::addColumn<QString>("text");
        QTest::addColumn<QString>("marked");
        QTest::newRow("case") << "My Needle" << "needle" << "My [Needle]";
        QTest::newRow("two times") << "aXa" << "a" << "[a]X[a]";
        QTest::newRow("two words") << "red big car" << "car red" << "[red] big [car]";
        QTest::newRow("words that touch") << "abcd" << "bc abc" << "[abc]d";
        QTest::newRow("pattern") << "a.txt" << "*.txt" << "a.txt";
    }
    void marksInNames()
    {
        QFETCH(QString, name);
        QFETCH(QString, text);
        QString out = name;
        const auto marks = Search::marks(name, text);
        for (auto it = marks.rbegin(); it != marks.rend(); ++it)
            out.insert(it->first + it->second, "]").insert(it->first, "[");
        QTEST(out, "marked");
    }

    void largeIcons_data() { searchLooks_data(); }
    void largeIcons()
    {
        QFETCH(bool, dark);
        const QFont font = QApplication::font();
        QFont own(QStringList{"Segoe UI", "Selawik", "Open Sans"});
        own.setPixelSize(12);
        QApplication::setFont(own);
        const auto back = qScopeGuard([&] { QApplication::setFont(font); });
        for (int i = 0; i < 30; ++i)
            m->put(QString("D:\\Many\\needle %1.txt").arg(i, 2, 10, QChar(u'0')));
        m->put("D:\\Many\\Sub\\Needle in a name that is much too long for its two lines.txt");
        auto w = open("D:\\Many", dark);
        w->resize(1086, 633);
        QTRY_COMPARE(w->view()->count(), 31);
        FileList *l = w->view()->list();
        StatusBar *bar = w->statusBar();
        // The places of Windows: 1037,609 and 1059,609, 22 x 23.
        QCOMPARE(QRect(bar->details()->mapTo(w.get(), QPoint()), bar->details()->size()), QRect(1037, 609, 22, 23));
        QCOMPARE(QRect(bar->largeIcons()->mapTo(w.get(), QPoint()), bar->largeIcons()->size()), QRect(1059, 609, 22, 23));
        QVERIFY(bar->details()->isChecked() && !bar->largeIcons()->isChecked());
        QTest::mouseClick(bar->largeIcons(), Qt::LeftButton);
        QVERIFY(!bar->details()->isChecked() && bar->largeIcons()->isChecked());
        QVERIFY(w->view()->look() == Looks::LargeIcons);
        QVERIFY(w->view()->look(FolderView::Kind::Results) == Looks::Content); // the other choice stays
        QAccessibleInterface *a = QAccessible::queryAccessibleInterface(bar->largeIcons());
        QCOMPARE(a->text(QAccessible::Name), QString("Large Icons"));
        QCOMPARE(a->role(), QAccessible::RadioButton);
        QVERIFY(a->state().checked && !bar->largeIcons()->toolTip().isEmpty());

        // Seven files in a row. The scroll bar takes 17, so they are 118 apart and not 120.
        QVERIFY(l->header()->isHidden());
        QCOMPARE(l->visualRect(l->model()->index(8, 0)), QRect(132, 6 + 117, 105, 116));
        const int n = 7;
        l->setFocus();
        l->setCurrentIndex(l->model()->index(0, 0));
        auto key = [&](Qt::Key k, Qt::KeyboardModifiers mods = {}) { QTest::keyClick(l, k, mods); return l->currentIndex().row(); };
        QCOMPARE(key(Qt::Key_Left), 0);
        QCOMPARE(key(Qt::Key_Right), 1);
        QCOMPARE(key(Qt::Key_Down), 1 + n);
        QCOMPARE(key(Qt::Key_Up), 1);
        QCOMPARE(key(Qt::Key_Up), 1);
        QCOMPARE(key(Qt::Key_Down, Qt::ShiftModifier), 1 + n);
        QCOMPARE(chosen(l).size(), n + 1); // all files from one to the other
        QCOMPARE(key(Qt::Key_End), 30);
        QCOMPARE(chosen(l), QList<int>{30});
        QVERIFY(l->viewport()->rect().contains(l->visualRect(l->currentIndex())));
        QCOMPARE(key(Qt::Key_Down), 30);
        QCOMPARE(key(Qt::Key_Home), 0);
        QCOMPARE(l->verticalScrollBar()->value(), 0);
        // Shift+click to a file that is lower and more to the left.
        QTest::mouseClick(l->viewport(), Qt::LeftButton, {}, l->visualRect(l->model()->index(3, 0)).center());
        QTest::mouseClick(l->viewport(), Qt::LeftButton, Qt::ShiftModifier, l->visualRect(l->model()->index(n + 1, 0)).center());
        QCOMPARE(chosen(l).size(), n - 1);
        QCOMPARE(chosen(l).first(), 3);
        QTest::mouseClick(l->viewport(), Qt::LeftButton, {}, {3, 60}); // the background
        QVERIFY(chosen(l).isEmpty());
        shot(w.get(), dark ? "large-dark" : "large-light");
        // A double click opens a folder. The view stays.
        const QPoint sub = l->visualRect(l->model()->index(0, 0)).center();
        QTest::mouseClick(l->viewport(), Qt::LeftButton, {}, sub);
        QTest::mouseDClick(l->viewport(), Qt::LeftButton, {}, sub);
        QTRY_COMPARE(w->view()->url(), u("D:\\Many\\Sub"));
        QVERIFY(l->look() == Looks::LargeIcons);
        run(w.get(), "up");
        QTRY_COMPARE(w->view()->count(), 31);

        // The results: the box of a match, at the place that Windows has it.
        w->view()->setSearch("needle");
        QTRY_VERIFY(done(w->view()) && w->view()->count() == 31);
        QVERIFY(w->view()->list()->look() == Looks::Content);
        QVERIFY(run(w.get(), "viewLargeIcons"));
        l = w->view()->list();
        QTRY_VERIFY(l->names()->markAge >= FileDelegate::MarkHold + FileDelegate::MarkFade);
        const QImage im = l->viewport()->grab().toImage();
        near(im.pixelColor(4 + 120 + 40, 104), QColor(0xfffd00)); // the capture: y 194 of the window
        near(im.pixelColor(4 + 120 + 40, 119), QColor(0xfffd00));
        near(im.pixelColor(4 + 120 + 25, 112), QColor(0xfffd00)); // and x 378, without a scroll bar
        near(im.pixelColor(4 + 120 + 40, 103), QColor(dark ? 0x202020 : 0xffffff));
        shot(w.get(), dark ? "large-results-dark" : "large-results-light");
        // The editor is below the picture.
        l->setCurrentIndex(l->model()->index(1, 0));
        QVERIFY(run(w.get(), "rename"));
        QLineEdit *edit = nullptr;
        QTRY_VERIFY((edit = l->viewport()->findChild<QLineEdit *>()));
        QTRY_COMPARE(edit->geometry(), QRect(132, 101, 105, 21));
        QTest::keyClick(edit, Qt::Key_Escape);
        // Both choices stay.
        auto later = open("D:\\Many");
        QVERIFY(later->view()->look() == Looks::LargeIcons);
        QVERIFY(later->view()->look(FolderView::Kind::Results) == Looks::LargeIcons);
        QTRY_COMPARE(later->view()->count(), 31);
        QVERIFY(run(later.get(), "viewDetails"));
        QVERIFY(!later->view()->list()->header()->isHidden());
        QCOMPARE(later->view()->list()->visualRect(later->view()->list()->model()->index(2, 0)).y(), 42);
    }
    void eachView_data()
    {
        QTest::addColumn<int>("at");
        QTest::addColumn<bool>("results");
        for (int at = 0; at < int(NamedLooks.size()); ++at)
            for (bool results : {false, true})
                QTest::addRow("%s, %s", NamedLooks[at].title, results ? "results" : "folder") << at << results;
    }
    // The same work in each view: the key, the menu, the pointer, the keyboard, a
    // screen reader, the selection box and a rename.
    void eachView()
    {
        QFETCH(int, at);
        QFETCH(bool, results);
        const NamedLook &named = NamedLooks[at];
        for (int i = 0; i < 200; ++i)
            m->put(QString("D:\\Many\\needle %1.txt").arg(i, 3, 10, QChar(u'0')));
        m->put("D:\\Many\\Sub\\needle with a name that is much too long for its place in most of the views of Windows.txt");
        auto w = open("D:\\Many", at % 2);
        w->resize(1086, named.look == Looks::ExtraLargeIcons ? 900 : 633); // two rows, also above the text pane
        QTRY_COMPARE(w->view()->count(), 201);
        if (results) {
            w->view()->setSearch("needle");
            QTRY_VERIFY(done(w->view()) && w->view()->count() == 201);
        }
        FileList *l = w->view()->list();
        w->activateWindow();
        l->setFocus();
        // Shift and the digit give a quote or another character. The key counts.
        const Look other = w->view()->look(results ? FolderView::Kind::Folder : FolderView::Kind::Results);
        QKeyEvent press(QEvent::KeyPress, Qt::Key_QuoteDbl, Qt::ControlModifier | Qt::ShiftModifier, 10 + at, 0, 0, "\"");
        QApplication::sendEvent(l, &press);
        QCOMPARE(w->view()->look(), named.look);
        QCOMPARE(w->view()->look(results ? FolderView::Kind::Folder : FolderView::Kind::Results), other);
        QCOMPARE(w->statusBar()->details()->isChecked(), named.look == Looks::Details);
        QCOMPARE(w->statusBar()->largeIcons()->isChecked(), named.look == Looks::LargeIcons);
        shot(w.get(), qPrintable(QString("view-%1-%2").arg(QLatin1String(named.id), results ? "results" : "folder")));

        auto rect = [&](int row) { return l->visualRect(l->model()->index(row, 0)); };
        const QRect space = l->viewport()->rect();
        const bool down = named.look == Looks::List, row = named.look == Looks::Details || named.look == Looks::Content;
        QVERIFY(space.contains(rect(0)) || row);
        QCOMPARE((down ? l->horizontalScrollBar() : l->verticalScrollBar())->maximum() > 0, true);
        QCOMPARE((down ? l->verticalScrollBar() : l->horizontalScrollBar())->maximum(), 0);
        auto hit = [&](int r) { return QPoint(rect(r).x() + 20, rect(r).center().y()); };
        for (int r : {0, 1, 2, 5})
            QCOMPARE(l->indexAt(hit(r)).row(), r);
        // The pointer.
        QTest::mouseClick(l->viewport(), Qt::LeftButton, {}, hit(1));
        QCOMPARE(chosen(l), QList<int>{1});
        QTest::mouseClick(l->viewport(), Qt::LeftButton, Qt::ShiftModifier, hit(5));
        QCOMPARE(chosen(l), QList<int>({1, 2, 3, 4, 5}));
        QTest::mouseClick(l->viewport(), Qt::LeftButton, Qt::ControlModifier, hit(2));
        QCOMPARE(chosen(l), QList<int>({1, 3, 4, 5}));
        shot(w.get(), qPrintable(QString("view-%1-%2-selected").arg(QLatin1String(named.id), results ? "results" : "folder")));
        // The keyboard. The current file always shows.
        int line = 1; // files in a row, or in a column
        while (down ? rect(line).x() == rect(0).x() : rect(line).y() == rect(0).y())
            ++line;
        l->setCurrentIndex(l->model()->index(0, 0));
        auto key = [&](Qt::Key k, Qt::KeyboardModifiers mods = {}) {
            QTest::keyClick(l, k, mods);
            const QRect r = l->visualRect(l->currentIndex());
            const bool shows = down ? r.left() >= 0 && r.right() < l->viewport()->width() : r.top() >= -1 && r.bottom() <= l->viewport()->height();
            if (!shows)
                QTest::qFail("the current file does not show", __FILE__, __LINE__);
            return l->currentIndex().row();
        };
        QCOMPARE(key(Qt::Key_Down), down ? 1 : line);
        QCOMPARE(key(Qt::Key_Up), 0);
        if (!row) {
            QCOMPARE(key(Qt::Key_Right), down ? line : 1);
            QCOMPARE(key(Qt::Key_Left), 0);
        }
        QCOMPARE(key(Qt::Key_End), 200);
        QCOMPARE(chosen(l), QList<int>{200});
        QCOMPARE(l->indexAt(hit(200)).row(), 200);
        QVERIFY(key(Qt::Key_PageUp) < 200);
        QCOMPARE(key(Qt::Key_Home), 0);
        QVERIFY(key(Qt::Key_PageDown) > 0);
        key(Qt::Key_Home);
        QCOMPARE(key(Qt::Key_Down, Qt::ShiftModifier), down ? 1 : line);
        QCOMPARE(chosen(l).size(), (down ? 1 : line) + 1);
        QTest::keyClicks(l, "needle 150"); // the letters of a name
        QCOMPARE(l->currentIndex().data().toString(), QString("needle 150.txt"));
        QVERIFY(l->viewport()->rect().contains(l->visualRect(l->currentIndex()).center()));
        // A screen reader gets the name, the place and the state.
        QAccessibleInterface *a = QAccessible::queryAccessibleInterface(l);
        QAccessibleInterface *focus = a->focusChild();
        QVERIFY(focus);
        QCOMPARE(focus->text(QAccessible::Name), QString("needle 150.txt"));
        QVERIFY(focus->state().selected && focus->state().focused);
        if (!row) {
            QCOMPARE(focus->rect(), QRect(l->viewport()->mapToGlobal(l->visualRect(l->currentIndex()).topLeft()), l->visualRect(l->currentIndex()).size()));
            QCOMPARE(a->childAt(focus->rect().center().x(), focus->rect().center().y())->text(QAccessible::Name), QString("needle 150.txt"));
        }
        // A rename, at the name.
        QVERIFY(run(w.get(), "rename"));
        QLineEdit *edit = nullptr;
        QTRY_VERIFY((edit = l->viewport()->findChild<QLineEdit *>()));
        QTRY_COMPARE(edit->text(), QString("needle 150.txt"));
        QVERIFY2(l->visualRect(l->currentIndex()).adjusted(0, -3, 60, 3).contains(edit->geometry()), qPrintable(QString("%1 %2 %3 %4").arg(edit->x()).arg(edit->y()).arg(edit->width()).arg(edit->height())));
        shot(w.get(), qPrintable(QString("view-%1-%2-rename").arg(QLatin1String(named.id), results ? "results" : "folder")));
        QTest::keyClick(edit, Qt::Key_Escape);
        // The selection box, from the space at the left of the first file.
        key(Qt::Key_Home);
        l->clearSelection();
        dragTo(l, {3, 3}, {rect(0).x() + 30, rect(down ? 1 : line).center().y()});
        QCOMPARE(chosen(l), QList<int>({0, down ? 1 : line}));
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, {}, {60, 60});
        // The mark of the match shows in the results only.
        const QImage im = l->viewport()->grab().toImage();
        bool yellow = false;
        for (int x = 0; x < im.width() / 2; ++x)
            for (int y = 0; y < im.height(); ++y)
                yellow = yellow || (im.pixelColor(x, y).red() > 240 && im.pixelColor(x, y).green() > 150 && im.pixelColor(x, y).blue() < 20);
        QCOMPARE(yellow, results);

        QMenu menu;
        w->fillMenu(&menu, false, false);
        QMenu *views = menu.actions().first()->menu();
        QCOMPARE(menu.actions().first()->text(), QString("View"));
        QCOMPARE(texts(*views), QString("Extra large icons|Large icons|Medium icons|Small icons|List|Details|Tiles|Content|-|File name extensions|Hidden items"));
        for (int i = 0; i < 8; ++i) {
            QCOMPARE(views->actions()[i]->isChecked(), i == at);
            QVERIFY(views->actions()[i]->actionGroup()->isExclusive()); // the style draws the round mark for it
        }
        // It stays for this kind of place.
        auto later = open("D:\\Many");
        QCOMPARE(later->view()->look(results ? FolderView::Kind::Results : FolderView::Kind::Folder), named.look);
    }
    static void wheel(FileList *l, QPoint at, int by, Qt::KeyboardModifiers keys = {})
    {
        QWheelEvent e(at, l->viewport()->mapToGlobal(at), {}, {0, by}, Qt::NoButton, keys, Qt::NoScrollPhase, false);
        QApplication::sendEvent(l->viewport(), &e);
    }
    // A folder as the one that we measured on Windows, in the real list. The
    // rectangles are from Windows (docs/spec.md). The pictures are for the eye.
    void sixFilesAsOnWindows()
    {
        const QFont font = QApplication::font();
        QFont own(QStringList{"Segoe UI", "Selawik", "Open Sans"});
        own.setPixelSize(12);
        QApplication::setFont(own);
        const auto back = qScopeGuard([&] { QApplication::setFont(font); });
        for (const char *name : {"Beta", "Delta", "Gamma"})
            m->putFolder(QString("D:\\Alpha\\") + name);
        for (const char *name : {"data.csv", "needle one.txt", "notes.txt"})
            m->put(QString("D:\\Alpha\\") + name, "123456789");
        const QRect fourth[] = {{14, 283, 271, 276}, {374, 6, 105, 116}, {242, 6, 74, 68}, {323, 27, 308, 20}, {14, 69, 0, 20}, {}, {14, 62, 250, 52}, {14, 150, 845, 49}};
        for (bool dark : {true, false}) {
            auto w = open("D:\\Alpha", dark);
            w->resize(1086, 633);
            QTRY_COMPARE(w->view()->count(), 6);
            FileList *l = w->view()->list();
            for (int at = 0; at < int(NamedLooks.size()); ++at) {
                QVERIFY(w->commands()->run(NamedLooks[at].command()));
                QRect want = fourth[at];
                if (NamedLooks[at].look == Looks::List) // the font of the test has another width
                    want.setWidth(l->visualRect(l->model()->index(3, 0)).width());
                if (!want.isNull())
                    QCOMPARE(l->visualRect(l->model()->index(3, 0)), want);
                shot(w.get(), qPrintable(QString("six-%1-%2").arg(dark ? "dark" : "light").arg(QLatin1String(NamedLooks[at].id))));
            }
        }
    }
    void wheelChangesTheView()
    {
        for (int i = 0; i < 400; ++i)
            m->put(QString("D:\\Many\\file %1.txt").arg(i, 3, 10, QChar(u'0')));
        auto w = open("D:\\Many");
        w->resize(1086, 633);
        QTRY_COMPARE(w->view()->count(), 400);
        FileList *l = w->view()->list();
        const QPoint at(100, 300);
        l->verticalScrollBar()->setValue(3000);
        const int row = l->indexAt(at).row();
        QVERIFY(row > 100);
        // From one notch to the next, the file under the pointer stays there.
        for (int i = 0; i < 100 && l->look() != Looks::ExtraLargeIcons; ++i) {
            wheel(l, at, 120, Qt::ControlModifier);
            const QRect r = l->visualRect(l->model()->index(row, 0));
            QVERIFY2(l->viewport()->rect().intersects(r), qPrintable(w->view()->look().toText()));
            QCOMPARE(w->view()->look(), l->look());
        }
        QCOMPARE(l->look(), Looks::ExtraLargeIcons);
        wheel(l, at, 120, Qt::ControlModifier); // the end
        QCOMPARE(l->look(), Looks::ExtraLargeIcons);
        wheel(l, at, -120, Qt::ControlModifier);
        QCOMPARE(l->look().picture, 239);
        for (const NamedLook &n : NamedLooks) // a size without a name
            QVERIFY(!w->commands()->find(n.command())->checked());
        QVERIFY(!w->statusBar()->largeIcons()->isChecked() && !w->statusBar()->details()->isChecked());
        QCOMPARE(open("D:\\Many")->view()->look().picture, 239);
        for (int i = 0; i < 4; ++i) // parts of a notch
            wheel(l, at, -30, Qt::ControlModifier);
        QCOMPARE(l->look().picture, 223);
        // With the pointer on no file, the chosen file stays in view.
        QVERIFY(run(w.get(), "viewDetails"));
        w->view()->selectName("file 300.txt");
        wheel(l, {l->viewport()->width() - 2, l->viewport()->height() - 2}, 120, Qt::ControlModifier);
        QCOMPARE(l->look(), Looks::List);
        QVERIFY(l->viewport()->rect().contains(l->visualRect(l->currentIndex())));
        // The List view scrolls sideways. Details does not keep that.
        l->horizontalScrollBar()->setValue(0);
        wheel(l, at, -120);
        QVERIFY(l->horizontalScrollBar()->value() > 0);
        QCOMPARE(l->look(), Looks::List);
        QVERIFY(run(w.get(), "viewDetails"));
        QCOMPARE(l->horizontalScrollBar()->value(), 0);
        QCOMPARE(l->header()->offset(), 0);
        // At the top, the list stays at the top.
        l->clearSelection();
        l->verticalScrollBar()->setValue(0);
        for (const NamedLook &n : NamedLooks) {
            QVERIFY(w->commands()->run(n.command()));
            QCOMPARE(l->verticalScrollBar()->value(), 0);
            QCOMPARE(l->horizontalScrollBar()->value(), 0);
        }
    }
    // Files that arrive before the first visible one do not move it, and a longer
    // name gets a wider column.
    void changesInTheListView()
    {
        for (int i = 0; i < 300; ++i)
            m->put(QString("D:\\Many\\m%1.txt").arg(i, 3, 10, QChar(u'0')));
        auto w = open("D:\\Many");
        w->resize(1086, 633);
        QTRY_COMPARE(w->view()->count(), 300);
        QVERIFY(run(w.get(), "viewList"));
        FileList *l = w->view()->list();
        const int wide = l->visualRect(l->model()->index(0, 0)).width();
        l->horizontalScrollBar()->setValue(l->horizontalScrollBar()->maximum() / 2);
        const QPersistentModelIndex first = l->firstVisible();
        const int x = l->visualRect(first).x();
        for (int i = 0; i < 50; ++i)
            m->put(QString("D:\\Many\\a%1 with a longer name.txt").arg(i));
        QTRY_COMPARE(w->view()->count(), 350);
        QCOMPARE(l->visualRect(first).x(), x);
        l->horizontalScrollBar()->setValue(0);
        QVERIFY(l->visualRect(l->model()->index(0, 0)).width() > wide + 50);
        const int with = l->visualRect(l->model()->index(0, 0)).width();
        QVERIFY(run(w.get(), "extensions"));
        QVERIFY(l->visualRect(l->model()->index(0, 0)).width() < with);
        QVERIFY(run(w.get(), "extensions"));
    }
    // The places and the pixels of docs/spec.md, for each width.
    void statusBar_data() { searchLooks_data(); }
    void statusBar()
    {
        QFETCH(bool, dark);
        auto w = open(Docs, dark);
        QTRY_COMPARE(w->view()->count(), 4);
        StatusBar *bar = w->statusBar();
        for (int width : {500, 1086, 2560}) {
            w->resize(width, 633);
            QTRY_COMPARE(w->width(), width);
            QCOMPARE(bar->width(), width - 2);
            QCOMPARE(QRect(bar->details()->mapTo(w.get(), QPoint()), bar->details()->size()), QRect(width - 49, 609, 22, 23));
            QCOMPARE(QRect(bar->largeIcons()->mapTo(w.get(), QPoint()), bar->largeIcons()->size()), QRect(width - 27, 609, 22, 23));
            QVERIFY(bar->details()->isVisible() && bar->largeIcons()->isVisible());
            // A long text stops before the buttons.
            const QStringList real = bar->parts();
            bar->setParts({"12345 items", QString(600, u'w'), "last"});
            const auto l = bar->layoutFor(bar->width());
            QCOMPARE(l.texts.size(), 2);
            QCOMPARE(l.texts[0].shown, QString("12345 items"));
            QVERIFY(l.texts[1].shown.endsWith(QChar(0x2026)));
            QVERIFY(l.texts[1].place.right() < l.details.left() - 9);
            QVERIFY(l.texts[1].place.left() > l.texts[0].place.right() + 9);
            shot(w.get(), qPrintable(QString("status-%1-%2").arg(dark ? "dark" : "light").arg(width)));
            bar->setParts(real);
        }
        w->resize(1086, 633);
        w->showMaximized();
        QTRY_COMPARE(bar->width(), w->width()); // no border
        QCOMPARE(bar->largeIcons()->geometry().right(), bar->width() - 5);
        w->showNormal();
        w->resize(1086, 633);
        QTRY_COMPARE(bar->width(), 1084);
        w->activateWindow();
        w->view()->setFocus();
        // Which one is on, and the keys.
        const QImage im = w->grab().toImage();
        near(im.pixelColor(1037, 609), QColor(dark ? 0x838383 : 0x26a0da), 0);
        near(im.pixelColor(1039, 611), QColor(dark ? 0x666666 : 0xcbe8f6), 0);
        near(im.pixelColor(1059, 609), QColor(dark ? 0x333333 : 0xffffff), 0);
        near(im.pixelColor(1083, 615), QColor(dark ? 0x333333 : 0xffffff), 0);
        near(im.pixelColor(1063, 614), QColor(0xa5a5a5), 0); // the picture of the button
        QTest::mouseClick(bar->largeIcons(), Qt::LeftButton);
        QVERIFY(!bar->largeIcons()->hasFocus());
        shot(w.get(), dark ? "status-dark-large" : "status-light-large");
        bar->details()->setFocus(Qt::TabFocusReason);
        QTRY_VERIFY(bar->details()->hasFocus());
        QTest::keyClick(bar->details(), Qt::Key_Space);
        QVERIFY(w->view()->look() == Looks::Details);
        for (auto [button, name] : {std::pair{bar->details(), "Details"}, {bar->largeIcons(), "Large Icons"}}) {
            QAccessibleInterface *a = QAccessible::queryAccessibleInterface(button);
            QCOMPARE(a->text(QAccessible::Name), QString(name));
            QCOMPARE(a->role(), QAccessible::RadioButton);
            QCOMPARE(bool(a->state().checked), button == bar->details());
            QVERIFY(a->state().focusable);
        }
    }
    void largeIconsAreFast()
    {
        const int count = qMax(4000, qEnvironmentVariableIntValue("WINLIKE_MANY"));
        for (int i = 0; i < count; ++i)
            m->put(QString("D:\\Many\\file %1.txt").arg(i));
        m->batch = count;
        auto w = open("D:\\Many");
        QTRY_COMPARE_WITH_TIMEOUT(w->view()->count(), count, 60000);
        FileList *l = w->view()->list();
        QElapsedTimer t;
        t.start();
        QVERIFY(run(w.get(), "viewLargeIcons"));
        l->viewport()->grab();
        qInfo("to large icons: %lld ms", t.restart());
        dragTo(l, {3, 60}, {400, 300});
        qInfo("8 steps of the box: %lld ms", t.restart());
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, {}, {400, 300});
        t.restart();
        const int before = m->described;
        l->verticalScrollBar()->setValue(l->verticalScrollBar()->maximum());
        l->viewport()->grab();
        qInfo("to the end: %lld ms", t.restart());
        QVERIFY2(m->described - before < 60, qPrintable(QString::number(m->described - before))); // only what the user sees
        QVERIFY(l->viewport()->rect().contains(l->visualRect(l->model()->index(count - 1, 0)).center()));
    }
    void selectionBoxInDetails()
    {
        for (int i = 0; i < 100; ++i)
            m->put(QString("D:\\Many\\f%1.txt").arg(i, 2, 10, QChar(u'0')));
        auto w = open("D:\\Many");
        w->resize(1086, 633);
        QTRY_COMPARE(w->view()->count(), 100);
        FileList *l = w->view()->list();
        const int far = l->header()->length() + 40; // right of all columns
        auto y = [](int row) { return row * 21 + 10; };
        dragTo(l, {far, y(5)}, {300, y(2)});
        QCOMPARE(chosen(l), QList<int>({2, 3, 4, 5})); // before the release
        QCOMPARE(l->selectionBox(), QRect(QPoint(300, y(2)), QPoint(far, y(5))));
        const QImage im = l->viewport()->grab().toImage();
        near(im.pixelColor(far, y(4)), QColor(0x0078d7), 0);
        near(im.pixelColor(far - 10, y(5)), QColor(0x0078d7), 0);
        near(im.pixelColor(far - 10, y(4)), QColor(0x153759), 1);
        shot(w.get(), "box-details");
        moveTo(l, {far - 5, y(4)}); // it touches no row now
        QVERIFY(chosen(l).isEmpty());
        moveTo(l, {300, y(3)});
        QCOMPARE(chosen(l), QList<int>({3, 4, 5}));
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, {}, {300, y(3)});
        QVERIFY(l->selectionBox().isEmpty());
        QCOMPARE(chosen(l), QList<int>({3, 4, 5}));
        QCOMPARE(l->currentIndex().row(), 3);
        // Ctrl changes each file, and Shift adds. A smaller box gives them back.
        dragTo(l, {far, y(8)}, {300, y(5)}, Qt::ControlModifier);
        QCOMPARE(chosen(l), QList<int>({3, 4, 6, 7, 8}));
        moveTo(l, {300, y(8)}, Qt::ControlModifier);
        QCOMPARE(chosen(l), QList<int>({3, 4, 5, 8}));
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, Qt::ControlModifier, {300, y(8)});
        dragTo(l, {far, y(5)}, {300, y(6)}, Qt::ShiftModifier);
        QCOMPARE(chosen(l), QList<int>({3, 4, 5, 6, 8}));
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, Qt::ShiftModifier, {300, y(6)});
        // From the date of a file, and from the space after its name. Not from the name.
        for (int x : {l->columnViewportPosition(FileTable::Modified) + 20, 200}) {
            dragTo(l, {x, y(1)}, {x + 30, y(3)});
            QCOMPARE(chosen(l), QList<int>({1, 2, 3}));
            QTest::mouseRelease(l->viewport(), Qt::LeftButton, {}, {x + 30, y(3)});
        }
        l->clearSelection(); // a press on a selected file keeps the others, until the release
        dragTo(l, {45, y(1)}, {75, y(3)});
        QVERIFY(l->selectionBox().isEmpty());
        QCOMPARE(chosen(l), QList<int>{1});
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, {}, {75, y(3)});
        // A click on a date still selects its file.
        QTest::mouseClick(l->viewport(), Qt::LeftButton, {}, {l->columnViewportPosition(FileTable::Modified) + 20, y(7)});
        QCOMPARE(chosen(l), QList<int>{7});
        // Below the window it scrolls, and the box keeps its start.
        dragTo(l, {far, y(2)}, {300, l->viewport()->height() + 80});
        QTRY_COMPARE(l->verticalScrollBar()->value(), l->verticalScrollBar()->maximum());
        QTRY_COMPARE(chosen(l).size(), 98);
        QCOMPARE(chosen(l).first(), 2);
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, {}, {300, l->viewport()->height() + 80});
        const int at = l->verticalScrollBar()->value();
        QTest::qWait(100);
        QCOMPARE(l->verticalScrollBar()->value(), at);
    }
    void selectionBoxInLargeIcons()
    {
        for (int i = 0; i < 40; ++i)
            m->put(QString("D:\\Many\\f%1.txt").arg(i, 2, 10, QChar(u'0')));
        auto w = open("D:\\Many");
        w->resize(1086, 633);
        QTRY_COMPARE(w->view()->count(), 40);
        QVERIFY(run(w.get(), "viewLargeIcons"));
        FileList *l = w->view()->list();
        const int n = 7;
        // It starts in the space at the left. It takes two columns of two rows.
        dragTo(l, {3, 60}, {15 + 120 + 30, 123 + 50});
        QCOMPARE(chosen(l), QList<int>({0, 1, n, n + 1}));
        shot(w.get(), "box-large");
        moveTo(l, {15 + 110, 122}); // the space between the files
        QCOMPARE(chosen(l), QList<int>{0});
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, {}, {15 + 110, 122});
        dragTo(l, {3, 60}, {15 + n * 120 - 5, 123 + 50}, Qt::ControlModifier);
        QCOMPARE(chosen(l).size(), 2 * n - 1);
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, Qt::ControlModifier, {500, 200});
        // A drag from a file draws no box.
        dragTo(l, {60, 60}, {300, 200});
        QVERIFY(l->selectionBox().isEmpty());
        QTest::mouseRelease(l->viewport(), Qt::LeftButton, {}, {300, 200});
    }
    void toolbarMenuAndOptions()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        const QStringList standard{"properties", "newFolder"};
        QCOMPARE(w->titleBar()->buttons(), standard);
        {
            QMenu menu;
            w->titleBar()->fillCustomiseMenu(&menu);
            QCOMPARE(texts(menu), QString("-|Undo|Delete|Properties|New folder|Rename|-|More commands..."));
            QCOMPARE(menu.actions().first()->text(), QString("Customise Quick Access Toolbar"));
            QAccessibleInterface *a = QAccessible::queryAccessibleInterface(&menu)->child(3);
            QCOMPARE(a->text(QAccessible::Name), QString("Properties"));
            QVERIFY(a->state().checkable && a->state().checked);
            QVERIFY(a->text(QAccessible::Accelerator).startsWith("Alt+"));
            menu.actions().at(5)->trigger();
            QCOMPARE(w->titleBar()->buttons(), standard + QStringList("rename"));
        }
        auto other = open(Docs);
        QCOMPARE(other->titleBar()->buttons(), standard + QStringList("rename"));

        auto options = [&] {
            QMenu menu;
            w->titleBar()->fillCustomiseMenu(&menu);
            menu.actions().last()->trigger();
            return w->findChild<OptionsDialog *>();
        };
        OptionsDialog *d = options();
        QVERIFY(d && d->isVisible());
        auto *page = d->findChild<ToolbarPage *>();
        if (const QString dir = qEnvironmentVariable("WINLIKE_SHOTS"); !dir.isEmpty())
            d->grab().save(dir + "/options.png");
        QCOMPARE(page->all()->count(), w->commands()->ids().size());
        QCOMPARE(page->ids(), standard + QStringList("rename"));
        page->all()->setCurrentRow(int(w->commands()->ids().indexOf("sortDate")));
        QCOMPARE(page->all()->currentItem()->text(), QString("Sort by: Date modified"));
        page->button("Add")->click();
        QCOMPARE(page->ids(), QStringList({"properties", "sortDate", "newFolder", "rename"}));
        QVERIFY(!page->button("Add")->isEnabled()); // one time only
        page->button("Move Up")->click();
        QVERIFY(!page->button("Move Up")->isEnabled());
        page->chosen()->setCurrentRow(3);
        QVERIFY(!page->button("Move Down")->isEnabled());
        page->button("Remove")->click();
        d->reject();
        QCOMPARE(w->titleBar()->buttons(), standard + QStringList("rename")); // Cancel
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);

        d = options();
        page = d->findChild<ToolbarPage *>();
        page->all()->setCurrentRow(int(w->commands()->ids().indexOf("hidden")));
        page->button("Add")->click();
        while (page->chosen()->count() > 1) {
            page->chosen()->setCurrentRow(0);
            page->button("Remove")->click();
        }
        d->accept();
        QCOMPARE(w->titleBar()->buttons().size(), 1);
        QCOMPARE(other->titleBar()->buttons(), w->titleBar()->buttons());
        QCOMPARE(open(Docs)->titleBar()->buttons(), w->titleBar()->buttons());
        QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
        d = options();
        page = d->findChild<ToolbarPage *>();
        page->button("Restore defaults")->click();
        d->accept();
        QCOMPARE(w->titleBar()->buttons(), standard);
    }

    void searchBothPanes()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->setSearch("needle");
        QTRY_VERIFY(done(w->view()));
        QCOMPARE(names(w->view()), QStringList({"needle.doc"}));
        QCOMPARE(w->view()->list()->model()->index(0, FileTable::Folder).data().toString(), "Deep (" + Docs + "\\Sub 10)");
        QCOMPARE(w->view()->list()->model()->index(0, FileTable::FolderPath).data().toString(), Docs + "\\Sub 10\\Deep");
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
    // With the window around it, because the focus can go to other parts.
    void arrowOpensTheHistoryFromTheText()
    {
        auto w = open(Docs);
        QTRY_COMPARE(w->view()->count(), 4);
        w->activateWindow();
        AddressBar *bar = w->addressRow()->bar();
        HistoryList *l = bar->historyList();
        // The press goes to the window, as from a real mouse.
        auto click = [&] {
            const QPoint at = bar->mapTo(w.get(), bar->historyRect().center());
            QTest::mouseClick(w->windowHandle(), Qt::LeftButton, {}, at);
            QTest::qWait(50);
        };
        click();
        QVERIFY(l->isVisible() && bar->isEditing());
        QTest::keyClick(l, Qt::Key_Escape);
        QTest::qWait(50);
        QVERIFY(!l->isVisible() && bar->isEditing());
        click();
        QVERIFY(bar->isEditing());
        QVERIFY(l->isVisible());
        QCOMPARE(QApplication::focusWidget(), bar->lineEdit());
        l->hide();
        // Go, with the mouse.
        bar->lineEdit()->selectAll();
        QTest::keyClicks(bar->lineEdit(), "C:\\");
        if (QWidget *p = QApplication::activePopupWidget())
            p->hide();
        QVERIFY(bar->isChanged());
        QTest::mouseClick(w->windowHandle(), Qt::LeftButton, {}, bar->mapTo(w.get(), bar->refreshRect().center()));
        QTRY_VERIFY(w->view()->url() != u(Docs));
        QVERIFY(!bar->isEditing());
        // A click in the files ends the text state.
        bar->edit();
        QTest::mouseClick(w->windowHandle(), Qt::LeftButton, {}, w->view()->mapTo(w.get(), QPoint(300, 300)));
        QTRY_VERIFY(!bar->isEditing());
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
    void shownNames()
    {
        auto same = [](const QString &t) { QCOMPARE(Location::shownName(t), t); };
        same("a b.txt");
        same(QString::fromUtf8("é 日本 العربية می‌خواهم 👨‍👩‍👧 ❤️.jpg")); // the joiners are a part of these
        QCOMPARE(Location::shownName(QString::fromUtf8("a\u202eb\u200fc\u200dd\u00ade")), QString("a[U+202E]b[U+200F]c[U+200D]d[U+00AD]e"));
        QCOMPARE(Location::shownName("a\nb\tc\x7f"), QString("a[U+000A]b[U+0009]c[U+007F]"));
        QCOMPARE(Location::shownText("a\nb\x1b"), QString("a\nb[U+001B]"));
        QCOMPARE(Location::shownName(Location::shownName("a\nb")), Location::shownName("a\nb"));
        QCOMPARE(Location::shownName(QString::fromUcs4(U"\U000e0041x")), QString("[U+E0041]x"));
    }
    // As measured on Windows (docs/spec.md, "Drags of files").
    void ruleOfADrop()
    {
        MemoryFiles f;
        const Qt::KeyboardModifiers none, ctrl = Qt::ControlModifier, shift = Qt::ShiftModifier, alt = Qt::AltModifier;
        auto rule = [&](const QStringList &files, const char *folder, Qt::KeyboardModifiers keys) {
            QList<QUrl> urls;
            QSet<QUrl> from;
            for (const QString &p : files) {
                urls << u(p);
                from << Location::normal(f.parentOf(u(p)));
            }
            return f.dropAction(DraggedFiles(urls, from), u(folder), keys);
        };
        using enum DropAction;
        const QStringList file{"C:\\a\\x.txt"}, folder{"C:\\a\\b"}, two{"C:\\a\\x.txt", "D:\\y.txt"};
        const struct { QStringList files; const char *to; Qt::KeyboardModifiers keys; DropAction want; } all[] = {
            {file, "C:\\c", none, Move}, {file, "C:\\c", ctrl, Copy}, {file, "C:\\c", shift, Move}, {file, "C:\\c", alt, Link}, {file, "C:\\c", ctrl | shift, Link},
            {file, "D:\\c", none, Copy}, {file, "D:\\c", shift, Move}, {file, "D:\\", ctrl, Copy},
            {file, "C:\\a", none, None}, {file, "C:\\a", shift, None}, {file, "C:\\a", ctrl, Copy}, {file, "C:\\a", alt, Link},
            {folder, "C:\\a\\b", none, None}, {folder, "C:\\a\\b", ctrl, None}, {folder, "C:\\a\\b", alt, None}, {folder, "C:\\a\\b\\c\\d", ctrl, None}, {folder, "C:\\a\\bb", none, Move},
            {two, "C:\\c", none, Copy}, {two, "C:\\a", none, Copy}, {two, "C:\\a", shift, Move}, {{}, "C:\\a", ctrl, None},
        };
        for (const auto &x : all)
            QVERIFY2(rule(x.files, x.to, x.keys) == x.want, qPrintable(x.files.join(' ') + " > " + x.to + QString(" %1").arg(int(x.keys))));
        for (const QUrl &v : {Location::quickAccess(), Location::thisPc(), Location::network(), QUrl()})
            QCOMPARE(f.dropAction(DraggedFiles({u(file[0])}, {u("C:\\a")}), v, ctrl), None);
    }
    void namesAreNeverHtml()
    {
        const QString html = "<b>bill<i>x and a very long name after it, so that it does not fit.pdf", turned = QString("a") + QChar(0x202e) + "fdp.exe",
                      folder = QString("n & <u>") + QChar(0x202e) + "x";
        m->put("D:\\t\\" + html, "needle");
        m->put("D:\\t\\" + turned);
        m->put("D:\\t\\" + folder + "\\in.txt", "needle");
        auto w = open("D:\\t");
        FolderView *v = w->view();
        QTRY_COMPARE(v->count(), 3);
        QVERIFY(names(v).contains("a[U+202E]fdp.exe"));
        QVERIFY(names(v).contains("n & <u>[U+202E]x"));
        const int row = int(names(v).indexOf(html));
        v->list()->header()->resizeSection(0, 80);
        for (const auto look : {Looks::Details, Looks::LargeIcons, Looks::MediumIcons, Looks::Tiles}) {
            v->list()->setLook(look);
            QToolTip::hideText();
            const QModelIndex i = v->list()->model()->index(row, 0);
            const QPoint at = v->list()->visualRect(i).center();
            QHelpEvent help(QEvent::ToolTip, at, v->list()->viewport()->mapToGlobal(at));
            QApplication::sendEvent(v->list()->viewport(), &help);
            const QString tip = QToolTip::text();
            QVERIFY(!tip.isEmpty());
            QCOMPARE(QTextDocumentFragment::fromHtml(tip).toPlainText().simplified(), html);
        }
        v->list()->setLook(Looks::Details);
        // A rename starts with the real name.
        v->selectName(turned);
        QVERIFY(run(w.get(), "rename"));
        QLineEdit *e = nullptr;
        QTRY_VERIFY((e = v->list()->viewport()->findChild<QLineEdit *>()));
        QCOMPARE(e->text(), turned);
        QTest::keyClick(e, Qt::Key_Escape);

        v->open(u("D:\\t\\" + folder));
        QTRY_COMPARE(v->count(), 1);
        QCOMPARE(v->title(), QString("n & <u>[U+202E]x"));
        QCOMPARE(w->windowTitle(), v->title());
        QCOMPARE(names(w->addressRow()->bar()->crumbs()).last(), v->title());
        run(w.get(), "copyPath");
        // The message about a path.
        v->open(u("D:\\none <img> " + QString(QChar(0x202e))));
        QMessageBox *b = nullptr;
        QTRY_VERIFY((b = w->findChild<QMessageBox *>()));
        QCOMPARE(b->textFormat(), Qt::PlainText);
        QVERIFY2(b->text().contains("none <img> [U+202E]"), qPrintable(b->text()));
        delete b;
        // The text pane, and the paths below the address field.
        v->open(u("D:\\t"));
        QTRY_COMPARE(v->count(), 3);
        v->setSearch("needle");
        QTRY_VERIFY(done(v));
        const auto *r = v->textPane()->results();
        QStringList shown;
        for (int i = 0; i < r->rowCount(); ++i)
            shown << r->index(i, 0).data().toString();
        QVERIFY2(shown.contains("n & <u>[U+202E]x"), qPrintable(shown.join('|')));
        v->textPane()->results()->setFlat(true);
        shown.clear();
        for (int i = 0; i < r->rowCount(); ++i)
            shown << r->index(i, 0).data(TextResults::WhereRole).toString();
        QVERIFY2(shown.contains("n & <u>[U+202E]x"), qPrintable(shown.join('|')));
        auto *popup = w->addressRow()->bar()->lineEdit()->window()->findChild<AddressBar *>()->findChild<QCompleter *>()->popup();
        QCOMPARE(static_cast<QStyledItemDelegate *>(popup->itemDelegate())->displayText(turned, {}), QString("a[U+202E]fdp.exe"));
    }
    void searchHasALimitOfFolders()
    {
        for (int i = 0; i < 40; ++i)
            m->putFolder(QStringLiteral("D:\\many\\f%1").arg(i));
        m->put("D:\\many\\needle.txt");
        const int was = std::exchange(Search::maxWaiting, 10);
        const auto back = qScopeGuard([was] { Search::maxWaiting = was; });
        Search s(m.get());
        int found = 0;
        connect(&s, &Search::namesFound, this, [&](const QList<FileInfo> &f) { found += int(f.size()); });
        s.start(u("D:\\many"), "needle", false);
        QTRY_VERIFY(!s.isRunning());
        QCOMPARE(found, 1);
        QVERIFY(s.isFull());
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
