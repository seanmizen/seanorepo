//! The settings menu (800x480, touch). The cog in the header, or a long
//! press on the status corner, opens it (REQ-HOUSE-019).
//!
//! 1. list: one large row for each item. Tap a row to open it. Drag the
//!    rows to scroll (REQ-HOUSE-044).
//! 2. about: the name, version and address of this tablet.
//! 3. brightness: 5 steps for the screen brightness, and the tick box for
//!    full brightness after a tap (brightness.zig).
//! 4. games: one row for each game (Pong, Snake). The last row of the list
//!    opens it.
//! 5. phone: a QR code of the tablet's web page (phone.zig).
//!
//! This file has no I/O: main.zig reads the files, gives the touch events
//! to Menu, and opens the screen that each item names. So --png can draw
//! every screen.
//!
//! To add a row: add one line to `entries` (or to `games` for a game).
//! The line gives the title, the hint (the second line) and where the row
//! goes:
//! - `.go = .{ .screen = .about }`: a screen of this file. Add a value to
//!   `Screen`, and draw it in `draw`.
//! - `.go = .{ .action = .wifi }`: main.zig opens it. Add a value to
//!   `Action`, and open its screen in main.zig (`runPanel`).
//! The list scrolls, so the number of rows has no limit. Games stays the
//! last row.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");
const ui = @import("setup.zig");
const bright = @import("brightness.zig");
const phone = @import("phone.zig");

const Canvas = cv.Canvas;
const Rect = ui.Rect;

const W = ui.W;
const H = ui.H;

// The colours of view.zig.
const BG: u32 = 0x000000;
const CARD: u32 = 0x0d1115;
const EDGE: u32 = 0x1f262d;
const KEY: u32 = 0x1a2027;
const TEXT: u32 = 0xe8eaec;
const DIM: u32 = 0x87909a;
const GOOD: u32 = 0x4cd07a;
const WARN: u32 = 0xffb02e;
const ACCENT: u32 = 0x4fb3ff;

/// `brightness`: a finger set a new step (Info.brightness) and lifted.
/// main.zig keeps it in /cfg. While the finger moves, main.zig sets the
/// backlight to Info.brightness. `boost`: a tap changed the tick box
/// (Info.boost). main.zig keeps it in /cfg.
pub const Action = enum { none, close, wifi, sensors, energy, pong, snake, brightness, boost };
pub const Screen = enum { list, about, brightness, games, phone };

/// Where a row goes: a screen of this file, or an action for main.zig.
pub const Go = union(enum) { screen: Screen, action: Action };

pub const Entry = struct { title: []const u8, hint: []const u8, go: Go };

/// The rows of the menu, top first. The Wi-Fi row shows the network in
/// use in place of its hint, and the Brightness row shows the step.
pub const entries = [_]Entry{
    .{ .title = "Wi-Fi", .hint = "", .go = .{ .action = .wifi } },
    .{ .title = "Brightness", .hint = "", .go = .{ .screen = .brightness } },
    // One row for Add, Change label and Remove: the Sensors screen has
    // them (sensor_screen.zig, REQ-HOUSE-037).
    .{ .title = "Sensors", .hint = "Add, change or remove a sensor", .go = .{ .action = .sensors } },
    // The Energy tile from the Bright app (energy_screen.zig,
    // REQ-HOUSE-050).
    .{ .title = "Energy", .hint = "Show your smart meter's usage (Bright app)", .go = .{ .action = .energy } },
    // The tablet's web page as a QR code (phone.zig, REQ-HOUSE-042).
    .{ .title = "Open on your phone", .hint = "See this screen and download the readings on your phone", .go = .{ .screen = .phone } },
    // New rows go here, one line each. Device pairing (trains-only mode,
    // Info.trains_only) comes later.
    .{ .title = "About", .hint = "Name, version and address", .go = .{ .screen = .about } },
    // Games is always the last row. Its hint names each game in `games`.
    .{ .title = "Games", .hint = "Pong, Snake", .go = .{ .screen = .games } },
};

/// The rows of the Games screen.
pub const games = [_]Entry{
    .{ .title = "Pong", .hint = "Two players, one at each side", .go = .{ .action = .pong } },
    .{ .title = "Snake", .hint = "One player, with a best score", .go = .{ .action = .snake } },
};

