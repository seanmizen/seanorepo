// The numbers of docs/spec.md, "Context menus", on the real pixels.
#include <QApplication>
#include <QAccessible>
#include <QMenu>
#include <QPainter>
#include <QRubberBand>
#include <QScreen>
#include <QStyle>
#include <QStyleOption>
#include <QTest>
#include <QWheelEvent>

class TestStyle : public QObject
{
    Q_OBJECT
private Q_SLOTS:
    void menu_data()
    {
        QTest::addColumn<bool>("dark");
        QTest::addColumn<QStringList>("c"); // background, hover, line, checked
        QTest::newRow("dark") << true << QStringList{"#2b2b2b", "#414141", "#808080", "#414141"};
        QTest::newRow("light") << false << QStringList{"#eeeeee", "#ffffff", "#919191", "#90c8f6"};
    }
    void menu()
    {
        QFETCH(bool, dark);
        QFETCH(QStringList, c);
        QMenu m;
        QPalette pal;
        pal.setColor(QPalette::Window, dark ? Qt::black : Qt::white);
        m.setPalette(pal);
        QFont f;
        f.setPixelSize(12);
        m.setFont(f);
        // The background menu of Windows: 13 items and 5 lines, 331 high.
        QList<QAction *> items;
        for (int group : {4, 1, 5, 1, 1, 1}) {
            for (int i = 0; i < group; ++i)
                items << m.addAction(QStringLiteral("Item"));
            if (items.size() < 13)
                m.addSeparator();
        }
        items[1]->setCheckable(true);
        items[1]->setChecked(true);
        m.popup({0, 0});
        QVERIFY(QTest::qWaitForWindowExposed(&m));
        QCOMPARE(m.height(), 331);
        QCOMPARE(m.width(), 35 + QFontMetrics(f).size(Qt::TextSingleLine, "Item").width() + 79);
        m.setActiveAction(items.last());
        const QImage im = m.grab().toImage();
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty())
            im.save(d + "/menu-" + (dark ? "dark" : "light") + ".png");
        const int w = im.width();
        auto is = [&](int x, int y, const QString &want) { QVERIFY2(im.pixelColor(x, y) == QColor(want), qPrintable(QString("%1,%2 is %3, not %4").arg(x).arg(y).arg(im.pixelColor(x, y).name(), want))); };
        is(0, 100, "#a0a0a0");
        is(w - 1, 100, "#a0a0a0");
        is(100, 0, "#a0a0a0");
        is(100, 330, "#a0a0a0");
        is(1, 1, c[0]);
        is(10, 96, c[0]); // the line starts at 11 and stops 11 before the edge
        is(11, 96, c[2]);
        is(w - 12, 96, c[2]);
        is(w - 11, 96, c[0]);
        is(2, 310, c[0]); // the highlight: 3 px from the sides, y 304 to 325
        is(3, 304, c[1]);
        is(w - 4, 325, c[1]);
        is(w - 3, 310, c[0]);
        is(5, 303, c[0]);
        is(5, 326, c[0]);
        is(3, 27, c[3]); // the box of the check mark, 22 x 22
        is(24, 48, c[3]);
        is(25, 40, c[0]);
    }
    // 60 items are 1330 high, and the screen is 800.
    void menuHigherThanTheScreen()
    {
        QMenu m;
        QFont f;
        f.setPixelSize(12);
        m.setFont(f);
        QList<QAction *> a;
        for (int i = 0; i < 60; ++i)
            a << m.addAction(QStringLiteral("%1 item %2").arg(QChar(u'A' + i / 5)).arg(i));
        a[1]->setCheckable(true);
        a[1]->setChecked(true);
        a[1]->setShortcut(Qt::CTRL | Qt::Key_B);
        a[2]->setCheckable(true);
        a[7]->setEnabled(false);
        const QRect screen = m.screen()->geometry();
        QVERIFY(screen.height() < 60 * 22);
        m.popup(screen.center());
        QVERIFY(QTest::qWaitForWindowExposed(&m));
        // The offscreen platform moves a window at the top edge 2 px down.
        QVERIFY2(m.y() <= 2 && m.height() <= screen.height(), qPrintable(QString("%1 %2").arg(m.y()).arg(m.height())));
        // All of the item is between the two arrows.
        auto seen = [&](int i) {
            const QRect r = m.actionGeometry(a[i]);
            return m.activeAction() == a[i] && r.top() >= 1 + (i ? 16 : 0) && r.bottom() < m.height() - 1 - (i < 59 ? 16 : 0);
        };
        QTest::keyClick(&m, Qt::Key_Home);
        QVERIFY(seen(0));
        for (int i = 1; i < 60; ++i) {
            if (i == 7) // the disabled one: the key goes over it
                continue;
            QTest::keyClick(&m, Qt::Key_Down);
            QVERIFY2(seen(i), qPrintable(QString("%1: %2 %3").arg(i).arg(m.actionGeometry(a[i]).top()).arg(m.activeAction()->text())));
        }
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty())
            m.grab().save(d + "/menu-long.png");
        QTest::keyClick(&m, Qt::Key_Home);
        QVERIFY(seen(0));
        QTest::keyClick(&m, Qt::Key_End);
        QVERIFY(seen(59));
        QTest::keyClick(&m, Qt::Key_PageUp);
        const int up = int(a.indexOf(m.activeAction()));
        QVERIFY2(up < 45 && seen(up), qPrintable(QString::number(up)));
        QTest::keyClick(&m, Qt::Key_PageDown);
        QVERIFY(a.indexOf(m.activeAction()) > up + 10);
        // Letters. H is 35 to 39. After the last one, the first.
        QTest::keyClick(&m, Qt::Key_Home);
        for (int i : {35, 36, 37, 38, 39, 35}) {
            QTest::keyClick(&m, 'h');
            QVERIFY2(seen(i), qPrintable(m.activeAction()->text()));
        }
        // The wheel: three items for a notch, and the same for many small parts.
        QTest::keyClick(&m, Qt::Key_Home);
        auto wheel = [&](int by) {
            const QPointF at(m.width() / 2, m.height() / 2);
            QWheelEvent e(at, m.mapToGlobal(at), {}, {0, by}, Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
            QApplication::sendEvent(&m, &e);
        };
        const int before = m.actionGeometry(a[30]).y();
        wheel(-120);
        const int notch = before - m.actionGeometry(a[30]).y();
        QVERIFY2(notch >= 2 * 22 && notch <= 3 * 22, qPrintable(QString::number(notch)));
        const int then = m.actionGeometry(a[30]).y();
        for (int i = 0; i < 12; ++i)
            wheel(-10);
        QCOMPARE(then - m.actionGeometry(a[30]).y(), 3 * 22);
        for (int i = 0; i < 40; ++i)
            wheel(-120);
        QVERIFY(m.actionGeometry(a[59]).bottom() < m.height()); // it stops at the end
        for (int i = 0; i < 40; ++i)
            wheel(120);
        QVERIFY(m.actionGeometry(a[0]).top() >= 0);
        QVERIFY(m.isVisible());
        // What a screen reader gets.
        QAccessibleInterface *all = QAccessible::queryAccessibleInterface(&m);
        QCOMPARE(all->childCount(), 60);
        QAccessibleInterface *one = all->child(1);
        QCOMPARE(one->text(QAccessible::Name), a[1]->text());
        QCOMPARE(one->text(QAccessible::Accelerator), a[1]->shortcut().toString(QKeySequence::NativeText));
        QCOMPARE(one->role(), QAccessible::MenuItem);
        QVERIFY(one->state().checkable && one->state().checked);
        QVERIFY(all->child(2)->state().checkable && !all->child(2)->state().checked);
        QVERIFY(!all->child(3)->state().checkable && all->child(7)->state().disabled);
    }
    void underlinedLetterRunsItsItem()
    {
        QMenu m;
        int ran = 0;
        m.addAction(QStringLiteral("Copy"));
        m.addAction(QStringLiteral("Cut &Copy"), &m, [&] { ++ran; });
        m.popup({0, 0});
        QVERIFY(QTest::qWaitForWindowExposed(&m));
        QTest::keyClick(&m, 'c');
        QCOMPARE(ran, 1);
    }
    void selectionBox()
    {
        // The screen capture of Windows: #153759 in an edge of #0078d7.
        QImage im(83, 94, QImage::Format_RGB32);
        im.fill(QColor(0x202020));
        QStyleOptionRubberBand o;
        o.rect = im.rect().adjusted(1, 1, -1, -1);
        o.shape = QRubberBand::Rectangle;
        QPainter p(&im);
        QApplication::style()->drawControl(QStyle::CE_RubberBand, &o, &p);
        p.end();
        QCOMPARE(im.pixelColor(0, 0), QColor(0x202020));
        for (QPoint at : {QPoint(1, 1), QPoint(81, 92), QPoint(1, 50), QPoint(81, 50), QPoint(40, 1), QPoint(40, 92)})
            QCOMPARE(im.pixelColor(at), QColor(0x0078d7));
        for (QPoint at : {QPoint(2, 2), QPoint(80, 91), QPoint(40, 50)})
            QCOMPARE(im.pixelColor(at), QColor(0x153759));
        QRubberBand band(QRubberBand::Rectangle);
        QCOMPARE(QApplication::style()->styleHint(QStyle::SH_RubberBand_Mask, nullptr, &band), 0);
    }
    void otherPartsHaveAStyle()
    {
        QVERIFY(QApplication::style()->pixelMetric(QStyle::PM_ButtonMargin) > 0);
    }
};
int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    if (!app.setStyle(QStringLiteral("winlike")))
        qFatal("The winlike style did not load.");
    TestStyle t;
    return QTest::qExec(&t, argc, argv);
}
#include "test-style.moc"
