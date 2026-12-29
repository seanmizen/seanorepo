#include "kdefiles.h"
#include <KWindowShadow>
#include <QImage>
#include <QMargins>
#include <QWidget>
#include <cmath>

// The window manager draws the shadow that we describe here.
void KdeFiles::addShadow(QWidget *window)
{
    if (!window->windowHandle())
        return;
    constexpr int R = 16;
    QImage im(2 * R + 1, 2 * R + 1, QImage::Format_ARGB32_Premultiplied);
    im.fill(Qt::transparent);
    for (int y = 0; y < im.height(); ++y)
        for (int x = 0; x < im.width(); ++x) {
            const double d = std::hypot(x - R, y - R) / R;
            const double a = d >= 1 ? 0 : 0.32 * (1 - d) * (1 - d);
            im.setPixelColor(x, y, QColor::fromRgbF(0, 0, 0, float(a)));
        }
    auto tile = [&](int x, int y, int w, int h) {
        auto t = KWindowShadowTile::Ptr::create();
        t->setImage(im.copy(x, y, w, h));
        return t;
    };
    auto *shadow = new KWindowShadow(window);
    shadow->setTopLeftTile(tile(0, 0, R, R));
    shadow->setTopTile(tile(R, 0, 1, R));
    shadow->setTopRightTile(tile(R + 1, 0, R, R));
    shadow->setRightTile(tile(R + 1, R, R, 1));
    shadow->setBottomRightTile(tile(R + 1, R + 1, R, R));
    shadow->setBottomTile(tile(R, R + 1, 1, R));
    shadow->setBottomLeftTile(tile(0, R + 1, R, R));
    shadow->setLeftTile(tile(0, R, R, 1));
    shadow->setPadding(QMargins(R, R, R, R));
    shadow->setWindow(window->windowHandle());
    shadow->create();
}