/// Seven rows, to see the scroll with more rows than `entries` has now
/// (`--screen menu-demo`). The rows that are not in `entries` do nothing.
pub const demo_entries = [_]Entry{
    entries[0],
    entries[1],
    entries[2],
    entries[3],
    .{ .title = "Device pairing", .hint = "Pair this tablet", .go = .{ .action = .none } },
    entries[entries.len - 2],
    entries[entries.len - 1],
};

/// The menu goes back to the panel after this time with no touch.
pub const idle_ms: i64 = 2 * 60 * 1000;

/// The rows start below the header and scroll under it.
const list_y = ui.header_h + 4;
const view_h = H - list_y;
/// 424 px / 78 px = 5.4 rows. The height of the screen is not a whole
/// number of rows, so a list longer than the screen shows a part of a row
/// at the bottom edge. That part tells a person that the list scrolls
/// (REQ-HOUSE-044).
const row_h = 78;
/// The scrollbar at the right edge.
const bar_w = 4;
const bar_x = W - bar_w - 2;
const bar_min_h = 24;
/// A finger that moves more than this is a drag, not a tap.
const drag_px = ui.drag_px;
/// The tap area of Close is larger than the button. Each screen has Close
/// at the same place, at the top right (REQ-HOUSE-021).
const hit_close: Rect = .{ .x = 640, .y = 0, .w = 160, .h = list_y };

/// A short text in a fixed buffer.
pub const Text = struct {
    buf: [80]u8 = undefined,
    len: usize = 0,

    pub fn set(t: *Text, s: []const u8) void {
        t.len = @min(s.len, t.buf.len);
        @memcpy(t.buf[0..t.len], s[0..t.len]);
    }

    pub fn get(t: *const Text) []const u8 {
        return t.buf[0..t.len];
    }
};

/// What the About screen and the Wi-Fi row show. main.zig fills it when
/// the menu opens.
pub const Info = struct {
    /// The host name.
    name: Text = .{},
    /// The semver, for example "v0.1.0".
    version: Text = .{},
    /// The first line of /etc/netthings-version.
    image: Text = .{},
    ip: Text = .{},
    ssid: Text = .{},
    /// No kiosk token: the panel shows the public view (trains only).
    trains_only: bool = false,
    /// The screen brightness step, 1 to 5 (REQ-HOUSE-033).
    brightness: u8 = 4,
    /// Full brightness for 30 s after a tap (REQ-HOUSE-039).
    boost: bool = true,
    /// The `.local` name of the web page (REQ-HOUSE-042).
    local_name: Text = .{},
};

