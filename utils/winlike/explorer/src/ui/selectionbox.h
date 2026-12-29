// The box that the user draws around files.
#pragma once
class QPainter;
class QRect;

// The winlike style of the desktop draws it. Without that style, we draw the
// same box: style/winlikestyle.cpp has the same numbers.
void drawSelectionBox(QPainter &p, const QRect &r);
