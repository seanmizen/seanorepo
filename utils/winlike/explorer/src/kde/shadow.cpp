#include "kdefiles.h"
#include <KWindowShadow>
#include <QEvent>
#include <QImage>
#include <QMargins>
#include <QPointer>
#include <QWidget>
#include <cmath>

namespace {
// The shadow of Windows 10 is black. Two soft shadows, one near and one wide,
// give it to 2 of 255 (docs/spec.md, "Window shadow"). decoration/make-theme.py
// has the same numbers for the title bars of other programs.
struct Blur { double alpha, sigma, dx, dy, grow; };
constexpr Blur Active[]{{0.147, 2.185, 0.25, 0.32, -0.15}, {0.242, 7.935, 2.0, 3.1, 2.66}};
constexpr Blur Inactive[]{{0.168, 2.678, 1.95, 2.93, -0.31}, {0.169, 5.879, 0, -0.13, 1.37}};
constexpr int Out = 24; // the shadow ends in this distance from the window
constexpr int In = 32;  // along an edge, the effect of a corner ends here

// How much of a soft edge pair from `from` to `to` is at `at`.
double cover(double at, double from, double to, double sigma)
{
    const double s = sigma * std::sqrt(2.0);
    return (std::erf((at - from) / s) - std::erf((at - to) / s)) / 2;
}
// The smallest window that has all four corners apart, with its shadow.
QImage picture(const Blur (&blurs)[2])
{
    constexpr int window = 2 * In + 1, size = window + 2 * Out;
    QImage im(size, size, QImage::Format_ARGB32_Premultiplied);
    for (int y = 0; y < size; ++y)
        for (int x = 0; x < size; ++x) {
            // Nothing below the window, because its border lets light through.
            if (x >= Out && x < Out + window && y >= Out && y < Out + window) {
                im.setPixel(x, y, 0);
                continue;
            }
            double light = 1;
            for (const Blur &b : blurs)
                light *= 1 - b.alpha * cover(x + 0.5 - Out, b.dx - b.grow, window + b.dx + b.grow, b.sigma)
                                     * cover(y + 0.5 - Out, b.dy - b.grow, window + b.dy + b.grow, b.sigma);
            im.setPixel(x, y, qRgba(0, 0, 0, int(std::lround(255 * (1 - light)))));
        }
    return im;
}

// Windows gives the window that has the focus a stronger shadow.
class Shadow : public QObject
{
public:
    explicit Shadow(QWidget *window) : QObject(window), m_window(window)
    {
        window->installEventFilter(this);
        show();
    }
    bool eventFilter(QObject *o, QEvent *e) override
    {
        if (e->type() == QEvent::ActivationChange)
            show();
        return QObject::eventFilter(o, e);
    }

private:
    void show()
    {
        if (!m_window->windowHandle())
            return;
        static const QImage active = picture(Active), inactive = picture(Inactive);
        const QImage &im = m_window->isActiveWindow() ? active : inactive;
        constexpr int C = Out + In;
        auto tile = [&](int x, int y, int w, int h) {
            auto t = KWindowShadowTile::Ptr::create();
            t->setImage(im.copy(x, y, w, h));
            return t;
        };
        auto *next = new KWindowShadow(this);
        next->setTopLeftTile(tile(0, 0, C, C));
        next->setTopTile(tile(C, 0, 1, C));
        next->setTopRightTile(tile(C + 1, 0, C, C));
        next->setRightTile(tile(C + 1, C, C, 1));
        next->setBottomRightTile(tile(C + 1, C + 1, C, C));
        next->setBottomTile(tile(C, C + 1, 1, C));
        next->setBottomLeftTile(tile(0, C + 1, C, C));
        next->setLeftTile(tile(0, C, C, 1));
        next->setPadding(QMargins(Out, Out, Out, Out));
        next->setWindow(m_window->windowHandle());
        delete m_shadow; // first, because a window has one shadow
        m_shadow = next;
        next->create();
    }
    QWidget *m_window;
    QPointer<KWindowShadow> m_shadow;
};
}

// The window manager draws the shadow that we describe here.
void KdeFiles::addShadow(QWidget *window)
{
    if (window->windowHandle())
        new Shadow(window);
}
