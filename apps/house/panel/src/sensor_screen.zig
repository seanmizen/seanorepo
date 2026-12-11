//! The Sensors screen: the "Sensors" row of the settings menu opens it
//! (REQ-HOUSE-037).
//!
//! 1. list: one row for each sensor (name, last reading, battery), with
//!    Rename and Remove, 4 sensors on each page. At the bottom, "Add
//!    sensor" (pairing.zig), and with more than 4 sensors, the page
//!    buttons.
//! 2. rename: the name on the on-screen keyboard (Back, Save).
//! 3. remove: "Remove <name>?" (Cancel, Remove), as "Forget network" has.
//! 4. pair: the "Add sensor" flow. Its Done button goes to the home
//!    screen of the panel.
//! 5. clear: "Delete all readings?" (Cancel, Delete). It deletes the
//!    history of each sensor. The sensors stay paired (REQ-HOUSE-046).
//!
//! This file has no I/O: main.zig gives the touch events, writes the store
//! when `changed` is set, and gives the pairing a `pairing.Net`.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");
const ui = @import("setup.zig");
const sensors = @import("sensors.zig");
const pairing = @import("pairing.zig");

const Canvas = cv.Canvas;
const Rect = ui.Rect;
const W = ui.W;
const H = ui.H;

const BG: u32 = 0x000000;
const KEY: u32 = 0x1a2027;
const EDGE: u32 = 0x1f262d;
const TEXT: u32 = 0xe8eaec;
const DIM: u32 = 0x87909a;
const GOOD: u32 = 0x4cd07a;
const WARN: u32 = 0xffb02e;
const BAD: u32 = 0xff4f5e;
const ACCENT: u32 = 0x4fb3ff;

pub const Screen = enum { list, rename, remove, pair, clear };
/// `home`: close the Sensors screen and the menu.
pub const Action = enum { none, close, add, home };

/// The list goes back to the panel after this time with no touch, as the
/// menu does. The pairing flow waits longer: its scan takes minutes.
pub const idle_ms: i64 = 2 * 60 * 1000;
pub const pair_idle_ms: i64 = 30 * 60 * 1000;

const list_y = 60;
const row_h = 72;
const hit_close = pairing.hit_close;
const btn_cancel: Rect = .{ .x = 220, .y = 330, .w = 170, .h = 52 };
const btn_remove: Rect = .{ .x = 410, .y = 330, .w = 170, .h = 52 };
/// "Delete all readings on this tablet", under the list and Add sensor.
const clear_rect: Rect = .{ .x = 16, .y = list_y + (per_page + 1) * row_h + 8, .w = 480, .h = 48 };

fn rowRect(k: usize) Rect {
    return .{ .x = 0, .y = list_y + @as(i32, @intCast(k)) * row_h, .w = W, .h = row_h };
}

/// The Rename and Remove buttons of row k. Each is 44 px high or more.
/// Sensors on each page of the list.
pub const per_page = 4;
/// The bottom row: "Add sensor" on the left, the page buttons on the right.
const add_rect: Rect = .{ .x = 0, .y = list_y + per_page * row_h, .w = 536, .h = row_h };
const prev_rect: Rect = .{ .x = 552, .y = list_y + per_page * row_h + 10, .w = 104, .h = 52 };
const next_rect: Rect = .{ .x = 672, .y = list_y + per_page * row_h + 10, .w = 104, .h = 52 };

/// "Add sensor": under the last sensor, or in the bottom row when the
/// list has pages.
fn addRect(n: usize) Rect {
    return if (n <= per_page) rowRect(n) else add_rect;
}

fn pages(n: usize) usize {
    return @max(1, (n + per_page - 1) / per_page);
}

fn renameRect(k: usize) Rect {
    return .{ .x = 440, .y = rowRect(k).y + 14, .w = 188, .h = 44 };
}

fn removeRect(k: usize) Rect {
    return .{ .x = 640, .y = rowRect(k).y + 14, .w = 136, .h = 44 };
}