pub const Menu = struct {
    screen: Screen = .list,
    info: Info = .{},
    /// The rows of the list screen. Only --png changes it.
    list: []const Entry = &entries,
    down: ?[2]i32 = null,
    at: [2]i32 = .{ 0, 0 },
    last_touch_ms: i64 = 0,
    /// The brightness step when the finger went down.
    step_at_press: u8 = 0,
    /// Pixels the rows are scrolled up.
    scroll: i32 = 0,
    /// `scroll` when the finger went down.
    scroll0: i32 = 0,
    /// The scroll of the list screen while a screen that it opened shows.
    list_scroll: i32 = 0,
    /// The finger moved more than `drag_px`: it scrolls, it does not tap.
    dragged: bool = false,

    pub fn open(info: Info, now_ms: i64) Menu {
        return .{ .info = info, .last_touch_ms = now_ms };
    }

    /// True when nobody touched the menu for `idle_ms`.
    pub fn idle(m: *const Menu, now_ms: i64) bool {
        return now_ms - m.last_touch_ms >= idle_ms;
    }

    /// The rows of this screen. Screens with no rows give none.
    pub fn rows(m: *const Menu) []const Entry {
        return switch (m.screen) {
            .list => m.list,
            .games => &games,
            .about, .brightness, .phone => &.{},
        };
    }

    pub fn maxScroll(m: *const Menu) i32 {
        return @max(0, @as(i32, @intCast(m.rows().len)) * row_h - view_h);
    }

    pub fn scrollTo(m: *Menu, px: i32) void {
        m.scroll = std.math.clamp(px, 0, m.maxScroll());
    }

    pub fn press(m: *Menu, x: i32, y: i32, now_ms: i64) void {
        m.down = .{ x, y };
        m.at = .{ x, y };
        m.last_touch_ms = now_ms;
        m.step_at_press = m.info.brightness;
        m.scroll0 = m.scroll;
        m.dragged = false;
        m.slide();
    }

    pub fn move(m: *Menu, x: i32, y: i32, now_ms: i64) void {
        const d = m.down orelse return;
        m.at = .{ x, y };
        m.last_touch_ms = now_ms;
        if (m.rows().len > 0) {
            if (@abs(y - d[1]) > drag_px or @abs(x - d[0]) > drag_px) m.dragged = true;
            // The rows follow the finger. A drag that starts on the header
            // does not scroll.
            if (m.dragged and d[1] >= list_y) m.scrollTo(m.scroll0 - (y - d[1]));
        }
        m.slide();
    }

    /// On the brightness screen, a finger on the boxes sets the step at
    /// once, so a finger can also slide along them.
    fn slide(m: *Menu) void {
        if (m.screen != .brightness or hit_close.has(m.down.?)) return;
        if (bright.stepAt(m.at)) |s| m.info.brightness = s;
    }

    /// Show screen `s`. The list keeps its scroll while a screen that it
    /// opened shows.
    fn goTo(m: *Menu, s: Screen) void {
        if (m.screen == .list) m.list_scroll = m.scroll;
        m.screen = s;
        m.scroll = if (s == .list) m.list_scroll else 0;
        m.scroll = std.math.clamp(m.scroll, 0, m.maxScroll());
    }

    /// A tap is a press and a release on the same target, with no drag.
    pub fn release(m: *Menu, x: i32, y: i32, now_ms: i64) Action {
        const d = m.down orelse return .none;
        m.down = null;
        m.last_touch_ms = now_ms;
        const up: [2]i32 = .{ x, y };
        switch (m.screen) {
            .list, .games => {
                if (m.dragged) return .none;
                if (hit_close.has(d)) {
                    if (!hit_close.has(up)) return .none;
                    if (m.screen == .list) return .close;
                    m.goTo(.list);
                    return .none;
                }
                const k = m.rowAt(d) orelse return .none;
                if (m.rowAt(up) != k) return .none;
                return switch (m.rows()[k].go) {
                    .action => |a| a,
                    .screen => |s| blk: {
                        m.goTo(s);
                        break :blk .none;
                    },
                };
            },
            .about, .phone => {
                if (hit_close.has(d) and hit_close.has(up)) m.goTo(.list);
                return .none;
            },
            .brightness => {
                if (hit_close.has(d)) {
                    if (hit_close.has(up)) m.goTo(.list);
                    return .none;
                }
                if (bright.tickAt(d)) {
                    if (!bright.tickAt(up)) return .none;
                    m.info.boost = !m.info.boost;
                    return .boost;
                }
                return if (m.info.brightness != m.step_at_press) .brightness else .none;
            },
        }
    }

    fn isDown(m: *const Menu, r: Rect) bool {
        const d = m.down orelse return false;
        return !m.dragged and r.has(d) and r.has(m.at);
    }

    /// Row k of this screen, where it is now. A part of it can be under
    /// the header or below the screen.
    fn rowRect(m: *const Menu, k: usize) Rect {
        return .{ .x = 0, .y = list_y + @as(i32, @intCast(k)) * row_h - m.scroll, .w = W, .h = row_h };
    }

    fn rowAt(m: *const Menu, p: [2]i32) ?usize {
        if (p[1] < list_y) return null;
        for (0..m.rows().len) |k| if (m.rowRect(k).has(p)) return k;
        return null;
    }

    /// The thumb of the scrollbar: its length is the part of the rows on
    /// the screen, and its place is the scroll. Null when all the rows fit.
    pub fn scrollbar(m: *const Menu) ?Rect {
        const total = @as(i32, @intCast(m.rows().len)) * row_h;
        if (total <= view_h) return null;
        const h = @max(@divTrunc(view_h * view_h, total), bar_min_h);
        const y = list_y + @divTrunc((view_h - h) * m.scroll, m.maxScroll());
        return .{ .x = bar_x, .y = y, .w = bar_w, .h = h };
    }
};

