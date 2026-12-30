// The window without a mouse, and what a screen reader gets from it.
#include "addressbar.h"
#include "addressrow.h"
#include "crumbmenu.h"
#include "filelist.h"
#include "filetable.h"
#include "folderview.h"
#include "mainwindow.h"
#include "memoryfiles.h"
#include "navpane.h"
#include "results.h"
#include "statusbar.h"
#include "titlebar.h"
#include <QAbstractButton>
#include <QAccessible>
#include <QApplication>
#include <QLineEdit>
#include <QMenu>
#include <QSettings>
#include <QTemporaryDir>
#include <QTest>
#include <QTimer>

static const QString Docs = QStringLiteral("C:\\Users\\Ann\\Documents");

class TestKeys : public QObject
{
    Q_OBJECT
    QTemporaryDir m_settings;
    std::unique_ptr<MemoryFiles> m;
    static QUrl u(const QString &p) { return MemoryFiles::u(p); }
    std::unique_ptr<MainWindow> open(const QString &path, int count)
    {
        auto w = std::make_unique<MainWindow>(m.get(), MainWindow::Theme::Dark);
        w->addView(u(path));
        w->show();
        w->activateWindow();
        [&] {
            QTRY_COMPARE(w->view()->count(), count);
            QTRY_VERIFY(w->view()->list()->hasFocus());
        }();
        return w;
    }
    static QAccessibleInterface *access(QObject *o) { return QAccessible::queryAccessibleInterface(o); }
    static QString nameOf(QWidget *w) { return w ? access(w)->text(QAccessible::Name) : QString(); }
    static QString focus(MainWindow *w)
    {
        QWidget *f = w->focusWidget();
        return f == w->view()->list()->header() ? QStringLiteral("header ") + nameOf(f) : nameOf(f);
    }
    static void key(MainWindow *w, Qt::Key k, Qt::KeyboardModifiers with = {}) { QTest::keyClick(w->focusWidget(), k, with); }
    static QStringList walk(MainWindow *w, Qt::Key k, Qt::KeyboardModifiers with, int times)
    {
        QStringList out;
        for (int i = 0; i < times; ++i) {
            key(w, k, with);
            out << focus(w);
        }
        return out;
    }
    // Opens a menu with the keys, and gives its entries. Esc closes it.
    static QStringList menuOf(const std::function<void()> &keys, QPoint *at = nullptr)
    {
        QStringList out;
        QTimer::singleShot(150, qApp, [&] {
            auto *menu = qobject_cast<QMenu *>(QApplication::activePopupWidget());
            if (!menu)
                return;
            for (QAction *a : menu->actions())
                if (!a->isSeparator())
                    out << a->text();
            if (at)
                *at = menu->pos();
            menu->close();
        });
        keys();
        QTest::qWait(200);
        return out;
    }
    static bool framed(QWidget *w) // does the focus change the picture?
    {
        QWidget *top = w->window();
        const QRect r(w->mapTo(top, QPoint()), w->size());
        const QImage on = top->grab(r).toImage();
        if (const QString d = qEnvironmentVariable("WINLIKE_SHOTS"); !d.isEmpty())
            top->grab().save(d + QStringLiteral("/focus-%1.png").arg(nameOf(w).section(u' ', 0, 0)));
        QWidget *other = top->findChild<AddressRow *>()->search();
        other->setFocus();
        const QImage off = top->grab(r).toImage();
        w->setFocus(Qt::TabFocusReason);
        return on != off;
    }

private Q_SLOTS:
    void initTestCase()
    {
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::NativeFormat, QSettings::UserScope, m_settings.path());
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, m_settings.path());
        QAccessible::setActive(true);
    }
    void init()
    {
        QSettings(QStringLiteral("sexplorer"), QStringLiteral("sexplorer")).clear();
        m = std::make_unique<MemoryFiles>();
        for (const char *f : {"\\a.txt", "\\b.txt", "\\Sub 2\\in.txt", "\\Sub 2\\Deep\\x.txt"})
            m->put(Docs + QString::fromLatin1(f), "needle");
    }
    void cleanup() { m.reset(); }

    // Microsoft: the files, the sort buttons, the status bar, the toolbar, the navigation pane.
    void partsOfTheWindow()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        const QStringList order{"header Name", "Details", "Up", "Navigation pane", "Items View"};
        QCOMPARE(walk(w.get(), Qt::Key_F6, {}, 5), order);
        QCOMPARE(walk(w.get(), Qt::Key_F6, Qt::ShiftModifier, 5), QStringList({"Navigation pane", "Up", "Details", "header Name", "Items View"}));
        // Only Details has sort buttons. The status bar starts at the button that is on.
        QVERIFY(w->commands()->run("viewLargeIcons"));
        QCOMPARE(walk(w.get(), Qt::Key_F6, {}, 4), QStringList({"Large Icons", "Up", "Navigation pane", "Items View"}));
        // The background of the toolbar, and the text of the address, are in the toolbar.
        w->addressRow()->setFocus();
        key(w.get(), Qt::Key_F6);
        QCOMPARE(focus(w.get()), QString("Navigation pane"));
        QVERIFY(w->commands()->run("address"));
        QCOMPARE(focus(w.get()), QString("Address"));
        key(w.get(), Qt::Key_F6, Qt::ShiftModifier);
        QCOMPARE(focus(w.get()), QString("Large Icons"));
        QTRY_VERIFY(!w->addressRow()->bar()->isEditing());
    }
    void partsOfASearch()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        w->addressRow()->search()->setFocus();
        QTest::keyClicks(w->addressRow()->search(), "needle");
        QTRY_VERIFY(w->view()->isSearch() && !w->view()->isSearching() && w->view()->textPane()->isVisible());
        QCOMPARE(walk(w.get(), Qt::Key_F6, {}, 4).mid(0, 3), QStringList({"Navigation pane", "Items View", "Text in files"}));
        w->view()->textPane()->list()->setFocus();
        QCOMPARE(walk(w.get(), Qt::Key_Tab, {}, 4), QStringList({"Flat list", "Expand all", "Collapse all", "Details"}));
    }
    void tab()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        // Back, Forward and Recent locations are off, so Tab does not stop there.
        QCOMPARE(walk(w.get(), Qt::Key_Tab, {}, 7), QStringList({"header Name", "Details", "Large Icons", "Up", "Search", "Navigation pane", "Items View"}));
        QCOMPARE(walk(w.get(), Qt::Key_Backtab, Qt::ShiftModifier, 7), QStringList({"Navigation pane", "Search", "Up", "Large Icons", "Details", "header Name", "Items View"}));
    }
    void toolbar()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        for (int i = 0; i < 3; ++i)
            key(w.get(), Qt::Key_F6);
        key(w.get(), Qt::Key_Return);
        QTRY_COMPARE(w->view()->url(), Location::thisPc());
        // Up is off now. The focus is still in the toolbar, at a button that is on.
        QCOMPARE(focus(w.get()), QString("Back"));
        key(w.get(), Qt::Key_Space);
        QTRY_COMPARE(w->view()->url(), u(Docs));
        QCOMPARE(focus(w.get()), QString("Forward"));
        key(w.get(), Qt::Key_Right); // no effect: Tab moves here
        QCOMPARE(focus(w.get()), QString("Forward"));
        QVERIFY(framed(w->focusWidget()));
        QCOMPARE(walk(w.get(), Qt::Key_Tab, {}, 2), QStringList({"Recent locations", "Up"}));
        key(w.get(), Qt::Key_Backtab, Qt::ShiftModifier);
        QCOMPARE(menuOf([&] { key(w.get(), Qt::Key_Return); }), QStringList({"This PC", "Documents"}));
    }
    void sortButtons()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        QHeaderView *h = w->view()->list()->header();
        w->resize(740, 500); // the menu has space on the screen
        key(w.get(), Qt::Key_F6);
        QCOMPARE(access(h)->role(), QAccessible::Button);
        QCOMPARE(access(h)->text(QAccessible::Description), QString("Sorted ascending"));
        key(w.get(), Qt::Key_Left); // the first one
        QCOMPARE(focus(w.get()), QString("header Name"));
        QCOMPARE(walk(w.get(), Qt::Key_Right, {}, 4), QStringList({"header Date modified", "header Type", "header Size", "header Size"}));
        QCOMPARE(access(h)->text(QAccessible::Description), QString());
        key(w.get(), Qt::Key_Return); // the largest first, as for a click
        QCOMPARE(h->sortIndicatorSection(), int(FileTable::Size));
        QCOMPARE(h->sortIndicatorOrder(), Qt::DescendingOrder);
        QCOMPARE(access(h)->text(QAccessible::Description), QString("Sorted descending"));
        key(w.get(), Qt::Key_Return);
        QCOMPARE(h->sortIndicatorOrder(), Qt::AscendingOrder);
        QVERIFY(framed(h));
        // The next time starts at the column of the order.
        key(w.get(), Qt::Key_Left);
        w->view()->list()->setFocus();
        key(w.get(), Qt::Key_F6);
        QCOMPARE(focus(w.get()), QString("header Size"));
        QCOMPARE(walk(w.get(), Qt::Key_Left, {}, 2).last(), QString("header Date modified"));
        QPoint at;
        const QStringList menu = menuOf([&] { key(w.get(), Qt::Key_F10, Qt::ShiftModifier); }, &at);
        QVERIFY2(menu.contains("More...") && menu.contains("Size Column to Fit"), qPrintable(menu.join('|')));
        QVERIFY(at.x() >= h->mapToGlobal(QPoint(h->sectionViewportPosition(FileTable::Modified), 0)).x());
        QCOMPARE(focus(w.get()), QString("header Date modified")); // the menu gives the focus back
    }
    void aWideListScrollsToItsColumn()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        FileList *l = w->view()->list();
        w->resize(500, 400);
        key(w.get(), Qt::Key_F6);
        for (int i = 0; i < 3; ++i)
            key(w.get(), Qt::Key_Right);
        const int x = l->columnViewportPosition(FileTable::Size);
        QVERIFY(x >= 0 && x + l->columnWidth(FileTable::Size) <= l->viewport()->width() + 1);
    }
    void menuFromKeys()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        FileList *l = w->view()->list();
        auto menu = [&](QPoint *at = nullptr) { return menuOf([&] { key(w.get(), Qt::Key_F10, Qt::ShiftModifier); }, at); };
        // Nothing is selected: the menu of the folder, also if a file is in the middle of the list.
        QVERIFY(l->selectionModel()->selectedRows().isEmpty());
        QCOMPARE(menu().value(0), QString("View"));
        w->view()->selectName("b.txt");
        QPoint at;
        const QStringList file = menu(&at);
        QVERIFY2(file.contains("Open") && file.contains("Rename"), qPrintable(file.join('|')));
        const QRect row = l->rowRect(l->currentIndex());
        QVERIFY(QRect(l->viewport()->mapToGlobal(row.topLeft()), row.size()).contains(at));
        // The current file is not selected, but another one is.
        key(w.get(), Qt::Key_Up, Qt::ControlModifier);
        QVERIFY(menu().contains("Rename"));
        QCOMPARE(w->view()->selectedItems().first().name, QString("b.txt"));
        w->navPane()->setFocus();
        QVERIFY(menu().contains("Open in new window"));
    }
    void focusInTheFiles()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        FileList *l = w->view()->list();
        w->navPane()->setFocus();
        l->selectNothing();
        key(w.get(), Qt::Key_F6);
        QCOMPARE(l->currentIndex().row(), 0); // the first file has the frame, and is not selected
        QVERIFY(w->view()->selectedItems().isEmpty());
        QVERIFY(framed(l));
        // Ctrl and the arrows move, and Space selects.
        key(w.get(), Qt::Key_Space, Qt::ControlModifier);
        key(w.get(), Qt::Key_Down, Qt::ControlModifier);
        key(w.get(), Qt::Key_Down, Qt::ControlModifier);
        QCOMPARE(w->view()->selectedItems().size(), 1);
        key(w.get(), Qt::Key_Space, Qt::ControlModifier);
        QCOMPARE(w->view()->selectedItems().size(), 2);
        key(w.get(), Qt::Key_Home);
        QCOMPARE(w->view()->selectedItems().size(), 1);
        key(w.get(), Qt::Key_End, Qt::ShiftModifier);
        QCOMPARE(w->view()->selectedItems().size(), w->view()->count());
    }
    void otherShortcuts()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        FileList *l = w->view()->list();
        w->view()->selectName("a.txt");
        key(w.get(), Qt::Key_Insert, Qt::ControlModifier);
        QVERIFY(m->clipboardHasFiles());
        w->view()->open(u(Docs + "\\Sub 2"));
        QTRY_COMPARE(w->view()->count(), 2);
        key(w.get(), Qt::Key_Insert, Qt::ShiftModifier);
        QTRY_VERIFY(m->has(Docs + "\\Sub 2\\a.txt"));
        l->setColumnWidth(FileTable::Name, 40);
        key(w.get(), Qt::Key_Plus, Qt::ControlModifier | Qt::KeypadModifier);
        QVERIFY(l->columnWidth(FileTable::Name) > 40);
        const QSize size = w->size();
        key(w.get(), Qt::Key_F11);
        QTRY_VERIFY(w->isFullScreen());
        key(w.get(), Qt::Key_F11);
        QTRY_VERIFY(!w->isFullScreen());
        QTRY_COMPARE(w->size(), size);
    }
    void titleBar()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        // "Properties" is on for the folder itself.
        key(w.get(), Qt::Key_F10);
        QCOMPARE(focus(w.get()), QString("Properties"));
        QVERIFY(framed(w->focusWidget()));
        QCOMPARE(walk(w.get(), Qt::Key_Right, {}, 3), QStringList({"New folder", "Customise Quick Access Toolbar", "Properties"}));
        key(w.get(), Qt::Key_Left);
        QVERIFY(menuOf([&] { key(w.get(), Qt::Key_Return); }).contains("More commands..."));
        key(w.get(), Qt::Key_Escape);
        QVERIFY(w->view()->list()->hasFocus());
        w->titleBar()->setButtons({"undo", "properties"});
        key(w.get(), Qt::Key_F10); // Undo is off
        QCOMPARE(focus(w.get()), QString("Properties"));
        QStringList names;
        QAccessibleInterface *bar = access(w->titleBar());
        QCOMPARE(bar->role(), QAccessible::TitleBar);
        for (int i = 0; i < bar->childCount(); ++i)
            if (!bar->child(i)->state().invisible)
                names << bar->child(i)->text(QAccessible::Name);
        names.sort();
        QCOMPARE(names, QStringList({"Close", "Customise Quick Access Toolbar", "Maximise", "Minimise", "Properties", "Undo"}));
    }
    void addressForAScreenReader()
    {
        auto w = open(Docs + "\\Sub 2", 2);
        AddressBar *bar = w->addressRow()->bar();
        QCOMPARE(nameOf(bar), "Address: " + Docs + "\\Sub 2");
        QCOMPARE(access(w->addressRow())->role(), QAccessible::ToolBar);
        auto parts = [&] {
            QHash<QString, QAccessibleInterface *> out;
            for (int i = 0; i < access(bar)->childCount(); ++i)
                if (QAccessibleInterface *c = access(bar)->child(i); c && c->role() == QAccessible::Button && !c->state().invisible)
                    out.insert(c->text(QAccessible::Name), c);
            return out;
        };
        QVERIFY(parts().contains("Sub 2") && parts().contains("Folders in Documents") && parts().contains("Refresh"));
        QCOMPARE(parts().value("Sub 2")->rect(), QRect(bar->mapToGlobal(bar->nameRect(bar->crumbs().size() - 1).topLeft()), bar->nameRect(bar->crumbs().size() - 1).size()));
        parts().value("Documents")->actionInterface()->doAction(QAccessibleActionInterface::pressAction());
        QTRY_COMPARE(w->view()->url(), u(Docs));
        QVERIFY(!parts().contains("Sub 2"));
        parts().value("Folders in This PC")->actionInterface()->doAction(QAccessibleActionInterface::pressAction());
        QTRY_VERIFY(bar->menu()->isVisible());
        QTest::keyClick(bar->menu(), Qt::Key_Escape);
        bar->edit();
        bar->lineEdit()->setText("x");
        Q_EMIT bar->lineEdit()->textEdited("x");
        QVERIFY(parts().contains("Go") && !parts().contains("Documents"));
    }
    void navigationPaneForAScreenReader()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        NavPane *n = w->navPane();
        n->setPinned({u(Docs)});
        QAccessibleInterface *tree = access(n);
        QCOMPARE(tree->role(), QAccessible::Tree);
        QCOMPARE(tree->childCount(), n->shownNames().size());
        const int row = n->currentRow();
        QAccessibleInterface *pin = tree->child(row);
        QCOMPARE(pin->text(QAccessible::Name), QString("Documents"));
        QCOMPARE(pin->role(), QAccessible::TreeItem);
        QCOMPARE(pin->attributesInterface()->attributeValue(QAccessible::Attribute::Level).toInt(), 2);
        QVERIFY(pin->state().selected && !pin->state().focused && pin->state().collapsed);
        QCOMPARE(tree->indexOfChild(pin), row);
        QCOMPARE(tree->childAt(pin->rect().center().x(), pin->rect().center().y()), pin);
        QVERIFY(!tree->focusChild());
        n->setFocus();
        QCOMPARE(tree->focusChild(), pin);
        pin->actionInterface()->doAction(QAccessibleActionInterface::toggleAction());
        QTRY_VERIFY(n->shownNames().contains("Sub 2"));
        QVERIFY(pin->state().expanded);
        QAccessibleInterface *sub = tree->child(row + 1);
        QVERIFY(sub->isValid());
        n->setPinned({}); // the same rows, one place higher
        QCOMPARE(sub->text(QAccessible::Name), QString("Sub 2"));
        QCOMPARE(tree->indexOfChild(sub), row);
        n->toggleRow(row - 1);
        QVERIFY(!sub->isValid() && sub->state().invalid && sub->text(QAccessible::Name).isEmpty());
        for (int i = 0; i < tree->childCount(); ++i)
            QCOMPARE(tree->child(i)->text(QAccessible::Name), n->shownNames().at(i));
        tree->child(0)->actionInterface()->doAction(QAccessibleActionInterface::pressAction());
        QTRY_COMPARE(w->view()->url(), Location::quickAccess());
    }
    void statusForAScreenReader()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        w->view()->selectName("a.txt");
        QCOMPARE(access(w->statusBar())->role(), QAccessible::StatusBar);
        QCOMPARE(nameOf(w->statusBar()), w->statusText().replace(" | ", ", "));
        QVERIFY(nameOf(w->statusBar()).contains("1 item selected"));
    }
    // Each control has a name. A new one without it stops here.
    void allControlsHaveNames()
    {
        auto w = open(Docs, m->children(u(Docs)).size());
        for (QWidget *x : w->findChildren<QWidget *>())
            if (x->isVisible() && (x->focusPolicy() != Qt::NoFocus || qobject_cast<QAbstractButton *>(x)))
                QVERIFY2(!nameOf(x).isEmpty(), x->metaObject()->className());
    }
    void openFolderHasNoRow()
    {
        auto w = open(Docs + "\\Sub 2", 2);
        NavPane *n = w->navPane();
        n->setPinned({});
        QCOMPARE(n->currentRow(), -1);
        n->setFocus();
        QVERIFY(framed(n));
        QCOMPARE(access(n)->focusChild()->text(QAccessible::Name), n->shownNames().first());
        // Ctrl+Shift+E opens the rows above it, one after the other.
        w->view()->setFocus();
        m->delay = 5;
        key(w.get(), Qt::Key_E, Qt::ControlModifier | Qt::ShiftModifier);
        QTRY_VERIFY(n->currentRow() >= 0);
        QCOMPARE(n->shownNames().at(n->currentRow()), QString("Sub 2"));
        QVERIFY(w->view()->list()->hasFocus());
        QCOMPARE(w->view()->url(), u(Docs + "\\Sub 2"));
        n->setFocus();
        key(w.get(), Qt::Key_Plus, Qt::KeypadModifier);
        QTRY_VERIFY(n->shownNames().contains("Deep"));
        key(w.get(), Qt::Key_Minus, Qt::KeypadModifier);
        QVERIFY(!n->shownNames().contains("Deep"));
        key(w.get(), Qt::Key_Return);
        QVERIFY(n->hasFocus());
        // The user goes away before the folders are here.
        w->view()->open(u(Docs + "\\Sub 2\\Deep"));
        QTRY_COMPARE(w->view()->count(), 1);
        n->expandToCurrent();
        w->view()->open(u(Docs));
        QTRY_COMPARE(w->view()->url(), u(Docs));
        QTest::qWait(60);
        QCOMPARE(n->shownNames().at(n->currentRow()), QString("Documents"));
    }
};
QTEST_MAIN(TestKeys)
#include "test-keys.moc"