pub const Ui = struct {
    screen: Screen = .list,
    /// The sensor of the rename and remove screens.
    sel: usize = 0,
    /// The page of the list.
    page: usize = 0,
    entry: pairing.NameEntry = .{},
    pair: ?pairing.Pairing = null,
    down: ?[2]i32 = null,
    at: [2]i32 = .{ 0, 0 },
    last_touch_ms: i64 = 0,
    /// The store changed: main.zig writes it to /cfg.
    changed: bool = false,
    /// The readings were deleted: main.zig writes the history to /cfg now.
    cleared: bool = false,

    pub fn open(now_ms: i64) Ui {
        return .{ .last_touch_ms = now_ms };
    }

    /// True when the screen goes back to the panel. Never while the
    /// tablet is off the home Wi-Fi (connecting).
    pub fn idle(u: *const Ui, now_ms: i64) bool {
        const quiet = now_ms - u.last_touch_ms;
        return switch (u.screen) {
            .list, .remove, .rename, .clear => quiet >= idle_ms,
            .pair => if (u.pair) |p| p.phase != .connecting and quiet >= pair_idle_ms else true,
        };
    }

    /// The tablet is off the home Wi-Fi: main.zig fetches nothing.
    pub fn offHome(u: *const Ui) bool {
        return u.screen == .pair and u.pair != null and u.pair.?.phase == .connecting;
    }

    /// Start "Add sensor" (main.zig gives the home network and address).
    pub fn startPair(u: *Ui, home: ?sensors.Home, tablet_ip: []const u8, now_ms: i64) void {
        u.pair = pairing.Pairing.start(home, tablet_ip, now_ms);
        u.screen = .pair;
    }

    /// "Add sensor" scans: a reading from an unknown sensor adopts it
    /// (REQ-HOUSE-048).
    pub fn scanning(u: *const Ui) bool {
        return u.screen == .pair and u.pair != null and u.pair.?.phase == .scanning;
    }

    /// Adopt the sensor of an unknown reading (pairing.Pairing.adopt).
    pub fn adopt(u: *Ui, id: [sensors.id_len]u8, r: sensors.Reading, ip: []const u8, now_s: i64, store: *sensors.Store) ?usize {
        if (!u.scanning()) return null;
        const i = u.pair.?.adopt(id, r, ip, now_s, store) orelse return null;
        u.pair.?.changed = false;
        u.changed = true;
        return i;
    }

    pub fn tick(u: *Ui, now_ms: i64, now_s: i64, store: *sensors.Store, net: pairing.Net) void {
        if (u.screen != .pair) return;
        const p = &(u.pair orelse return);
        p.tick(now_ms, now_s, store, net);
        if (p.changed) {
            p.changed = false;
            u.changed = true;
        }
    }

    pub fn press(u: *Ui, x: i32, y: i32, now_ms: i64) void {
        u.down = .{ x, y };
        u.at = .{ x, y };
        u.last_touch_ms = now_ms;
        switch (u.screen) {
            .rename => u.entry.press(x, y),
            .pair => if (u.pair) |*p| p.press(x, y),
            else => {},
        }
    }

    pub fn move(u: *Ui, x: i32, y: i32, now_ms: i64) void {
        if (u.down == null) return;
        u.at = .{ x, y };
        u.last_touch_ms = now_ms;
        switch (u.screen) {
            .rename => u.entry.move(x, y),
            .pair => if (u.pair) |*p| p.move(x, y),
            else => {},
        }
    }

    pub fn release(u: *Ui, x: i32, y: i32, now_ms: i64, store: *sensors.Store) Action {
        const d = u.down orelse return .none;
        u.down = null;
        u.last_touch_ms = now_ms;
        const up: [2]i32 = .{ x, y };
        const tap = struct {
            fn f(r: Rect, a: [2]i32, b: [2]i32) bool {
                return r.has(a) and r.has(b);
            }
        }.f;
        switch (u.screen) {
            .list => {
                if (tap(hit_close, d, up)) return .close;
                const np = pages(store.n);
                u.page = @min(u.page, np - 1);
                const first = u.page * per_page;
                for (first..@min(first + per_page, store.n)) |i| {
                    const k = i - first;
                    if (tap(renameRect(k), d, up)) {
                        u.sel = i;
                        u.entry = pairing.NameEntry.init(store.items[i].name.get());
                        u.screen = .rename;
                        return .none;
                    }
                    if (tap(removeRect(k), d, up)) {
                        u.sel = i;
                        u.screen = .remove;
                        return .none;
                    }
                }
                if (np > 1 and tap(prev_rect, d, up)) u.page = (u.page + np - 1) % np;
                if (np > 1 and tap(next_rect, d, up)) u.page = (u.page + 1) % np;
                if (!store.full() and tap(addRect(store.n), d, up)) return .add;
                if (store.n > 0 and tap(clear_rect, d, up)) u.screen = .clear;
                return .none;
            },
            .rename => switch (u.entry.release(x, y, now_ms, true)) {
                .save => {
                    if (store.rename(u.sel, u.entry.name())) u.changed = true;
                    u.screen = .list;
                    return .none;
                },
                .back => {
                    u.screen = .list;
                    return .none;
                },
                .none => return .none,
            },
            .remove => {
                if (tap(hit_close, d, up)) return .close;
                if (tap(btn_cancel, d, up)) u.screen = .list;
                if (tap(btn_remove, d, up)) {
                    store.remove(u.sel, now_ms);
                    u.changed = true;
                    u.screen = .list;
                }
                return .none;
            },
            .pair => {
                const p = &(u.pair orelse return .none);
                const a = p.release(x, y, now_ms, store);
                if (p.changed) {
                    p.changed = false;
                    u.changed = true;
                }
                if (a == .close or a == .done) {
                    u.pair = null;
                    u.screen = .list;
                }
                return if (a == .done) .home else .none;
            },
            .clear => {
                if (tap(hit_close, d, up)) return .close;
                if (tap(btn_cancel, d, up)) u.screen = .list;
                if (tap(btn_remove, d, up)) {
                    store.clearHistory();
                    u.cleared = true;
                    u.screen = .list;
                }
                return .none;
            },
        }
    }

    fn isDown(u: *const Ui, r: Rect) bool {
        const d = u.down orelse return false;
        return r.has(d) and r.has(u.at);
    }
};

