#include "viewlayout.h"
#include <algorithm>
#include <limits>

// docs/spec.md says which numbers are measured.
const std::array<NamedLook, 8> NamedLooks{{
    {"extraLargeIcons", "Extra large icons", Looks::ExtraLargeIcons},
    {"largeIcons", "Large icons", Looks::LargeIcons},
    {"mediumIcons", "Medium icons", Looks::MediumIcons},
    {"smallIcons", "Small icons", Looks::SmallIcons},
    {"list", "List", Looks::List},
    {"details", "Details", Looks::Details},
    {"tiles", "Tiles", Looks::Tiles},
    {"content", "Content", Looks::Content},
}};
// The steps of the wheel, each about 7% larger. The names go below the picture
// above 32.
static constexpr Look Steps[] = {Looks::Content, Looks::Tiles, Looks::Details, Looks::List};
static constexpr int Sizes[] = {16, 18, 20, 22, 23, 25, 27, 29, 31, 33, 35, 38, 41, 44, 47, 50, 54, 58, 62, 67, 72, 77, 83, 89, 95, 102, 110, 118, 126, 136, 145, 156, 168, 180, 193, 207, 223, 239, 256};
static constexpr int ColumnGap = 8, NameSpace = 26; // List: the picture, and the space around a name

Look Look::zoomed(int steps) const
{
    constexpr int First = int(std::size(Steps)), All = First + int(std::size(Sizes));
    int at = int(std::find(std::begin(Steps), std::end(Steps), *this) - std::begin(Steps));
    if (at == First) // 96 is not one of the sizes. It counts as the nearest one
        at += int(std::min_element(std::begin(Sizes), std::end(Sizes), [this](int a, int b) { return qAbs(a - picture) < qAbs(b - picture); }) - std::begin(Sizes));
    at = qBound(0, at + steps, All - 1);
    return at < First ? Steps[at] : Look{Sizes[at - First] <= 32 ? View::SmallIcons : View::Icons, Sizes[at - First]};
}
QString Look::toText() const
{
    for (const NamedLook &n : NamedLooks)
        if (n.look == *this)
            return QString::fromLatin1(n.id);
    return QStringLiteral("icons:%1").arg(picture);
}
Look Look::fromText(const QString &text, Look otherwise)
{
    for (const NamedLook &n : NamedLooks)
        if (text == QLatin1String(n.id))
            return n.look;
    const int size = text.startsWith(QLatin1String("icons:")) ? text.mid(6).toInt() : 0;
    if (size < 16 || size > 256)
        return otherwise;
    return {size <= 32 ? View::SmallIcons : View::Icons, size};
}
QString NamedLook::command() const
{
    QString s = QString::fromLatin1(id);
    s[0] = s[0].toUpper();
    return QStringLiteral("view") + s;
}

ViewLayout ViewLayout::of(Look look)
{
    ViewLayout l;
    l.look = look;
    const int size = look.picture;
    switch (look.view) {
    case View::Content:
        l.step = {0, 48};
        l.item = {0, 49}; // it covers the line of the row above
        l.pictureAt = {4, 7};
        l.nameAt = {43, 5};
        break;
    case View::Tiles:
        l.step = {254, 56};
        l.item = {250, 52};
        l.pictureAt = {4, 2};
        l.nameAt = {57, 2};
        l.nameSpace = 189;
        l.aroundThumbnail = {0, 0, 3, 5};
        l.squareThumbnail = true;
        break;
    case View::Details: // QTreeView draws it. Only the selection box uses this
        l.step = l.item = {0, 21};
        l.top = 0;
        break;
    case View::List:
        l.down = true;
        l.step = {0, 21};
        l.item = {0, 20};
        l.pictureAt = {4, 2};
        l.nameAt = {21, 2};
        break;
    case View::SmallIcons:
        l.item = {308, size + 4};
        l.step = {309, size + 5};
        l.pictureAt = {4, 2};
        l.nameAt = {size + 5, (size + 4 - 16) / 2};
        l.nameSpace = 201;
        break;
    case View::Icons: {
        // Measured for three sizes. The others are on the lines between them.
        struct { int size, item; } a{48, 74}, b{96, 105};
        if (size > 96)
            a = b, b = {256, 271};
        auto between = [&](int x, int y) { return size <= a.size ? x : x + (y - x) * (size - a.size) / (b.size - a.size); };
        l.item = {between(a.item, b.item), size + 20};
        l.step = {l.item.width() + 1, size + 21}; // a row with a long name is higher
        l.shared = true;
        l.aroundThumbnail = size < 96 ? QMargins(1, 1, 4, 3) : QMargins(2, 2, 4, 4);
        l.pictureAt = {(l.item.width() - size) / 2, 2};
        l.nameAt = {4, size + 2};
        l.nameLines = 2;
        l.centred = true;
        l.markedAt = look == Looks::LargeIcons ? 19 : -1;
        break;
    }
    }
    return l;
}
int ViewLayout::nameWidth(int itemWidth, bool marked) const
{
    return nameSpace ? nameSpace : marked && markedAt >= 0 ? itemWidth - markedAt : itemWidth - nameAt.x() - 4;
}
QRect ViewLayout::tileLine(const QRect &item, int line, int lines)
{
    static const ViewLayout l = of(Looks::Tiles);
    return {item.x() + l.nameAt.x(), item.y() + l.nameAt.y() + (lines < 3 ? 7 : 0) + line * 16, l.nameSpace, NameLine};
}

