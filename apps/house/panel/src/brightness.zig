//! The screen brightness: 5 steps (REQ-HOUSE-033), and full brightness
//! for 30 s after a tap (REQ-HOUSE-039).
//!
//! The tablet has a PWM backlight (`pwm-backlight` in the device tree).
//! The kernel shows it at `/sys/class/backlight/backlight`: `brightness`
//! is 0 to `max_brightness` (10 on a netthings tablet), and 0 is dark.
//! Step 1 is the lowest step, and it is never 0, so the screen never goes
//! dark. Step 5 is `max_brightness`.
//!
//! The settings menu (menu.zig) shows this screen. Tap a box, or move a
//! finger along the boxes, to set the step. The screen changes at once.
//! Below the boxes, a tick box turns the tap boost on or off.
//!
//! This file has no I/O: main.zig writes the backlight and keeps the step
//! and the tick box in `/cfg/panel-brightness`.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");
const ui = @import("setup.zig");

const Canvas = cv.Canvas;
const Rect = ui.Rect;

const W = ui.W;
const H = ui.H;

// The colours of view.zig.
const CARD: u32 = 0x0d1115;
const EDGE: u32 = 0x1f262d;
const KEY: u32 = 0x1a2027;
const TEXT: u32 = 0xe8eaec;
const DIM: u32 = 0x87909a;
const ACCENT: u32 = 0x4fb3ff;

pub const steps: u8 = 5;

/// The backlight values of the steps, in tenths of the maximum. The low
/// steps are close together: the eye sees a small change at a low level.
const tenths = [steps]u32{ 1, 2, 4, 7, 10 };

/// The backlight value of `step` (1 to steps), for a backlight of 0 to
/// `max`. It is never 0, so the screen never goes dark. With max 10:
/// 1, 2, 4, 7, 10.
pub fn level(step: u8, max: u32) u32 {
    const s: usize = std.math.clamp(step, 1, steps);
    return @max(1, (max * tenths[s - 1] + 5) / 10);
}

/// The step with the backlight value nearest to `value` (0 to `max`).
pub fn stepOf(value: u32, max: u32) u8 {
    if (max == 0) return steps;
    const v = @min(value, max);
    var best: u8 = 1;
    var s: u8 = 2;
    while (s <= steps) : (s += 1) {
        const d = @max(level(s, max), v) - @min(level(s, max), v);
        const db = @max(level(best, max), v) - @min(level(best, max), v);
        if (d < db) best = s;
    }
    return best;
}

/// What the file in /cfg keeps: line 1 is the step, line 2 is "boost on"
/// or "boost off". An old file has line 1 only: the boost is then on.
pub const Saved = struct { step: u8, boost: bool = true };

/// The settings in the text of the file in /cfg. Null when line 1 is not
/// a step.
pub fn parse(text: []const u8) ?Saved {
    var lines = std.mem.splitScalar(u8, text, '\n');
    const first = std.mem.trim(u8, lines.first(), " \r\t");
    const s = std.fmt.parseInt(u8, first, 10) catch return null;
    if (s < 1 or s > steps) return null;
    const second = std.mem.trim(u8, lines.next() orelse "", " \r\t");
    return .{ .step = s, .boost = !std.mem.eql(u8, second, "boost off") };
}

/// The text of the file in /cfg.
pub fn format(buf: []u8, saved: Saved) []const u8 {
    return std.fmt.bufPrint(buf, "{d}\nboost {s}\n", .{ saved.step, if (saved.boost) "on" else "off" }) catch "";
}

/// The time at full brightness after the last tap.
pub const boost_ms: i64 = 30 * 1000;

/// Full brightness for `boost_ms` after the last tap (REQ-HOUSE-039).
pub const Boost = struct {
    /// The tick box.
    on: bool = true,
    /// The boost stops at this time.
    until_ms: i64 = 0,

    /// A finger touched the screen.
    pub fn tap(b: *Boost, now_ms: i64) void {
        if (b.on) b.until_ms = now_ms + boost_ms;
    }

    /// Stop the boost now: show the chosen step.
    pub fn stop(b: *Boost) void {
        b.until_ms = 0;
    }

    /// The backlight value now for the chosen `step`.
    pub fn backlight(b: *const Boost, step: u8, max: u32, now_ms: i64) u32 {
        return if (b.on and now_ms < b.until_ms) max else level(step, max);
    }
};

// ---- layout -------------------------------------------------------------------

const box_w = 136;
const box_gap = 16;
const n_steps: i32 = steps;
const box_x0 = (W - n_steps * box_w - (n_steps - 1) * box_gap) / 2;
const box_y = 112;
const box_h = 168;

/// The box of `step` (1 to steps).
pub fn boxRect(step: u8) Rect {
    const k: i32 = step - 1;
    return .{ .x = box_x0 + k * (box_w + box_gap), .y = box_y, .w = box_w, .h = box_h };
}

/// The tap area of the boxes: the full width, and more height than the
/// boxes, so a finger that is a bit off still sets a step.
const hit_boxes: Rect = .{ .x = 0, .y = box_y - 24, .w = W, .h = box_h + 48 };

