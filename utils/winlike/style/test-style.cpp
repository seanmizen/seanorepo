// The numbers of docs/spec.md, "Context menus", on the real pixels.
#include <QApplication>
#include <QMenu>
#include <QStyle>
#include <QTest>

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
