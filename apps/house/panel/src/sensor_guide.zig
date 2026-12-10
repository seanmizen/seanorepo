//! The sensor guide: a short animation that shows where the pairing button
//! of the Shelly H&T Gen3 is, and what the sensor shows after a press
//! (REQ-HOUSE-032). The button is the small black button on the white
//! board inside the case. The "Add sensor" flow uses the guide later.
//!
//! The screen: a status line at the top, then side by side the animation,
//! a big arrow, and the result picture: the front of the sensor with "SEt"
//! and "AP" on its display. So it says "do this, then you see this".
//!
//! The animation has one camera: the same angle, scale and position in
//! each frame. The front of the sensor, the sensor turns over (3 frames
//! between the front and the back show the way it turns), the flat tip of
//! a screwdriver goes into the slot at the bottom of the back cover and
//! levers it, the cover lifts from the bottom and comes off, then the
//! inside with a red circle and a red arrow on the black button. The
//! caption under the animation shows in each frame. Only the last frame
//! adds "Tap to see the animation again." (REQ-HOUSE-032). The result picture is faint until the last frame. The last
//! frame holds for 8 s, then the animation plays again. A tap on the
//! screen (not on Close) plays it again at once.
//!
//! The art is in `art/sensor-guide-N.svg` and `art/sensor-result.svg`.
//! `tools/svg2zig.mjs` makes the pixel data in `sensor_guide_art.zig` and
//! `sensor_guide_art.bin`.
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
const RED: u32 = 0xe2312b;

pub const n_frames = art.offsets.len - 1;
/// The time of each frame. The key frames show for 1.2 s. The frames
/// between them (the turn, the cover as it lifts) show for less, so the
/// movement is easy to see. The last frame (the button) stays for 8 s,
/// then the animation plays again from the first frame.
pub const frame_ms = [n_frames]i64{ 1200, 350, 350, 350, 1200, 700, 1000, 400, 400, 800, 8000 };
/// The time of the whole animation, once.
pub const cycle_ms: i64 = frameStart(n_frames);
/// The last frame: the red circle and the red arrow on the button.
pub const press_frame = n_frames - 1;

/// The words under the animation, on the last frame only. Sean's words.
pub const caption = "Remove the back cover of the sensor. Press the black button once.";
/// The hint under the caption, on the last frame only.
pub const again = "Tap to see the animation again.";
/// The status line when the screen that opens the guide gives none.
pub const default_status = "Find the button";

/// The side of a frame in pixels.
pub const size: i32 = art.size;
/// The side of the result picture in pixels.
pub const result_size: i32 = art.result_size;
/// The big arrow between the animation and the result picture.
const arrow_w: i32 = 100;
const gap: i32 = 22;
/// The top left corners on the screen: the group is in the middle.
pub const art_x: i32 = @divTrunc(W - (size + gap + arrow_w + gap + result_size), 2);
pub const art_y: i32 = ui.header_h + 12;
const arrow_x: i32 = art_x + size + gap;
pub const result_x: i32 = arrow_x + arrow_w + gap;
pub const result_y: i32 = art_y + @divTrunc(size - result_size, 2);
const caption_y: i32 = art_y + size + 12;
const line_h: i32 = 28;

/// The start of frame `k`, from the start of the animation.
pub fn frameStart(k: usize) i64 {
    var t: i64 = 0;
    for (frame_ms[0..k]) |ms| t += ms;
    return t;
}

/// The tap area of Close: the same as on the other panel screens
/// (REQ-HOUSE-021).
const hit_close: Rect = .{ .x = 640, .y = 0, .w = 160, .h = 56 };

pub const Action = enum { none, close };

/// The frame (0 to n_frames - 1) at `elapsed_ms` after the start.
pub fn frameAt(elapsed_ms: i64) usize {
    if (elapsed_ms <= 0) return 0;
    const e = @mod(elapsed_ms, cycle_ms);
    var t: i64 = 0;
    for (frame_ms[0 .. n_frames - 1], 0..) |ms, k| {
        t += ms;
        if (e < t) return k;
    }
    return n_frames - 1;
}