// ---- drawing ------------------------------------------------------------------

pub fn draw(m: *const Menu, c: Canvas) void {
    c.clear(BG);
    switch (m.screen) {
        .list => drawList(m, c, "Settings"),
        .games => drawList(m, c, "Games"),
        .about => drawAbout(m, c),
        .brightness => {
            ui.header(c, "Brightness");
            ui.button(c, ui.btn_close, "Close", TEXT, m.isDown(hit_close));
            const p = if (m.down) |d| (if (hit_close.has(d)) null else bright.stepAt(m.at)) else null;
            bright.draw(c, m.info.brightness, p, m.info.boost, m.isDown(bright.tick_row));
        },
        .phone => {
            ui.header(c, "Open on your phone");
            ui.button(c, ui.btn_close, "Close", TEXT, m.isDown(hit_close));
            const name = if (m.info.local_name.len > 0) m.info.local_name.get() else phone.default_name;
            phone.draw(c, m.info.ip.get(), name);
        },
    }
}

fn drawList(m: *const Menu, c: Canvas, title: []const u8) void {
    // The rows draw only below the header, so a row that scrolls up goes
    // under it.
    const rc = c.clipped(0, list_y, W, view_h);
    var hb: [96]u8 = undefined;
    for (m.rows(), 0..) |e, k| {
        const r = m.rowRect(k);
        if (r.y + r.h <= list_y) continue;
        if (r.y >= H) break;
        if (m.isDown(r) and m.down.?[1] >= list_y) rc.fill(r.x, r.y, r.w, r.h - 1, KEY);
        rc.fill(16, r.y + r.h - 1, W - 32, 1, EDGE);
        _ = rc.text(fonts.t32, 32, r.y + 10, e.title, 1, TEXT);
        var hint = e.hint;
        var col = DIM;
        switch (e.go) {
            .action => |a| if (a == .wifi) {
                const i = &m.info;
                if (i.ip.len > 0) {
                    hint = std.fmt.bufPrint(&hb, "On {s}  {s}", .{ i.ssid.get(), i.ip.get() }) catch "";
                    col = GOOD;
                } else {
                    hint = "Not connected";
                    col = WARN;
                }
            },
            .screen => |s| if (s == .brightness) {
                hint = std.fmt.bufPrint(&hb, "{d} of {d}", .{ m.info.brightness, bright.steps }) catch "";
            },
        }
        _ = ui.label(rc, fonts.t16, 34, r.y + 50, hint, 680, col, false);
        chevron(rc, W - 48, r.y + 25, DIM);
    }
    // A thin scrollbar at the right edge, only when the rows do not fit.
    if (m.scrollbar()) |b| {
        c.fill(bar_x, list_y, bar_w, view_h, CARD);
        c.fill(b.x, b.y, b.w, b.h, DIM);
    }
    ui.header(c, title);
    ui.button(c, ui.btn_close, "Close", TEXT, m.isDown(hit_close));
}

/// A ">" mark, 14 x 28.
fn chevron(c: Canvas, x: i32, y: i32, color: u32) void {
    var i: i32 = 0;
    while (i < 14) : (i += 1) {
        c.fill(x + i, y + i, 3, 1, color);
        c.fill(x + i, y + 27 - i, 3, 1, color);
    }
}

fn drawAbout(m: *const Menu, c: Canvas) void {
    ui.header(c, "About");
    ui.button(c, ui.btn_close, "Close", TEXT, m.isDown(hit_close));

    const i = &m.info;
    const Line = struct { []const u8, []const u8 };
    const lines = [_]Line{
        .{ "Name", i.name.get() },
        .{ "Version", i.version.get() },
        .{ "Address", i.ip.get() },
        .{ "Wi-Fi", i.ssid.get() },
        .{ "Mode", if (i.trains_only) "Trains only (no token)" else "Full dashboard (token)" },
    };
    var y: i32 = 80;
    for (lines) |l| {
        _ = c.text(fonts.t24, 40, y, l[0], 1, DIM);
        const v = if (l[1].len > 0) l[1] else "unknown";
        _ = ui.label(c, fonts.t24, 220, y, v, 560, if (l[1].len > 0) TEXT else DIM, false);
        y += 56;
    }
    if (i.image.len > 0) _ = ui.label(c, fonts.t16, 40, y + 8, i.image.get(), 720, DIM, false);
}

