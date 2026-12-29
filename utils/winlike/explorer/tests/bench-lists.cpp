// How fast large lists are. ctest does not run it, because times depend on the
// machine. Usage: bench-lists FOLDER_WITH_MANY_FILES FOLDER_TO_SEARCH TEXT
#include "filelist.h"
#include "filetable.h"
#include "folderview.h"
#include "kdefiles.h"
#include "mainwindow.h"
#include "results.h"
#include "search.h"
#include <QApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QScrollBar>
#include <QTimer>
#include <cstdio>
#include <sys/resource.h>

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    const QStringList args = app.arguments();
    if (args.size() < 4)
        return 2;
    KdeFiles files;
    MainWindow w(&files, MainWindow::Theme::Dark);
    w.resize(1086, 633);
    w.addView(Location::thisPc());
    w.show();
    FolderView *v = w.view();
    app.processEvents();

    // Processor time, of this program and of the programs that it started.
    auto used = [](int who) {
        rusage u;
        getrusage(who, &u);
        return (u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000 + (u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1000;
    };
    // A step is complete when done() is true. The longest time between two turns
    // of the event loop is how long the window did not answer.
    auto run = [&](const char *what, const std::function<void()> &start, const std::function<bool()> &first, const std::function<bool()> &done) {
        QElapsedTimer all, turn;
        qint64 longest = 0, shown = -1;
        const long own = used(RUSAGE_SELF), other = used(RUSAGE_CHILDREN);
        all.start();
        turn.start();
        start();
        while (all.elapsed() < 60000) {
            app.processEvents(QEventLoop::AllEvents, 1);
            longest = qMax(longest, turn.restart());
            if (shown < 0 && first())
                shown = all.elapsed();
            if (done())
                break;
        }
        std::printf("%-34s first %6lld ms   complete %6lld ms   longest stop %6lld ms   processor %6ld ms, others %6ld ms\n", what, shown, all.elapsed(), longest, used(RUSAGE_SELF) - own, used(RUSAGE_CHILDREN) - other);
        std::fflush(stdout);
    };
    auto now = [] { return true; };
    const QUrl big = QUrl::fromLocalFile(args[1]);
    const int count = int(QDir(args[1]).entryList(QDir::AllEntries | QDir::NoDotAndDotDot).size());
    FileList *list = nullptr; // the one of the folder, not the one of the search
    for (FileList *l : v->findChildren<FileList *>())
        if (!qobject_cast<FileTable *>(l->model())->isSearch())
            list = l;
    run("open the folder", [&] { v->open(big); }, [&] { return v->url() == big && v->count() > 0; }, [&] { return v->url() == big && v->count() == count; });
    run("sort by date", [&] { list->sortByColumn(FileTable::Modified, Qt::AscendingOrder); list->grab(); }, now, now);
    run("sort by type", [&] { list->sortByColumn(FileTable::Type, Qt::AscendingOrder); list->grab(); }, now, now);
    run("sort by name", [&] { list->sortByColumn(FileTable::Name, Qt::AscendingOrder); list->grab(); }, now, now);
    run("sort by size", [&] { list->sortByColumn(FileTable::Size, Qt::AscendingOrder); list->grab(); }, now, now);
    run("sort by owner", [&] { list->sortByColumn(FileTable::Owner, Qt::AscendingOrder); list->grab(); }, now, now);
    run("sort by name again", [&] { list->sortByColumn(FileTable::Name, Qt::AscendingOrder); list->grab(); }, now, now);
    run("100 pages of scrolling", [&] { for (int i = 1; i <= 100; ++i) { list->verticalScrollBar()->setValue(list->verticalScrollBar()->maximum() / 100 * i); list->viewport()->grab(); } }, now, now);
    for (const NamedLook &n : NamedLooks) {
        run(qPrintable(QString("change to ") + n.title), [&] { list->setLook(n.look); list->grab(); }, now, now);
        run("100 pages of it", [&] {
            for (QScrollBar *bar : {list->verticalScrollBar(), list->horizontalScrollBar()})
                for (int i = 1; i <= 100 && bar->maximum() > 0; ++i) {
                    bar->setValue(bar->maximum() / 100 * i);
                    list->viewport()->grab();
                }
        }, now, now);
        run("another width", [&] { w.resize(1000, 600); list->grab(); w.resize(1086, 633); list->grab(); }, now, now);
        run("select all", [&] { v->selectAll(); list->grab(); }, now, now);
        v->selectNone();
    }
    v->open(QUrl::fromLocalFile(args[2]));
    while (v->url() != QUrl::fromLocalFile(args[2]))
        app.processEvents();
    for (const Look &look : {Looks::LargeIcons, Looks::List}) {
        list->setLook(look);
        run(qPrintable("open the folder in " + look.toText()), [&] { v->open(big); }, [&] { return v->url() == big && v->count() > 0; }, [&] { return v->url() == big && v->count() == count; });
        run("sort it by type", [&] { list->sortByColumn(FileTable::Type, Qt::AscendingOrder); list->grab(); }, now, now);
        list->sortByColumn(FileTable::Name, Qt::AscendingOrder);
        v->open(QUrl::fromLocalFile(args[2]));
        while (v->url() != QUrl::fromLocalFile(args[2]))
            app.processEvents();
    }
    v->open(big);
    while (v->url() != big || v->count() != count)
        app.processEvents();
    list->sortByColumn(FileTable::Name, Qt::AscendingOrder);
    list->setLook(Looks::Details);
    run("select all", [&] { v->selectAll(); list->grab(); }, now, now);
    v->selectNone();

    v->open(QUrl::fromLocalFile(args[2]));
    while (v->url() != QUrl::fromLocalFile(args[2]))
        app.processEvents();
    TextPane *text = v->textPane();
    run("search", [&] { v->setSearch(args[3]); }, [&] { return text->results()->matches() > 0; }, [&] { return v->isSearch() && !v->isSearching(); });
    std::printf("%d lines in %d files, %d names\n", text->results()->matches(), text->results()->files(), v->count());
    auto *bar = text->list()->verticalScrollBar();
    run("100 pages of text results", [&] { for (int i = 1; i <= 100; ++i) { bar->setValue(bar->maximum() / 100 * i); text->list()->viewport()->grab(); } }, now, now);
    run("100 moves of the mouse", [&] { for (int i = 0; i < 100; ++i) text->list()->viewport()->grab(); }, now, now);
    v->open(QUrl::fromLocalFile(QStringLiteral("/")));
    while (v->url() != QUrl::fromLocalFile(QStringLiteral("/")))
        app.processEvents();
    run("search of the whole disk", [&] { v->setSearch(QStringLiteral("license")); }, [&] { return text->results()->matches() > 0; }, [&] { return v->isSearch() && !v->isSearching(); });
    std::printf("%d lines in %d files, %d names\n", text->results()->matches(), text->results()->files(), v->count());
    std::printf("rows of the list: %d\n", list->model()->rowCount());
    return 0;
}
