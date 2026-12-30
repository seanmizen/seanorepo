// icons-of THEME SIZE,SIZE NAME...             the file that KDE takes, for each name and size
// icons-of --sheet FILE THEME,THEME NAME...    a picture of these names, on dark and on light
// KDE chooses the icons here, as in all its programs. This program reads no theme itself.
#include <KIconLoader>
#include <KIconTheme>
#include <QGuiApplication>
#include <QIcon>
#include <QPainter>
#include <QPalette>
#include <QTextStream>

static void select(const QString &theme)
{
    KIconTheme::forceThemeForTests(theme);
    KIconLoader::global()->reconfigure(QString());
}

static bool sheet(const QString &file, const QStringList &themes, const QStringList &names)
{
    const int sizes[] = {16, 32, 48};
    const int half = 16 + 32 + 48 + 4 * 6, row = 54, head = 20, label = 230;
    QImage image(label + int(themes.size()) * (2 * half + 10), head + row * int(names.size()), QImage::Format_ARGB32_Premultiplied);
    image.fill(0xff808080);
    QPainter p(&image);
    for (int n = 0; n < names.size(); ++n)
        p.drawText(QRect(4, head + n * row, label, row), Qt::AlignVCenter, names[n]);
    int x = label;
    for (const QString &theme : themes) {
        select(theme);
        p.drawText(x, 14, theme);
        for (const bool dark : {true, false}) {
            const QColor back(dark ? 0x202020 : 0xffffff), ink(dark ? 0xffffff : 0x232629);
            p.fillRect(x, head, half, image.height(), back);
            QPalette colours(back);
            colours.setColor(QPalette::WindowText, ink);
            colours.setColor(QPalette::Text, ink);
            QGuiApplication::setPalette(colours);
            KIconLoader::global()->setCustomPalette(colours);
            for (int n = 0; n < names.size(); ++n) {
                const QIcon icon = KDE::icon(names[n]); // what Plasma gives for QIcon::fromTheme
                int at = x + 6;
                for (const int size : sizes) {
                    icon.paint(&p, QRect(at, head + n * row + (row - size) / 2, size, size));
                    at += size + 6;
                }
            }
            x += half;
        }
        x += 10;
    }
    p.end();
    return image.save(file);
}

int main(int argc, char **argv)
{
    QGuiApplication app(argc, argv);
    const QStringList args = app.arguments().mid(1);
    if (args.size() > 3 && args[0] == QLatin1String("--sheet"))
        return sheet(args[1], args[2].split(u','), args.mid(3)) ? 0 : 1;
    if (args.size() < 3)
        return 2;
    select(args[0]);
    QTextStream out(stdout);
    for (const QString &name : args.mid(2)) {
        for (const QString &size : args[1].split(u','))
            out << name << '\t' << size << '\t' << KIconLoader::global()->iconPath(name, -size.toInt(), true) << '\n';
    }
}
