// Files and names that a different person made to do harm, or by accident. Each
// test has a time limit, so a window that waits for ever is a failure.
#include "filetable.h"
#include "guard.h"
#include "kdefiles.h"
#include "links.h"
#include "search.h"
#include <QApplication>
#include <QClipboard>
#include <QDir>
#include <QElapsedTimer>
#include <QLabel>
#include <QMenu>
#include <QMessageBox>
#include <QMimeData>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>
#include <QTimer>
#include <fcntl.h>
#include <filesystem>
#include <sys/stat.h>
#include <unistd.h>

class TestHostile : public QObject
{
    Q_OBJECT
    QTemporaryDir m_home;
    std::unique_ptr<KdeFiles> m_files;
    int m_number = 0;
    static QUrl u(const QString &p) { return QUrl::fromLocalFile(p); }
    QString fresh()
    {
        const QString d = m_home.path() + QStringLiteral("/t%1").arg(++m_number);
        QDir().mkpath(d);
        return d;
    }
    static void write(const QByteArray &path, const QByteArray &data)
    {
        const int fd = ::open(path.constData(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
        QVERIFY(fd >= 0);
        QCOMPARE(::write(fd, data.constData(), size_t(data.size())), ssize_t(data.size()));
        ::close(fd);
    }
    static void write(const QString &path, const QByteArray &data = "x") { write(QFile::encodeName(path), data); }
    static QByteArray read(const QByteArray &path)
    {
        const int fd = ::open(path.constData(), O_RDONLY);
        if (fd < 0)
            return "gone";
        char b[100];
        const ssize_t n = ::read(fd, b, sizeof b);
        ::close(fd);
        return QByteArray(b, qMax<ssize_t>(0, n));
    }
    static std::pair<Task::End, QString> endOf(Task *t)
    {
        QSignalSpy spy(t, &Task::done);
        return spy.wait(8000) ? std::pair{spy[0][0].value<Task::End>(), spy[0][1].toString()} : std::pair{Task::End::Good, QStringLiteral("no end")};
    }
    QList<FileInfo> list(const QString &folder, bool hidden)
    {
        QWidget owner;
        QList<FileInfo> all;
        Task *t = m_files->list(u(folder), hidden, &owner);
        connect(t, &Task::found, this, [&](const QList<FileInfo> &f) { all += f; });
        endOf(t);
        return all;
    }
    static QStringList names(const QList<FileInfo> &files)
    {
        QStringList out;
        for (const FileInfo &f : files)
            out << f.name;
        out.sort();
        return out;
    }
    // The names, and the files that have the text.
    std::pair<QStringList, QStringList> search(const QString &folder, const QString &text, bool hidden = false)
    {
        Search s(m_files.get());
        QList<FileInfo> found;
        QStringList in;
        connect(&s, &Search::namesFound, this, [&](const QList<FileInfo> &f) { found += f; });
        connect(&s, &Search::textFound, this, [&](const QList<TextMatch> &m) {
            for (const TextMatch &x : m)
                in << x.file.name;
        });
        s.start(u(folder), text, hidden);
        if (!QTest::qWaitFor([&] { return !s.isRunning(); }, 10000))
            in << QStringLiteral("no end");
        in.sort();
        return {names(found), in};
    }
    static QMessageBox *message()
    {
        for (QWidget *w : QApplication::topLevelWidgets())
            if (auto *b = qobject_cast<QMessageBox *>(w); b && b->isVisible())
                return b;
        return nullptr;
    }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_home.isValid());
        qputenv("HOME", m_home.path().toUtf8());
        for (const char *v : {"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"})
            qputenv(v, (m_home.path() + QStringLiteral("/.") + QString::fromLatin1(v)).toUtf8());
        m_files = std::make_unique<KdeFiles>();
    }

    void cleanupTestCase()
    {
        std::error_code e; // QTemporaryDir cannot delete the bad names
        std::filesystem::remove_all(m_home.path().toStdString(), e);
    }