// ---- tests ----------------------------------------------------------------------

fn tap(m: *Menu, x: i32, y: i32) Action {
    m.press(x, y, 0);
    return m.release(x, y, 0);
}

/// The y of the middle of row k of the list, with no scroll.
fn rowMid(k: i32) i32 {
    return list_y + k * row_h + row_h / 2;
}

fn indexOf(list: []const Entry, title: []const u8) i32 {
    for (list, 0..) |e, k| if (std.mem.eql(u8, e.title, title)) return @intCast(k);
    unreachable;
}

test "menu: each row opens its item, Close closes" {
    var m = Menu.open(.{}, 0);
    try std.testing.expectEqual(Action.wifi, tap(&m, 300, list_y + 10));
    try std.testing.expectEqual(Action.sensors, tap(&m, 300, rowMid(indexOf(&entries, "Sensors"))));
    try std.testing.expectEqual(Action.none, tap(&m, 300, rowMid(indexOf(&entries, "About"))));
    try std.testing.expect(m.screen == .about);
    // About's Close is at the same place as the menu's: back to the list.
    try std.testing.expectEqual(Action.none, tap(&m, 40, 20));
    try std.testing.expect(m.screen == .about);
    try std.testing.expectEqual(Action.none, tap(&m, 760, 20));
    try std.testing.expect(m.screen == .list);
    try std.testing.expectEqual(Action.close, tap(&m, 760, 20));
}

test "menu: Games is the last row, its hint names each game, and Close goes back (REQ-HOUSE-044)" {
    const last = entries[entries.len - 1];
    try std.testing.expectEqualStrings("Games", last.title);
    try std.testing.expectEqualStrings("Pong, Snake", last.hint);
    try std.testing.expect(last.go.screen == .games);
    // The hint is the titles of `games`, in order.
    var b: [64]u8 = undefined;
    var n: usize = 0;
    for (games, 0..) |g, k| {
        if (k > 0) n += (std.fmt.bufPrint(b[n..], ", ", .{}) catch unreachable).len;
        n += (std.fmt.bufPrint(b[n..], "{s}", .{g.title}) catch unreachable).len;
    }
    try std.testing.expectEqualStrings(last.hint, b[0..n]);
    // Pong and Snake are not rows of the list.
    for (entries) |e| try std.testing.expect(!std.mem.eql(u8, e.title, "Pong") and !std.mem.eql(u8, e.title, "Snake"));

    var m = Menu.open(.{}, 0);
    m.scrollTo(m.maxScroll());
    const s = m.scroll;
    try std.testing.expectEqual(Action.none, tap(&m, 300, rowMid(entries.len - 1) - s));
    try std.testing.expect(m.screen == .games);
    try std.testing.expectEqual(0, m.scroll);
    try std.testing.expect(m.scrollbar() == null);
    try std.testing.expectEqual(Action.pong, tap(&m, 300, rowMid(0)));
    try std.testing.expectEqual(Action.snake, tap(&m, 300, rowMid(1)));
    // Close (top right) goes back to the list, at the same scroll.
    try std.testing.expectEqual(Action.none, tap(&m, 760, 20));
    try std.testing.expect(m.screen == .list);
    try std.testing.expectEqual(s, m.scroll);
}

test "menu: a press that moves to another row is not a tap" {
    var m = Menu.open(.{}, 0);
    m.press(300, list_y + 10, 0);
    m.move(300, list_y + row_h + 10, 0);
    try std.testing.expectEqual(Action.none, m.release(300, list_y + row_h + 10, 0));
}

