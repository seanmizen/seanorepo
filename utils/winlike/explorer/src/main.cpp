// winlike-explorer [--light | --dark] [FOLDER]
#include "kdefiles.h"
#include "mainwindow.h"
#include <QApplication>
#include <QDir>
#include <QIcon>

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    app.setOrganizationName(QStringLiteral("winlike"));
    app.setApplicationName(QStringLiteral("explorer"));
    app.setApplicationDisplayName(QStringLiteral("File Explorer"));
    // The taskbar finds the icon and the pinned entry with this name.
    app.setDesktopFileName(QStringLiteral("winlike-explorer"));
    app.setWindowIcon(QIcon::fromTheme(QStringLiteral("winlike-explorer")));
    QFont f(QStringList{QStringLiteral("Segoe UI"), QStringLiteral("Selawik"), QStringLiteral("Open Sans")});
    f.setPixelSize(12);
    app.setFont(f);

    KdeFiles files; // the only line that chooses the system
    QUrl start = Location::thisPc();
    MainWindow::Theme theme = MainWindow::Theme::System;
    for (const QString &a : app.arguments().mid(1)) {
        if (a == QLatin1String("--light"))
            theme = MainWindow::Theme::Light;
        else if (a == QLatin1String("--dark"))
            theme = MainWindow::Theme::Dark;
        else
            start = files.fromText(a, QUrl::fromLocalFile(QDir::currentPath()));
    }
    auto *w = new MainWindow(&files, theme);
    w->setAttribute(Qt::WA_DeleteOnClose);
    w->addView(start.isValid() ? start : Location::thisPc());
    w->show();
    return app.exec();
}