    void hiddenListIsNoFile_data()
    {
        QTest::addColumn<int>("kind");
        QTest::newRow("pipe") << 0;
        QTest::newRow("link to a pipe") << 1;
        QTest::newRow("link to a device without an end") << 2;
        QTest::newRow("folder") << 3;
    }
    void hiddenListIsNoFile()
    {
        QFETCH(int, kind);
        const QString d = fresh(), h = d + "/.hidden";
        write(d + "/a.txt");
        if (kind == 0) {
            QCOMPARE(mkfifo(qPrintable(h), 0600), 0);
        } else if (kind == 1) {
            QCOMPARE(mkfifo(qPrintable(d + "/pipe"), 0600), 0);
            QCOMPARE(symlink("pipe", qPrintable(h)), 0);
        } else if (kind == 2) {
            QCOMPARE(symlink("/dev/zero", qPrintable(h)), 0);
        } else {
            QVERIFY(QDir().mkpath(h));
        }
        QWidget owner;
        QSet<QString> now;
        Watch *w = m_files->watch(u(d), &owner);
        connect(w, &Watch::reset, this, [&] { now.clear(); });
        connect(w, &Watch::added, this, [&](const QList<FileInfo> &f) { for (const FileInfo &x : f) now << x.name; });
        QSignalSpy done(w, &Watch::done);
        QTRY_VERIFY(!done.isEmpty());
        QVERIFY(now.contains("a.txt") && now.contains(".hidden"));
        QVERIFY(w->folder().folder);
        write(d + "/b.txt"); // it stays up to date
        QTRY_VERIFY(now.contains("b.txt"));
        QVERIFY(now.contains("a.txt"));
        QVERIFY(names(list(d, false)).contains("a.txt"));
        QVERIFY(search(d, "a.txt").first.contains("a.txt"));
    }
    void hiddenListBecomesAPipe()
    {
        const QString d = fresh(), h = d + "/.hidden";
        write(d + "/a.txt");
        write(h, "a.txt\n");
        QWidget owner;
        QHash<QString, bool> now;
        Watch *w = m_files->watch(u(d), &owner);
        connect(w, &Watch::reset, this, [&] { now.clear(); });
        connect(w, &Watch::added, this, [&](const QList<FileInfo> &f) { for (const FileInfo &x : f) now[x.name] = x.hidden; });
        QTRY_VERIFY(now.contains("a.txt"));
        QVERIFY(now["a.txt"]);
        QCOMPARE(unlink(qPrintable(h)), 0);
        QCOMPARE(mkfifo(qPrintable(h), 0600), 0);
        write(d + "/b.txt");
        QTRY_VERIFY(now.contains("b.txt"));
        QVERIFY(!now["a.txt"]);
        QCOMPARE(unlink(qPrintable(h)), 0); // and a normal file is good again
        write(h, "b.txt\n");
        QTRY_VERIFY(now.value("b.txt"));
        QVERIFY(!now["a.txt"]);
    }

    void longLine_data()
    {
        QTest::addColumn<int>("size");
        QTest::newRow("160 KB") << 160'000;
        QTest::newRow("4 MB") << 4'000'000;
    }
    void longLine()
    {
        QFETCH(int, size);
        const QString d = fresh();
        write(d + "/long.js", QByteArray("ab").repeated(size / 2) + "\nab last\n");
        QWidget owner;
        QList<TextMatch> all;
        // The longest time that the window cannot react.
        QElapsedTimer total, since;
        qint64 worst = 0;
        QTimer beat;
        connect(&beat, &QTimer::timeout, this, [&] { worst = qMax(worst, since.restart()); });
        Task *t = m_files->searchText({.folder = u(d), .text = "a"}, &owner);
        connect(t, &Task::lines, this, [&](const QList<TextMatch> &m) { all += m; });
        total.start();
        since.start();
        beat.start(5);
        QSignalSpy spy(t, &Task::done);
        QVERIFY(spy.wait(15000));
        worst = qMax(worst, since.elapsed());
        qInfo("%lld ms, the longest stop %lld ms", total.elapsed(), worst);
        QVERIFY2(worst < 1000, qPrintable(QString::number(worst)));
        QCOMPARE(all.size(), 2);
        QCOMPARE(all[0].text.size(), 300);
        QCOMPARE(all[0].at.size(), 150);
        QCOMPARE(all[0].at.last(), std::pair(298, 1));
        QCOMPARE(all[1].text, QString("ab last"));
        QCOMPARE(all[1].at, (QList<std::pair<int, int>>{{0, 1}, {4, 1}}));
    }
    void matchesAreCharacters()
    {
        const QString d = fresh();
        write(d + "/a.txt", QString::fromUtf8("\té€😀 needle é needle\n" ).toUtf8() + QString(500, u'é').toUtf8() + "needle and needle\n");
        QWidget owner;
        QList<TextMatch> all;
        Task *t = m_files->searchText({.folder = u(d), .text = "needle"}, &owner);
        connect(t, &Task::lines, this, [&](const QList<TextMatch> &m) { all += m; });
        QCOMPARE(endOf(t).first, Task::End::Good);
        QCOMPARE(all.size(), 2);
        for (const TextMatch &m : all) {
            QCOMPARE(m.at.size(), 2);
            for (const auto &[a, n] : m.at)
                QCOMPARE(m.text.mid(a, n), QString("needle"));
        }
    }