test "menu: a small move is a tap, a drag scrolls and is not a tap (REQ-HOUSE-044)" {
    var m = Menu.open(.{}, 0);
    m.list = &demo_entries;
    // A finger that moves drag_px or less is a tap, and does not scroll.
    m.press(300, rowMid(0), 0);
    m.move(300 + drag_px, rowMid(0) - drag_px, 0);
    try std.testing.expectEqual(0, m.scroll);
    try std.testing.expectEqual(Action.wifi, m.release(300 + drag_px, rowMid(0) - drag_px, 0));
    // A drag up by 100 px scrolls the rows by 100 px. It opens nothing,
    // also when the finger lifts on the row where it started.
    m.press(300, rowMid(2), 0);
    m.move(300, rowMid(2) - 100, 0);
    try std.testing.expectEqual(100, m.scroll);
    m.move(300, rowMid(2) + 10, 0);
    try std.testing.expectEqual(0, m.scroll);
    try std.testing.expectEqual(Action.none, m.release(300, rowMid(2) + 10, 0));
    try std.testing.expect(m.screen == .list);
    // After the drag, a tap opens the row under the finger.
    m.press(300, rowMid(0), 0);
    m.move(300, rowMid(0) - 50, 0);
    _ = m.release(300, rowMid(0) - 50, 0);
    try std.testing.expectEqual(Action.none, tap(&m, 300, rowMid(1) - 50));
    try std.testing.expect(m.screen == .brightness);
}

test "menu: the scroll stops at the top and at the bottom (REQ-HOUSE-044)" {
    var m = Menu.open(.{}, 0);
    m.list = &demo_entries;
    const max = @as(i32, demo_entries.len) * row_h - view_h;
    try std.testing.expectEqual(max, m.maxScroll());
    // Down past the top: the scroll stays at 0.
    m.press(300, 200, 0);
    m.move(300, 400, 0);
    try std.testing.expectEqual(0, m.scroll);
    _ = m.release(300, 400, 0);
    // Up past the bottom: the scroll stops at the last row.
    m.press(300, 470, 0);
    m.move(300, 60, 0);
    m.move(300, -500, 0);
    try std.testing.expectEqual(max, m.scroll);
    _ = m.release(300, -500, 0);
    // At the bottom, the last row ends at the bottom edge of the screen.
    try std.testing.expectEqual(H, m.rowRect(demo_entries.len - 1).y + row_h);
    // A drag that starts on the header does not scroll.
    m.press(300, 20, 0);
    m.move(300, 300, 0);
    try std.testing.expectEqual(max, m.scroll);
    try std.testing.expectEqual(Action.none, m.release(300, 300, 0));
    // A list that fits does not scroll.
    var f = Menu.open(.{}, 0);
    f.list = entries[0..3];
    f.press(300, 300, 0);
    f.move(300, 100, 0);
    try std.testing.expectEqual(0, f.scroll);
}

test "menu: the screen shows a part of a row at the bottom edge (REQ-HOUSE-044)" {
    // The part is between a quarter and three quarters of a row, so it is
    // clearly a cut row and has no gap below it.
    const part = @mod(view_h, row_h);
    try std.testing.expect(part * 4 >= row_h and part * 4 <= 3 * row_h);
    // Rows stay large for a finger.
    try std.testing.expect(row_h >= 76);
}

test "menu: the scrollbar shows only with more rows than fit, its length and place show the scroll (REQ-HOUSE-044)" {
    var m = Menu.open(.{}, 0);
    m.list = entries[0..4];
    try std.testing.expect(m.scrollbar() == null);
    m.list = &demo_entries;
    const total: i32 = @as(i32, demo_entries.len) * row_h;
    const top = m.scrollbar().?;
    // Length: the part of the rows on the screen.
    try std.testing.expectEqual(@divTrunc(view_h * view_h, total), top.h);
    try std.testing.expectEqual(list_y, top.y);
    // A thin bar at the right edge.
    try std.testing.expect(top.x + top.w <= W and top.x >= W - 8 and top.w <= 6);
    // At the bottom, the thumb ends at the bottom edge.
    m.scrollTo(m.maxScroll());
    const bottom = m.scrollbar().?;
    try std.testing.expectEqual(H, bottom.y + bottom.h);
    try std.testing.expectEqual(top.h, bottom.h);
    // Half way: the thumb is half way.
    m.scrollTo(@divTrunc(m.maxScroll(), 2));
    const mid = m.scrollbar().?;
    try std.testing.expect(@abs(mid.y - (list_y + @divTrunc(view_h - mid.h, 2))) <= 1);
    // A very long list keeps a thumb that a person can see.
    const many: [200]Entry = @splat(entries[0]);
    m.list = &many;
    try std.testing.expectEqual(bar_min_h, m.scrollbar().?.h);
}

