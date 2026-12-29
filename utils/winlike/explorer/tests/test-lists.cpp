// The table of files and the tree of text results, alone: their order, large
// folders, and what stays when rows arrive. Files in memory, no KDE.
#include "filelist.h"
#include "filetable.h"
#include "folderview.h"
#include "mainwindow.h"
#include "memoryfiles.h"
#include "results.h"
#include "search.h"
#include "viewlayout.h"
#include <QAbstractButton>
#include <QAbstractItemModelTester>
#include <QStyle>
#include <QAccessible>
#include <QLineEdit>
#include <QRandomGenerator>
#include <QScrollBar>
#include <QSettings>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>
#include <QTimeZone>

class TestLists : public QObject
{
    Q_OBJECT
    QTemporaryDir m_settings;
    MemoryFiles m;
    static QUrl u(const QString &p) { return MemoryFiles::u(p); }
    static FileInfo file(const QString &path, quint64 size = 0, bool folder = false)
    {
        FileInfo f;
        f.url = f.target = u(path);
        f.name = f.label = path.section(u'\\', -1);
        f.size = size;
        f.folder = folder;
        f.modified = QDateTime::fromSecsSinceEpoch(1700000000 + qint64(size) * 977 % 100000, QTimeZone::UTC);
        return f;
    }
    static QStringList names(const FileTable &t)
    {
        QStringList out;
        for (int r = 0; r < t.rowCount(); ++r)
            out << t.at(r).name;
        return out;
    }
    static TextMatch match(const QString &path, int line)
    {
        return {file(path), line, QStringLiteral("a needle here"), {{2, 6}}};
    }
    // "src/ui [3]", with two spaces for each level. Only what is open.
    static QStringList shown(const TextPane &p)
    {
        QStringList out;
        const auto *m = p.results();
        auto walk = [&](auto &self, const QModelIndex &up, int depth) -> void {
            for (int r = 0; r < m->rowCount(up); ++r) {
                const QModelIndex i = m->index(r, 0, up);
                const int line = i.data(TextResults::LineRole).toInt();
                out << QString(depth * 2, u' ') + (line ? QString::number(line) : QStringLiteral("%1 [%2]").arg(i.data().toString()).arg(i.data(TextResults::CountRole).toInt()));
                if (p.list()->isExpanded(i))
                    self(self, i, depth + 1);
            }
        };
        walk(walk, {}, 0);
        return out;
    }
    static void shoot(QWidget &w, const QString &name)
    {
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty())
            w.grab().save(d + "/" + name + ".png");
    }
    struct Pane { // with a tree that has each case
        TextPane pane;
        QAbstractItemModelTester tester;
        explicit Pane(const Files *f)
            : pane(f, nullptr)
            , tester(pane.results(), QAbstractItemModelTester::FailureReportingMode::QtTest)
        {
            pane.resize(600, 400);
            pane.results()->clear(u("C:\\top"));
            pane.show();
        }
    };