    // Three names with different bytes. KDE gives all of them the same URL, and
    // the last one really has it.
    void badNamesAreRefused()
    {
        const QString d = fresh();
        const QByteArray raw = QFile::encodeName(d) + "/a", ff = raw + "\xff.txt", fe = raw + "\xfe.txt", real = raw + "\xef\xbf\xbd.txt";
        write(ff, "ff");
        write(fe, "fe");
        write(real, "real");
        const QList<FileInfo> all = list(d, false);
        QCOMPARE(all.size(), 3); // each one shows
        QCOMPARE(QSet<QUrl>({all[0].url, all[1].url, all[2].url}).size(), 1);
        const auto same = [&] { return read(ff) == "ff" && read(fe) == "fe" && read(real) == "real"; };
        QWidget owner;
        owner.show();
        const FileInfo bad = all[0];
        QVERIFY(!m_files->problemOf(bad.url).isEmpty());
        auto refused = [&](Task *t, bool box) {
            const auto [end, error] = endOf(t);
            QCOMPARE(end, Task::End::Failed);
            QVERIFY2(error.contains("not valid text"), qPrintable(error));
            QMessageBox *b = message();
            QCOMPARE(b != nullptr, box);
            if (b) {
                QCOMPARE(b->textFormat(), Qt::PlainText);
                delete b;
            }
            QVERIFY(same());
        };
        refused(m_files->remove({bad}, true, &owner), true);
        refused(m_files->remove({bad}, false, &owner), true);
        refused(m_files->rename(bad, "b.txt", &owner), true);
        refused(m_files->askRename({bad, bad}, &owner), true);
        refused(m_files->open(bad, &owner), false);
        refused(m_files->look(bad.url, &owner), false);
        QApplication::clipboard()->clear();
        m_files->putInClipboard({bad}, true);
        QVERIFY(message());
        delete message();
        QVERIFY(!m_files->clipboardHasFiles());
        m_files->showProperties({bad}, &owner);
        QVERIFY(message());
        delete message();
        QVERIFY(m_files->openWithEntries({bad}, &owner, &owner).isEmpty());
        QVERIFY(m_files->otherEntries({bad}, &owner, &owner).isEmpty());
        QVERIFY(same());
    }
    void badFoldersAreRefused()
    {
        const QString d = fresh();
        const QByteArray raw = QFile::encodeName(d) + "/f", bad = raw + "\xff", real = raw + "\xef\xbf\xbd";
        QCOMPARE(mkdir(bad.constData(), 0700), 0);
        QCOMPARE(mkdir(real.constData(), 0700), 0);
        write(real + "/x.txt", "x");
        QWidget owner;
        const QUrl url = u(d + "/f" + QChar(0xfffd));
        for (Task *t : {m_files->list(url, true, &owner), m_files->makeFolder(url, "new", &owner), m_files->openTerminal(url, &owner), m_files->makeLinks({url}, u(d), &owner)})
            connect(t, &Task::done, this, [&](Task::End e) { QCOMPARE(e, Task::End::Failed); });
        FileInfo inside;
        inside.url = childOf(url, "x.txt"); // the folder decides for all that is in it
        QCOMPARE(endOf(m_files->remove({inside}, true, &owner)).first, Task::End::Failed);
        delete message();
        QCOMPARE(endOf(m_files->paste(url, &owner)).first, Task::End::Failed);
        delete message();
        QSignalSpy failed(m_files->watch(url, &owner), &Watch::failed);
        QVERIFY(failed.wait());
        QCOMPARE(QDir(QFile::decodeName(real)).entryList(QDir::AllEntries | QDir::NoDotAndDotDot), QStringList("x.txt"));
    }
    // The sign itself is a good name, if no other file looks the same.
    void theRealSignIsAGoodName()
    {
        const QString d = fresh(), name = QStringLiteral("a") + QChar(0xfffd) + ".txt";
        write(d + "/" + name, "real");
        QWidget owner;
        FileInfo f = list(d, false).value(0);
        QCOMPARE(f.name, name);
        QCOMPARE(m_files->problemOf(f.url), QString());
        QCOMPARE(endOf(m_files->rename(f, "b.txt", &owner)).first, Task::End::Good);
        QCOMPARE(read(QFile::encodeName(d) + "/b.txt"), QByteArray("real"));
        QVERIFY(!m_files->problemOf(QUrl(QString("smb://nas/share/a") + QChar(0xfffd))).isEmpty()); // we cannot look there
        QCOMPARE(m_files->problemOf(QUrl("smb://nas/share/a")), QString());
    }

