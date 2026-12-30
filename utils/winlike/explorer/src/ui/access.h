// What a screen reader gets for the parts that we draw. Qt knows the lists, the
// buttons and the fields. This tells it about the rest.
#pragma once
class NavPane;

namespace Access {
void install(); // before the first window. A second call does nothing
void focusRow(NavPane *pane, int row);
void rowChanged(NavPane *pane, int row); // open or closed
}
