// winlike-explorer [--light | --dark] [FOLDER]
#include "location.h"
#include "mainwindow.h"
#include <QApplication>
#include <QDir>

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    // A fixed style. The Plasma style adds its own outlines, and it changes.
    app.setStyle(QStringLiteral("Fusion"));
    app.setOrganizationName(QStringLiteral("winlike"));
    app.setApplicationName(QStringLiteral("explorer"));
    app.setApplicationDisplayName(QStringLiteral("File Explorer"));
    QFont f(QStringList{QStringLiteral("Segoe UI"), QStringLiteral("Selawik"), QStringLiteral("Open Sans")});
    f.setPixelSize(12);
    app.setFont(f);

    QUrl start = Location::thisPc();
    MainWindow::Theme theme = MainWindow::Theme::System;
    for (const QString &a : app.arguments().mid(1)) {
        if (a == QLatin1String("--light"))
            theme = MainWindow::Theme::Light;
        else if (a == QLatin1String("--dark"))
            theme = MainWindow::Theme::Dark;
        else
            start = Location::fromText(a, QUrl::fromLocalFile(QDir::currentPath()));
    }
    auto *w = new MainWindow(theme);
    w->setAttribute(Qt::WA_DeleteOnClose);
    w->addView(start.isValid() ? start : Location::thisPc());
    w->show();
    return app.exec();
}