// ---- drawing ------------------------------------------------------------------

/// "2 min ago", "3 h ago", "now". `now_s` and `at_s` are Unix seconds.
pub fn ago(buf: []u8, now_s: i64, at_s: i64) []const u8 {
    const a = @max(now_s - at_s, 0);
    return (if (a < 60)
        std.fmt.bufPrint(buf, "now", .{})
    else if (a < 3600)
        std.fmt.bufPrint(buf, "{d} min ago", .{@divTrunc(a, 60)})
    else if (a < 2 * 86400)
        std.fmt.bufPrint(buf, "{d} h ago", .{@divTrunc(a, 3600)})
    else
        std.fmt.bufPrint(buf, "{d} days ago", .{@divTrunc(a, 86400)})) catch "";
}

pub fn draw(u: *const Ui, c: Canvas, now_ms: i64, now_s: i64, store: *const sensors.Store) void {
    switch (u.screen) {
        .list => drawList(u, c, now_s, store),
        .rename => u.entry.draw(c, "Change label", pairing.name_hint, true, now_ms),
        .remove => drawRemove(u, c, store),
        .clear => drawClear(u, c),
        .pair => if (u.pair) |*p| pairing.draw(p, c, now_ms, store),
    }
}

fn drawList(u: *const Ui, c: Canvas, now_s: i64, store: *const sensors.Store) void {
    c.clear(BG);
    ui.header(c, "Sensors");
    ui.button(c, ui.btn_close, "Close", TEXT, u.isDown(hit_close));
    const np = pages(store.n);
    const pg = @min(u.page, np - 1);
    const first = pg * per_page;
    for (store.list()[first..@min(first + per_page, store.n)], 0..) |*x, k| {
        const r = rowRect(k);
        c.fill(16, r.y + r.h - 1, W - 32, 1, EDGE);
        _ = ui.label(c, fonts.t24, 24, r.y + 10, x.name.get(), 400, TEXT, false);
        var lb: [96]u8 = undefined;
        var rb: [48]u8 = undefined;
        var ab: [24]u8 = undefined;
        var bb: [24]u8 = undefined;
        const line = if (x.at_s > 0)
            std.fmt.bufPrint(&lb, "{s}  {s}{s}", .{
                pairing.readingText(&rb, x.last),
                ago(&ab, now_s, x.at_s),
                if (x.last.battery) |b| std.fmt.bufPrint(&bb, "  battery {d} %", .{b}) catch "" else "",
            }) catch ""
        else
            "No reading yet";
        const old = x.at_s == 0 or now_s - x.at_s > sensors.stale_s;
        // c.text, not ui.label: the line has a degree sign, and it fits.
        _ = c.text(fonts.t16, 26, r.y + 44, line, 1, if (old) WARN else DIM);
        ui.button(c, renameRect(k), "Change label", ACCENT, u.isDown(renameRect(k)));
        ui.button(c, removeRect(k), "Remove", BAD, u.isDown(removeRect(k)));
    }
    if (np > 1) {
        ui.button(c, prev_rect, "<", ACCENT, u.isDown(prev_rect));
        ui.button(c, next_rect, ">", ACCENT, u.isDown(next_rect));
        var pb: [16]u8 = undefined;
        const pt = std.fmt.bufPrint(&pb, "{d} of {d}", .{ pg + 1, np }) catch "";
        _ = c.text(fonts.t16, next_rect.x + next_rect.w - cv.textWidth(fonts.t16, pt, 1), prev_rect.y - 18, pt, 1, DIM);
    }
    // "Add sensor" at the same place on each page.
    const r = addRect(store.n);
    if (store.full()) {
        var fb: [80]u8 = undefined;
        const t = std.fmt.bufPrint(&fb, "This tablet has {d} sensors. Remove one to add another.", .{sensors.max_sensors}) catch "";
        _ = c.text(fonts.t16, 24, r.y + 28, t, 1, DIM);
        drawClearButton(u, c, store);
        return;
    }
    if (u.isDown(r)) c.fill(r.x, r.y, r.w, r.h - 1, KEY);
    _ = c.text(fonts.t32, 24, r.y + 10, "+ Add sensor", 1, ACCENT);
    _ = c.text(fonts.t16, 26, r.y + 48, "You need to remove the back cover from the sensor.", 1, DIM);
    drawClearButton(u, c, store);
}

