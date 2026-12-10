//! The screen brightness: 5 steps (REQ-HOUSE-033).
//!
//! The tablet has a PWM backlight (`pwm-backlight` in the device tree).
//! The kernel shows it at `/sys/class/backlight/backlight`: `brightness`
//! is 0 to `max_brightness` (10 on a netthings tablet), and 0 is dark.
//! Step 1 is the lowest step, and it is never 0, so the screen never goes
//! dark. Step 5 is `max_brightness`.
//!
//! The settings menu (menu.zig) shows this screen. Tap a box, or move a
//! finger along the boxes, to set the step. The screen changes at once.
//!
//! This file has no I/O: main.zig writes the backlight and keeps the step
//! in `/cfg/panel-brightness`.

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

/// The backlight value of `step` (1 to steps), for a backlight of 0 to
/// `max`. It is never 0, so the screen never goes dark. With max 10:
/// 2, 4, 6, 8, 10.
pub fn level(step: u8, max: u32) u32 {
    const s: u32 = std.math.clamp(step, 1, steps);
    return @max(1, (max * s + steps / 2) / steps);
}

/// The nearest step to the backlight value `value` (0 to `max`).
pub fn stepOf(value: u32, max: u32) u8 {
    if (max == 0) return steps;
    const s = (@min(value, max) * steps + max / 2) / max;
    return @intCast(std.math.clamp(s, 1, steps));
}

/// The step in the text of the file in /cfg. Null when it is not a step.
pub fn parse(text: []const u8) ?u8 {
    const s = std.fmt.parseInt(u8, std.mem.trim(u8, text, " \n\r\t"), 10) catch return null;
    return if (s >= 1 and s <= steps) s else null;
}

// ---- layout -------------------------------------------------------------------

const box_w = 136;
const box_gap = 16;
const n_steps: i32 = steps;
const box_x0 = (W - n_steps * box_w - (n_steps - 1) * box_gap) / 2;
const box_y = 128;
const box_h = 200;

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

// ---- drawing ------------------------------------------------------------------

/// Draw the screen, below the header that menu.zig draws.
pub fn draw(c: Canvas, step: u8, pressed: ?u8) void {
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
    const k = "The tablet keeps this setting after a restart.";
    _ = c.text(fonts.t16, @divTrunc(W - cv.textWidth(fonts.t16, k, 1), 2), H - 48, k, 1, DIM);
}

// ---- tests ----------------------------------------------------------------------

test "brightness: 5 steps, the lowest step is not dark" {
    // A netthings tablet: max_brightness 10.
    try std.testing.expectEqual(2, level(1, 10));
    try std.testing.expectEqual(4, level(2, 10));
    try std.testing.expectEqual(6, level(3, 10));
    try std.testing.expectEqual(8, level(4, 10));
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
    try std.testing.expectEqual(2, level(0, 10));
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

test "brightness: the file in /cfg" {
    try std.testing.expectEqual(3, parse("3\n").?);
    try std.testing.expectEqual(1, parse(" 1 ").?);
    try std.testing.expectEqual(null, parse("0"));
    try std.testing.expectEqual(null, parse("6"));
    try std.testing.expectEqual(null, parse(""));
    try std.testing.expectEqual(null, parse("bright"));
}

test "brightness: each box is a tap target, and the screen fits" {
    var s: u8 = 1;
    while (s <= steps) : (s += 1) {
        const r = boxRect(s);
        try std.testing.expectEqual(s, stepAt(.{ r.x + 4, r.y + 4 }).?);
        try std.testing.expectEqual(s, stepAt(.{ r.x + r.w - 4, r.y + r.h - 4 }).?);
        try std.testing.expect(r.x >= 0 and r.x + r.w <= W);
    }
    // The edges of the screen are the first and the last step.
    try std.testing.expectEqual(1, stepAt(.{ 0, box_y + 50 }).?);
    try std.testing.expectEqual(steps, stepAt(.{ W - 1, box_y + 50 }).?);
    // Not in the header, and not on the text below.
    try std.testing.expectEqual(null, stepAt(.{ 400, 20 }));
    try std.testing.expectEqual(null, stepAt(.{ 400, H - 20 }));
    try std.testing.expect(box_y + box_h + 16 + 24 <= H - 48);
}
