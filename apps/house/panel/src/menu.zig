//! The settings menu (800x480, touch). The cog in the header, or a long
//! press on the status corner, opens it (REQ-HOUSE-019).
//!
//! 1. list: one large row for each item. Tap a row to open it.
//! 2. about: the name, version and address of this tablet.
//! 3. brightness: 5 steps for the screen brightness, and the tick box for
//!    full brightness after a tap (brightness.zig).
//!
//! This file has no I/O: main.zig reads the files, gives the touch events
//! to Menu, and opens the screen that each item names. So --png can draw
//! every screen.
//!
//! To add an item (for example device pairing, or "Add smart meter" in
//! trains-only mode):
//! 1. Add a value to `Item` and an entry to `entries`.
//! 2. Give it an `Action`, or a `Screen` here if it is a page of text.
//! 3. In main.zig (`runPanel`), open its screen for that action.
//! Six rows fit on the screen. More rows need a scroll or two columns.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");
const ui = @import("setup.zig");
const bright = @import("brightness.zig");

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

pub const Item = enum { wifi, brightness, pong, snake, about };

const Entry = struct { item: Item, title: []const u8, hint: []const u8 };

/// The rows of the menu, top first. The Wi-Fi row shows the network in
/// use in place of its hint, and the Brightness row shows the step.
pub const entries = [_]Entry{
    .{ .item = .wifi, .title = "Wi-Fi", .hint = "" },
    .{ .item = .brightness, .title = "Brightness", .hint = "" },
    .{ .item = .pong, .title = "Pong", .hint = "Two players, one at each side" },
    .{ .item = .snake, .title = "Snake", .hint = "One player, with a best score" },
    .{ .item = .about, .title = "About", .hint = "Name, version and address" },
    // The next items go here: device pairing, and "Add smart meter" in
    // trains-only mode (Info.trains_only).
};

/// `brightness`: a finger set a new step (Info.brightness) and lifted.
/// main.zig keeps it in /cfg. While the finger moves, main.zig sets the
/// backlight to Info.brightness. `boost`: a tap changed the tick box
/// (Info.boost). main.zig keeps it in /cfg.
pub const Action = enum { none, close, wifi, pong, snake, brightness, boost };
pub const Screen = enum { list, about, brightness };

/// The menu goes back to the panel after this time with no touch.
pub const idle_ms: i64 = 2 * 60 * 1000;

const list_y = 60;
const row_h = 70;
/// The tap area of Close is larger than the button. Each screen has Close
/// at the same place, at the top right (REQ-HOUSE-021).
const hit_close: Rect = .{ .x = 640, .y = 0, .w = 160, .h = 56 };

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
};