Cells::Cells(const ViewLayout &l, int files, QSize all, int bar, bool marked, const Widths &widthOfNames)
    : layout(l)
    , count(files)
{
    // First without a scroll bar, and with one if the files need more space.
    for (int taken : {0, bar}) {
        space = all - (l.down ? QSize(0, taken) : QSize(taken, 0));
        if (l.down) {
            perLine = qMax(1, (space.height() - l.top) / l.step.height());
            m_starts = {l.left};
            // A name that is longer than the list ends with three dots.
            const int most = qMax(80, space.width() - 2 * ViewLayout::Left);
            for (int r = 0; r < count; r += perLine)
                m_starts.append(m_starts.last() + qMin(most, widthOfNames(r, qMin(count, r + perLine)) + NameSpace) + gap());
            size = {m_starts.last(), l.top + perLine * l.step.height()};
            if (size.width() <= space.width())
                break;
            continue;
        }
        const int wide = l.step.width(), room = space.width() - l.left;
        perLine = !wide ? 1 : qMax(1, (l.shared ? room : room + wide - l.item.width()) / wide);
        if (l.shared)
            layout.step.setWidth(qMax(wide, room / perLine));
        size = {space.width(), l.top + lines() * l.step.height()};
        if (l.nameLines > 1) {
            const int fits = l.nameWidth(l.item.width(), marked);
            m_starts = {l.top};
            for (int r = 0; r < count; r += perLine)
                m_starts.append(m_starts.last() + l.step.height() + (widthOfNames(r, qMin(count, r + perLine)) > fits ? (l.nameLines - 1) * ViewLayout::NameLine : 0));
            size.setHeight(m_starts.last());
        }
        if (size.height() <= space.height())
            break;
    }
}
// Measured in all eight views: the header, 1 px, the files, and 3 px. In List
// the sections are beside each other, and at least as wide as their title.
static constexpr int SectionLeft = 14, AfterHeader = 1, AfterFiles = 3, AroundTitle = 26;
Cells::Cells(const ViewLayout &l, const QList<Part> &parts, QSize all, int bar, bool marked, const Widths &widthOfNames)
    : layout(l)
    , count(0)
{
    layout.left = SectionLeft;
    if (l.look.view == View::Details)
        layout.item.setHeight(22); // each highlight covers the first line of the next row
    ViewLayout inner = layout;
    inner.top = (l.down ? l.top : 0) + HeaderHeight + AfterHeader;
    inner.left = l.down ? 0 : SectionLeft;
    for (int taken : {0, bar}) {
        space = all - (l.down ? QSize(0, taken) : QSize(taken, 0));
        blocks.clear();
        count = 0;
        int at = l.down ? SectionLeft : l.top;
        for (const Part &p : parts) {
            const Widths widths = [&, first = count](int a, int b) { return widthOfNames(first + a, first + b); };
            // Down, a section has the height of the list. Else it has no end.
            const QSize room = l.down ? space : QSize(space.width(), std::numeric_limits<int>::max() / 2);
            Block b{count, p.count, p.open, {}, l.down ? QPoint(at, 0) : QPoint(0, at), Cells(inner, p.open ? p.count : 0, room, 0, marked, widths)};
            const int title = p.titleWidth + AroundTitle;
            const int size = l.down ? (p.open ? qMax(title, b.cells.size.width() - 1) : title)
                                    : p.open ? b.cells.size.height() - b.cells.gap() + AfterFiles : HeaderHeight + AfterFiles;
            b.header = l.down ? QRect(at, l.top, size, HeaderHeight) : QRect(0, at, space.width(), HeaderHeight);
            at += size + (l.down ? 1 : 0);
            count += p.count;
            blocks.push_back(std::move(b));
        }
        size = l.down ? QSize(at, space.height()) : QSize(space.width(), at);
        if (l.down ? size.width() <= space.width() : size.height() <= space.height())
            break;
    }
}
int Cells::blockOf(int row) const
{
    const auto it = std::upper_bound(blocks.begin(), blocks.end(), row, [](int r, const Block &b) { return r < b.first; });
    return int(it - blocks.begin()) - 1;
}
int Cells::blockAt(QPoint p) const
{
    const auto it = std::find_if(blocks.begin(), blocks.end(), [p](const Block &b) { return b.header.contains(p); });
    return it == blocks.end() ? -1 : int(it - blocks.begin());
}
int Cells::gap() const { return layout.down ? ColumnGap : layout.step.height() - layout.item.height(); }
QRect Cells::item(int row) const
{
    if (!blocks.empty()) {
        const Block &b = blocks[blockOf(row)];
        return b.open ? b.cells.item(row - b.first).translated(b.at) : QRect();
    }
    const int line = row / perLine, place = row % perLine;
    if (layout.down)
        return {m_starts.at(line), layout.top + place * layout.step.height(), m_starts.at(line + 1) - m_starts.at(line) - gap(), layout.item.height()};
    const int width = layout.item.width() ? layout.item.width() : space.width() - layout.left;
    return {layout.left + place * layout.step.width(), m_starts.isEmpty() ? layout.top + line * layout.step.height() : m_starts.at(line), width, layout.item.height()};
}
QList<std::pair<int, int>> Cells::touched(const QRect &r) const
{
    if (!count || r.isEmpty())
        return {};
    if (!blocks.empty()) {
        QList<std::pair<int, int>> all;
        for (const Block &b : blocks)
            if (b.open)
                for (const auto &[from, to] : b.cells.touched(r.translated(-b.at)))
                    all.append({b.first + from, b.first + to});
        return all;
    }
    // The first and the last of `n` equal parts that touch from..to.
    auto equal = [](int from, int to, int first, int step, int size, int n) {
        const int a = from - first - size + 1, b = to - first;
        return std::pair{a <= 0 ? 0 : (a + step - 1) / step, b < 0 ? -1 : qMin(n - 1, b / step)};
    };
    auto line = [&](int from, int to) {
        if (m_starts.isEmpty())
            return equal(from, to, layout.top, layout.step.height(), layout.item.height(), lines());
        const auto start = m_starts.begin(), end = m_starts.end() - 1;
        int a = qMax(0, int(std::upper_bound(start, end, from) - start) - 1);
        if (from >= start[a + 1] - gap()) // the space after it
            ++a;
        return std::pair{a, int(std::upper_bound(start, end, to) - start) - 1};
    };
    const auto [top, bottom] = layout.down ? line(r.left(), r.right()) : line(r.top(), r.bottom());
    const int wide = item(0).width();
    const auto [a, b] = layout.down ? equal(r.top(), r.bottom(), layout.top, layout.step.height(), layout.item.height(), perLine)
                                    : equal(r.left(), r.right(), layout.left, qMax(wide, layout.step.width()), wide, perLine);
    if (top > bottom || a > b)
        return {};
    if (a == 0 && b == perLine - 1) // one part, because each part costs time
        return {{top * perLine, qMin(count - 1, bottom * perLine + b)}};
    QList<std::pair<int, int>> out;
    for (int l = top; l <= bottom; ++l)
        if (const int from = l * perLine + a, to = qMin(count - 1, l * perLine + b); from <= to)
            out.append({from, to});
    return out;
}
