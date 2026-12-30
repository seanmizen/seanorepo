// The rules of task.h, on the implementation for Linux.
#include "kdefiles.h"
#include "ripgrep.h"
#include <KIO/PreviewJob>
#include <QProcess>
#include <QPushButton>
#include <QElapsedTimer>
#include <QStandardPaths>
#include <QApplication>
#include <QDropEvent>
#include <QKeyEvent>
#include <QMimeData>
#include <QMessageBox>
#include <QPixmap>
#include <QTimer>
#include <QDir>
#include <QMimeDatabase>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QDialog>
#include <QLabel>
#include <QTest>
#include <QThread>
#include <QWidget>
#include <sys/stat.h>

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
    // The lines of an old search never come into a new one, at each moment of the stop.
    void oldTextSearches()
    {
        const QString top = m_home.path() + "/two";
        for (const char *word : {"old", "new"}) {
            QVERIFY(QDir().mkpath(top + u'/' + word));
            for (int i = 0; i < 200; ++i) {
                QFile f(top + QStringLiteral("/%1/%2.txt").arg(QLatin1String(word)).arg(i));
                QVERIFY(f.open(QIODevice::WriteOnly) && f.write(QByteArray(word) + " pin\n") > 0);
            }
        }
        QObject owner;
        for (int wait = 0; wait < 40; wait += 2) {
            int late = 0;
            bool stopped = false;
            QPointer<Task> before = m_files->searchText({.folder = u(top + "/old"), .text = "pin"}, &owner);
            connect(before, &Task::lines, this, [&] { late += stopped; });
            connect(before, &Task::done, this, [&] { late += stopped; });
            QTest::qWait(wait);
            stopped = true;
            if (before)
                before->cancel();
            QStringList got;
            bool ended = false;
            Task *now = m_files->searchText({.folder = u(top + "/new"), .text = "pin"}, &owner);
            connect(now, &Task::lines, this, [&](const QList<TextMatch> &all) { for (const TextMatch &m : all) got << m.text; });
            connect(now, &Task::done, this, [&] { ended = true; });
            QTRY_VERIFY(ended);
            QCOMPARE(got.size(), 200);
            QCOMPARE(got.count("new pin"), 200);
            QCOMPARE(late, 0);
        }
    }
    // A window that is busy gets the lines later, and they do not fill the memory.
    void textSearchWaits()
    {
        const QString top = m_home.path() + "/much";
        QVERIFY(QDir().mkpath(top));
        for (int i = 0; i < 100; ++i) {
            QFile f(top + QStringLiteral("/%1.txt").arg(i));
            QVERIFY(f.open(QIODevice::WriteOnly) && f.write(QByteArray("pin\n").repeated(100)) > 0);
        }
        QObject owner;
        int lines = 0;
        qsizetype most = 0;
        bool ended = false;
        QHash<QUrl, int> last;
        Task *t = m_files->searchText({.folder = u(top), .text = "pin", .lines = 100000}, &owner);
        connect(t, &Task::lines, this, [&](const QList<TextMatch> &all) {
            most = qMax(most, all.size());
            lines += int(all.size());
            for (const TextMatch &m : all) // each line one time, in the order of its file
                QCOMPARE(m.line, ++last[m.file.url]);
            QThread::msleep(20);
        });
        connect(t, &Task::done, this, [&] { ended = true; });
        QThread::msleep(400);
        QTRY_VERIFY(ended);
        QCOMPARE(lines, 10000);
        QVERIFY2(most <= Ripgrep::MostReady, qPrintable(QString::number(most)));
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
    void linksGetAFreeName()
    {
        const QString top = m_home.path() + "/links", from = m_home.path() + "/Source";
        QVERIFY(QDir().mkpath(top) && QDir().mkpath(from));
        QWidget owner;
        auto make = [&](const QList<QUrl> &places) {
            QSignalSpy spy(m_files->makeLinks(places, u(top), &owner), &Task::done);
            return spy.wait() ? spy[0][0].value<Task::End>() : Task::End::Failed;
        };
        QCOMPARE(make({u(from)}), Task::End::Good);
        QCOMPARE(make({u(from), Location::quickAccess()}), Task::End::Good);
        QCOMPARE(QFileInfo(top + "/Source - Shortcut").symLinkTarget(), from);
        QCOMPARE(QFileInfo(top + "/Source - Shortcut (2)").symLinkTarget(), from);
        const QString quick = top + "/Quick access - Shortcut.desktop";
        QVERIFY(QFileInfo::exists(quick));
        // Undo takes the last link away. KDE can ask first, because it deletes.
        QTRY_VERIFY(m_files->canUndo());

        // The table shows where a link goes, and when a file was made.
        QList<FileInfo> all;
        QEventLoop loop;
        Task *t = m_files->list(u(top), false, &owner);
        connect(t, &Task::found, this, [&](const QList<FileInfo> &f) { all += f; });
        connect(t, &Task::done, &loop, &QEventLoop::quit);
        loop.exec();
        QCOMPARE(all.size(), 3);
        for (FileInfo &f : all) {
            m_files->describe(f);
            QCOMPARE(f.link, !f.name.endsWith(".desktop"));
            QCOMPARE(f.linkTo, f.link ? from : QString());
            QVERIFY(f.created.isValid() && f.accessed.isValid());
            QVERIFY(!f.owner.isEmpty());
            QCOMPARE(f.attributes, f.link ? QString("DL") : QString());
        }
        // The end of the name gives the type. Only without one, KDE reads the file.
        auto type = [&](const char *name, const QByteArray &data) {
            QFile f(top + QLatin1Char('/') + QLatin1String(name));
            if (!f.open(QIODevice::WriteOnly) || f.write(data) < 0)
                return QStringLiteral("no file");
            f.close();
            f.setPermissions(QFileDevice::ReadOwner);
            QSignalSpy look(m_files->look(u(f.fileName()), &owner), &Task::found);
            if (!look.wait())
                return QStringLiteral("no answer");
            FileInfo i = look[0][0].value<QList<FileInfo>>().first();
            const QString fast = m_files->typeFromName(i);
            if (!m_files->describe(i)) {
                QSignalSpy read(m_files->readDetails({i}, &owner), &Task::found);
                if (!read.wait())
                    return QStringLiteral("no details");
                i = read[0][0].value<QList<FileInfo>>().first();
            }
            return fast + QLatin1Char('|') + i.type + QLatin1Char('|') + i.attributes;
        };
        const QString png = QMimeDatabase().mimeTypeForName("image/png").comment(), zip = QMimeDatabase().mimeTypeForName("application/x-compressed-tar").comment();
        const QByteArray image("\x89PNG\r\n\x1a\n\0\0\0\rIHDR", 16);
        QCOMPARE(type("a.b.png", "text"), png + "|" + png + "|R");
        QCOMPARE(type("a.tar.gz", "text"), zip + "|" + zip + "|R");
        QCOMPARE(type("picture", image), "|" + png + "|R");
        // To open the link to a place gives the place, and starts no program.
        FileInfo link;
        link.url = u(quick);
        QSignalSpy found(m_files->open(link, &owner), &Task::found);
        QVERIFY(found.wait());
        const auto place = found[0][0].value<QList<FileInfo>>().first();
        QCOMPARE(place.url, Location::quickAccess());
        QVERIFY(place.folder);
        // No link in a folder that does not exist, and the error is data.
        QSignalSpy bad(m_files->makeLinks({u(from)}, u("/none"), &owner), &Task::done);
        QVERIFY(bad.wait());
        QCOMPARE(bad[0][0].value<Task::End>(), Task::End::Failed);
        QVERIFY(!bad[0][1].toString().isEmpty());
    }
    // Each file has its own text, so the test sees which file is where.
    // The program "ls" is the reference.
    void permissionsAsInLs()
    {
        QTemporaryDir dir;
        const QString top = dir.path();
        QVERIFY(QDir(top).mkdir("folder"));
        for (const auto &[name, mode] : {std::pair{"plain", 0644}, {"program", 0755}, {"secret", 0600}, {"none", 0000}, {"special", 04750}}) {
            QFile f(top + '/' + name);
            QVERIFY(f.open(QIODevice::WriteOnly));
            QCOMPARE(::chmod(QFile::encodeName(f.fileName()).constData(), mode), 0);
        }
        QObject owner;
        QList<FileInfo> all;
        QEventLoop loop;
        Task *t = m_files->list(QUrl::fromLocalFile(top), false, &owner);
        connect(t, &Task::found, this, [&](const QList<FileInfo> &f) { all += f; });
        connect(t, &Task::done, &loop, &QEventLoop::quit);
        loop.exec();
        QCOMPARE(all.size(), 6);
        for (FileInfo &f : all) {
            m_files->describe(f);
            QProcess ls;
            ls.start("ls", {"-ld", f.url.toLocalFile()});
            QVERIFY(ls.waitForFinished());
            const QStringList parts = QString::fromLocal8Bit(ls.readAllStandardOutput()).split(' ', Qt::SkipEmptyParts);
            QCOMPARE(f.permissions, parts.value(0));
            QCOMPARE(f.owner, parts.value(2));
            QCOMPARE(f.group, parts.value(3));
        }
    }

    void transfersAndUndo()
    {
        const QString top = m_home.path() + "/transfer", to = top + "/to";
        QVERIFY(QDir().mkpath(to) && QDir().mkpath(top + "/my.folder/sub"));
        auto write = [&](const QString &name) {
            QFile f(top + u'/' + name);
            QVERIFY(f.open(QIODevice::WriteOnly) && f.write(name.toUtf8()) > 0);
        };
        auto text = [&](const QString &name) {
            QFile f(top + u'/' + name);
            return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString("none");
        };
        const QString turned = QString("t") + QChar(0x202e) + ".txt";
        for (const QString &n : {QString("a.txt"), QString("b.tar.gz"), QString("my.folder/in.txt"), QString(".hid"), turned})
            write(n);
        QWidget owner;
        auto go = [&](const QStringList &names, const QString &folder, DropAction action) {
            QList<QUrl> urls;
            for (const QString &n : names)
                urls << u(top + u'/' + n);
            QSignalSpy spy(m_files->transfer(urls, u(folder), action, &owner), &Task::done);
            return spy.wait() ? spy[0][0].value<Task::End>() : Task::End::Failed;
        };
        QCOMPARE(go({"a.txt", "my.folder"}, to, DropAction::Move), Task::End::Good);
        QCOMPARE(text("to/a.txt"), QString("a.txt"));
        QCOMPARE(text("to/my.folder/in.txt"), QString("my.folder/in.txt"));
        QVERIFY(!QFileInfo::exists(top + "/a.txt") && !QFileInfo::exists(top + "/my.folder"));
        QTRY_VERIFY(m_files->canUndo());
        m_files->undo();
        QTRY_COMPARE(text("a.txt"), QString("a.txt"));
        QTRY_COMPARE(text("my.folder/in.txt"), QString("my.folder/in.txt"));
        QTRY_VERIFY(!QFileInfo::exists(to + "/a.txt") && !QFileInfo::exists(to + "/my.folder"));

        QCOMPARE(go({"a.txt"}, to, DropAction::Copy), Task::End::Good);
        QCOMPARE(text("a.txt") + text("to/a.txt"), QString("a.txta.txt"));
        // In its own folder: the names of Windows.
        for (int i = 0; i < 2; ++i)
            QCOMPARE(go({"a.txt", "b.tar.gz", "my.folder", ".hid"}, top, DropAction::Copy), Task::End::Good);
        QCOMPARE(text("a - Copy.txt") + text("a - Copy (2).txt"), QString("a.txta.txt"));
        QCOMPARE(text("b - Copy (2).tar.gz"), QString("b.tar.gz"));
        QCOMPARE(text("my.folder - Copy (2)/in.txt"), QString("my.folder/in.txt"));
        QCOMPARE(text(".hid - Copy"), QString(".hid"));
        // One step of Undo and one question for all of them.
        QTRY_VERIFY(m_files->canUndo());
        QSet<QWidget *> questions;
        m_files->undo();
        auto yes = [&] {
            for (QWidget *t : QApplication::topLevelWidgets())
                if (auto *box = qobject_cast<QDialog *>(t); box && box->isVisible() && !questions.contains(box))
                    for (QPushButton *b : box->findChildren<QPushButton *>())
                        if (b->isDefault() || b->text().contains("Delete")) {
                            questions.insert(box);
                            b->click();
                            break;
                        }
            return !QFileInfo::exists(top + "/a - Copy (2).txt") && !QFileInfo::exists(top + "/b - Copy (2).tar.gz") && !QFileInfo::exists(top + "/my.folder - Copy (2)")
                && !QFileInfo::exists(top + "/.hid - Copy (2)");
        };
        QTRY_VERIFY(yes());
        QCOMPARE(questions.size(), 1);
        QCOMPARE(text("a - Copy.txt") + text("my.folder - Copy/in.txt") + text(".hid"), QString("a.txtmy.folder/in.txt.hid"));
        // The name of a link is the real name, without a mark for the screen.
        QCOMPARE(go({turned}, to, DropAction::Link), Task::End::Good);
        QCOMPARE(QFileInfo(to + u'/' + turned + " - Shortcut").symLinkTarget(), top + u'/' + turned);
        QCOMPARE(go({"a.txt"}, to, DropAction::None), Task::End::Failed);
        QCOMPARE(text("a.txt"), QString("a.txt"));
    }
    // The window selects the files that the work names.
    void tellsWhatItMade()
    {
        const QString top = m_home.path() + "/tells", to = top + "/to";
        QVERIFY(QDir().mkpath(top + "/dir/deep") && QDir().mkpath(to));
        for (const char *n : {"/a.txt", "/b.txt", "/dir/in.txt", "/dir/deep/in.txt"}) {
            QFile f(top + QLatin1String(n));
            QVERIFY(f.open(QIODevice::WriteOnly) && f.write(n) > 0);
        }
        QWidget owner;
        const QList<QUrl> files{u(top + "/a.txt"), u(top + "/dir")};
        auto made = [](Task *task) {
            auto names = std::make_shared<QStringList>();
            connect(task, &Task::found, task, [names](const QList<FileInfo> &all) {
                for (const FileInfo &f : all)
                    *names << f.name;
            });
            QSignalSpy spy(task, &Task::done);
            if (spy.isEmpty() && !spy.wait())
                return QString("no end");
            names->sort();
            return names->join(u'|');
        };
        QCOMPARE(made(m_files->transfer(files, u(to), DropAction::Copy, &owner)), QString("a.txt|dir"));
        QCOMPARE(made(m_files->transfer(files, u(to), DropAction::Link, &owner)), QString("a.txt - Shortcut|dir - Shortcut"));
        QCOMPARE(made(m_files->transfer(files, u(top), DropAction::Copy, &owner)), QString("a - Copy.txt|dir - Copy"));
        QVERIFY(QFileInfo::exists(top + "/dir - Copy/deep/in.txt"));
        // Ctrl+C and Ctrl+V in one folder make a copy too, and ask nothing.
        auto put = [&](bool cut) {
            QList<FileInfo> all;
            for (const char *n : {"/a.txt", "/b.txt"}) {
                FileInfo f;
                f.url = u(top + QLatin1String(n));
                f.name = f.url.fileName();
                all << f;
            }
            m_files->putInClipboard(all, cut);
        };
        put(false);
        QCOMPARE(made(m_files->paste(u(top), &owner)), QString("a - Copy (2).txt|b - Copy.txt"));
        QVERIFY(QDir().mkpath(top + "/cut"));
        put(true);
        QCOMPARE(made(m_files->paste(u(top + "/cut"), &owner)), QString("a.txt|b.txt"));
        QVERIFY(!QFileInfo::exists(top + "/a.txt"));
        QCOMPARE(made(m_files->transfer({u(top + "/cut/a.txt")}, u(top), DropAction::Move, &owner)), QString("a.txt"));
    }
    // The rule cannot see through a link, so the work itself must keep the files.
    void aFolderNeverGoesIntoItself()
    {
        const QString top = m_home.path() + "/self";
        QVERIFY(QDir().mkpath(top + "/A/sub"));
        QFile f(top + "/A/keep.txt");
        QVERIFY(f.open(QIODevice::WriteOnly) && f.write("keep") == 4);
        f.close();
        QVERIFY(QFile::link(top + "/A/sub", top + "/link"));
        const DraggedFiles a({u(top + "/A")}, {u(top)});
        QCOMPARE(m_files->dropAction(a, u(top + "/A"), {}), DropAction::None);
        QCOMPARE(m_files->dropAction(a, u(top + "/A/sub"), Qt::ControlModifier), DropAction::None);
        QWidget owner;
        QTimer no; // KDE can show the error in a window
        connect(&no, &QTimer::timeout, this, [] {
            for (QWidget *w : QApplication::topLevelWidgets())
                if (auto *d = qobject_cast<QDialog *>(w); d && d->isVisible())
                    d->reject();
        });
        no.start(50);
        QSignalSpy spy(m_files->transfer({u(top + "/A")}, u(top + "/link"), DropAction::Move, &owner), &Task::done);
        QVERIFY(spy.wait(10000));
        QVERIFY(spy[0][0].value<Task::End>() != Task::End::Good);
        QVERIFY(QFileInfo::exists(top + "/A/keep.txt"));
    }
    void dragHasTheFiles()
    {
        const QUrl one = u(m_home.path() + "/a b\n%41"), two = u(m_home.path() + "/c");
        auto read = [&](const QMimeData *d) { return m_files->draggedFiles(QDropEvent({}, Qt::CopyAction, d, Qt::LeftButton, {})); };
        DraggedFiles f({one, two}, {u(m_home.path())});
        f.rightButton = true;
        const std::unique_ptr<QMimeData> data(KdeFiles::filesData(f));
        DraggedFiles got = read(data.get());
        QCOMPARE(got.urls, f.urls);
        QCOMPARE(got.from, f.from);
        QVERIFY(got.rightButton && !got.oneFolder);
        QCOMPARE(m_files->draggedPlaces(QDropEvent({}, Qt::CopyAction, data.get(), Qt::LeftButton, {})), QList<QUrl>());
        QMimeData other; // of another program
        other.setUrls({one});
        got = read(&other);
        QCOMPARE(got.urls, QList<QUrl>{one});
        QVERIFY(!got.rightButton && !got.oneFolder);
        for (const char *bad : {"https://example.com/a.zip", "a/b.txt", "data:text/plain,x", "winlike:/this-pc"}) {
            QMimeData d;
            d.setUrls({one, QUrl(bad)});
            QVERIFY2(read(&d).isEmpty(), bad);
        }
        const std::unique_ptr<QMimeData> place(KdeFiles::dragData({one})); // a place is no file
        QVERIFY(read(place.get()).isEmpty());
        // One bad name: no drag starts, and the user sees why.
        QWidget w;
        m_files->dragFiles(DraggedFiles({one, u(m_home.path() + "/x" + QChar(0xfffd))}, {}), QPixmap(4, 4), {}, &w);
        const auto *b = w.findChild<QMessageBox *>();
        QVERIFY(b && b->text().contains("not valid text"));
    }
    // KDE makes them in a program of its own.
    void thumbnails()
    {
        if (!KIO::PreviewJob::availablePlugins().contains("imagethumbnail"))
            QSKIP("kio-extras is not here");
        const QString dir = m_home.path() + "/thumbs";
        QVERIFY(QDir().mkpath(dir));
        QImage green(600, 300, QImage::Format_RGB32);
        green.fill(Qt::green);
        QVERIFY(green.save(dir + "/a good.png"));
        QFile bad(dir + "/bad.png");
        QVERIFY(bad.open(QIODevice::WriteOnly) && bad.write(QByteArray("\x89PNG\r\n\x1a\n") + QByteArray(5000, '\xff')) > 0);
        bad.close();
        QObject owner;
        QList<FileInfo> files;
        for (const char *n : {"bad.png", "a good.png", "gone.png"})
            files << infoOf(KFileItem(u(dir + u'/' + n)));
        auto ask = [&](const QList<FileInfo> &of) {
            QHash<QUrl, QImage> got;
            Task *t = m_files->thumbnails(of, 96, false, &owner);
            connect(t, &Task::picture, &owner, [&got](const QUrl &file, const QImage &p) { got.insert(file, p); });
            QSignalSpy done(t, &Task::done);
            return done.wait(20000) ? got : QHash<QUrl, QImage>{{QUrl(), {}}};
        };
        for (int again = 0; again < 2; ++again) { // the second time from the cache
            const auto got = ask(files);
            QCOMPARE(got.keys(), QList<QUrl>{files[1].url});
            QCOMPARE(got[files[1].url].size(), QSize(96, 48));
            QCOMPARE(got[files[1].url].pixelColor(48, 24), QColor(Qt::green));
        }
        FileInfo far;
        far.url = QUrl("smb://server.invalid/share/a.png");
        far.size = 10;
        QElapsedTimer t;
        t.start();
        QVERIFY(ask({far}).isEmpty()); // the network is not touched
        QVERIFY(t.elapsed() < 1000);
        QPointer<Task> stopped = m_files->thumbnails(files, 200, false, &owner);
        stopped->cancel();
        QTRY_VERIFY(!stopped);
    }
    void recycleBin()
    {
        const QString top = m_home.path() + "/binned";
        auto write = [&](const QString &name, const QByteArray &text) {
            QDir().mkpath(QFileInfo(top + u'/' + name).path());
            QFile f(top + u'/' + name);
            return f.open(QIODevice::WriteOnly) && f.write(text) == text.size();
        };
        auto text = [&](const QString &name) {
            QFile f(top + u'/' + name);
            return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString("none");
        };
        QVERIFY(write("one.txt", "one") && write("gone/two.txt", "two") && write("folder/in.txt", "in"));
        QWidget owner;
        auto end = [](Task *t) {
            QSignalSpy spy(t, &Task::done);
            return spy.wait() ? spy[0][0].value<Task::End>() : Task::End::Cancelled;
        };
        QList<FileInfo> all;
        for (const char *n : {"one.txt", "gone/two.txt", "folder"}) {
            FileInfo f;
            f.url = u(top + u'/' + n);
            all << f;
        }
        QCOMPARE(end(m_files->remove(all, false, &owner)), Task::End::Good);
        QVERIFY(QDir().rmdir(top + "/gone"));
        QHash<QString, FileInfo> bin;
        auto look = [&] {
            bin.clear();
            std::unique_ptr<Watch> w(m_files->watch(Location::recycleBin(), &owner));
            connect(w.get(), &Watch::added, this, [&](const QList<FileInfo> &files) {
                for (const FileInfo &f : files)
                    bin.insert(f.name, f);
            });
            connect(w.get(), &Watch::reset, this, [&] { bin.clear(); });
            QSignalSpy done(w.get(), &Watch::done);
            if (!done.wait())
                return false;
            // Without a session bus, KDE does not tell the list about changes.
            done.clear();
            w->reload();
            return done.wait();
        };
        QVERIFY(look());
        QVERIFY(bin.contains("one.txt") && bin.contains("two.txt") && bin.contains("folder"));
        QCOMPARE(bin["one.txt"].original, u(top + "/one.txt"));
        QVERIFY(qAbs(bin["one.txt"].deleted.secsTo(QDateTime::currentDateTimeUtc())) < 60);
        // The old folder is gone, so it comes back.
        QCOMPARE(end(m_files->restore({bin["two.txt"], bin["folder"]}, &owner)), Task::End::Good);
        QCOMPARE(text("gone/two.txt") + text("folder/in.txt"), QString("twoin"));
        // A new file has the name now: a question, and the file stays.
        QVERIFY(write("one.txt", "new"));
        Task *t = m_files->restore({bin["one.txt"]}, &owner);
        QSignalSpy done(t, &Task::done);
        QTRY_VERIFY(QApplication::activeModalWidget() || !done.isEmpty());
        QCOMPARE(text("one.txt"), QString("new"));
        QVERIFY(done.isEmpty());
        static_cast<QDialog *>(QApplication::activeModalWidget())->reject();
        QTRY_COMPARE(done.size(), 1);
        QCOMPARE(done[0][0].value<Task::End>(), Task::End::Cancelled);
        QCOMPARE(text("one.txt"), QString("new"));
        QVERIFY(look());
        QVERIFY(bin.contains("one.txt") && !bin.contains("two.txt"));
    }
    // Each answer, with real files. No answer: nothing changes.
    void twoFilesOneName()
    {
        const QString top = m_home.path() + "/conflict";
        auto write = [&](const QString &name, const QByteArray &text) {
            QDir().mkpath(QFileInfo(top + u'/' + name).path());
            QFile f(top + u'/' + name);
            return f.open(QIODevice::WriteOnly) && f.write(text) == text.size();
        };
        auto text = [&](const QString &name) {
            QFile f(top + u'/' + name);
            return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString("none");
        };
        QWidget owner;
        QList<NameConflict> asked;
        QList<ConflictAnswer> answers;
        std::function<void(ConflictAnswer)> later;
        m_files->onConflict = [&](const NameConflict &c, QWidget *window, std::function<void(ConflictAnswer)> answer) {
            QCOMPARE(window, &owner);
            asked << c;
            if (answers.isEmpty())
                later = answer;
            else
                answer(answers.takeFirst());
        };
        int run = 0;
        QString d;
        // Copies a.txt, b.txt and sub/in.txt over older files.
        auto go = [&](const QList<ConflictAnswer> &with, DropAction action = DropAction::Copy) {
            d = QStringLiteral("%1/").arg(++run);
            asked.clear();
            answers = with;
            for (const char *n : {"a.txt", "b.txt", "sub/in.txt"})
                if (!write(d + "from/" + n, "new") || !write(d + "to/" + n, "older"))
                    return Task::End::Failed;
            const QString from = top + u'/' + d + "from/";
            QSignalSpy spy(m_files->transfer({u(from + "a.txt"), u(from + "b.txt"), u(from + "sub")}, u(top + u'/' + d + "to"), action, &owner), &Task::done);
            return spy.wait() ? spy[0][0].value<Task::End>() : Task::End::Failed;
        };
        auto all = [&](const QString &in) { return text(d + in + "/a.txt") + u'|' + text(d + in + "/b.txt") + u'|' + text(d + in + "/sub/in.txt"); };
        using A = ConflictAnswer;
        QCOMPARE(go({{A::Replace, true}}), Task::End::Good);
        QCOMPARE(all("to"), QString("new|new|new"));
        QCOMPARE(asked.size(), 1);
        QCOMPARE(asked[0].name, QString("a.txt"));
        QVERIFY(asked[0].more && asked[0].newSize == 3 && asked[0].oldSize == 5 && asked[0].oldTime.isValid());
        QCOMPARE(go({{A::Skip, true}}), Task::End::Good);
        QCOMPARE(all("to"), QString("older|older|older"));
        QCOMPARE(asked.size(), 1);
        QCOMPARE(go({{A::Replace, false}, {A::Skip, false}, {A::KeepBoth, false}}), Task::End::Good);
        QCOMPARE(asked.size(), 3);
        QCOMPARE(all("to"), QString("new|older|older"));
        QCOMPARE(text(d + "to/sub/in (2).txt"), QString("new"));
        QCOMPARE(go({{A::KeepBoth, true}}), Task::End::Good);
        QCOMPARE(asked.size(), 1);
        QCOMPARE(all("to"), QString("older|older|older"));
        QCOMPARE(text(d + "to/a (2).txt") + text(d + "to/b (2).txt") + text(d + "to/sub/in (2).txt"), QString("newnewnew"));
        // A move that skips keeps the first file.
        QCOMPARE(go({{A::Skip, true}}, DropAction::Move), Task::End::Good);
        QCOMPARE(all("to") + u' ' + all("from"), QString("older|older|older new|new|new"));
        QCOMPARE(go({{A::Cancel, false}}), Task::End::Cancelled);
        QCOMPARE(all("to"), QString("older|older|older"));
        // "a (2).txt" is taken too.
        QVERIFY(write("one/a.txt", "new") && write("two/a.txt", "older") && write("two/a (2).txt", "second"));
        answers = {{A::KeepBoth, false}};
        asked.clear();
        QSignalSpy third(m_files->transfer({u(top + "/one/a.txt")}, u(top + "/two"), DropAction::Copy, &owner), &Task::done);
        QVERIFY(third.wait());
        QCOMPARE(asked.size(), 1);
        QVERIFY(!asked[0].more);
        QCOMPARE(text("two/a.txt") + text("two/a (2).txt") + text("two/a (3).txt"), QString("oldersecondnew"));
        // The user thinks for a time.
        QSignalSpy waits(m_files->transfer({u(top + "/one/a.txt")}, u(top + "/two"), DropAction::Move, &owner), &Task::done);
        QTRY_VERIFY(later);
        QTest::qWait(200);
        QVERIFY(waits.isEmpty());
        QCOMPARE(text("two/a.txt") + text("one/a.txt"), QString("oldernew"));
        later({A::Skip, false});
        QTRY_COMPARE(waits.size(), 1);
        QCOMPARE(text("two/a.txt") + text("one/a.txt"), QString("oldernew"));
        m_files->onConflict = {};
    }
    void newFiles()
    {
        const QString top = m_home.path() + "/made", from = m_home.path() + "/Templates";
        QDir().mkpath(top);
        QDir().mkpath(from + "/folder");
        auto write = [](const QString &path, const QByteArray &text) {
            QFile f(path);
            return f.open(QIODevice::WriteOnly) && f.write(text) == text.size();
        };
        QVERIFY(write(from + "/Letter.odt", "letter") && write(from + "/.hid.txt", "x") && write(top + "/taken.txt", "keep"));
        QFile::link("/dev/zero", from + "/zero.txt");
        QVERIFY(qputenv("XDG_CONFIG_HOME", (m_home.path() + "/config").toUtf8()));
        QDir().mkpath(m_home.path() + "/config");
        QVERIFY(write(m_home.path() + "/config/user-dirs.dirs", "XDG_TEMPLATES_DIR=\"" + from.toUtf8() + "\"\n"));
        QCOMPARE(m_files->templates().size(), 1);
        QSignalSpy known(m_files.get(), &Files::templatesChanged);
        m_files->refreshTemplates();
        QVERIFY(known.wait());
        const QList<FileInfo> all = m_files->templates();
        QCOMPARE(all.size(), 2); // no folder, no link, no hidden file
        QCOMPARE(all[1].label, QString("Letter"));
        QWidget owner;
        auto go = [&](const FileInfo &t, const QString &name) {
            QSignalSpy spy(m_files->makeFile(u(top), t, name, &owner), &Task::done);
            return spy.wait() ? spy[0][0].value<Task::End>() : Task::End::Cancelled;
        };
        auto text = [&](const QString &name) {
            QFile f(top + u'/' + name);
            return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString("none");
        };
        QCOMPARE(go(all[0], "a.txt"), Task::End::Good);
        QCOMPARE(text("a.txt"), QString());
        QCOMPARE(go(all[0], "taken.txt"), Task::End::Failed); // never over a file
        QCOMPARE(text("taken.txt"), QString("keep"));
        QCOMPARE(go(all[1], "b.odt"), Task::End::Good);
        QCOMPARE(text("b.odt"), QString("letter"));
    }
    void renameAllIsOneStep()
    {
        const QString top = m_home.path() + "/many";
        QDir().mkpath(top);
        auto files = [&](const QStringList &names) {
            QList<FileInfo> out;
            for (const QString &n : names) {
                FileInfo f;
                f.url = u(top + u'/' + n);
                f.name = n;
                out << f;
            }
            return out;
        };
        const QStringList before{"a.txt", "b.txt", "c.txt"}, after{"x (1).txt", "x (2).txt", "x (3).txt"};
        for (const QString &n : before) {
            QFile f(top + u'/' + n);
            QVERIFY(f.open(QIODevice::WriteOnly) && f.write(n.toUtf8()) > 0);
        }
        auto there = [&] { return QDir(top).entryList(QDir::Files, QDir::Name); };
        QWidget owner;
        Task *t = m_files->renameAll(files(before), after, &owner);
        QSignalSpy found(t, &Task::found), done(t, &Task::done);
        QVERIFY(done.wait());
        QCOMPARE(done[0][0].value<Task::End>(), Task::End::Good);
        QCOMPARE(found.size(), 1);
        QCOMPARE(found[0][0].value<QList<FileInfo>>().size(), 3);
        QCOMPARE(there(), after);
        // A different step on top, and then the three as one.
        QSignalSpy other(m_files->rename(files({"x (1).txt"}).first(), "z.txt", &owner), &Task::done);
        QVERIFY(other.wait());
        m_files->undo();
        QTRY_COMPARE(there(), after);
        QTest::qWait(300); // it must stop there
        QCOMPARE(there(), after);
        m_files->undo();
        QTRY_COMPARE(there(), before);
        // A file that is gone stops the work. The ones before it keep their new
        // names, and Undo takes only them back.
        Task *bad = m_files->renameAll(files({"a.txt", "b.txt", "gone.txt", "c.txt"}), {"n1", "n2", "n3", "n4"}, &owner);
        QSignalSpy some(bad, &Task::found), end(bad, &Task::done);
        QTRY_VERIFY(!end.isEmpty() || QApplication::activeModalWidget());
        if (auto *box = QApplication::activeModalWidget())
            box->close();
        QTRY_COMPARE(end.size(), 1);
        QVERIFY(end[0][0].value<Task::End>() != Task::End::Good);
        QCOMPARE(some[0][0].value<QList<FileInfo>>().size(), 2);
        QCOMPARE(there(), QStringList({"c.txt", "n1", "n2"}));
        m_files->undo();
        QTRY_COMPARE(there(), before);
    }
    void linkOutlivesItsOwner()
    {
        auto *owner = new QWidget;
        m_files->makeLinks({u(m_big)}, u(m_home.path()), owner);
        delete owner;
        QTRY_VERIFY(QFileInfo(m_home.path() + "/big - Shortcut").isSymLink());
    }
    void dragHasThePlaces()
    {
        const QList<QUrl> places{u(m_home.path() + "/a b\n%41"), Location::quickAccess()};
        const std::unique_ptr<QMimeData> data(KdeFiles::dragData(places));
        QCOMPARE(m_files->draggedPlaces(QDropEvent({}, Qt::CopyAction, data.get(), Qt::LeftButton, {})), places);
        QCOMPARE(data->urls(), places.mid(0, 1)); // other programs get only the folder
        QMimeData files; // a drag of files from another program
        files.setUrls({u(m_big)});
        QCOMPARE(m_files->draggedPlaces(QDropEvent({}, Qt::CopyAction, &files, Qt::LeftButton, {})), QList<QUrl>());
        const std::unique_ptr<QMimeData> quick(KdeFiles::dragData({Location::quickAccess()}));
        QVERIFY(!quick->hasUrls());
    }
    void escEndsTheDrag()
    {
        QWidget w;
        w.resize(200, 200);
        w.show();
        QVERIFY(QTest::qWaitForWindowExposed(&w));
        bool ended = false;
        QTimer::singleShot(200, &w, [&] { QTest::keyClick(w.windowHandle(), Qt::Key_Escape); });
        QTimer::singleShot(4000, &w, [&] { if (!ended) qFatal("The drag did not end."); });
        QPixmap p(4, 4);
        p.fill(Qt::red);
        m_files->drag({u(m_big)}, p, {1, 1}, &w);
        ended = true;
    }
    void pathsHaveNoUser()
    {
        QCOMPARE(m_files->shownPath(QUrl("smb://admin@nas.local/share/a%20b")), QString("\\\\nas.local\\share\\a b"));
        QCOMPARE(m_files->shownPath(QUrl("sftp://ann:secret@host/x")), QString("sftp://host/x"));
        QCOMPARE(m_files->shownPath(u("/tmp/a b")), QString("/tmp/a b"));
        QCOMPARE(m_files->fromText(m_files->shownPath(QUrl("smb://nas.local/share/x")), {}), QUrl("smb://nas.local/share/x"));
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