    void linkFileIsAPipe()
    {
        const QString d = fresh();
        for (const char *n : {"/x.desktop", "/x.txt"})
            QCOMPARE(mkfifo(qPrintable(d + n), 0600), 0);
        QVERIFY(placeInLink(u(d + "/x.desktop")).isEmpty());
        QList<FileInfo> all = list(d, false);
        QCOMPARE(all.size(), 2);
        QWidget owner;
        for (FileInfo &f : all) {
            if (!m_files->describe(f)) { // the type and the icon do not open it
                QSignalSpy read(m_files->readDetails({f}, &owner), &Task::found);
                QVERIFY(read.wait());
                f = read[0][0].value<QList<FileInfo>>().first();
            }
            for (const bool own : {true, false}) {
                FileInfo x = f;
                if (!own)
                    x.own = {};
                const auto [end, error] = endOf(m_files->open(x, &owner));
                QCOMPARE(end, Task::End::Failed);
                QVERIFY2(error.contains("not a normal file"), qPrintable(error));
            }
        }
    }

    void namesHaveMarks()
    {
        const QString d = fresh(), name = QStringLiteral("photo") + QChar(0x202e) + "gpj.sh";
        write(d + "/" + name, "x");
        FileInfo f = list(d, false).value(0);
        QCOMPARE(f.name, name);
        QCOMPARE(f.label, QString("photo[U+202E]gpj.sh"));
        QCOMPARE(m_files->shownPath(f.url), d + "/photo[U+202E]gpj.sh");
        QCOMPARE(m_files->toText(f.url), d + "/" + name); // the real one, for a copy
        QCOMPARE(m_files->crumbs(f.url).last().name, f.label);
        QWidget owner;
        QCOMPARE(endOf(m_files->rename(f, name + "2", &owner)).first, Task::End::Good);
        QVERIFY(QFileInfo::exists(d + "/" + name + "2"));
    }

    void searchStaysOutOfShares()
    {
        const QString d = fresh(), share = d + "/my [nas] 1", disk = d + "/disk";
        for (const QString &x : {share, share + "/deep", disk, d + "/.mounts"})
            QVERIFY(QDir().mkpath(x));
        for (const QString &x : {share + "/needle a", share + "/deep/needle b", disk + "/needle c", d + "/needle d"})
            write(x, "needle\n");
        const QString list = m_home.path() + "/mounts", was = Guard::mountList;
        write(list, "/dev/sda1 / ext4 rw 0 0\nnas:/x " + QString(share).replace(' ', "\\040").toUtf8() + " nfs4 rw 0 0\n/dev/sdb1 " + disk.toUtf8() + " fuseblk rw 0 0\n");
        Guard::mountList = list;
        const auto above = search(d, "needle"), inside = search(share, "needle");
        Guard::mountList = was;
        QCOMPARE(above.first, QStringList({"needle c", "needle d"}));
        QCOMPARE(above.second, above.first);
        QCOMPARE(inside.first, QStringList({"needle a", "needle b"})); // it starts there
        QCOMPARE(inside.second, inside.first);
    }
    void searchObeysTheHiddenList()
    {
        const QString d = fresh();
        QVERIFY(QDir().mkpath(d + "/secret/deep") && QDir().mkpath(d + "/open"));
        write(d + "/.hidden", "needle 1\nsecret\n");
        write(d + "/open/.hidden", "needle 4\n");
        for (const char *n : {"/needle 1", "/needle 2", "/secret/deep/needle 3", "/open/needle 4", "/open/needle 5"})
            write(d + n, "needle\n");
        const QStringList some{"needle 2", "needle 5"}, all{"needle 1", "needle 2", "needle 3", "needle 4", "needle 5"};
        auto got = search(d, "needle");
        QCOMPARE(got.first, some);
        QCOMPARE(got.second, some);
        got = search(d, "needle", true);
        QCOMPARE(got.first, all);
        got.second.removeAll(".hidden"); // the lists have the word too
        QCOMPARE(got.second, all);
        // The same answer as the folder view, and the mark on the file too.
        QWidget owner;
        QStringList hidden;
        Watch *w = m_files->watch(u(d), &owner);
        connect(w, &Watch::added, this, [&](const QList<FileInfo> &f) { for (const FileInfo &x : f) if (x.hidden) hidden << x.name; });
        QSignalSpy done(w, &Watch::done);
        QVERIFY(done.wait());
        hidden.sort();
        QStringList mine;
        for (const FileInfo &f : list(d, true))
            if (f.hidden)
                mine << f.name;
        mine.sort();
        QCOMPARE(mine, hidden);
        QCOMPARE(mine, QStringList({".hidden", "needle 1", "secret"}));
    }
};
int main(int argc, char **argv)
{
    // Qt stops the program when one test needs longer, also when it waits in the kernel.
    qputenv("QTEST_FUNCTION_TIMEOUT", "25000");
    QApplication app(argc, argv);
    TestHostile t;
    return QTest::qExec(&t, argc, argv);
}
#include "test-hostile.moc"
