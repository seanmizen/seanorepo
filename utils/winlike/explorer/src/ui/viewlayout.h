// The views of a file list, and the places of the files in them. The
// calculation knows nothing of widgets. A list gives it the number of files and
// the space, and all places in it count from the start of the list, before it
// scrolls.
//
// A list can have sections. Each one is a small Cells of its own at its place.
#pragma once
#include <QList>
#include <QMargins>
#include <QRect>
#include <QString>
#include <array>
#include <functional>
#include <vector>

enum class View { Content, Tiles, Details, List, SmallIcons, Icons };

// What the user chooses. The icons can have each size from 16 to 256, so
// "Large icons" is a name for one size.
struct Look {
    View view = View::Details;
    int picture = 16;
    bool operator==(const Look &) const = default;
    Look zoomed(int steps) const; // Ctrl and the wheel. More than 0: larger. It stops at the ends
    // For the settings file: "largeIcons", or "icons:102" for a size without a name.
    QString toText() const;
    static Look fromText(const QString &text, Look otherwise);
};
struct NamedLook {
    const char *id; // goes in the settings file, so it never changes
    const char *title;
    Look look;
    QString command() const; // "viewLargeIcons"
};
// The eight views, in the order of the menu and of Ctrl+Shift+1 to 8.
extern const std::array<NamedLook, 8> NamedLooks;
namespace Looks {
inline constexpr Look ExtraLargeIcons{View::Icons, 256}, LargeIcons{View::Icons, 96}, MediumIcons{View::Icons, 48}, SmallIcons{View::SmallIcons, 16};
inline constexpr Look List{View::List, 16}, Details{View::Details, 16}, Tiles{View::Tiles, 48}, Content{View::Content, 32};
}

struct ViewLayout {
    Look look;
    bool down = false; // the files go down, then right. Else right, then down
    // From one file to the next one. Width 0: one file in a row, or columns that
    // are as wide as their longest name.
    QSize step;
    bool shared = false; // the files of a row share the width. Then step has the smallest one
    QSize item;       // the highlight, for a name of one line. Width 0: as wide as the list
    QPoint pictureAt; // from here on, from the highlight
    QPoint nameAt;
    int nameSpace = 0;    // the width of a name. 0: up to the end of the highlight
    int nameLines = 1;    // at most
    bool centred = false; // the name is below the picture
    // In an icon view, a thumbnail is smaller than the icon and has a shadow.
    // From a space of the size of the icon.
    QMargins aroundThumbnail;
    bool squareThumbnail = false;
    int markedAt = -1;    // where a name with a match starts. -1: in the centre
    int top = 6;          // of the first highlight
    int left = Left;

    static constexpr int Left = 14, NameLine = 15;
    static ViewLayout of(Look look);
    int nameWidth(int itemWidth, bool marked) const;
    // Tiles have three lines, below each other. With one or two of them, they
    // move down. The middle one of three is also the place of a space bar.
    static QRect tileLine(const QRect &item, int line, int lines);
};

// Where the files are, for one size of the list.
struct Cells {
    // `all` is the space without scroll bars, and `bar` is how much one takes.
    // widthOfNames gives the longest name of some files. `marked`: names can
    // have a match.
    using Widths = std::function<int(int first, int end)>;
    Cells(const ViewLayout &layout, int count, QSize all, int bar, bool marked = false, const Widths &widthOfNames = {});
    // The same with sections, which have all files together.
    struct Part { int count; bool open; int titleWidth; };
    Cells(const ViewLayout &layout, const QList<Part> &parts, QSize all, int bar, bool marked = false, const Widths &widthOfNames = {});
    static constexpr int HeaderHeight = 27;
    struct Block; // a section
    std::vector<Block> blocks; // empty: no sections
    int blockOf(int row) const;
    int blockAt(QPoint p) const; // whose header is here. -1: none
    ViewLayout layout;
    int count;
    int perLine = 1; // a line is a row, or a column if the files go down
    QSize size;      // of all files
    QSize space;     // without the scroll bars that show
    QRect item(int row) const; // for a name of one line. Empty in a closed section
    // The files that a rectangle touches, from the first to the last one of each
    // group of rows that follow each other.
    QList<std::pair<int, int>> touched(const QRect &r) const;

private:
    int lines() const { return (count + perLine - 1) / perLine; }
    int gap() const;
    // Where each line starts, and the end of the last one. Empty: all lines have
    // the same size.
    QList<int> m_starts;
};
struct Cells::Block {
    int first, count;
    bool open;
    QRect header;
    QPoint at; // of its cells
    Cells cells;
};
