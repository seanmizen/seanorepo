// The window, the folder views and the commands, on real files.
#include "addressbar.h"
#include "addressrow.h"
#include "filetable.h"
#include "kdefiles.h"
#include "filelist.h"
#include "folderview.h"
#include "mainwindow.h"
#include "navpane.h"
#include "titlebar.h"
#include <QApplication>
#include <QClipboard>
#include <QDir>
#include <QLineEdit>
#include <KPropertiesDialog>
#include <QMenu>
#include <QRegularExpression>
#include <QMessageBox>
#include <QMimeData>
#include <QPushButton>
#include <QSplitter>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>

class TestWindow : public QObject
{
    Q_OBJECT
    KdeFiles m_files;
    QTemporaryDir m_home;
    QString m_dir;
    static QUrl u(const QString &p) { return QUrl::fromLocalFile(p); }
    static void write(const QString &p, int bytes = 3)
    {
        QFile f(p);
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write(QByteArray(bytes, 'x'));
    }
    std::unique_ptr<MainWindow> open(const QString &path)
    {
        auto w = std::make_unique<MainWindow>(&m_files, MainWindow::Theme::Dark);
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
    static bool run(MainWindow *w, const char *id) { return w->commands()->run(QString::fromLatin1(id)); }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_home.isValid());
        qputenv("HOME", m_home.path().toUtf8());
        for (const char *v : {"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"})
            qputenv(v, (m_home.path() + QStringLiteral("/.") + QString::fromLatin1(v)).toUtf8());
    }
    void init()
    {
        static int n = 0;
        m_dir = m_home.path() + QStringLiteral("/t%1").arg(++n);
        QVERIFY(QDir().mkpath(m_dir + "/Sub 10/Deep"));
        QVERIFY(QDir().mkpath(m_dir + "/Sub 2"));
        write(m_dir + "/b.txt", 1025);
        write(m_dir + "/a.tar");
        write(m_dir + "/.hidden");
    }

    void listsFoldersFirstInNumberOrder()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(names(w->view()), QStringList({"Sub 2", "Sub 10", "a.tar", "b.txt"}));
        QCOMPARE(w->statusText(), QString("4 items"));
        QVERIFY(run(w.get(), "extensions"));
        QCOMPARE(names(w->view()), QStringList({"Sub 2", "Sub 10", "a", "b"}));
        QVERIFY(run(w.get(), "extensions"));
        QVERIFY(run(w.get(), "hidden"));
        QTRY_COMPARE(w->view()->count(), 5);
        QVERIFY(run(w.get(), "hidden"));
        QTRY_COMPARE(w->view()->count(), 4);
    }
    void reversedOrderLikeWindows()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->list()->sortByColumn(0, Qt::DescendingOrder);
        QCOMPARE(names(w->view()), QStringList({"b.txt", "a.tar", "Sub 10", "Sub 2"}));
        w->view()->list()->sortByColumn(1, Qt::DescendingOrder);
        QCOMPARE(names(w->view()), QStringList({"b.txt", "a.tar", "Sub 10", "Sub 2"}));
        w->view()->list()->sortByColumn(FileTable::Type, Qt::DescendingOrder);
        QCOMPARE(names(w->view()).mid(0, 2), QStringList({"Sub 10", "Sub 2"}));
    }
    void sizesLikeWindows()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        auto *l = w->view()->list();
        QCOMPARE(l->names()->display(l->model()->index(3, 1)), QString("2 KB"));
        QCOMPARE(l->names()->display(l->model()->index(0, 1)), QString());
        w->view()->selectName("b.txt");
        QCOMPARE(w->statusText(), QString("4 items | 1 item selected  1.00 KB"));
    }

    // The rule that keeps tabs easy: two views, one window, separate state.
    void twoViewsAreIndependent()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        FolderView *first = w->view();
        first->selectName("a.tar");
        w->addView(u(m_dir + "/Sub 10"));
        QTRY_COMPARE(w->view()->count(), 1);
        QCOMPARE(w->viewCount(), 2);
        QCOMPARE(w->windowTitle(), QString("Sub 10"));
        QVERIFY(!w->commands()->isEnabled("copy"));
        w->view()->open(u(m_dir + "/Sub 10/Deep"));
        QTRY_VERIFY(w->commands()->isEnabled("back"));
        w->setCurrentView(0);
        QCOMPARE(w->view(), first);
        QCOMPARE(w->addressRow()->bar()->url(), u(m_dir));
        QVERIFY(w->commands()->isEnabled("copy"));
        QVERIFY(!w->commands()->isEnabled("back"));
        // A change in the view behind must not move the address bar.
        w->closeView(1);
        QCOMPARE(w->viewCount(), 1);
        QCOMPARE(w->view(), first);
    }
    void backForwardUp()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->open(u(m_dir + "/Sub 10"));
        QTRY_COMPARE(w->view()->url(), u(m_dir + "/Sub 10"));
        QVERIFY(run(w.get(), "back"));
        QCOMPARE(w->addressRow()->bar()->url(), u(m_dir));
        QTRY_COMPARE(w->view()->selectedItems().size(), 1); // the folder that we left
        QCOMPARE(w->view()->selectedItems().first().name, QString("Sub 10"));
        QVERIFY(run(w.get(), "forward"));
        QCOMPARE(w->view()->url(), u(m_dir + "/Sub 10"));
        QVERIFY(!w->commands()->isEnabled("forward"));
        QVERIFY(run(w.get(), "up"));
        QTRY_COMPARE(w->view()->url(), u(m_dir));
        QTRY_COMPARE(w->view()->selectedItems().size(), 1);
        QCOMPARE(w->view()->steps().size(), 3);
    }
    void missingFolderKeepsTheOldOne()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->open(u(m_dir + "/none"));
        QMessageBox *box = nullptr;
        QTRY_VERIFY((box = w->findChild<QMessageBox *>()));
        QVERIFY(box->text().contains("none"));
        QCOMPARE(w->view()->url(), u(m_dir));
        QCOMPARE(w->view()->steps().size(), 1);
        box->close();
    }
    void thisPcOpensPlaces()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectAll();
        w->view()->open(Location::thisPc());
        QTRY_COMPARE(w->view()->url(), Location::thisPc());
        QCOMPARE(w->view()->count(), m_files.computer().size());
        for (const char *id : {"copy", "delete", "deletePermanently", "paste", "newFolder", "up"})
            QVERIFY2(!w->commands()->isEnabled(QString::fromLatin1(id)), id);
    }

    void newFolderThenRename()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        QVERIFY(run(w.get(), "newFolder"));
        QLineEdit *edit = nullptr;
        QTRY_VERIFY((edit = w->view()->list()->viewport()->findChild<QLineEdit *>()));
        QTRY_COMPARE(edit->selectedText(), QString("New folder"));
        edit->setText("Made here");
        QTest::keyClick(edit, Qt::Key_Return);
        QTRY_VERIFY(QFileInfo(m_dir + "/Made here").isDir());
        QVERIFY(!QFileInfo::exists(m_dir + "/New folder"));
    }
    void renameSelectsTheNameWithoutExtension()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("b.txt");
        QVERIFY(run(w.get(), "rename"));
        QLineEdit *edit = nullptr;
        QTRY_VERIFY((edit = w->view()->list()->viewport()->findChild<QLineEdit *>()));
        QTRY_COMPARE(edit->selectedText(), QString("b"));
        QTest::keyClick(edit, Qt::Key_Escape);
        QVERIFY(QFileInfo::exists(m_dir + "/b.txt"));
    }
    void copyPasteAndCutPaste()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("a.tar");
        QVERIFY(run(w.get(), "copy"));
        w->view()->open(u(m_dir + "/Sub 2"));
        QTRY_COMPARE(w->view()->url(), u(m_dir + "/Sub 2"));
        QVERIFY(run(w.get(), "paste"));
        QTRY_VERIFY(QFileInfo::exists(m_dir + "/Sub 2/a.tar"));
        QVERIFY(QFileInfo::exists(m_dir + "/a.tar"));
        QVERIFY(run(w.get(), "back"));
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("b.txt");
        QVERIFY(run(w.get(), "cut"));
        w->view()->open(u(m_dir + "/Sub 2"));
        QTRY_COMPARE(w->view()->url(), u(m_dir + "/Sub 2"));
        QVERIFY(run(w.get(), "paste"));
        QTRY_VERIFY(QFileInfo::exists(m_dir + "/Sub 2/b.txt"));
        QTRY_VERIFY(!QFileInfo::exists(m_dir + "/b.txt"));
    }
    void copyPath()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("a.tar");
        QVERIFY(run(w.get(), "copyPath"));
        QCOMPARE(QApplication::clipboard()->text(), m_dir + "/a.tar");
    }
    void deleteGoesToTheTrash()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("a.tar");
        QVERIFY(run(w.get(), "delete"));
        QTRY_VERIFY_WITH_TIMEOUT(!QFileInfo::exists(m_dir + "/a.tar") || QApplication::activeModalWidget(), 8000);
        QTRY_VERIFY(!QFileInfo::exists(m_dir + "/a.tar"));
        QVERIFY(QDir(m_home.path()).exists(QStringLiteral(".XDG_DATA_HOME/Trash/files/a.tar")));
    }

    void selectCommands()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        QVERIFY(run(w.get(), "selectAll"));
        QCOMPARE(w->view()->selectedItems().size(), 4);
        QVERIFY(w->commands()->isEnabled("rename"));
        QVERIFY(run(w.get(), "selectNone"));
        QCOMPARE(w->view()->selectedItems().size(), 0);
        w->view()->selectName("a.tar");
        QVERIFY(run(w.get(), "invertSelection"));
        QCOMPARE(w->view()->selectedItems().size(), 3);
    }
    void propertiesOpens()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectName("a.tar");
        QVERIFY(run(w.get(), "properties"));
        KPropertiesDialog *d = nullptr;
        QTRY_VERIFY((d = w->findChild<KPropertiesDialog *>()));
        QCOMPARE(d->item().name(), QString("a.tar"));
        d->close();
    }
    void undoRemovesTheCopy()
    {
        auto w = open(m_dir + "/Sub 2");
        QTRY_COMPARE(w->view()->url(), u(m_dir + "/Sub 2"));
        auto *d = new QMimeData;
        d->setUrls({u(m_dir + "/a.tar")});
        QApplication::clipboard()->setMimeData(d);
        QVERIFY(run(w.get(), "paste"));
        QTRY_VERIFY(QFileInfo::exists(m_dir + "/Sub 2/a.tar"));
        QTRY_VERIFY(w->commands()->isEnabled("undo"));
        QTest::qWait(300); // the job ends after the file appears
        QVERIFY(run(w.get(), "undo"));
        // KDE asks first, because undo deletes the copy.
        QPushButton *yes = nullptr;
        for (int i = 0; i < 40 && QFileInfo::exists(m_dir + "/Sub 2/a.tar"); ++i) {
            QTest::qWait(50);
            for (QWidget *t : QApplication::topLevelWidgets())
                if (auto *box = qobject_cast<QDialog *>(t); box && box->isVisible())
                    for (QPushButton *b : box->findChildren<QPushButton *>())
                        if (b->isDefault() || b->text().contains("Delete"))
                            yes = b;
            if (yes)
                yes->click(), yes = nullptr;
        }
        QVERIFY(!QFileInfo::exists(m_dir + "/Sub 2/a.tar"));
        QVERIFY(QFileInfo::exists(m_dir + "/a.tar"));
    }

    void menusHaveTheOrderOfWindows()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        auto texts = [&](bool onFile, bool more) {
            QMenu m;
            w->fillMenu(&m, onFile, more);
            QStringList out;
            for (QAction *x : m.actions())
                out << (x->isSeparator() ? QStringLiteral("-") : x->text().remove(QLatin1Char('&')));
            return out.join(QLatin1Char('|'));
        };
        w->view()->selectNone();
        QVERIFY2(QRegularExpression("^View\\|Sort by\\|Refresh\\|-\\|Paste\\|(Undo[^|]*\\|)?Open in Terminal\\|-\\|New\\|-\\|Properties$").match(texts(false, false)).hasMatch(), qPrintable(texts(false, false)));
        w->view()->selectName("Sub 2");
        QString t = texts(true, false);
        QVERIFY2(t.startsWith("Open|Open in new window|"), qPrintable(t));
        QVERIFY2(t.endsWith("-|Cut|Copy|-|Delete|Rename|-|Properties"), qPrintable(t));
        QVERIFY2(!t.contains("-|-"), qPrintable(t));
        w->view()->selectName("a.tar");
        t = texts(true, true);
        QVERIFY2(t.startsWith("Open|") && !t.contains("new window") && t.contains("|Copy|Copy path|"), qPrintable(t));
    }
    void sortCommands()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        QVERIFY(run(w.get(), "sortSize"));
        QVERIFY(run(w.get(), "sortDown"));
        QCOMPARE(names(w->view()).first(), QString("b.txt"));
        QVERIFY(w->commands()->find("sortSize")->checked());
        QVERIFY(!w->commands()->find("sortUp")->checked());
    }

    void titleBarButtonsAreASetting()
    {
        {
            auto w = open(m_dir);
            QCOMPARE(w->titleBar()->buttons(), QStringList({"properties", "newFolder"}));
            w->titleBar()->setButtons({"undo", "not-a-command", "newFolder", "undo"});
            QCOMPARE(w->titleBar()->buttons(), QStringList({"undo", "newFolder"}));
            Q_EMIT w->titleBar()->buttonsChanged(w->titleBar()->buttons());
        }
        auto w = open(m_dir);
        QCOMPARE(w->titleBar()->buttons(), QStringList({"undo", "newFolder"}));
        QTRY_COMPARE(w->view()->count(), 4);
        QTest::mouseClick(w->titleBar(), Qt::LeftButton, {}, w->titleBar()->buttonRect(1).center());
        QTRY_VERIFY(QFileInfo(m_dir + "/New folder").isDir());
    }
    void captionButtons()
    {
        auto w = open(m_dir);
        TitleBar *t = w->titleBar();
        QTest::mouseClick(t, Qt::LeftButton, {}, t->captionRect(1).center());
        QTRY_VERIFY(w->isMaximized());
        QTest::mouseClick(t, Qt::LeftButton, {}, t->captionRect(1).center());
        QTRY_VERIFY(!w->isMaximized());
        // Press on Close and release on another place: nothing happens.
        QTest::mousePress(t, Qt::LeftButton, {}, t->captionRect(2).center());
        QTest::mouseRelease(t, Qt::LeftButton, {}, t->captionRect(0).center());
        QVERIFY(w->isVisible());
        QTest::mouseClick(t, Qt::LeftButton, {}, t->captionRect(2).center());
        QVERIFY(!w->isVisible());
    }
    void dividersHaveThePointerOfTheWindowEdge()
    {
        MainWindow w(&m_files, MainWindow::Theme::Dark);
        w.addView(u(m_home.path()));
        const auto all = w.findChildren<QSplitter *>();
        QCOMPARE(all.size(), 2);
        for (const QSplitter *s : all)
            QCOMPARE(s->handle(1)->cursor().shape(), s->orientation() == Qt::Horizontal ? Qt::SizeHorCursor : Qt::SizeVerCursor);
    }
    void navigationPane()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        NavPane *n = w->navPane();
        n->setPinned({u(m_dir)});
        QCOMPARE(n->shownNames().mid(0, 3), QStringList({"Quick access", QFileInfo(m_dir).fileName(), "This PC"}));
        QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->arrowRect(1).center());
        QTRY_COMPARE(n->shownNames().mid(1, 3), QStringList({QFileInfo(m_dir).fileName(), "Sub 2", "Sub 10"}));
        QTest::mouseClick(n->viewport(), Qt::LeftButton, {}, n->rowRect(3).center());
        QTRY_COMPARE(w->view()->url(), u(m_dir + "/Sub 10"));
    }

    // The drops of a place, on real files.
    void dropsMakeRealLinksAndPins()
    {
        auto w = open(m_dir);
        QTRY_COMPARE(w->view()->count(), 4);
        auto drop = [](QWidget *to, QPoint at, const QUrl &place) {
            const std::unique_ptr<QMimeData> data(KdeFiles::dragData({place}));
            QDragEnterEvent enter(at, Qt::CopyAction, data.get(), Qt::LeftButton, {});
            QApplication::sendEvent(to, &enter);
            QDropEvent e(QPointF(at), Qt::CopyAction, data.get(), Qt::LeftButton, {});
            QApplication::sendEvent(to, &e);
        };
        QWidget *files = w->view()->list()->viewport();
        drop(files, {files->width() - 20, files->height() - 20}, u(m_dir + "/Sub 2"));
        QTRY_COMPARE(QFileInfo(m_dir + "/Sub 2 - Shortcut").symLinkTarget(), m_dir + "/Sub 2");
        QTRY_COMPARE(w->view()->count(), 5); // the folder shows it
        drop(files, {files->width() - 20, files->height() - 20}, Location::quickAccess());
        QTRY_COMPARE(w->view()->count(), 6);
        w->view()->selectName("Quick access - Shortcut.desktop");
        QVERIFY(run(w.get(), "open"));
        QTRY_COMPARE(w->view()->url(), Location::quickAccess());

        NavPane *n = w->navPane();
        const QList<QUrl> before = w->pinned();
        drop(n->viewport(), {90, n->rowRect(1).y()}, u(m_dir));
        QCOMPARE(w->pinned(), QList<QUrl>{u(m_dir)} + before);
        QCOMPARE(open(m_dir)->pinned(), w->pinned());
        n->pinsChanged(before);
        // The time of birth is a column that this system can fill.
        w->view()->open(u(m_dir));
        QTRY_COMPARE(w->view()->count(), 6);
        QVERIFY(!w->view()->list()->model()->index(0, FileTable::Created).data().toString().isEmpty());
    }

    // The numbers of docs/spec.md. The ribbon is not there yet, so y values
    // below the title bar are 116 less than in the spec.
    void pixels()
    {
        auto w = open(m_dir);
        w->resize(1086, 633);
        QTRY_COMPARE(w->view()->count(), 4);
        w->view()->selectNone();
        const QImage im = w->grab().toImage();
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty())
            im.save(d + "/window.png");
        auto is = [&](int x, int y, const char *c) {
            QVERIFY2(im.pixelColor(x, y) == QColor(QLatin1String(c)), qPrintable(QString("%1,%2 is %3, not %4").arg(x).arg(y).arg(im.pixelColor(x, y).name(), c)));
        };
        // The border lets a part of the desktop through.
        const QColor edge = im.pixelColor(0, 300), want = w->isActiveWindow() ? QColor(58, 58, 58, 168) : QColor(86, 86, 86, 128);
        QCOMPARE(edge.alpha(), want.alpha());
        QVERIFY(qAbs(edge.red() - want.red()) <= 1);
        QCOMPARE(im.pixelColor(0, 0).alpha(), want.alpha());
        for (int x = 1; x < 1085; x += 4) // nothing else does
            for (int y = 1; y < 632; y += 4)
                QCOMPARE(im.pixelColor(x, y).alpha(), 255);
        is(500, 5, "#000000");
        is(31, 15, "#4f4f4f");
        is(101, 15, "#4f4f4f");
        is(970, 15, "#ffffff"); // minimise
        is(1011, 15, "#ffffff"); // maximise
        is(1020, 15, "#ffffff");
        is(225, 300, "#2b2b2b"); // the line beside the navigation pane
        is(224 + 2, 300, "#202020");
        is(498, 70, "#636363"); // the line after Name
        is(642, 70, "#636363");
        is(762, 70, "#636363");
        is(842, 70, "#636363");
        is(600, 608, "#202020");
        is(600, 609, "#333333");
        const QPoint row = w->view()->list()->viewport()->mapTo(w.get(), w->view()->list()->rowRect(w->view()->list()->model()->index(0, 0)).topLeft());
        QCOMPARE(row.y(), 213 - 116);
    }
};
QTEST_MAIN(TestWindow)
#include "test-window.moc"