fn drawClearButton(u: *const Ui, c: Canvas, store: *const sensors.Store) void {
    if (store.n == 0) return;
    ui.button(c, clear_rect, "Delete all readings on this tablet", BAD, u.isDown(clear_rect));
}

fn drawClear(u: *const Ui, c: Canvas) void {
    c.clear(BG);
    ui.header(c, "Sensors");
    ui.button(c, ui.btn_close, "Close", TEXT, u.isDown(hit_close));
    _ = c.text(fonts.t32, 64, 140, "Delete all readings?", 1, TEXT);
    _ = c.text(fonts.t24, 64, 204, "This cannot be undone.", 1, DIM);
    ui.button(c, btn_cancel, "Cancel", TEXT, u.isDown(btn_cancel));
    ui.button(c, btn_remove, "Delete", BAD, u.isDown(btn_remove));
}

fn drawRemove(u: *const Ui, c: Canvas, store: *const sensors.Store) void {
    c.clear(BG);
    ui.header(c, "Sensors");
    ui.button(c, ui.btn_close, "Close", TEXT, u.isDown(hit_close));
    const name = if (u.sel < store.n) store.items[u.sel].name.get() else "";
    var b: [64]u8 = undefined;
    const t = std.fmt.bufPrint(&b, "Remove {s}?", .{name}) catch "Remove?";
    _ = ui.label(c, fonts.t32, 64, 140, t, 680, TEXT, false);
    _ = c.text(fonts.t24, 64, 204, "The tablet stops showing this sensor,", 1, DIM);
    _ = c.text(fonts.t24, 64, 238, "and forgets its readings.", 1, DIM);
    ui.button(c, btn_cancel, "Cancel", TEXT, u.isDown(btn_cancel));
    ui.button(c, btn_remove, "Remove", BAD, u.isDown(btn_remove));
}

// ---- tests ----------------------------------------------------------------------

const testing = std.testing;

fn tapAt(u: *Ui, p: [2]i32, store: *sensors.Store) Action {
    u.press(p[0], p[1], 0);
    return u.release(p[0], p[1], 0, store);
}

fn centre(r: Rect) [2]i32 {
    return .{ r.x + @divTrunc(r.w, 2), r.y + @divTrunc(r.h, 2) };
}

test "sensors screen: Add, Change label, Remove with a confirm step, Close" {
    var store: sensors.Store = .{};
    var u = Ui.open(0);
    try testing.expectEqual(Action.add, tapAt(&u, centre(rowRect(0)), &store));
    _ = store.add(sensors.parseId("a8032ab636ec").?, "Sensor 1", "10.0.0.5");
    _ = store.add(sensors.parseId("a8032ab636ed").?, "Sensor 2", "10.0.0.5");
    try testing.expectEqual(Action.none, tapAt(&u, centre(rowRect(0)), &store));
    try testing.expectEqual(Action.add, tapAt(&u, centre(addRect(store.n)), &store));
    // Rename the second sensor: delete one letter, Save.
    _ = tapAt(&u, centre(renameRect(1)), &store);
    try testing.expect(u.screen == .rename and u.sel == 1);
    _ = tapAt(&u, .{ 740, ui.kb_y + 3 * 50 + 20 }, &store);
    _ = tapAt(&u, .{ 700, 20 }, &store);
    try testing.expect(u.screen == .list and u.changed);
    try testing.expectEqualStrings("Sensor", store.items[1].name.get());
    // Remove: Cancel keeps it, Remove removes it.
    u.changed = false;
    _ = tapAt(&u, centre(removeRect(0)), &store);
    try testing.expect(u.screen == .remove);
    _ = tapAt(&u, centre(btn_cancel), &store);
    try testing.expect(u.screen == .list and store.n == 2 and !u.changed);
    _ = tapAt(&u, centre(removeRect(0)), &store);
    _ = tapAt(&u, centre(btn_remove), &store);
    try testing.expect(u.screen == .list and store.n == 1 and u.changed);
    try testing.expectEqualStrings("Sensor", store.items[0].name.get());
    try testing.expectEqual(Action.close, tapAt(&u, .{ 760, 20 }, &store));
}