pub const Guide = struct {
    start_ms: i64,
    /// The text of the status line at the top. A pairing screen sets it.
    status: []const u8 = default_status,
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
        return g.frame(now_ms) == press_frame;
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
    // A long status (for example "Sensor not found. Press the black button
    // once more.") gets the smaller font, so that it stays left of Close.
    if (16 + cv.textWidth(fonts.t32, g.status, 1) <= ui.btn_close.x - 8) {
        ui.header(c, g.status);
    } else {
        ui.header(c, "");
        _ = c.text(fonts.t24, 16, 14, g.status, 1, TEXT);
    }
    ui.button(c, ui.btn_close, "Close", TEXT, g.closeDown());
    const k = g.frame(now_ms);
    drawFrame(c, k, art_x, art_y);
    drawArrow(c, arrow_x, art_y + @divTrunc(size, 2));
    drawImage(c, art.data[art.result_offsets[0]..art.result_offsets[1]], result_size, result_x, result_y, k != press_frame);
    const n = drawCaption(c);
    if (g.holding(now_ms)) {
        _ = c.text(fonts.t16, art_x, caption_y + n * line_h + 6, again, 1, DIM);
    }
}

/// The caption under the animation, from its left edge, in lines of at
/// most `caption_w` pixels, so each sentence of Sean's words gets its own
/// line. Returns the number of lines.
const caption_w: i32 = 456;
fn drawCaption(c: Canvas) i32 {
    const max_w = caption_w;
    var rest: []const u8 = caption;
    var n: i32 = 0;
    while (rest.len > 0) : (n += 1) {
        var end = rest.len;
        // Break at the last space that fits.
        while (cv.textWidth(fonts.t24, rest[0..end], 1) > max_w) {
            end = std.mem.lastIndexOfScalar(u8, rest[0 .. end - 1], ' ') orelse break;
        }
        _ = c.text(fonts.t24, art_x, caption_y + n * line_h, rest[0..end], 1, TEXT);
        rest = std.mem.trimStart(u8, rest[end..], " ");
    }
    return n;
}

/// A big arrow that points right, `arrow_w` long, its middle at y.
fn drawArrow(c: Canvas, x: i32, y: i32) void {
    const shaft: i32 = 22;
    const head: i32 = 44;
    c.fill(x, y - @divTrunc(shaft, 2), arrow_w - head, shaft, TEXT);
    // The head: a triangle, one column at a time.
    var i: i32 = 0;
    while (i < head) : (i += 1) {
        const half = @divTrunc((head - i) * 44, head);
        c.fill(x + arrow_w - head + i, y - half, 1, 2 * half, TEXT);
    }
}

/// Draw frame `k` with its top left corner at (x, y).
pub fn drawFrame(c: Canvas, k: usize, x: i32, y: i32) void {
    drawImage(c, art.data[art.offsets[k]..art.offsets[k + 1]], size, x, y, false);
}

/// Draw an image of `side` x `side` pixels from its runs. `faint` mixes
/// each colour toward the background.
fn drawImage(c: Canvas, runs: []const u8, side: i32, x: i32, y: i32, faint: bool) void {
    var px: i32 = 0;
    var py: i32 = 0;
    var i: usize = 0;
    while (i + 1 < runs.len) : (i += 2) {
        const n: i32 = @as(i32, runs[i]) + 1;
        const col = art.palette[runs[i + 1]];
        c.fill(x + px, y + py, n, 1, if (faint) cv.mix(col, BG, 150) else col);
        px += n;
        if (px >= side) {
            px = 0;
            py += 1;
        }
    }
}

// ---- tests ----------------------------------------------------------------------

