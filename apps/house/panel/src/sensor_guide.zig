//! The sensor guide: a short animation that shows where the pairing button
//! (SW1) of the Shelly H&T Gen3 is (REQ-HOUSE-032). The "Add sensor" flow
//! uses it later.
//!
//! 4 frames, `frame_ms` each: the front of the sensor, the sensor turned,
//! the back cover off, and the inside with a red circle and a red arrow on
//! SW1. The animation plays once, then holds on the last frame. A tap on
//! the screen (not on Close) plays it again.
//!
//! The art is in `art/sensor-guide-N.svg`. `tools/svg2zig.mjs` makes the
//! pixel data in `sensor_guide_art.zig` and `sensor_guide_art.bin`.
//!
//! This file has no I/O: main.zig gives the touch events and the time.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");
const ui = @import("setup.zig");
const art = @import("sensor_guide_art.zig");

const Canvas = cv.Canvas;
const Rect = ui.Rect;

const W = ui.W;
const H = ui.H;

// The colours of view.zig.
const BG: u32 = 0x000000;
const TEXT: u32 = 0xe8eaec;
const DIM: u32 = 0x87909a;
const EDGE: u32 = 0x1f262d;
const RED: u32 = 0xe2312b;

pub const n_frames = art.offsets.len - 1;
/// Each frame shows for this time. The last frame then stays.
pub const frame_ms: i64 = 1200;
/// The side of a frame in pixels.
pub const size: i32 = art.size;
/// The top left corner of the frame on the screen.
pub const art_x: i32 = (W - size) / 2;
pub const art_y: i32 = ui.header_h + 10;

/// The text under each frame.
pub const captions = [n_frames][]const u8{
    "1. The front of the sensor.",
    "2. Turn the sensor.",
    "3. Remove the back cover.",
    "4. Press SW1, above the USB-C socket.",
};

/// The tap area of Close: the same as on the other panel screens
/// (REQ-HOUSE-021).
const hit_close: Rect = .{ .x = 640, .y = 0, .w = 160, .h = 56 };

pub const Action = enum { none, close };

/// The frame (0 to n_frames - 1) at `elapsed_ms` after the start.
pub fn frameAt(elapsed_ms: i64) usize {
    if (elapsed_ms <= 0) return 0;
    const k: usize = @intCast(@divTrunc(elapsed_ms, frame_ms));
    return @min(k, n_frames - 1);
}

pub const Guide = struct {
    start_ms: i64,
    down: ?[2]i32 = null,
    at: [2]i32 = .{ 0, 0 },

    pub fn open(now_ms: i64) Guide {
        return .{ .start_ms = now_ms };
    }

    /// Play the animation again from the first frame.
    pub fn replay(g: *Guide, now_ms: i64) void {
        g.start_ms = now_ms;
    }

    pub fn frame(g: *const Guide, now_ms: i64) usize {
        return frameAt(now_ms - g.start_ms);
    }

    /// True when the animation holds on the last frame.
    pub fn holding(g: *const Guide, now_ms: i64) bool {
        return now_ms - g.start_ms >= (n_frames - 1) * frame_ms;
    }

    pub fn press(g: *Guide, x: i32, y: i32) void {
        g.down = .{ x, y };
        g.at = .{ x, y };
    }

    pub fn move(g: *Guide, x: i32, y: i32) void {
        if (g.down != null) g.at = .{ x, y };
    }

    /// Close is a press and a release on Close. Each other tap plays the
    /// animation again.
    pub fn release(g: *Guide, x: i32, y: i32, now_ms: i64) Action {
        const d = g.down orelse return .none;
        g.down = null;
        if (hit_close.has(d)) return if (hit_close.has(.{ x, y })) .close else .none;
        g.replay(now_ms);
        return .none;
    }

    fn closeDown(g: *const Guide) bool {
        const d = g.down orelse return false;
        return hit_close.has(d) and hit_close.has(g.at);
    }
};