private Q_SLOTS:
    void initTestCase()
    {
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::NativeFormat, QSettings::UserScope, m_settings.path());
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, m_settings.path());
    }

    // The rectangles that Windows gave for a folder of six files, from the left
    // and the top of the list (859 x 519).
    void placesOfWindows_data()
    {
        QTest::addColumn<int>("look");
        QTest::addColumn<int>("row");
        QTest::addColumn<QRect>("place");
        auto add = [](const char *name, int look, int row, QRect r) { QTest::addRow("%s %d", name, row) << look << row << r; };
        add("extra large", 0, 2, {565, 6, 271, 276});
        add("extra large", 0, 3, {15, 283, 271, 276});
        add("large", 1, 5, {615, 6, 105, 116});
        add("medium", 2, 5, {395, 6, 74, 68});
        add("small", 3, 3, {324, 27, 308, 20});
        add("list", 4, 5, {15, 111, 103, 20});
        add("tiles", 6, 2, {523, 6, 250, 52});
        add("tiles", 6, 3, {15, 62, 250, 52});
        add("content", 7, 5, {15, 246, 844, 49});
    }
    void placesOfWindows()
    {
        QFETCH(int, look);
        QFETCH(int, row);
        const Cells c(ViewLayout::of(NamedLooks[look].look), 6, {859, 519}, 17, false, [](int, int) { return 60 + 17; });
        QTEST(c.item(row), "place");
    }
    void nameLinesOfATile()
    {
        const QRect tile(15, 62, 250, 52);
        QCOMPARE(ViewLayout::tileLine(tile, 0, 1).y(), 71); // a folder
        for (int n : {0, 1, 2})
            QCOMPARE(ViewLayout::tileLine(tile, n, 3), QRect(71, 64 + 16 * n, 190, 15));
    }
    // The search for the files in a rectangle must find what a look at each file
    // finds, in each view and for each scroll bar.
    void filesInARectangle()
    {
        QRandomGenerator dice(3);
        QList<int> names;
        for (int i = 0; i < 300; ++i)
            names << dice.bounded(20, 300);
        const auto widths = [&](int a, int b) { return *std::max_element(names.cbegin() + a, names.cbegin() + b); };
        QList<Look> looks{{View::SmallIcons, 25}, {View::Icons, 62}, {View::Icons, 180}};
        for (const NamedLook &n : NamedLooks)
            looks << n.look;
        for (const Look &look : std::as_const(looks)) {
            for (const QSize space : {QSize(859, 519), QSize(300, 200), QSize(90, 40)}) {
                const Cells c(ViewLayout::of(look), int(names.size()), space, 17, false, widths);
                const int more = look.view == View::Icons ? ViewLayout::NameLine : 0; // a row counts as high as its longest name
                for (int r = 1; r < names.size(); ++r)
                    QVERIFY(look.view == View::Content || !c.item(r).intersects(c.item(r - 1)));
                QVERIFY(QRect({}, c.size).contains(c.item(int(names.size()) - 1).adjusted(0, 0, 0, look.view == View::Content ? -1 : 0)) || c.perLine == 1);
                for (int t = 0; t < 300; ++t) {
                    const QRect box(dice.bounded(c.size.width() + 20) - 10, dice.bounded(c.size.height() + 20) - 10, dice.bounded(1, 400), dice.bounded(1, 400));
                    QList<int> want, got;
                    for (int r = 0; r < names.size(); ++r)
                        if (c.item(r).intersects(box))
                            want << r;
                    for (auto [a, b] : c.touched(box))
                        for (int r = a; r <= b; ++r)
                            got << r;
                    if (more) { // then it can find a file that has a short name in a high row
                        for (int r : std::as_const(want))
                            QVERIFY(got.contains(r));
                        for (int r : std::as_const(got))
                            QVERIFY(c.item(r).adjusted(0, 0, 0, more).intersects(box));
                    } else {
                        QCOMPARE(got, want);
                    }
                }
            }
        }
        QVERIFY(Cells(ViewLayout::of(Looks::List), 0, {500, 500}, 17, false, widths).touched({0, 0, 500, 500}).isEmpty());
    }
    // As measured on Windows, one notch at a time.
    void stepsOfTheWheel()
    {
        Look l = Looks::Content;
        for (const Look &next : {Looks::Tiles, Looks::Details, Looks::List, Looks::SmallIcons}) {
            l = l.zoomed(1);
            QCOMPARE(l, next);
        }
        for (int size : {18, 20, 22, 23, 25, 27, 29, 31}) {
            l = l.zoomed(1);
            QCOMPARE(l, (Look{View::SmallIcons, size}));
        }
        QCOMPARE(l.zoomed(1), (Look{View::Icons, 33}));
        QCOMPARE(Looks::LargeIcons.zoomed(1).picture, 102);
        QCOMPARE(Looks::LargeIcons.zoomed(-1).picture, 89);
        QCOMPARE(Looks::Details.zoomed(100), Looks::ExtraLargeIcons);
        QCOMPARE(Looks::ExtraLargeIcons.zoomed(-100), Looks::Content);
        for (const Look &x : {Look{View::Icons, 102}, Look{View::SmallIcons, 22}, Looks::LargeIcons, Looks::Tiles})
            QCOMPARE(Look::fromText(x.toText(), Looks::Details), x);
        for (const char *bad : {"", "icons:5", "icons:9999", "icons:x", "no"})
            QCOMPARE(Look::fromText(bad, Looks::Tiles), Looks::Tiles);
        QCOMPARE(Looks::LargeIcons.toText(), QString("largeIcons")); // an older settings file has it
    }
    void flatListHasNoFolders()
    {
        Pane p(&m);
        p.pane.add({match("C:\\top\\src\\ui\\b.txt", 1), match("C:\\top\\src\\ui\\b.txt", 9), match("C:\\top\\z.txt", 2), match("C:\\top\\src\\a.txt", 3)});
        const QStringList tree = shown(p.pane);
        auto *l = p.pane.list();
        l->setCurrentIndex(p.pane.results()->find(u("C:\\top\\src\\ui\\b.txt"), 9));

        QSignalSpy changed(&p.pane, &TextPane::flatChanged);
        auto buttons = p.pane.findChildren<QAbstractButton *>();
        const auto flat = std::find_if(buttons.begin(), buttons.end(), [](auto *b) { return b->accessibleName() == "Flat list"; });
        QVERIFY(flat != buttons.end());
        QTest::mouseClick(*flat, Qt::LeftButton);
        QCOMPARE(changed.size(), 1);
        QCOMPARE(shown(p.pane), QStringList({"z.txt [1]", "  2", "a.txt [1]", "  3", "b.txt [2]", "  1", "  9"}));
        QCOMPARE(l->currentIndex().data(TextResults::LineRole).toInt(), 9);
        QCOMPARE(l->currentIndex().parent().data(TextResults::WhereRole).toString(), QString("src\\ui"));
        QVERIFY(l->currentIndex().parent().data(Qt::AccessibleTextRole).toString().contains("in src\\ui"));
        shoot(p.pane, "flat");

        // What comes later is at its place, and a file that goes takes no other.
        p.pane.add({match("C:\\top\\src\\c.txt", 5), match("C:\\top\\z.txt", 8)});
        QCOMPARE(shown(p.pane), QStringList({"z.txt [2]", "  2", "  8", "a.txt [1]", "  3", "c.txt [1]", "  5", "b.txt [2]", "  1", "  9"}));
        p.pane.results()->remove({u("C:\\top\\src\\c.txt")});
        QCOMPARE(p.pane.results()->matches(), 5);

        // Back: the same tree as if it was never flat, with the same current line.
        QTest::mouseClick(*flat, Qt::LeftButton);
        QCOMPARE(l->currentIndex().data(TextResults::LineRole).toInt(), 9);
        p.pane.results()->remove({u("C:\\top\\z.txt")});
        p.pane.add({match("C:\\top\\z.txt", 2)});
        QCOMPARE(shown(p.pane), tree);

        // Closed stays closed.
        l->closeAll();
        p.pane.setFlat(true);
        QCOMPARE(shown(p.pane), QStringList({"z.txt [1]", "a.txt [1]", "b.txt [2]"}));
        p.pane.add({match("C:\\top\\d.txt", 1)});
        QVERIFY(!shown(p.pane).contains("  1"));
    }
    void flatIsQuick()
    {
        struct { TextPane pane; } p{{&m, nullptr}}; // no model tester: it looks at all rows at each change
        p.pane.resize(600, 400);
        p.pane.results()->clear(u("C:\\top"));
        p.pane.show();
        QList<TextMatch> all;
        for (int i = 0; i < 2000; ++i) // the most that a search gives, each in its own file
            all << match(QStringLiteral("C:\\top\\d%1\\e%2\\f%3.txt").arg(i % 37).arg(i % 11).arg(i), 1);
        p.pane.add(all);
        const QStringList tree = shown(p.pane);
        QElapsedTimer t;
        t.start();
        p.pane.setFlat(true);
        const qint64 flat = t.restart();
        QCOMPARE(p.pane.results()->rowCount(), 2000);
        t.restart();
        p.pane.setFlat(false);
        qInfo("2000 files: flat %lld ms, tree %lld ms", flat, t.elapsed());
        QCOMPARE(shown(p.pane), tree);
    }
    void dotsMoveOnlyDuringASearch()
    {
        Pane p(&m);
        p.pane.setTitle("Text in files: searching");
        QVERIFY(!p.pane.isMoving());
        p.pane.setBusy(true);
        QCOMPARE(p.pane.title(), QString("Text in files: searching")); // a screen reader gets no dots
        const bool moves = p.pane.style()->styleHint(QStyle::SH_Widget_Animation_Duration, nullptr, &p.pane);
        QCOMPARE(p.pane.isMoving(), moves);
        p.pane.hide();
        QVERIFY(!p.pane.isMoving());
        p.pane.show();
        QCOMPARE(p.pane.isMoving(), moves);
        p.pane.setBusy(false);
        QVERIFY(!p.pane.isMoving());
    }

    void orderIsRightAfterEachChange_data()
    {
        QTest::addColumn<int>("column");
        QTest::addColumn<bool>("up");
        for (int c : {FileTable::Name, FileTable::Size, FileTable::Modified, FileTable::Type, FileTable::Extension})
            for (bool up : {true, false})
                QTest::addRow("column %d %s", c, up ? "up" : "down") << c << up;
    }
    // Many random changes, small and large. A new table that gets all files at
    // one time must give the same order.
    void orderIsRightAfterEachChange()
    {
        QFETCH(int, column);
        QFETCH(bool, up);
        QRandomGenerator dice(7);
        FileTable t(&m, false, nullptr);
        QAbstractItemModelTester tester(&t, QAbstractItemModelTester::FailureReportingMode::QtTest);
        t.sort(column, up ? Qt::AscendingOrder : Qt::DescendingOrder);
        QList<FileInfo> all;
        int next = 0;
        auto fresh = [&] {
            const int n = next++;
            FileInfo f = file(QStringLiteral("C:\\f\\%1 %2.%3").arg(QString(QChar('a' + dice.bounded(26)))).arg(n).arg(QStringList{"txt", "PNG", "c"}[dice.bounded(3)]), dice.bounded(50), dice.bounded(5) == 0);
            f.hidden = dice.bounded(6) == 0;
            return f;
        };
        for (int step = 0; step < 60; ++step) {
            const int size = step % 3 ? dice.bounded(1, 5) : dice.bounded(20, 60);
            if (const int what = dice.bounded(4); what < 2 || all.size() < 80) {
                QList<FileInfo> more;
                for (int i = 0; i < size; ++i)
                    more << fresh();
                t.add(more);
                all += more;
            } else if (what == 2) {
                QList<QUrl> gone;
                for (int i = 0; i < size && !all.isEmpty(); ++i)
                    gone << all.takeAt(dice.bounded(int(all.size()))).url;
                t.remove(gone);
            } else {
                QList<std::pair<QUrl, FileInfo>> now;
                QSet<int> used;
                for (int i = 0; i < size; ++i) {
                    const int at = dice.bounded(int(all.size()));
                    if (used.contains(at))
                        continue;
                    used << at;
                    const FileInfo f = fresh();
                    now << std::pair{all[at].url, f};
                    all[at] = f;
                }
                t.change(now);
            }
            if (step % 10 == 9)
                t.setShowsHidden(!t.showsHidden());
            t.flush();
            FileTable one(&m, false, nullptr);
            one.sort(column, up ? Qt::AscendingOrder : Qt::DescendingOrder);
            one.setShowsHidden(t.showsHidden());
            one.add(all);
            QCOMPARE(names(t), names(one));
        }
    }
    void filesThatComeFastShowTogether()
    {
        FileTable t(&m, false, nullptr);
        QSignalSpy grown(&t, &FileTable::grown);
        t.add({file("C:\\b"), file("C:\\d")});
        QCOMPARE(t.rowCount(), 2); // the first ones do not wait
        for (int i = 0; i < 50; ++i)
            t.add({file(QStringLiteral("C:\\a%1").arg(i))});
        QCOMPARE(t.rowCount(), 2);
        QTRY_COMPARE(t.rowCount(), 52);
        QCOMPARE(grown.size(), 2);
        // Nothing can lose a file that waits.
        t.add({file("C:\\c1")});
        t.remove({u("C:\\c1")});
        QCOMPARE(t.rowCount(), 52);
        t.add({file("C:\\c2")});
        QVERIFY(t.names().contains("c2"));
        t.add({file("C:\\c3")});
        t.clear();
        QTest::qWait(FileTable::Together + 30);
        QCOMPARE(t.rowCount(), 0);
    }
    void selectionPlaceAndEditorStay()
    {
        FolderView v(&m);
        m.putFolder("C:\\stay");
        for (int i = 0; i < 300; ++i)
            m.put(QStringLiteral("C:\\stay\\m%1.txt").arg(i, 3, 10, QLatin1Char('0')));
        v.resize(600, 300);
        v.setVisible(true);
        v.open(u("C:\\stay"));
        QTRY_COMPARE(v.count(), 300);
        FileList *l = v.list();
        v.selectName("m150.txt");
        QCOMPARE(v.selectedItems().size(), 1);
        l->verticalScrollBar()->setValue(l->visualRect(l->currentIndex()).y() + l->verticalScrollBar()->value() - 50);
        v.rename();
        auto *editor = l->viewport()->findChild<QLineEdit *>();
        QVERIFY(editor);
        editor->setText("typed");
        const int y = l->visualRect(l->currentIndex()).y();
        for (int size : {1, 100}) { // one after the other, and all together
            const int before = v.count();
            for (int i = 0; i < size; ++i)
                m.put(QStringLiteral("C:\\stay\\a%1 %2.txt").arg(size).arg(i));
            QTRY_COMPARE(v.count(), before + size);
            QCOMPARE(l->currentIndex().data().toString(), QString("m150.txt"));
            QCOMPARE(v.selectedItems().first().name, QString("m150.txt"));
            QCOMPARE(l->visualRect(l->currentIndex()).y(), y);
            QCOMPARE(l->viewport()->findChild<QLineEdit *>(), editor);
            QCOMPARE(editor->text(), QString("typed"));
        }
        // The end of the view during a rename changes no name (and must not crash).
    }

    // The time limits are generous, because a test machine can be slow. The
    // program bench-lists measures.
    void fortyThousandFiles()
    {
        QList<FileInfo> files;
        for (int i = 0; i < 40000; ++i)
            files << file(QStringLiteral("C:\\big\\%1 %2.%3").arg(i * 7919 % 40000).arg(i).arg(QStringList{"txt", "png", "c"}[i % 3]), quint64(i % 1000));
        FileTable t(&m, false, nullptr);
        FileList l(nullptr);
        l.setModel(&t);
        l.resize(800, 600);
        l.show();
        l.sortByColumn(FileTable::Name, Qt::AscendingOrder);
        m.described = 0;
        QElapsedTimer time;
        time.start();
        for (int i = 0; i < files.size(); i += 200)
            t.add(files.mid(i, 200));
        t.flush();
        QCOMPARE(t.rowCount(), 40000);
        for (int c : {FileTable::Type, FileTable::Modified, FileTable::Size, FileTable::Name})
            l.sortByColumn(c, Qt::AscendingOrder);
        l.grab();
        QVERIFY2(time.elapsed() < 15000, qPrintable(QString::number(time.elapsed())));
        QCOMPARE(t.at(0).name.section(u' ', 0, 0), QString("0"));
        QCOMPARE(t.at(39999).name.section(u' ', 0, 0), QString("39999"));
        QVERIFY2(m.described < 200, qPrintable(QString::number(m.described))); // only what shows
    }

    void foldersAreCompact()
    {
        Pane p(&m);
        p.pane.add({match("C:\\top\\src\\ui\\deep\\b.cpp", 3), match("C:\\top\\src\\ui\\deep\\b.cpp", 9)});
        QCOMPARE(shown(p.pane), QStringList({"src\\ui\\deep [2]", "  b.cpp [2]", "    3", "    9"}));
        // A second folder in "src" divides the row. All stays open.
        p.pane.add({match("C:\\top\\src\\kde\\x.cpp", 1)});
        QCOMPARE(shown(p.pane), QStringList({"src [3]", "  kde [1]", "    x.cpp [1]", "      1", "  ui\\deep [2]", "    b.cpp [2]", "      3", "      9"}));
        // A file in the middle of a row divides it too. Folders are first.
        p.pane.add({match("C:\\top\\src\\ui\\a.cpp", 5), match("C:\\top\\file 10.txt", 1), match("C:\\top\\file 2.txt", 1)});
        QCOMPARE(shown(p.pane),
                 QStringList({"src [4]", "  kde [1]", "    x.cpp [1]", "      1", "  ui [3]", "    deep [2]", "      b.cpp [2]", "        3", "        9", "    a.cpp [1]", "      5",
                              "file 2.txt [1]", "  1", "file 10.txt [1]", "  1"}));
        // More lines of a file that is there.
        p.pane.add({match("C:\\top\\src\\ui\\a.cpp", 8)});
        QCOMPARE(shown(p.pane)[4], QString("  ui [4]"));
        QCOMPARE(p.pane.results()->files(), 5);
        QCOMPARE(p.pane.results()->matches(), 7);
        // Empty folders go. A folder takes all that is in it.
        p.pane.results()->remove({u("C:\\top\\src\\ui")});
        QCOMPARE(shown(p.pane), QStringList({"src [1]", "  kde [1]", "    x.cpp [1]", "      1", "file 2.txt [1]", "  1", "file 10.txt [1]", "  1"}));
        p.pane.results()->remove({u("C:\\top\\src\\kde\\x.cpp"), u("C:\\top\\file 2.txt")});
        QCOMPARE(shown(p.pane), QStringList({"file 10.txt [1]", "  1"}));
        QCOMPARE(p.pane.results()->files(), 1);
        QCOMPARE(p.pane.results()->matches(), 1);
        p.pane.add({match("C:\\top\\src\\ui\\a.cpp", 5)}); // it can come again
        QCOMPARE(shown(p.pane).first(), QString("src\\ui [1]"));
    }
    void closedRowsStayClosed()
    {
        Pane p(&m);
        TextList *l = p.pane.list();
        p.pane.add({match("C:\\top\\a\\x.txt", 1), match("C:\\top\\b\\sub\\y.txt", 1)});
        l->setExpanded(p.pane.results()->index(1), false);
        QCOMPARE(shown(p.pane), QStringList({"a [1]", "  x.txt [1]", "    1", "b\\sub [1]"}));
        p.pane.add({match("C:\\top\\b\\sub\\z.txt", 1), match("C:\\top\\a\\w.txt", 1)});
        QCOMPARE(shown(p.pane), QStringList({"a [2]", "  w.txt [1]", "    1", "  x.txt [1]", "    1", "b\\sub [2]"}));
        // The closed row is still closed after a division.
        p.pane.add({match("C:\\top\\b\\q.txt", 1)});
        QCOMPARE(shown(p.pane).mid(5), QStringList({"b [3]", "  sub [2]", "  q.txt [1]", "    1"}));

        auto button = [&](const char *name) {
            for (auto *b : p.pane.findChildren<QAbstractButton *>())
                if (b->accessibleName() == QLatin1String(name))
                    return b;
            return static_cast<QAbstractButton *>(nullptr);
        };
        QVERIFY(button("Collapse all") && button("Expand all"));
        QTest::mouseClick(button("Collapse all"), Qt::LeftButton);
        QCOMPARE(shown(p.pane), QStringList({"a [2]", "b [3]"}));
        p.pane.add({match("C:\\top\\c\\n.txt", 1)}); // also closed
        QCOMPARE(shown(p.pane), QStringList({"a [2]", "b [3]", "c [1]"}));
        QTest::mouseClick(button("Expand all"), Qt::LeftButton);
        QCOMPARE(shown(p.pane).size(), 16);
        p.pane.results()->clear(u("C:\\top")); // a new search starts open
        p.pane.add({match("C:\\top\\n.txt", 4)});
        QCOMPARE(shown(p.pane), QStringList({"n.txt [1]", "  4"}));
    }
    void keysAndArrows()
    {
        Pane p(&m);
        TextList *l = p.pane.list();
        const auto *r = p.pane.results();
        p.pane.add({match("C:\\top\\a\\x.txt", 1), match("C:\\top\\a\\x.txt", 2), match("C:\\top\\b.txt", 1)});
        const QPersistentModelIndex a = r->index(0), x = r->index(0, 0, a), line = r->index(1, 0, x);
        l->setCurrentIndex(line);
        QTest::keyClick(l, Qt::Key_Left); // to the file
        QCOMPARE(l->currentIndex(), QModelIndex(x));
        QTest::keyClick(l, Qt::Key_Left); // closes it
        QVERIFY(!l->isExpanded(x));
        QTest::keyClick(l, Qt::Key_Left);
        QCOMPARE(l->currentIndex(), QModelIndex(a));
        QTest::keyClick(l, Qt::Key_Left);
        QVERIFY(!l->isExpanded(a));
        QTest::keyClick(l, Qt::Key_Left); // nothing is above
        QCOMPARE(l->currentIndex(), QModelIndex(a));
        QTest::keyClick(l, Qt::Key_Right);
        QVERIFY(l->isExpanded(a) && !l->isExpanded(x));
        QTest::keyClick(l, Qt::Key_Asterisk);
        QVERIFY(l->isExpanded(x));
        QTest::keyClick(l, Qt::Key_Right);
        QCOMPARE(l->currentIndex(), QModelIndex(x));
        QTest::keyClick(l, Qt::Key_Right);
        QCOMPARE(l->currentIndex(), r->index(0, 0, x));
        // The arrow changes only the row, not the selection.
        l->clearSelection();
        QVERIFY(l->arrowRect(line).isEmpty());
        QVERIFY(l->arrowRect(x).x() > l->arrowRect(a).x());
        QTest::mouseClick(l->viewport(), Qt::LeftButton, {}, l->arrowRect(x).center());
        QVERIFY(!l->isExpanded(x));
        QVERIFY(l->selectionModel()->selectedRows().isEmpty());
        QTest::mouseClick(l->viewport(), Qt::LeftButton, {}, l->visualRect(x).center());
        QVERIFY(!l->isExpanded(x));
        QCOMPARE(p.pane.selectedItems().size(), 1);
        // A folder and its file: only the file, so that Delete is safe.
        l->selectAll();
        QCOMPARE(p.pane.selectedItems().size(), 2);
        QVERIFY(!p.pane.selectedItems()[0].folder && !p.pane.selectedItems()[1].folder);
        l->setCurrentIndex(a);
        QCOMPARE(p.pane.selectedItems().size(), 1);
        QVERIFY(p.pane.selectedItems()[0].folder);
        QCOMPARE(p.pane.selectedItems()[0].url, u("C:\\top\\a"));
    }
    void screenReader()
    {
        Pane p(&m);
        p.pane.add({match("C:\\top\\a\\x.txt", 7), match("C:\\top\\a\\x.txt", 9)});
        const QModelIndex a = p.pane.results()->index(0), x = p.pane.results()->index(0, 0, a);
        p.pane.list()->visualRect(a); // the view makes its rows late
        auto *tree = QAccessible::queryAccessibleInterface(p.pane.list());
        QVERIFY(tree);
        QCOMPARE(tree->text(QAccessible::Name), QString("Text in files"));
        QCOMPARE(a.data(Qt::AccessibleTextRole).toString(), QString("a, folder, 2 lines"));
        QCOMPARE(x.data(Qt::AccessibleTextRole).toString(), QString("x.txt, 2 lines"));
        QCOMPARE(p.pane.results()->index(0, 0, x).data(Qt::AccessibleTextRole).toString(), QString("Line 7: a needle here"));
        QAccessibleInterface *row = tree->tableInterface()->cellAt(0, 0);
        QVERIFY(row);
        QCOMPARE(row->text(QAccessible::Name), QString("a, folder, 2 lines"));
        QVERIFY(row->state().expandable && row->state().expanded);
        p.pane.list()->collapse(a);
        p.pane.list()->visualRect(a);
        row = tree->tableInterface()->cellAt(0, 0);
        QVERIFY(row->state().expandable && !row->state().expanded);
    }
    void thePlaceOfTheTreeStays()
    {
        Pane p(&m);
        QList<TextMatch> some;
        for (int i = 0; i < 100; ++i)
            some << match(QStringLiteral("C:\\top\\m%1.txt").arg(i), 1);
        p.pane.add(some);
        auto *l = p.pane.list();
        l->visualRect(l->model()->index(0, 0)); // the view makes its rows late
        l->verticalScrollBar()->setValue(1000);
        QCOMPARE(l->verticalScrollBar()->value(), 1000);
        const QPersistentModelIndex top = l->indexAt({1, 1});
        const int y = l->visualRect(top).y();
        p.pane.add({match("C:\\top\\a\\early.txt", 1)});
        QCOMPARE(l->visualRect(top).y(), y);
    }
    void enterOpensAFileAndAFolderFolds()
    {
        m.put("C:\\s\\in\\hit.txt", "a needle");
        MainWindow w(&m, MainWindow::Theme::Dark);
        w.addView(u("C:\\s"));
        w.show();
        FolderView *v = w.view();
        QTRY_COMPARE(v->url(), u("C:\\s"));
        v->setSearch("needle");
        QTRY_VERIFY(!v->isSearching());
        TextList *l = v->textPane()->list();
        const QModelIndex folder = l->model()->index(0, 0);
        QCOMPARE(folder.data().toString(), QString("in"));
        m.calls.clear();
        Q_EMIT l->activated(folder);
        QVERIFY(!l->isExpanded(folder));
        QCOMPARE(v->url(), u("C:\\s"));
        Q_EMIT l->activated(folder);
        QVERIFY(l->isExpanded(folder));
        Q_EMIT l->activated(l->model()->index(0, 0, folder));
        QTRY_VERIFY(m.calls.contains("open C:\\s\\in\\hit.txt"));
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty()) {
            for (int i = 0; i < 4; ++i)
                m.put(QStringLiteral("C:\\s\\src\\ui\\deep %1\\file %2.txt").arg(i % 2).arg(i), "a needle\n\nand a needle more\n");
            v->reload();
            QTRY_VERIFY(!v->isSearching());
            w.resize(1086, 633);
            v->setTextPaneHeight(330);
            l->collapse(l->model()->index(0, 0));
            QTest::qWait(50);
            w.grab().save(d + "/text-tree.png");
        }
    }
    void linesOfASearchComeTogether()
    {
        for (int i = 0; i < 30; ++i)
            m.put(QStringLiteral("C:\\many\\f%1.txt").arg(i), "needle\n");
        Search s(&m);
        QSignalSpy text(&s, &Search::textFound), state(&s, &Search::stateChanged);
        s.start(u("C:\\many"), "needle", false);
        QTRY_VERIFY(!s.isRunning());
        int lines = 0;
        for (const auto &c : text)
            lines += int(c[0].value<QList<TextMatch>>().size());
        QCOMPARE(lines, 30); // none waits after the end
    }
};
QTEST_MAIN(TestLists)
#include "test-lists.moc"