/// The step under `p`, or null.
pub fn stepAt(p: [2]i32) ?u8 {
    if (!hit_boxes.has(p)) return null;
    const k = @divTrunc(p[0] - box_x0 + box_gap / 2, box_w + box_gap);
    return @intCast(std.math.clamp(k, 0, n_steps - 1) + 1);
}

/// The tick box row, below the boxes and their labels.
pub const tick_row: Rect = .{ .x = box_x0, .y = 364, .w = W - 2 * box_x0, .h = 80 };
const tick_box = 44;

/// True when `p` is on the tick box row. The row is the tap target.
pub fn tickAt(p: [2]i32) bool {
    return tick_row.has(p);
}

// ---- drawing ------------------------------------------------------------------

/// Draw the screen, below the header that menu.zig draws. `boost` is the
/// tick box, and `tick_down` is true while a finger is on its row.
pub fn draw(c: Canvas, step: u8, pressed: ?u8, boost: bool, tick_down: bool) void {
    const t = "Tap a box to make the screen dimmer or brighter.";
    _ = c.text(fonts.t24, @divTrunc(W - cv.textWidth(fonts.t24, t, 1), 2), 72, t, 1, TEXT);
    var s: u8 = 1;
    while (s <= steps) : (s += 1) {
        const r = boxRect(s);
        const on = s == step;
        c.fill(r.x, r.y, r.w, r.h, if (pressed == s) KEY else CARD);
        c.outline(r.x, r.y, r.w, r.h, if (on) ACCENT else EDGE);
        if (on) c.outline(r.x + 1, r.y + 1, r.w - 2, r.h - 2, ACCENT);
        if (on) c.outline(r.x + 2, r.y + 2, r.w - 4, r.h - 4, ACCENT);
        // The number, then one bar for each step: the bars up to this
        // step are lit.
        const nb = [1]u8{'0' + s};
        const n: []const u8 = &nb;
        _ = c.text(fonts.t32, r.x + @divTrunc(r.w - cv.textWidth(fonts.t32, n, 1), 2), r.y + 20, n, 1, if (on) ACCENT else TEXT);
        var i: u8 = 0;
        while (i < steps) : (i += 1) {
            const bh: i32 = 16 + @as(i32, i) * 16;
            const bx = r.x + 18 + @as(i32, i) * 21;
            c.fill(bx, r.y + r.h - 24 - bh, 16, bh, if (i < s) (if (on) ACCENT else TEXT) else EDGE);
        }
    }
    const y = box_y + box_h + 16;
    _ = c.text(fonts.t24, box_x0, y, "Dimmer", 1, DIM);
    const b = "Brighter";
    _ = c.text(fonts.t24, W - box_x0 - cv.textWidth(fonts.t24, b, 1), y, b, 1, DIM);

    // The tick box, then its text on two lines.
    const r = tick_row;
    c.fill(r.x, r.y, r.w, r.h, if (tick_down) KEY else CARD);
    c.outline(r.x, r.y, r.w, r.h, EDGE);
    const bx = r.x + 18;
    const by = r.y + @divTrunc(r.h - tick_box, 2);
    c.outline(bx, by, tick_box, tick_box, if (boost) ACCENT else TEXT);
    c.outline(bx + 1, by + 1, tick_box - 2, tick_box - 2, if (boost) ACCENT else TEXT);
    if (boost) {
        c.fill(bx + 2, by + 2, tick_box - 4, tick_box - 4, ACCENT);
        tick(c, bx, by, CARD);
    }
    const tx = bx + tick_box + 20;
    _ = c.text(fonts.t24, tx, r.y + 12, "Go to full brightness for 30 seconds", 1, TEXT);
    _ = c.text(fonts.t24, tx, r.y + 42, "when the screen is tapped", 1, TEXT);
}

/// A tick mark in a tick_box square at x, y.
fn tick(c: Canvas, x: i32, y: i32, color: u32) void {
    // The short leg, down to the right, then the long leg, up to the right.
    var i: i32 = 0;
    while (i < 10) : (i += 1) c.fill(x + 9 + i, y + 21 + i, 5, 5, color);
    i = 0;
    while (i < 20) : (i += 1) c.fill(x + 18 + i, y + 30 - i, 5, 5, color);
}

// ---- tests ----------------------------------------------------------------------

test "brightness: 5 steps, the lowest step is not dark" {
    // A netthings tablet: max_brightness 10.
    try std.testing.expectEqual(1, level(1, 10));
    try std.testing.expectEqual(2, level(2, 10));
    try std.testing.expectEqual(4, level(3, 10));
    try std.testing.expectEqual(7, level(4, 10));
    try std.testing.expectEqual(10, level(5, 10));
    // Other ranges: never 0, and step 5 is the maximum.
    for ([_]u32{ 1, 2, 3, 7, 10, 100, 255 }) |max| {
        var s: u8 = 1;
        while (s <= steps) : (s += 1) {
            try std.testing.expect(level(s, max) >= 1);
            try std.testing.expect(level(s, max) <= max);
            if (s > 1) try std.testing.expect(level(s, max) >= level(s - 1, max));
        }
        try std.testing.expectEqual(max, level(steps, max));
    }
    // A bad step is clamped.
    try std.testing.expectEqual(1, level(0, 10));
    try std.testing.expectEqual(10, level(9, 10));
}