test "sensor guide: key frames 1.2 s, the frames between them less, the last frame 8 s, then again" {
    try std.testing.expectEqual(11, n_frames);
    try std.testing.expectEqual(0, frameAt(-5));
    try std.testing.expectEqual(0, frameAt(0));
    try std.testing.expectEqual(0, frameAt(1199));
    try std.testing.expectEqual(1, frameAt(1200));
    try std.testing.expectEqual(1, frameAt(1549));
    try std.testing.expectEqual(2, frameAt(1550));
    try std.testing.expectEqual(4, frameAt(2250));
    try std.testing.expectEqual(5, frameAt(3450));
    try std.testing.expectEqual(5, frameAt(4149));
    try std.testing.expectEqual(6, frameAt(4150));
    try std.testing.expectEqual(8, frameAt(5550));
    try std.testing.expectEqual(9, frameAt(6749));
    try std.testing.expectEqual(10, frameAt(6750));
    try std.testing.expectEqual(10, frameAt(14_749));
    // Then it plays again from frame 1.
    try std.testing.expectEqual(14_750, cycle_ms);
    try std.testing.expectEqual(0, frameAt(14_750));
    try std.testing.expectEqual(1, frameAt(14_750 + 1200));
    try std.testing.expectEqual(10, frameAt(14_750 * 100 + 6750));
    try std.testing.expectEqual(6750, frameStart(press_frame));
    for (0..n_frames) |k| try std.testing.expectEqual(k, frameAt(frameStart(k)));
}

test "sensor guide: a tap plays it again from frame 1, Close closes" {
    var g = Guide.open(1000);
    try std.testing.expectEqual(0, g.frame(1000));
    try std.testing.expect(!g.holding(1000 + 6749));
    try std.testing.expect(g.holding(1000 + 6750));
    try std.testing.expectEqual(press_frame, g.frame(12_000));
    g.press(300, 300);
    try std.testing.expectEqual(Action.none, g.release(300, 300, 12_000));
    try std.testing.expectEqual(0, g.frame(12_000));
    try std.testing.expectEqual(1, g.frame(13_200));
    try std.testing.expectEqual(press_frame, g.frame(18_750));
    // A press on Close that moves off it does nothing.
    g.press(760, 20);
    g.move(300, 300);
    try std.testing.expectEqual(Action.none, g.release(300, 300, 20_000));
    try std.testing.expectEqual(press_frame, g.frame(20_000));
    g.press(760, 20);
    try std.testing.expectEqual(Action.close, g.release(760, 20, 20_000));
}

fn expectFills(runs: []const u8, side: i32) !void {
    try std.testing.expect(runs.len % 2 == 0);
    var px: i32 = 0;
    var total: i32 = 0;
    var i: usize = 0;
    while (i < runs.len) : (i += 2) {
        try std.testing.expect(runs[i + 1] < art.palette.len);
        px += @as(i32, runs[i]) + 1;
        total += @as(i32, runs[i]) + 1;
        // A run does not go past the end of a row.
        try std.testing.expect(px <= side);
        if (px == side) px = 0;
    }
    try std.testing.expectEqual(side * side, total);
}

test "sensor guide: each image fills its square, row by row" {
    for (0..n_frames) |k| try expectFills(art.data[art.offsets[k]..art.offsets[k + 1]], size);
    try expectFills(art.data[art.result_offsets[0]..art.result_offsets[1]], result_size);
}

test "sensor guide: the screen fits, the words show in each frame, and only the last frame has the red marks and the hint" {
    var pixels: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &pixels, .width = W, .height = H, .stride = W };
    try std.testing.expect(art_x >= 0 and result_x + result_size <= W);
    try std.testing.expect(caption_y + 2 * line_h + 6 + 16 <= H);
    var g = Guide.open(0);
    const words_at = pixels[@intCast(caption_y * W)..@intCast((caption_y + 2 * line_h) * W)];
    const hint_at = pixels[@intCast((caption_y + 2 * line_h) * W)..];
    for (0..press_frame) |k| {
        draw(&g, c, frameStart(k));
        var red: usize = 0;
        for (pixels[@intCast(art_y * W)..@intCast((art_y + size) * W)]) |p| red += @intFromBool(p == RED);
        try std.testing.expectEqual(0, red);
        // The words, and no hint.
        var n: usize = 0;
        for (words_at) |p| n += @intFromBool(p == TEXT);
        try std.testing.expect(n > 500);
        for (hint_at) |p| try std.testing.expectEqual(BG, p);
    }
    const below = hint_at;
    draw(&g, c, frameStart(press_frame));
    var red: usize = 0;
    for (pixels[@intCast(art_y * W)..@intCast((art_y + size) * W)]) |p| red += @intFromBool(p == RED);
    try std.testing.expect(red > 500);
    var hint: usize = 0;
    for (below) |p| hint += @intFromBool(p == DIM);
    try std.testing.expect(hint > 100);
}
