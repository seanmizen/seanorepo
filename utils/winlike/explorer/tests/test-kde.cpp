// The rules of task.h, on the implementation for Linux.
#include "kdefiles.h"
#include <QApplication>
#include <QDir>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QDialog>
#include <QLabel>
#include <QTest>
#include <QWidget>

class TestKde : public QObject
{
    Q_OBJECT
    QTemporaryDir m_home;
    QString m_big;
    std::unique_ptr<KdeFiles> m_files;
    static QUrl u(const QString &p) { return QUrl::fromLocalFile(p); }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_home.isValid());
        qputenv("HOME", m_home.path().toUtf8());
        for (const char *v : {"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"})
            qputenv(v, (m_home.path() + QStringLiteral("/.") + QString::fromLatin1(v)).toUtf8());
        m_big = m_home.path() + "/big";
        QVERIFY(QDir().mkpath(m_big));
        for (int i = 0; i < 5000; ++i) {
            QFile f(m_big + QStringLiteral("/pin%1").arg(i));
            QVERIFY(f.open(QIODevice::WriteOnly));
            f.write("pin\n");
        }
        m_files = std::make_unique<KdeFiles>();
    }

    // A server has no bin, so Delete asks about a permanent delete. The name
    // does not exist, and the test says no, so nothing goes to a network.
    void removeOnServerAsksFirst()
    {
        QWidget window;
        window.show();
        FileInfo f;
        f.url = QUrl(QStringLiteral("smb://server.invalid/share/a.txt"));
        f.name = f.label = QStringLiteral("a.txt");
        QList<Task::End> ends;
        connect(m_files->remove({f}, false, &window), &Task::done, this, [&](Task::End e) { ends << e; });
        QDialog *question = nullptr;
        auto find = [&] {
            for (QWidget *w : QApplication::topLevelWidgets())
                if (auto *d = qobject_cast<QDialog *>(w); d && d->isVisible())
                    question = d;
            return question != nullptr;
        };
        QTRY_VERIFY2(find(), "No question came.");
        QCOMPARE(ends.size(), 0);
        QString text;
        for (const auto *l : question->findChildren<QLabel *>())
            text += l->text();
        QVERIFY2(text.contains(QStringLiteral("permanently"), Qt::CaseInsensitive), qPrintable(text));
        question->reject();
        QTRY_COMPARE(ends, QList<Task::End>{Task::End::Cancelled});
    }

    void listEndsOneTime()
    {
        QObject owner;
        QPointer<Task> t = m_files->list(u(m_big), false, &owner);
        int files = 0, ends = 0, late = 0;
        connect(t, &Task::found, this, [&](const QList<FileInfo> &f) { files += int(f.size()); late += ends; });
        connect(t, &Task::done, this, [&](Task::End e) { ++ends; QCOMPARE(e, Task::End::Good); });
        QCOMPARE(files, 0); // nothing before the call returns
        QTRY_COMPARE(ends, 1);
        QCOMPARE(files, 5000);
        QCOMPARE(late, 0);
        QTRY_VERIFY(!t); // it deletes itself
    }
    void cancelInASlot()
    {
        QObject owner;
        QPointer<Task> t = m_files->list(u(m_big), false, &owner);
        int parts = 0, ends = 0;
        connect(t, &Task::found, this, [&] { ++parts; t->cancel(); });
        connect(t, &Task::done, this, [&] { ++ends; });
        QTRY_COMPARE(parts, 1);
        QTest::qWait(200);
        QCOMPARE(parts, 1);
        QCOMPARE(ends, 0);
        QVERIFY(!t);
    }
    void ownerEndsInASlot_data()
    {
        QTest::addColumn<int>("kind");
        QTest::newRow("list") << 0;
        QTest::newRow("look") << 1;
        QTest::newRow("text") << 2;
        QTest::newRow("watch") << 3;
        QTest::newRow("error") << 4;
    }
    void ownerEndsInASlot()
    {
        QFETCH(int, kind);
        auto *owner = new QWidget;
        const QPointer<QWidget> here(owner);
        int calls = 0;
        auto end = [&] { ++calls; delete owner; };
        if (kind == 0)
            connect(m_files->list(u(m_big), false, owner), &Task::found, this, end);
        else if (kind == 1)
            connect(m_files->look(u(m_big), owner), &Task::found, this, end);
        else if (kind == 2)
            connect(m_files->searchText({.folder = u(m_big), .text = "pin"}, owner), &Task::lines, this, end);
        else if (kind == 3)
            connect(m_files->watch(u(m_big), owner), &Watch::added, this, end, Qt::QueuedConnection);
        else
            connect(m_files->look(u(m_big + "/none"), owner), &Task::done, this, end);
        QTRY_COMPARE(calls, 1);
        QVERIFY(!here);
        QTest::qWait(200);
        QCOMPARE(calls, 1);
    }
    void ownerEndsAtOnce()
    {
        QWidget owner;
        auto *inner = new QWidget(&owner);
        m_files->list(u(m_big), true, inner);
        m_files->watch(u(m_big), inner);
        m_files->look(u(m_big), inner);
        m_files->searchText({.folder = u(m_big), .text = "pin"}, inner);
        delete inner;
        QTest::qWait(200);
    }
    void aChangeOutlivesItsOwner()
    {
        auto *owner = new QWidget;
        m_files->makeFolder(u(m_home.path()), "made", owner);
        delete owner;
        QTRY_VERIFY(QFileInfo(m_home.path() + "/made").isDir());
    }
    void failuresAreData()
    {
        QWidget owner;
        auto endOf = [&](Task *t) {
            QSignalSpy spy(t, &Task::done);
            return spy.wait() ? std::pair{spy[0][0].value<Task::End>(), spy[0][1].toString()} : std::pair{Task::End::Good, QString("no end")};
        };
        // One at a time: the second could end while the spy waits for the first.
        for (const bool list : {true, false}) {
            const auto [end, error] = endOf(list ? m_files->list(u("/none"), false, &owner) : m_files->makeFolder(u("/none"), "x", &owner));
            QCOMPARE(end, Task::End::Failed);
            QVERIFY2(error.contains("none"), qPrintable(error));
        }
        FileInfo gone;
        gone.url = u("/none/x.txt");
        const auto [end, error] = endOf(m_files->open(gone, &owner));
        QCOMPARE(end, Task::End::Failed);
        QVERIFY(!error.isEmpty());
        for (QWidget *w : QApplication::topLevelWidgets()) // and no dialog of its own
            QVERIFY(!w->isVisible());
    }
    void twoAtOnce()
    {
        KdeFiles other;
        QCOMPARE(other.places(), m_files->places());
        QCOMPARE(other.canUndo(), m_files->canUndo()); // KDE has one list for all
    }
};
QTEST_MAIN(TestKde)
#include "test-kde.moc"