test "brightness: the step of a backlight value" {
    // The default of the device tree, 8 of 10, is step 4.
    try std.testing.expectEqual(4, stepOf(8, 10));
    try std.testing.expectEqual(1, stepOf(0, 10));
    try std.testing.expectEqual(5, stepOf(10, 10));
    try std.testing.expectEqual(5, stepOf(99, 10));
    var s: u8 = 1;
    while (s <= steps) : (s += 1) try std.testing.expectEqual(s, stepOf(level(s, 10), 10));
}

test "brightness: the file in /cfg, old and new" {
    // An old file: the step only. The boost is on.
    try std.testing.expectEqual(Saved{ .step = 3, .boost = true }, parse("3\n").?);
    try std.testing.expectEqual(Saved{ .step = 1, .boost = true }, parse(" 1 ").?);
    // A new file: the step and the tick box.
    try std.testing.expectEqual(Saved{ .step = 2, .boost = false }, parse("2\nboost off\n").?);
    try std.testing.expectEqual(Saved{ .step = 5, .boost = true }, parse("5\nboost on\n").?);
    try std.testing.expectEqual(Saved{ .step = 2, .boost = false }, parse("2\r\nboost off\r\n").?);
    // Bad files.
    try std.testing.expectEqual(null, parse("0"));
    try std.testing.expectEqual(null, parse("6"));
    try std.testing.expectEqual(null, parse(""));
    try std.testing.expectEqual(null, parse("bright"));
    // What format writes, parse reads.
    var b: [32]u8 = undefined;
    for ([_]Saved{ .{ .step = 1, .boost = false }, .{ .step = 4, .boost = true } }) |v| {
        try std.testing.expectEqual(v, parse(format(&b, v)).?);
    }
    try std.testing.expectEqualStrings("1\nboost off\n", format(&b, .{ .step = 1, .boost = false }));
}

test "brightness: full brightness for 30 s after the last tap" {
    var b: Boost = .{};
    // No tap yet: the chosen step.
    try std.testing.expectEqual(1, b.backlight(1, 10, 0));
    b.tap(1000);
    try std.testing.expectEqual(10, b.backlight(1, 10, 1000));
    try std.testing.expectEqual(10, b.backlight(1, 10, 1000 + boost_ms - 1));
    try std.testing.expectEqual(1, b.backlight(1, 10, 1000 + boost_ms));
    // A second tap starts the 30 s again.
    b.tap(20_000);
    try std.testing.expectEqual(10, b.backlight(2, 10, 1000 + boost_ms));
    try std.testing.expectEqual(10, b.backlight(2, 10, 20_000 + boost_ms - 1));
    try std.testing.expectEqual(2, b.backlight(2, 10, 20_000 + boost_ms));
    // Stop: the chosen step at once.
    b.tap(60_000);
    b.stop();
    try std.testing.expectEqual(4, b.backlight(3, 10, 60_001));
    // With the tick box off, a tap does not change the backlight.
    b.on = false;
    b.tap(70_000);
    try std.testing.expectEqual(1, b.backlight(1, 10, 70_001));
    // A boost that is running stops when the tick box goes off.
    b.on = true;
    b.tap(80_000);
    b.on = false;
    try std.testing.expectEqual(1, b.backlight(1, 10, 80_001));
}

test "brightness: each box is a tap target, and the screen fits" {
    var s: u8 = 1;
    while (s <= steps) : (s += 1) {
        const r = boxRect(s);
        try std.testing.expectEqual(s, stepAt(.{ r.x + 4, r.y + 4 }).?);
        try std.testing.expectEqual(s, stepAt(.{ r.x + r.w - 4, r.y + r.h - 4 }).?);
        try std.testing.expect(r.x >= 0 and r.x + r.w <= W);
        try std.testing.expect(!tickAt(.{ r.x + 4, r.y + r.h - 4 }));
    }
    // The edges of the screen are the first and the last step.
    try std.testing.expectEqual(1, stepAt(.{ 0, box_y + 50 }).?);
    try std.testing.expectEqual(steps, stepAt(.{ W - 1, box_y + 50 }).?);
    // Not in the header, and not on the tick box.
    try std.testing.expectEqual(null, stepAt(.{ 400, 20 }));
    try std.testing.expectEqual(null, stepAt(.{ 400, tick_row.y + 10 }));
    try std.testing.expect(tickAt(.{ 400, tick_row.y + 10 }));
    // The labels are above the tick box, and the tick box is on the screen.
    try std.testing.expect(box_y + box_h + 16 + 24 <= tick_row.y);
    try std.testing.expect(tick_row.y + tick_row.h <= H - 16);
}