test "sensors screen: the rows fit, a full store has no Add, idle only on the list" {
    var store: sensors.Store = .{};
    var k: usize = 1;
    while (!store.full()) : (k += 1) {
        var ib: [12]u8 = undefined;
        _ = std.fmt.bufPrint(&ib, "{x:0>12}", .{k}) catch unreachable;
        _ = store.add(sensors.parseId(&ib).?, "x", "");
    }
    var f = Ui.open(0);
    try testing.expectEqual(Action.none, tapAt(&f, centre(addRect(store.n)), &store));
    try testing.expect(add_rect.y + row_h <= H);
    try testing.expect(prev_rect.y + prev_rect.h <= H and prev_rect.h >= 44);
    // The page buttons: the next page shows sensors 5 to 8, and Rename
    // on its first row is sensor 5.
    _ = tapAt(&f, centre(next_rect), &store);
    try testing.expectEqual(@as(usize, 1), f.page);
    _ = tapAt(&f, centre(renameRect(0)), &store);
    try testing.expectEqual(@as(usize, per_page), f.sel);
    f.screen = .list;
    _ = tapAt(&f, centre(prev_rect), &store);
    _ = tapAt(&f, centre(prev_rect), &store);
    try testing.expectEqual(pages(store.n) - 1, f.page);
    var u = Ui.open(0);
    try testing.expect(u.idle(idle_ms));
    u.startPair(null, "", 0);
    try testing.expect(!u.idle(idle_ms * 10));
    try testing.expect(u.idle(pair_idle_ms));
    u.pair.?.phase = .connecting;
    try testing.expect(!u.idle(pair_idle_ms * 10) and u.offHome());
}

test "sensors screen: each screen draws" {
    var pixels: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &pixels, .width = W, .height = H, .stride = W };
    var store: sensors.Store = .{};
    var u = Ui.open(0);
    draw(&u, c, 0, 1000, &store);
    _ = store.add(sensors.parseId("a8032ab636ec").?, "Kitchen", "10.0.0.5");
    store.record(0, .{ .t = 21.4, .h = 48, .battery = 90 }, 900, "");
    for (std.enums.values(Screen)) |s| {
        u.screen = s;
        if (s == .pair) u.startPair(null, "", 0);
        draw(&u, c, 0, 1000, &store);
    }
    var b: [24]u8 = undefined;
    try testing.expectEqualStrings("now", ago(&b, 100, 90));
    try testing.expectEqualStrings("2 min ago", ago(&b, 200, 60));
    try testing.expectEqualStrings("3 h ago", ago(&b, 3 * 3600 + 5, 0));
    try testing.expectEqualStrings("4 days ago", ago(&b, 4 * 86400, 0));
}

test "sensors screen: delete all readings with a confirm step; Done after a pairing goes home" {
    var store: sensors.Store = .{};
    var u = Ui.open(0);
    // No sensors: no button.
    _ = tapAt(&u, centre(clear_rect), &store);
    try testing.expect(u.screen == .list);
    try testing.expect(clear_rect.y + clear_rect.h <= H and clear_rect.h >= 44);
    try testing.expect(add_rect.y + add_rect.h <= clear_rect.y);
    _ = store.add(sensors.parseId("a8032ab636ec").?, "Kitchen", "10.0.0.5");
    store.record(0, .{ .t = 20.5, .h = 50 }, 1_800_000_000, "10.0.0.9");
    _ = tapAt(&u, centre(clear_rect), &store);
    try testing.expect(u.screen == .clear);
    _ = tapAt(&u, centre(btn_cancel), &store);
    try testing.expect(u.screen == .list and store.items[0].at_s > 0 and !u.cleared);
    _ = tapAt(&u, centre(clear_rect), &store);
    _ = tapAt(&u, centre(btn_remove), &store);
    try testing.expect(u.screen == .list and store.items[0].at_s == 0 and u.cleared);
    try testing.expectEqual(@as(usize, 1), store.n);
    // The Done button of a pairing.
    u.startPair(.{}, "10.0.0.5", 0);
    u.pair.?.phase = .done;
    try testing.expectEqual(Action.home, tapAt(&u, .{ 400, 400 }, &store));
    try testing.expect(u.screen == .list and u.pair == null);
}