pub const Menu = struct {
    screen: Screen = .list,
    info: Info = .{},
    down: ?[2]i32 = null,
    at: [2]i32 = .{ 0, 0 },
    last_touch_ms: i64 = 0,
    /// The brightness step when the finger went down.
    step_at_press: u8 = 0,

    pub fn open(info: Info, now_ms: i64) Menu {
        return .{ .info = info, .last_touch_ms = now_ms };
    }

    /// True when nobody touched the menu for `idle_ms`.
    pub fn idle(m: *const Menu, now_ms: i64) bool {
        return now_ms - m.last_touch_ms >= idle_ms;
    }

    pub fn press(m: *Menu, x: i32, y: i32, now_ms: i64) void {
        m.down = .{ x, y };
        m.at = .{ x, y };
        m.last_touch_ms = now_ms;
        m.step_at_press = m.info.brightness;
        m.slide();
    }

    pub fn move(m: *Menu, x: i32, y: i32, now_ms: i64) void {
        if (m.down == null) return;
        m.at = .{ x, y };
        m.last_touch_ms = now_ms;
        m.slide();
    }

    /// On the brightness screen, a finger on the boxes sets the step at
    /// once, so a finger can also slide along them.
    fn slide(m: *Menu) void {
        if (m.screen != .brightness or hit_close.has(m.down.?)) return;
        if (bright.stepAt(m.at)) |s| m.info.brightness = s;
    }

    /// A tap is a press and a release on the same target.
    pub fn release(m: *Menu, x: i32, y: i32, now_ms: i64) Action {
        const d = m.down orelse return .none;
        m.down = null;
        m.last_touch_ms = now_ms;
        const up: [2]i32 = .{ x, y };
        switch (m.screen) {
            .list => {
                if (hit_close.has(d)) return if (hit_close.has(up)) .close else .none;
                const k = rowAt(d) orelse return .none;
                if (rowAt(up) != k) return .none;
                return switch (entries[k].item) {
                    .wifi => .wifi,
                    .brightness => blk: {
                        m.screen = .brightness;
                        break :blk .none;
                    },
                    .pong => .pong,
                    .snake => .snake,
                    .about => blk: {
                        m.screen = .about;
                        break :blk .none;
                    },
                };
            },
            .about => {
                if (hit_close.has(d) and hit_close.has(up)) m.screen = .list;
                return .none;
            },
            .brightness => {
                if (hit_close.has(d)) {
                    if (hit_close.has(up)) m.screen = .list;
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
        return r.has(d) and r.has(m.at);
    }
};

fn rowRect(k: usize) Rect {
    return .{ .x = 0, .y = list_y + @as(i32, @intCast(k)) * row_h, .w = W, .h = row_h };
}

fn rowAt(p: [2]i32) ?usize {
    for (0..entries.len) |k| if (rowRect(k).has(p)) return k;
    return null;
}

// ---- drawing ------------------------------------------------------------------

pub fn draw(m: *const Menu, c: Canvas) void {
    c.clear(BG);
    switch (m.screen) {
        .list => drawList(m, c),
        .about => drawAbout(m, c),
        .brightness => {
            ui.header(c, "Brightness");
            ui.button(c, ui.btn_close, "Close", TEXT, m.isDown(hit_close));
            const p = if (m.down) |d| (if (hit_close.has(d)) null else bright.stepAt(m.at)) else null;
            bright.draw(c, m.info.brightness, p, m.info.boost, m.isDown(bright.tick_row));
        },
    }
}

fn drawList(m: *const Menu, c: Canvas) void {
    ui.header(c, "Settings");
    ui.button(c, ui.btn_close, "Close", TEXT, m.isDown(hit_close));
    var hb: [96]u8 = undefined;
    for (entries, 0..) |e, k| {
        const r = rowRect(k);
        if (m.isDown(r)) c.fill(r.x, r.y, r.w, r.h - 1, KEY);
        c.fill(16, r.y + r.h - 1, W - 32, 1, EDGE);
        _ = c.text(fonts.t32, 32, r.y + 8, e.title, 1, TEXT);
        var hint = e.hint;
        var col = DIM;
        if (e.item == .wifi) {
            const i = &m.info;
            if (i.ip.len > 0) {
                hint = std.fmt.bufPrint(&hb, "On {s}  {s}", .{ i.ssid.get(), i.ip.get() }) catch "";
                col = GOOD;
            } else {
                hint = "Not connected";
                col = WARN;
            }
        }
        if (e.item == .brightness) hint = std.fmt.bufPrint(&hb, "{d} of {d}", .{ m.info.brightness, bright.steps }) catch "";
        _ = ui.label(c, fonts.t16, 34, r.y + 46, hint, 680, col, false);
        chevron(c, W - 48, r.y + 21, DIM);
    }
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

test "menu: each row opens its item, Close closes" {
    var m = Menu.open(.{}, 0);
    try std.testing.expectEqual(Action.wifi, tap(&m, 300, list_y + 10));
    try std.testing.expectEqual(Action.pong, tap(&m, 300, list_y + 2 * row_h + 40));
    try std.testing.expectEqual(Action.snake, tap(&m, 300, list_y + 3 * row_h + 40));
    try std.testing.expectEqual(Action.none, tap(&m, 300, list_y + 4 * row_h + 40));
    try std.testing.expect(m.screen == .about);
    // About's Close is at the same place as the menu's: back to the list.
    try std.testing.expectEqual(Action.none, tap(&m, 40, 20));
    try std.testing.expect(m.screen == .about);
    try std.testing.expectEqual(Action.none, tap(&m, 760, 20));
    try std.testing.expect(m.screen == .list);
    try std.testing.expectEqual(Action.close, tap(&m, 760, 20));
}

test "menu: a press that moves to another row is not a tap" {
    var m = Menu.open(.{}, 0);
    m.press(300, list_y + 10, 0);
    m.move(300, list_y + row_h + 10, 0);
    try std.testing.expectEqual(Action.none, m.release(300, list_y + row_h + 10, 0));
}

test "menu: the rows fit on the screen" {
    try std.testing.expect(rowRect(entries.len - 1).y + row_h <= H);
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
    try std.testing.expectEqual(Action.none, tap(&m, 300, list_y + row_h + 30));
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