test "menu: the rows under the header and below the screen do not draw" {
    var px: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &px, .width = W, .height = H, .stride = W };
    var m = Menu.open(.{}, 0);
    m.list = &demo_entries;
    m.scrollTo(30);
    draw(&m, c);
    // The gap between the header and the rows stays black.
    try std.testing.expectEqual(BG, px[@as(usize, @intCast(list_y - 2)) * W + 300]);
}

test "menu: idle after 2 minutes with no touch" {
    var m = Menu.open(.{}, 1000);
    try std.testing.expect(!m.idle(1000 + idle_ms - 1));
    m.press(10, 300, 5000);
    try std.testing.expect(!m.idle(1000 + idle_ms));
    try std.testing.expect(m.idle(5000 + idle_ms));
}

test "menu: Brightness sets a step, a slide sets it at once, Close goes back" {
    var m = Menu.open(.{}, 0);
    try std.testing.expectEqual(Action.none, tap(&m, 300, rowMid(indexOf(&entries, "Brightness"))));
    try std.testing.expect(m.screen == .brightness);
    try std.testing.expectEqual(4, m.info.brightness);
    // A tap on step 2.
    const b2 = bright.boxRect(2);
    try std.testing.expectEqual(Action.brightness, tap(&m, b2.x + 20, b2.y + 20));
    try std.testing.expectEqual(2, m.info.brightness);
    // A tap on the step now in use: no change, nothing to keep.
    try std.testing.expectEqual(Action.none, tap(&m, b2.x + 20, b2.y + 20));
    // A finger that slides from step 1 to step 5 sets each step on the way.
    const b1 = bright.boxRect(1);
    const b5 = bright.boxRect(5);
    m.press(b1.x + 10, b1.y + 50, 0);
    try std.testing.expectEqual(1, m.info.brightness);
    m.move(b5.x + 10, b5.y + 50, 0);
    try std.testing.expectEqual(5, m.info.brightness);
    try std.testing.expectEqual(Action.brightness, m.release(b5.x + 10, b5.y + 50, 0));
    // Close is at the same place as on the other screens.
    try std.testing.expectEqual(Action.none, tap(&m, 760, 20));
    try std.testing.expect(m.screen == .list);
    try std.testing.expectEqual(5, m.info.brightness);
}

test "menu: the tick box turns the boost off and on" {
    var m = Menu.open(.{}, 0);
    m.screen = .brightness;
    try std.testing.expect(m.info.boost);
    const t = bright.tick_row;
    try std.testing.expectEqual(Action.boost, tap(&m, t.x + 30, t.y + 30));
    try std.testing.expect(!m.info.boost);
    try std.testing.expectEqual(4, m.info.brightness);
    try std.testing.expectEqual(Action.boost, tap(&m, t.x + 300, t.y + 40));
    try std.testing.expect(m.info.boost);
    // A press that moves off the row is not a tap.
    m.press(t.x + 30, t.y + 30, 0);
    try std.testing.expectEqual(Action.none, m.release(t.x + 30, 20, 0));
    try std.testing.expect(m.info.boost);
}

test "menu: Energy is above Open on your phone and opens the Energy screen (REQ-HOUSE-050)" {
    const k = indexOf(&entries, "Energy");
    try std.testing.expectEqual(indexOf(&entries, "Open on your phone") - 1, k);
    try std.testing.expectEqualStrings("Show your smart meter's usage (Bright app)", entries[@intCast(k)].hint);
    var m = Menu.open(.{}, 0);
    try std.testing.expectEqual(Action.energy, tap(&m, 300, rowMid(k)));
}

test "menu: Open on your phone shows the code, Close goes back" {
    var m = Menu.open(.{}, 0);
    try std.testing.expectEqual(Action.none, tap(&m, 300, rowMid(indexOf(&entries, "Open on your phone"))));
    try std.testing.expect(m.screen == .phone);
    try std.testing.expectEqual(Action.none, tap(&m, 400, 300));
    try std.testing.expect(m.screen == .phone);
    try std.testing.expectEqual(Action.none, tap(&m, 760, 20));
    try std.testing.expect(m.screen == .list);
}
