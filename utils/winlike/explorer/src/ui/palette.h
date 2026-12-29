// The colours of the address row, measured on Windows 10 (see docs/spec.md).
#pragma once
#include <QColor>

struct Palette {
    QColor band, border, text, glyph, searchText, magnifier, arrow, arrowOff;
    QColor hover, hoverEdge, pressed, pressedEdge;
    QColor editEdge, editButton, selection;

    static const Palette &dark()
    {
        static const Palette p{0x191919, 0x535353, 0xffffff, 0x808080, 0x6d6d6d, 0x939393, 0xffffff, 0x8c8c8c,
                               0x434343, 0x212121, 0x212121, 0x131313,
                               0x535353, 0x212121, 0x0078d7};
        return p;
    }
    static const Palette &light()
    {
        static const Palette p{0xffffff, 0xd9d9d9, Qt::black, 0x808080, 0x6d6d6d, 0x787878, 0x808080, 0xdfdfdf,
                               0xe5f3ff, 0xcce8ff, 0xcce8ff, 0x99d1ff,
                               0x0078d7, 0xffffff, 0x0078d7};
        return p;
    }
};

// The colours of the window around it.
struct WindowPalette {
    bool isDark;
    QColor edge, edgeOff; // with alpha: the desktop shows through the border
    QColor title, titleBack, titleText, titleOff, captionHover, separator;
    QColor list, line, name, detail, headerText, headerLine;
    QColor rowHover, rowHoverEdge, rowSelected, rowSelectedEdge;
    QColor nav, scrollTrack, scrollBar, status, statusText, viewOn, viewOnEdge;

    static const WindowPalette &dark()
    {
        static const WindowPalette p{true,
                                     QColor(58, 58, 58, 168), QColor(86, 86, 86, 128),
                                     Qt::black, 0x2b2b2b, 0xffffff, 0xaaaaaa, 0x1a1a1a, 0x4f4f4f,
                                     0x202020, 0x2b2b2b, 0xffffff, 0xdedede, 0xdedede, 0x636363,
                                     0x4d4d4d, 0x4d4d4d, 0x777777, 0x3c3c3c,
                                     0x191919, 0x171717, 0x4d4d4d, 0x333333, 0xffffff, 0x666666, 0x838383};
        return p;
    }
    static const WindowPalette &light()
    {
        static const WindowPalette p{false,
                                     0xffffff, QColor(86, 86, 86, 128),
                                     0xffffff, 0xffffff, Qt::black, 0x999999, 0xe5e5e5, 0xa5a5a5,
                                     0xffffff, 0xf7f7f7, Qt::black, 0x6d6d6d, 0x4c607a, 0xe5e5e5,
                                     0xe5f3ff, 0xe5f3ff, 0xcce8ff, 0x99d1ff,
                                     0xffffff, 0xf0f0f0, 0xcdcdcd, 0xffffff, 0x1e395b, 0xcbe8f6, 0x26a0da};
        return p;
    }
};
