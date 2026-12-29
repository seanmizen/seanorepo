// The behaviour of the address bar. Each test is one line of the table in
// docs/spec.md, "Address bar: behaviour".
#include "addressbar.h"
#include "addressrow.h"
#include "kdefiles.h"
#include "crumbmenu.h"
#include "historylist.h"
#include <QApplication>
#include <QDir>
#include <QLineEdit>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>
#include <QWheelEvent>

class TestAddressBar : public QObject
{
    Q_OBJECT
    KdeFiles m_files;
    QTemporaryDir m_home;
    QString m_docs;
    static QUrl u(const QString &p) { return QUrl::fromLocalFile(p); }
    static QStringList names(const QList<Crumb> &c)
    {
        QStringList out;
        for (const Crumb &x : c)
            out << x.name;
        return out;
    }
    static void go(AddressRow *r, const QUrl &url) { r->setState(url, {url}, 0); }
    std::unique_ptr<AddressRow> row(const QString &path, int width = 1084)
    {
        auto r = std::make_unique<AddressRow>(&m_files);
        r->resize(width, AddressRow::Height);
        r->show();
        go(r.get(), u(path));
        return r;
    }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_home.isValid());
        qputenv("HOME", m_home.path().toUtf8());
        qputenv("XDG_CONFIG_HOME", (m_home.path() + QStringLiteral("/.config")).toUtf8());
        m_docs = m_home.path() + QStringLiteral("/Documents");
        for (const char *d : {"Documents/Work/File 10", "Documents/Work/File 2", "Documents/Empty", "Documents/.hidden", "projects/repo"})
            QVERIFY(QDir(m_home.path()).mkpath(QLatin1String(d)));
        QFile f(m_docs + QStringLiteral("/Empty/a.txt"));
        QVERIFY(f.open(QIODevice::WriteOnly));
        QCOMPARE(QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation), m_docs);
    }

    void crumbsLikeWindows()
    {
        const QString home = QFileInfo(m_home.path()).fileName();
        QCOMPARE(names(m_files.crumbs(u(m_docs + "/Work"))), QStringList({"This PC", "Documents", "Work"}));
        QCOMPARE(names(m_files.crumbs(u(m_home.path() + "/projects/repo"))), QStringList({"This PC", home, "projects", "repo"}));
        QCOMPARE(names(m_files.crumbs(u("/etc/apt"))), QStringList({"This PC", "File system", "etc", "apt"}));
        QCOMPARE(names(m_files.crumbs(QUrl("smb://nas/share/a"))), QStringList({"Network", "nas", "share", "a"}));
        QCOMPARE(m_files.crumbs(QUrl("smb://nas/share/a"))[2].url, QUrl("smb://nas/share"));
    }

    void textToUrl_data()
    {
        QTest::addColumn<QString>("text");
        QTest::addColumn<QUrl>("url");
        QTest::newRow("path") << "/etc/apt/" << u("/etc/apt");
        QTest::newRow("spaces around") << "  /etc  " << u("/etc");
        QTest::newRow("quotes") << "\"/etc/my dir\"" << u("/etc/my dir");
        QTest::newRow("percent sign is a character") << "/tmp/100%25" << u("/tmp/100%25");
        QTest::newRow("hash is a character") << "/tmp/a#b" << u("/tmp/a#b");
        QTest::newRow("dots") << "/etc/apt/../ssl" << u("/etc/ssl");
        QTest::newRow("home") << "~/x" << u(m_home.path() + "/x");
        QTest::newRow("file url") << "file:///tmp/a%20b" << u("/tmp/a b");
        QTest::newRow("smb") << "smb://nas/share" << QUrl("smb://nas/share");
        QTest::newRow("windows share") << "\\\\nas\\share" << QUrl("smb://nas/share");
        QTest::newRow("relative") << "apt" << u("/etc/apt");
        QTest::newRow("empty") << "   " << QUrl();
    }
    void textToUrl()
    {
        QFETCH(QString, text);
        QFETCH(QUrl, url);
        QCOMPARE(m_files.fromText(text, u("/etc")), url);
    }

    void clickOnNameGoesThere()
    {
        auto r = row(m_docs + "/Work");
        QSignalSpy spy(r.get(), &AddressRow::navigate);
        QTest::mouseClick(r->bar(), Qt::LeftButton, {}, r->bar()->nameRect(1).center());
        QCOMPARE(spy.takeFirst().at(0).toUrl(), u(m_docs));
    }
    void releaseOnOtherPartDoesNothing()
    {
        auto r = row(m_docs + "/Work");
        QSignalSpy spy(r.get(), &AddressRow::navigate);
        QTest::mousePress(r->bar(), Qt::LeftButton, {}, r->bar()->nameRect(1).center());
        QTest::mouseRelease(r->bar(), Qt::LeftButton, {}, r->bar()->nameRect(2).center());
        QCOMPARE(spy.count(), 0);
    }

    void chevronListsSubfoldersWithCurrentBold()
    {
        auto r = row(m_docs + "/Work");
        QTest::mouseClick(r->bar(), Qt::LeftButton, {}, r->bar()->chevronRect(1).center());
        CrumbMenu *m = r->bar()->menu();
        QVERIFY(m->isVisible());
        QTRY_COMPARE(names(m->items()), QStringList({"Empty", "Work"})); // no hidden folder, no file
        QVERIFY(!m->isBold(0));
        QVERIFY(m->isBold(1));
        QSignalSpy spy(r.get(), &AddressRow::navigate);
        QTest::mouseClick(m, Qt::LeftButton, {}, m->itemRect(0).center());
        QCOMPARE(spy.takeFirst().at(0).toUrl(), u(m_docs + "/Empty"));
        QVERIFY(!m->isVisible());
    }
    void menuSortsNumbers()
    {
        auto r = row(m_docs + "/Work");
        QTRY_VERIFY(!r->bar()->chevronRect(2).isEmpty());
        QTest::mouseClick(r->bar(), Qt::LeftButton, {}, r->bar()->chevronRect(2).center());
        QTRY_COMPARE(names(r->bar()->menu()->items()), QStringList({"File 2", "File 10"}));
    }
    void menuKeyboard()
    {
        auto r = row(m_docs + "/Work");
        QTest::mouseClick(r->bar(), Qt::LeftButton, {}, r->bar()->chevronRect(1).center());
        CrumbMenu *m = r->bar()->menu();
        QTRY_COMPARE(m->items().size(), 2);
        QSignalSpy spy(r.get(), &AddressRow::navigate);
        QTest::keyClicks(m, "w");
        QTest::keyClick(m, Qt::Key_Return);
        QCOMPARE(spy.takeFirst().at(0).toUrl(), u(m_docs + "/Work"));
    }
    void menuMovesToOtherChevron()
    {
        auto r = row(m_docs + "/Work");
        QTest::mouseClick(r->bar(), Qt::LeftButton, {}, r->bar()->chevronRect(1).center());
        CrumbMenu *m = r->bar()->menu();
        QTRY_COMPARE(m->items().size(), 2);
        Q_EMIT m->pointerOutside(r->bar()->mapToGlobal(r->bar()->chevronRect(0).center()));
        QVERIFY(m->isVisible());
        QVERIFY(names(m->items()).contains("File system"));
        QVERIFY(m->isBold(int(names(m->items()).indexOf("Documents"))));
    }
    void lastChevronOnlyWithSubfolders()
    {
        auto with = row(m_docs + "/Work");
        QTRY_VERIFY(!with->bar()->chevronRect(2).isEmpty());
        auto without = row(m_docs + "/Empty");
        QTest::qWait(300);
        QVERIFY(without->bar()->chevronRect(2).isEmpty());
    }

    void clickOnEmptySpaceSelectsFullPath()
    {
        auto r = row(m_docs + "/Work");
        AddressBar *b = r->bar();
        QVERIFY(!b->isEditing());
        QTest::mouseClick(b, Qt::LeftButton, {}, QPoint(b->nameRect(2).right() + 60, 11));
        QVERIFY(b->isEditing());
        QCOMPARE(b->lineEdit()->text(), m_docs + "/Work");
        QCOMPARE(b->lineEdit()->selectedText(), m_docs + "/Work");
    }
    void escRestoresFolders()
    {
        auto r = row(m_docs);
        QSignalSpy spy(r.get(), &AddressRow::navigate);
        r->bar()->edit();
        QTest::keyClicks(r->bar()->lineEdit(), "/nonsense");
        QTest::keyClick(r->bar()->lineEdit(), Qt::Key_Escape);
        QVERIFY(!r->bar()->isEditing());
        QCOMPARE(spy.count(), 0);
        r->bar()->edit();
        QCOMPARE(r->bar()->lineEdit()->text(), m_docs);
    }
    void enterGoesThere()
    {
        auto r = row(m_docs);
        QSignalSpy spy(r.get(), &AddressRow::navigate);
        r->bar()->edit();
        QTest::keyClicks(r->bar()->lineEdit(), "/etc");
        QTest::keyClick(r->bar()->lineEdit(), Qt::Key_Return);
        QCOMPARE(spy.takeFirst().at(0).toUrl(), u("/etc"));
    }
    void typingSuggestsFolders()
    {
        auto r = row(m_docs);
        r->bar()->edit();
        QTest::keyClicks(r->bar()->lineEdit(), m_docs + "/W");
        QTRY_VERIFY(!r->bar()->suggestions().isEmpty());
        QVERIFY2(r->bar()->suggestions().first().startsWith(m_docs + "/Work"), qPrintable(r->bar()->suggestions().join('|')));
    }
    // The open list gets the keys, not the text field.
    void enterWithOpenSuggestions()
    {
        auto r = row(m_docs);
        QSignalSpy spy(r.get(), &AddressRow::navigate);
        r->bar()->edit();
        QTest::keyClicks(r->bar()->lineEdit(), m_home.path() + "/projects/r");
        QWidget *list = QApplication::activePopupWidget();
        QTRY_VERIFY((list = QApplication::activePopupWidget()));
        QTest::keyClick(list, Qt::Key_Down);
        QTRY_COMPARE(r->bar()->lineEdit()->text(), m_home.path() + "/projects/repo/");
        QTest::keyClick(list, Qt::Key_Return);
        QCOMPARE(spy.count(), 1);
        QCOMPARE(spy.takeFirst().at(0).toUrl(), u(m_home.path() + "/projects/repo"));
        QVERIFY(!r->bar()->isEditing());
        // Enter on the typed text, with the list open and no row selected.
        r->bar()->edit();
        QTest::keyClicks(r->bar()->lineEdit(), m_home.path() + "/projects");
        QTRY_VERIFY((list = QApplication::activePopupWidget()));
        QTest::keyClick(list, Qt::Key_Return);
        QCOMPARE(spy.count(), 1);
        QCOMPARE(spy.takeFirst().at(0).toUrl(), u(m_home.path() + "/projects"));
    }
    void f4OpensHistoryWithoutSelection()
    {
        auto r = row(m_docs);
        go(r.get(), u("/etc"));
        AddressBar *b = r->bar();
        b->openHistory();
        QVERIFY(b->isEditing());
        QVERIFY(!b->lineEdit()->hasSelectedText());
        HistoryList *l = b->historyList();
        QVERIFY(l->isVisible());
        QCOMPARE(l->model()->rowCount(), 2);
        QCOMPARE(l->place(0).name, QString("/etc"));
        QCOMPARE(l->place(1).name, m_docs);
        QCOMPARE(l->row(), 0); // the open place
        QTest::keyClick(l, Qt::Key_F4);
        QVERIFY(!l->isVisible() && b->isEditing());
    }
    void historyShowsMarksAndKeepsThePath()
    {
        const QString path = m_docs + "/a" + QChar(0x202e) + "gpj.exe";
        auto r = row(m_docs);
        go(r.get(), u(path));
        AddressBar *b = r->bar();
        b->openHistory();
        HistoryList *l = b->historyList();
        QCOMPARE(l->model()->index(0, 0).data().toString(), m_docs + "/a[U+202E]gpj.exe");
        QCOMPARE(l->place(0).name, path);
        QTest::keyClick(l, Qt::Key_Down);
        QTest::keyClick(l, Qt::Key_Up);
        QCOMPARE(b->lineEdit()->text(), path);
        l->hide();
    }
    // Each step of this test comes from a run on Windows 10.
    void historyListAsInWindows()
    {
        auto r = row(m_docs);
        for (int i = 0; i < 19; ++i)
            go(r.get(), u(QStringLiteral("/p%1").arg(i)));
        go(r.get(), u("/etc"));
        AddressBar *b = r->bar();
        HistoryList *l = b->historyList();
        QLineEdit *e = b->lineEdit();
        QSignalSpy to(b, &AddressBar::navigate);
        const QPoint arrow = b->historyRect().center();
        auto open = [&] {
            b->cancelEdit();
            QTest::mouseClick(b, Qt::LeftButton, {}, arrow);
            QVERIFY(l->isVisible());
        };
        // It opens when the button goes up.
        QTest::mousePress(b, Qt::LeftButton, {}, arrow);
        QVERIFY(!l->isVisible() && !b->isEditing());
        QTest::mouseRelease(b, Qt::LeftButton, {}, arrow);
        QVERIFY(l->isVisible());
        QCOMPARE(e->selectedText(), QString("/etc"));
        QCOMPARE(l->row(), 0);
        QCOMPARE(l->size(), QSize(b->historyRect().right(), 14 * 16 + 4));
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty()) {
            l->grab().save(d + "/history.png");
            b->grab().save(d + "/history-bar.png");
        }
        // The highlight follows the pointer, and the text does not. A list that
        // opens below the pointer keeps its row.
        auto point = [&](int y) { QTest::mouseMove(l->viewport(), {200, y}); };
        point(3 * 16 + 5);
        point(3 * 16 + 6);
        QCOMPARE(l->row(), 3);
        point(5 * 16 + 5);
        QCOMPARE(l->row(), 5);
        QCOMPARE(e->text(), QString("/etc"));
        QTest::mouseMove(l->viewport(), {200, 400});
        QCOMPARE(l->row(), 5);
        // The keys go on from there, and they change the text.
        QTest::keyClick(l, Qt::Key_Down);
        QCOMPARE(l->row(), 6);
        QCOMPARE(e->text(), l->place(6).name);
        QCOMPARE(e->selectedText(), e->text());
        QVERIFY(b->isChanged());
        QTest::keyClick(l, Qt::Key_End);
        QCOMPARE(l->row(), 20);
        QCOMPARE(e->text(), m_docs);
        QTest::keyClick(l, Qt::Key_Down);
        QCOMPARE(l->row(), 20);
        QTest::keyClick(l, Qt::Key_Home);
        QTest::keyClick(l, Qt::Key_PageDown);
        QCOMPARE(l->row(), 13);
        QTest::keyClick(l, Qt::Key_Up);
        QCOMPARE(l->row(), 12);
        // Esc closes the list and puts the text back. The next one ends the text state.
        QTest::keyClick(l, Qt::Key_Escape);
        QVERIFY(!l->isVisible() && b->isEditing());
        QCOMPARE(e->selectedText(), QString("/etc"));
        QTest::keyClick(e, Qt::Key_Escape);
        QVERIFY(!b->isEditing());
        // Tab, Alt+Up and a click outside close only the list.
        open();
        QTest::keyClick(l, Qt::Key_Tab);
        QVERIFY(!l->isVisible() && b->isEditing());
        QTest::keyClick(e, Qt::Key_Down, Qt::AltModifier);
        QVERIFY(l->isVisible());
        QTest::keyClick(l, Qt::Key_Up, Qt::AltModifier);
        QVERIFY(!l->isVisible() && b->isEditing());
        open();
        QTest::mouseClick(l, Qt::LeftButton, {}, {200, l->height() + 100});
        QVERIFY(!l->isVisible() && b->isEditing());
        // A letter goes to the text, and the list stays without a row.
        open();
        QTest::keyClick(l, Qt::Key_A);
        QCOMPARE(e->text(), QString("a"));
        QVERIFY(l->isVisible());
        QCOMPARE(l->row(), -1);
        QCOMPARE(to.count(), 0);
        // Enter and a click go there.
        open();
        QTest::keyClick(l, Qt::Key_Down);
        const QUrl second = l->place(1).url;
        QTest::keyClick(l, Qt::Key_Return);
        QCOMPARE(to.takeFirst().at(0).toUrl(), second);
        QVERIFY(!b->isEditing());
        open();
        QTest::mouseClick(l->viewport(), Qt::LeftButton, {}, {200, 2 * 16 + 5});
        QCOMPARE(to.takeFirst().at(0).toUrl(), u("/p17"));
        QVERIFY(!l->isVisible() && !b->isEditing());
        // Go is in place of Refresh.
        QSignalSpy again(b, &AddressBar::refresh);
        b->edit();
        QVERIFY(!b->isChanged());
        e->clear();
        QTest::keyClicks(e, "/p3");
        QTest::mouseClick(b, Qt::LeftButton, {}, b->refreshRect().center());
        QCOMPARE(to.takeFirst().at(0).toUrl(), u("/p3"));
        QCOMPARE(again.count(), 0);
    }
    void historyWheelMovesThreeRows()
    {
        auto r = row(m_docs);
        for (int i = 0; i < 22; ++i)
            go(r.get(), u(QStringLiteral("/p%1").arg(i)));
        HistoryList *l = r->bar()->historyList();
        r->bar()->openHistory();
        const QPoint at(200, 16 + 5);
        QWheelEvent w(at, l->viewport()->mapToGlobal(at), {}, {0, -120}, {}, {}, Qt::NoScrollPhase, false);
        QApplication::sendEvent(l->viewport(), &w);
        QCOMPARE(l->indexAt({200, 2}).row(), 3);
        QCOMPARE(l->row(), 4);
    }

    void longPathOverflows()
    {
        QString p = m_home.path() + "/projects";
        for (int i = 0; i < 12; ++i)
            p += QStringLiteral("/a-long-folder-name-%1").arg(i);
        auto r = row(p, 700);
        AddressBar *b = r->bar();
        QVERIFY(b->firstVisible() > 0);
        QVERIFY(!b->nameRect(int(b->crumbs().size()) - 1).isEmpty());
        QVERIFY(b->nameRect(int(b->crumbs().size()) - 1).right() < b->width() - 40); // space for the text state
        QTest::mouseClick(b, Qt::LeftButton, {}, b->rootRect().center());
        QCOMPARE(b->menu()->items().size(), b->firstVisible());
        QCOMPARE(b->menu()->items().last().name, QString("This PC"));
    }

    // A pressed name moves 1 px. It must not get shorter.
    void pressedNameKeepsItsText()
    {
        auto r = row(m_docs + "/Work");
        AddressBar *b = r->bar();
        const QColor text = Palette::dark().text;
        auto ink = [&] {
            const QImage im = b->grab(b->nameRect(1)).toImage();
            int n = 0;
            for (int y = 0; y < im.height(); ++y)
                for (int x = 0; x < im.width(); ++x)
                    n += im.pixelColor(x, y).lightness() > text.lightness() / 2 + 40;
            return n;
        };
        QCOMPARE(b->shownName(1), QString("Documents"));
        const int rest = ink();
        QTest::mousePress(b, Qt::LeftButton, {}, b->nameRect(1).center());
        QVERIFY(rest > 50);
        QVERIFY2(qAbs(ink() - rest) <= rest / 20, qPrintable(QString("%1 %2").arg(rest).arg(ink())));
    }
    void veryLongLastNameGetsDots()
    {
        const QString p = m_docs + "/" + QString(150, 'x');
        auto r = row(p, 600);
        QVERIFY(r->bar()->shownName(int(r->bar()->crumbs().size()) - 1).endsWith(QChar(0x2026)));
    }

    void dividerChangesSearchWidth()
    {
        auto r = row("/etc");
        const int before = r->bar()->width();
        const QPoint d = r->dividerRect().center();
        QTest::mousePress(r.get(), Qt::LeftButton, {}, d);
        QTest::mouseMove(r.get(), d - QPoint(100, 0));
        QTest::mouseRelease(r.get(), Qt::LeftButton, {}, d - QPoint(100, 0));
        QVERIFY(qAbs(before - 100 - r->bar()->width()) <= 1);
        r->resize(400, AddressRow::Height);
        QVERIFY(r->bar()->width() >= 200);
    }

    // The numbers of docs/spec.md, on the real pixels.
    void pixels_data()
    {
        QTest::addColumn<bool>("dark");
        QTest::newRow("dark") << true;
        QTest::newRow("light") << false;
    }
    void pixels()
    {
        QFETCH(bool, dark);
        const Palette pal = dark ? Palette::dark() : Palette::light();
        auto r = row(m_docs + "/Work");
        r->setPalette10(pal);
        AddressBar *b = r->bar();
        QCOMPARE(b->geometry(), QRect(106, 6, 688, 22));
        QCOMPARE(b->rootRect().x(), 21);
        QCOMPARE(b->nameRect(0).x(), 35);
        QCOMPARE(b->chevronRect(0).width(), 14);
        QCOMPARE(b->chevronRect(0).x(), b->nameRect(0).right() + 1);
        // To compare with the captures of Windows: set WINLIKE_SHOTS to a directory.
        auto shot = [&](const char *state) {
            const QString dir = qEnvironmentVariable("WINLIKE_SHOTS");
            if (!dir.isEmpty())
                r->grab().save(QStringLiteral("%1/%2-%3.png").arg(dir, dark ? "dark" : "light", state));
        };
        shot("rest");
        auto at = [&](int x, int y) { return b->grab().toImage().pixelColor(x, y).name(); };
        const int x = b->nameRect(1).x();
        QCOMPARE(at(x + 1, 0), pal.border.name());
        QCOMPARE(at(x + 1, 3), pal.band.name());
        QTest::mouseMove(b, QPoint(b->width() / 2, 11)); // a move to the same place is no event
        QTest::mouseMove(b, b->nameRect(1).center());
        QCOMPARE(at(x, 5), pal.hoverEdge.name());
        QCOMPARE(at(x + 1, 3), pal.hover.name());
        QCOMPARE(at(b->chevronRect(1).x() + 2, 3), pal.hover.name()); // both parts light together
        QTest::mousePress(b, Qt::LeftButton, {}, b->nameRect(1).center());
        QCOMPARE(at(x, 5), pal.pressedEdge.name());
        QCOMPARE(at(x + 1, 3), pal.pressed.name());
        QTest::mouseRelease(b, Qt::LeftButton, {}, QPoint(b->width() / 2, 11));
        QTest::mouseClick(b, Qt::LeftButton, {}, b->chevronRect(1).center());
        shot("menu");
        CrumbMenu *m = b->menu();
        QTRY_COMPARE(m->items().size(), 2);
        QTest::mouseMove(m, m->itemRect(1).center());
        const QImage im = m->grab().toImage();
        const int row = m->itemRect(1).y() + 1, w = m->width();
        QCOMPARE(row, 25);
        QCOMPARE(im.pixelColor(0, row).name(), QString("#646464"));
        QCOMPARE(im.pixelColor(2, row).name(), QString("#f0f0f0"));
        QCOMPARE(im.pixelColor(3, row).name(), QString("#c1dcf3"));
        QCOMPARE(im.pixelColor(w - 6, row).name(), QString("#c3def5"));
        QCOMPARE(im.pixelColor(w - 5, row).name(), QString("#f2f2f2"));
        b->menu()->hide();
        b->edit();
        shot("edit");
    }
    void aBarMovesDuringASearch()
    {
        AddressBar bar(&m_files);
        bar.resize(600, AddressBar::Height);
        bar.show();
        QVERIFY(QTest::qWaitForWindowExposed(&bar));
        auto colours = [&] {
            QSet<QRgb> out;
            const QImage i = bar.grab().toImage();
            for (int x = 0; x < i.width(); ++x)
                out.insert(i.pixel(x, 2));
            return out;
        };
        const QRgb green = Palette::dark().busy.rgb(), back = Palette::dark().busyBack.rgb();
        bar.setPalette10(Palette::dark());
        bar.setBusy(true);
        QVERIFY(!bar.showsBusy()); // a fast search shows nothing
        QVERIFY(!colours().contains(back));
        QTRY_VERIFY(bar.showsBusy());
        QTRY_VERIFY(colours().contains(green) && colours().contains(back));
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty())
            bar.grab().save(d + "/busy.png");
        // It starts and ends outside, and is always in the bar.
        QVERIFY(bar.busyRect(0).isEmpty());
        for (int t = 0; t < 2 * AddressBar::BusyRound; t += 50)
            QVERIFY(bar.rect().contains(bar.busyRect(t)) || bar.busyRect(t).isEmpty());
        bar.edit(); // the text state has no bar
        QVERIFY(!bar.showsBusy());
        bar.cancelEdit();
        bar.hide();
        QVERIFY(!bar.isMoving());
        bar.show();
        QVERIFY(bar.isMoving());
        bar.setBusy(false);
        QVERIFY(!bar.isMoving() && !bar.showsBusy());
        QVERIFY(!colours().contains(back));
    }
};

QTEST_MAIN(TestAddressBar)
#include "test-addressbar.moc"