/// Draw the whole screen.
pub fn draw(g: *const Guide, c: Canvas, now_ms: i64) void {
    c.clear(BG);
    ui.header(c, "Find the pairing button");
    ui.button(c, ui.btn_close, "Close", TEXT, g.closeDown());
    const k = g.frame(now_ms);
    drawFrame(c, k, art_x, art_y);
    // One dot for each frame: the frame now is red.
    const dots_y = art_y + size + 12;
    for (0..n_frames) |i| {
        const x = W / 2 - 30 + @as(i32, @intCast(i)) * 20;
        c.fill(x - 4, dots_y, 8, 8, if (i == k) RED else EDGE);
    }
    const t = captions[k];
    _ = c.text(fonts.t24, @divTrunc(W - cv.textWidth(fonts.t24, t, 1), 2), dots_y + 18, t, 1, TEXT);
    if (g.holding(now_ms)) {
        const h = "Tap to see it again.";
        _ = c.text(fonts.t16, @divTrunc(W - cv.textWidth(fonts.t16, h, 1), 2), dots_y + 46, h, 1, DIM);
    }
}

/// Draw frame `k` with its top left corner at (x, y).
pub fn drawFrame(c: Canvas, k: usize, x: i32, y: i32) void {
    const runs = art.data[art.offsets[k]..art.offsets[k + 1]];
    var px: i32 = 0;
    var py: i32 = 0;
    var i: usize = 0;
    while (i + 1 < runs.len) : (i += 2) {
        const n: i32 = @as(i32, runs[i]) + 1;
        c.fill(x + px, y + py, n, 1, art.palette[runs[i + 1]]);
        px += n;
        if (px >= size) {
            px = 0;
            py += 1;
        }
    }
}

// ---- tests ----------------------------------------------------------------------

test "sensor guide: frames 1 to 4 at 1.2 s each, then frame 4 stays" {
    try std.testing.expectEqual(4, n_frames);
    try std.testing.expectEqual(0, frameAt(-5));
    try std.testing.expectEqual(0, frameAt(0));
    try std.testing.expectEqual(0, frameAt(1199));
    try std.testing.expectEqual(1, frameAt(1200));
    try std.testing.expectEqual(2, frameAt(2400));
    try std.testing.expectEqual(2, frameAt(3599));
    try std.testing.expectEqual(3, frameAt(3600));
    try std.testing.expectEqual(3, frameAt(60 * 60 * 1000));
}

test "sensor guide: a tap plays it again from frame 1, Close closes" {
    var g = Guide.open(1000);
    try std.testing.expectEqual(0, g.frame(1000));
    try std.testing.expect(!g.holding(1000 + 3599));
    try std.testing.expect(g.holding(1000 + 3600));
    try std.testing.expectEqual(3, g.frame(20_000));
    g.press(300, 300);
    try std.testing.expectEqual(Action.none, g.release(300, 300, 20_000));
    try std.testing.expectEqual(0, g.frame(20_000));
    try std.testing.expectEqual(1, g.frame(21_200));
    try std.testing.expectEqual(3, g.frame(23_600));
    // A press on Close that moves off it does nothing.
    g.press(760, 20);
    g.move(300, 300);
    try std.testing.expectEqual(Action.none, g.release(300, 300, 30_000));
    try std.testing.expectEqual(3, g.frame(30_000));
    g.press(760, 20);
    try std.testing.expectEqual(Action.close, g.release(760, 20, 30_000));
}

test "sensor guide: each frame fills its square, row by row" {
    for (0..n_frames) |k| {
        const runs = art.data[art.offsets[k]..art.offsets[k + 1]];
        try std.testing.expect(runs.len % 2 == 0);
        var px: i32 = 0;
        var total: i32 = 0;
        var i: usize = 0;
        while (i < runs.len) : (i += 2) {
            try std.testing.expect(runs[i + 1] < art.palette.len);
            px += @as(i32, runs[i]) + 1;
            total += @as(i32, runs[i]) + 1;
            // A run does not go past the end of a row.
            try std.testing.expect(px <= size);
            if (px == size) px = 0;
        }
        try std.testing.expectEqual(size * size, total);
    }
}

test "sensor guide: the screen fits, and the last frame has the red marks" {
    var pixels: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &pixels, .width = W, .height = H, .stride = W };
    var g = Guide.open(0);
    draw(&g, c, 0);
    try std.testing.expect(art_y + size + 12 + 46 + 16 <= H);
    var red: usize = 0;
    for (pixels[@intCast(art_y * W)..@intCast((art_y + size) * W)]) |p| red += @intFromBool(p == RED);
    try std.testing.expectEqual(0, red);
    draw(&g, c, 3 * frame_ms);
    for (pixels[@intCast(art_y * W)..@intCast((art_y + size) * W)]) |p| red += @intFromBool(p == RED);
    try std.testing.expect(red > 500);
}
