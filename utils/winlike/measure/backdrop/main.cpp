// Shows one colour on the full screen, behind the window that we compare.
// backdrop white|black
#include <QGuiApplication>
#include <QPainter>
#include <QRasterWindow>

class Backdrop : public QRasterWindow
{
public:
    explicit Backdrop(const QColor &c) : m_color(c) {}
    void paintEvent(QPaintEvent *) override { QPainter(this).fillRect(QRect(QPoint(), size()), m_color); }

private:
    QColor m_color;
};
int main(int argc, char **argv)
{
    QGuiApplication app(argc, argv);
    app.setDesktopFileName(QStringLiteral("winlike-backdrop"));
    Backdrop w(argc > 1 ? QColor::fromString(QLatin1StringView(argv[1])) : QColor(Qt::white));
    // Not full screen: KWin puts an active full screen window above all others.
    w.setFlag(Qt::FramelessWindowHint);
    w.resize(1920, 1080);
    w.show();
    return app.exec();
}
