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
