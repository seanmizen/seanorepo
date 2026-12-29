// addressbar-demo: the address row above a simple file list, to test the bar
// by hand. The list is temporary. Ctrl+T changes between light and dark.
#include "addressbar.h"
#include "addressrow.h"
#include <KIO/StatJob>
#include <KDirLister>
#include <KDirModel>
#include <KFileItem>
#include <QApplication>
#include <QDir>
#include <QHeaderView>
#include <QMessageBox>
#include <QShortcut>
#include <QTreeView>
#include <QVBoxLayout>

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    // A fixed style. The Plasma style adds its own outlines, and it changes.
    app.setStyle(QStringLiteral("Fusion"));
    app.setApplicationName(QStringLiteral("winlike-explorer"));
    QFont f(QStringList{QStringLiteral("Segoe UI"), QStringLiteral("Selawik"), QStringLiteral("Open Sans")});
    f.setPixelSize(12);
    app.setFont(f);

    QWidget w;
    auto *row = new AddressRow;
    auto *view = new QTreeView;
    auto *model = new KDirModel(&w);
    view->setModel(model);
    view->setRootIsDecorated(false);
    view->setFrameShape(QFrame::NoFrame);
    view->header()->resizeSection(0, 260);
    auto *box = new QVBoxLayout(&w);
    box->setContentsMargins(0, 0, 0, 0);
    box->setSpacing(0);
    box->addWidget(row);
    box->addWidget(view);
    w.resize(1084, 485);

    auto open = [&](const QUrl &url) {
        if (Location::isVirtual(url)) { // the This PC page comes later
            row->setUrl(url);
            w.setWindowTitle(row->bar()->crumbs().last().name);
            return;
        }
        auto *job = KIO::stat(url, KIO::StatJob::SourceSide, KIO::StatBasic, KIO::HideProgressInfo);
        job->setUiDelegate(nullptr);
        QObject::connect(job, &KJob::result, &w, [&, job, url] {
            if (job->error() || !job->statResult().isDir()) {
                QMessageBox::warning(&w, QStringLiteral("File Explorer"),
                                     QStringLiteral("Cannot open '%1'. Check the spelling and try again.").arg(Location::toText(url)));
                return;
            }
            model->dirLister()->openUrl(url);
            row->setUrl(url);
            w.setWindowTitle(row->bar()->crumbs().last().name);
        });
    };
    QObject::connect(row, &AddressRow::navigate, &w, open);
    QObject::connect(row->bar(), &AddressBar::refresh, &w, [&] { model->dirLister()->openUrl(row->bar()->url(), KDirLister::Reload); });
    QObject::connect(view, &QTreeView::doubleClicked, &w, [&](const QModelIndex &i) {
        const KFileItem item = model->itemForIndex(i);
        if (item.isDir())
            open(item.url());
    });
    bool dark = !app.arguments().contains(QStringLiteral("--light"));
    auto theme = [&] {
        row->setPalette10(dark ? Palette::dark() : Palette::light());
        view->setStyleSheet(dark ? QStringLiteral("QTreeView,QHeaderView::section{background:#202020;color:#fff;border:0}")
                                 : QStringLiteral("QTreeView,QHeaderView::section{background:#fff;color:#000;border:0}"));
    };
    theme();
    QObject::connect(new QShortcut(Qt::CTRL | Qt::Key_T, &w), &QShortcut::activated, &w, [&] { dark = !dark; theme(); });

    QString start = QDir::homePath();
    for (const QString &a : app.arguments().mid(1))
        if (!a.startsWith(QLatin1String("--")))
            start = a;
    open(Location::fromText(start, QUrl::fromLocalFile(QDir::currentPath())));
    w.show();
    view->setFocus();
    return app.exec();
}
