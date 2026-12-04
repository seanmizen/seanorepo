//! Pong for two players, one at each side of the 800x480 screen
//! (REQ-HOUSE-020).
//!
//! A finger on the left half moves the left paddle, a finger on the right
//! half moves the right paddle. With a multi-touch panel, two players play
//! at the same time. With one pointer, the panel gives one finger at a time.
//! A side with no finger for `auto_after_ms` plays by itself (a slow
//! follow), so one person can play alone.
//!
//! The first side to `win_score` wins. Close (top right) goes back to the
//! panel. The game goes back by itself after 2 minutes with no touch.
//!
//! This file has no I/O: main.zig gives the fingers and the time. `drawAll`
//! draws the whole screen. `drawChanged` draws only the areas that changed
//! since the last draw, and gives them to main.zig to copy to the
//! framebuffer. So a frame costs a few thousand pixels, not 384 000.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");

const Canvas = cv.Canvas;

pub const W = 800;
pub const H = 480;

const BG: u32 = 0x000000;
const EDGE: u32 = 0x1f262d;
const CARD: u32 = 0x0d1115;
const KEY_DOWN: u32 = 0x2f3a45;
const TEXT: u32 = 0xe8eaec;
const DIM: u32 = 0x87909a;
const LEFT: u32 = 0x4fb3ff;
const RIGHT: u32 = 0xffb02e;

/// The top bar holds the scores and Close. The ball stays below it.
pub const bar_h: i32 = 72;
const field_top: f32 = bar_h + 2;
const paddle_w: i32 = 14;
const paddle_h: i32 = 88;
const ball: i32 = 14;
const left_x: i32 = 28;
const right_x: i32 = W - 28 - paddle_w;
const net_x: i32 = W / 2 - 2;
// The same sizes as floats, for the motion.
const paddle_hf: f32 = paddle_h;
const ball_f: f32 = ball;
const mid_y: f32 = (field_top + H - paddle_hf) / 2;

pub const win_score = 11;
/// After this time with no touch, the game ends (REQ-HOUSE-020).
pub const idle_ms: i64 = 2 * 60 * 1000;
/// A side with no finger for this time plays by itself.
const auto_after_ms: i64 = 3000;
const serve_pause_ms: i64 = 1000;
/// A tap restarts a game that has a winner only after this time.
const over_pause_ms: i64 = 1500;

// The game gets faster as the points go up (REQ-HOUSE-020). `p` is the
// number of points played: both scores added, 0 to 20.
const speed_start: f32 = 360; // px/s, the first serve
const speed_max: f32 = 900; // px/s, at the start of a game
const speed_up: f32 = 1.06; // for each paddle hit, at the start of a game

/// The serve speed: 5 % more for each point played (720 px/s at 10-10).
fn serveSpeed(p: u32) f32 {
    return speed_start * (1 + 0.05 * @as(f32, @floatFromInt(p)));
}

/// The top speed: 20 px/s more for each point played (1300 px/s at 10-10).
fn topSpeed(p: u32) f32 {
    return speed_max + 20 * @as(f32, @floatFromInt(p));
}

/// The speed-up for each paddle hit: 0.2 % more for each point played.
fn hitSpeedUp(p: u32) f32 {
    return speed_up + 0.002 * @as(f32, @floatFromInt(p));
}
const paddle_speed: f32 = 2000; // a finger moves the paddle this fast at most
const auto_speed: f32 = 300;

/// Close: the same button and tap area as on the other panel screens, at
/// the top right (setup.btn_close, REQ-HOUSE-021).
pub const exit_rect: [4]i32 = .{ 688, 8, 104, 38 };
const exit_hit: [4]i32 = .{ 640, 0, 160, 56 };

/// One finger, in screen pixels. `id` stays the same while the finger is
/// down.
pub const Contact = struct { id: i32, x: i32, y: i32 };
pub const max_contacts = 5;

pub const Action = enum { none, exit };
const Phase = enum { ready, serve, play, over };

const Side = struct {
    /// The top of the paddle.
    y: f32 = mid_y,
    score: u8 = 0,
    last_touch_ms: i64 = std.math.minInt(i32),

    fn auto(s: *const Side, now_ms: i64) bool {
        return now_ms - s.last_touch_ms >= auto_after_ms;
    }
};

/// What the last draw showed, to find the areas that changed.
const Shown = struct {
    ball: ?[4]i32 = null,
    paddle: [2]i32 = .{ 0, 0 },
    score: [2]u8 = .{ 0, 0 },
    auto: [2]bool = .{ false, false },
    exit_down: bool = false,
    phase: Phase = .ready,
};

pub const Game = struct {
    side: [2]Side = .{ .{}, .{} },
    bx: f32 = (W - ball_f) / 2,
    by: f32 = (field_top + H - ball_f) / 2,
    vx: f32 = 0,
    vy: f32 = 0,
    phase: Phase = .ready,
    phase_ms: i64 = 0,
    /// The side that gets the next serve.
    serve_to: u1 = 0,
    rng: u32 = 0x9e3779b9,
    last_ms: i64 = 0,
    last_touch_ms: i64 = 0,

    /// The fingers of the last update, and the finger that pressed Close.
    prev: [max_contacts]i32 = @splat(-1),
    nprev: usize = 0,
    exit_id: ?i32 = null,
    exit_in: bool = false,

    shown: Shown = .{},

    pub fn init(now_ms: i64) Game {
        return .{ .phase_ms = now_ms, .last_ms = now_ms, .last_touch_ms = now_ms, .rng = @truncate(@as(u64, @bitCast(now_ms)) | 1) };
    }

    /// Give the fingers that are down now, and move the game to `now_ms`.
    pub fn update(g: *Game, contacts: []const Contact, now_ms: i64) Action {
        const n = @min(contacts.len, max_contacts);
        var new_touch = false;
        for (contacts[0..n]) |t| {
            g.last_touch_ms = now_ms;
            const new = std.mem.indexOfScalar(i32, g.prev[0..g.nprev], t.id) == null;
            if (new and inRect(exit_hit, t.x, t.y)) {
                g.exit_id = t.id;
            } else if (new) new_touch = true;
            if (g.exit_id == t.id) {
                g.exit_in = inRect(exit_hit, t.x, t.y);
                continue;
            }
            const k: usize = if (t.x < W / 2) 0 else 1;
            g.side[k].last_touch_ms = now_ms;
            g.follow(k, @floatFromInt(t.y - @divTrunc(paddle_h, 2)), paddle_speed, now_ms);
        }
        // The Close finger came up: exit when it is still on the button.
        if (g.exit_id) |id| {
            const still = for (contacts[0..n]) |t| {
                if (t.id == id) break true;
            } else false;
            if (!still) {
                g.exit_id = null;
                if (g.exit_in) return .exit;
            }
        }
        g.nprev = n;
        for (contacts[0..n], 0..) |t, i| g.prev[i] = t.id;

        if (now_ms - g.last_touch_ms >= idle_ms) return .exit;

        switch (g.phase) {
            .ready => if (new_touch) g.startServe(now_ms),
            .over => if (new_touch and now_ms - g.phase_ms >= over_pause_ms) {
                g.side[0].score = 0;
                g.side[1].score = 0;
                g.startServe(now_ms);
            },
            .serve => if (now_ms - g.phase_ms >= serve_pause_ms) g.launch(now_ms),
            .play => {},
        }
        g.step(now_ms);
        return .none;
    }

    fn startServe(g: *Game, now_ms: i64) void {
        g.phase = .serve;
        g.phase_ms = now_ms;
        g.bx = (W - ball_f) / 2;
        g.by = (field_top + H - ball_f) / 2;
        g.vx = 0;
        g.vy = 0;
    }

    fn launch(g: *Game, now_ms: i64) void {
        g.phase = .play;
        g.phase_ms = now_ms;
        // An angle from -30 to +30 degrees.
        g.rng ^= g.rng << 13;
        g.rng ^= g.rng >> 17;
        g.rng ^= g.rng << 5;
        const a = (@as(f32, @floatFromInt(g.rng % 1000)) / 1000.0 - 0.5) * (std.math.pi / 3.0);
        const dir: f32 = if (g.serve_to == 0) -1 else 1;
        const v = serveSpeed(g.points());
        g.vx = dir * v * @cos(a);
        g.vy = v * @sin(a);
    }

    /// The points played in this game: both scores added.
    fn points(g: *const Game) u32 {
        return @as(u32, g.side[0].score) + g.side[1].score;
    }

    /// Move paddle `k` toward `target` (its top) at `speed` px/s at most.
    fn follow(g: *Game, k: usize, target: f32, speed: f32, now_ms: i64) void {
        const dt = @as(f32, @floatFromInt(@min(now_ms - g.last_ms, 50))) / 1000.0;
        const max = @max(speed * dt, 1);
        const s = &g.side[k];
        s.y += std.math.clamp(target - s.y, -max, max);
        s.y = std.math.clamp(s.y, field_top, H - paddle_hf);
    }

    fn step(g: *Game, now_ms: i64) void {
        const total = std.math.clamp(now_ms - g.last_ms, 0, 50);
        // The auto sides follow the ball when it comes to them, and go back
        // to the centre when it goes away.
        for (0..2) |k| if (g.side[k].auto(now_ms)) {
            const coming = (k == 0 and g.vx < 0) or (k == 1 and g.vx > 0);
            const target = if (coming and g.phase == .play) g.by + ball_f / 2 - paddle_hf / 2 else mid_y;
            g.follow(k, target, auto_speed, now_ms);
        };
        g.last_ms = now_ms;
        if (g.phase != .play) return;
        // Steps of 4 ms at most: at the highest top speed (1300 px/s), the
        // ball moves less than 6 px in one step, less than the paddle width
        // (14 px), so it cannot jump over a paddle.
        var left = total;
        while (left > 0) {
            const ms = @min(left, 4);
            left -= ms;
            if (g.move(@as(f32, @floatFromInt(ms)) / 1000.0, now_ms)) return;
        }
    }

    /// Move the ball for `dt` seconds. True when a side scored.
    fn move(g: *Game, dt: f32, now_ms: i64) bool {
        g.bx += g.vx * dt;
        g.by += g.vy * dt;
        if (g.by < field_top) {
            g.by = field_top;
            g.vy = @abs(g.vy);
        } else if (g.by > H - ball_f) {
            g.by = H - ball_f;
            g.vy = -@abs(g.vy);
        }
        if (g.vx < 0 and g.hits(left_x, g.side[0].y)) g.bounce(0, left_x + paddle_w);
        if (g.vx > 0 and g.hits(right_x, g.side[1].y)) g.bounce(1, right_x - ball);
        const k: ?usize = if (g.bx + ball_f < 0) 1 else if (g.bx > W) 0 else null;
        const who = k orelse return false;
        const s = &g.side[who];
        s.score += 1;
        g.serve_to = if (who == 0) 1 else 0;
        if (s.score >= win_score) {
            g.phase = .over;
            g.phase_ms = now_ms;
            g.vx = 0;
            g.vy = 0;
        } else g.startServe(now_ms);
        return true;
    }

    fn hits(g: *const Game, px: i32, py: f32) bool {
        const x: f32 = @floatFromInt(px);
        return g.bx < x + paddle_w and g.bx + ball_f > x and g.by < py + paddle_hf and g.by + ball_f > py;
    }

    /// The ball leaves at an angle from where it hit the paddle: up to 60
    /// degrees at the ends. Each hit makes it a little faster.
    fn bounce(g: *Game, k: usize, x: i32) void {
        const mid = g.side[k].y + paddle_hf / 2;
        const rel = std.math.clamp((g.by + ball_f / 2 - mid) / (paddle_hf / 2 + ball_f / 2), -1, 1);
        const a = rel * (std.math.pi / 3.0);
        const p = g.points();
        const speed = @min(@sqrt(g.vx * g.vx + g.vy * g.vy) * hitSpeedUp(p), topSpeed(p));
        const dir: f32 = if (k == 0) 1 else -1;
        g.vx = dir * speed * @cos(a);
        g.vy = speed * @sin(a);
        g.bx = @floatFromInt(x);
    }

    // ---- drawing ------------------------------------------------------------

    fn ballRect(g: *const Game) ?[4]i32 {
        if (g.phase == .over or g.phase == .ready) return null;
        return .{ @intFromFloat(@round(g.bx)), @intFromFloat(@round(g.by)), ball, ball };
    }

    fn snapshot(g: *const Game, now_ms: i64) Shown {
        return .{
            .ball = g.ballRect(),
            .paddle = .{ @intFromFloat(@round(g.side[0].y)), @intFromFloat(@round(g.side[1].y)) },
            .score = .{ g.side[0].score, g.side[1].score },
            .auto = .{ g.side[0].auto(now_ms), g.side[1].auto(now_ms) },
            .exit_down = g.exit_id != null and g.exit_in,
            .phase = g.phase,
        };
    }

    /// Draw the whole screen.
    pub fn drawAll(g: *Game, c: Canvas, now_ms: i64) void {
        g.shown = g.snapshot(now_ms);
        scene(&g.shown, c);
    }

    /// Draw the areas that changed since the last draw. Returns them, for
    /// the copy to the framebuffer. A change of phase draws the whole
    /// screen (one rectangle).
    pub fn drawChanged(g: *Game, c: Canvas, now_ms: i64, out: *[8][4]i32) usize {
        const old = g.shown;
        const new = g.snapshot(now_ms);
        g.shown = new;
        var n: usize = 0;
        if (old.phase != new.phase) {
            out[0] = .{ 0, 0, W, H };
            n = 1;
        } else {
            if (!std.meta.eql(old.score, new.score) or !std.meta.eql(old.auto, new.auto) or old.exit_down != new.exit_down) {
                out[n] = .{ 0, 0, W, bar_h };
                n += 1;
            }
            const xs = [2]i32{ left_x, right_x };
            for (0..2) |k| if (old.paddle[k] != new.paddle[k]) {
                const y0 = @min(old.paddle[k], new.paddle[k]);
                const y1 = @max(old.paddle[k], new.paddle[k]) + paddle_h;
                out[n] = .{ xs[k], y0, paddle_w, y1 - y0 };
                n += 1;
            };
            if (!std.meta.eql(old.ball, new.ball)) {
                if (old.ball) |a| if (new.ball) |b| if (near(a, b)) {
                    out[n] = join(a, b);
                    n += 1;
                } else {
                    out[n] = a;
                    out[n + 1] = b;
                    n += 2;
                } else {
                    out[n] = a;
                    n += 1;
                } else if (new.ball) |b| {
                    out[n] = b;
                    n += 1;
                }
            }
        }
        for (out[0..n]) |r| scene(&new, c.clipped(r[0], r[1], r[2], r[3]));
        return n;
    }
};

fn inRect(r: [4]i32, x: i32, y: i32) bool {
    return x >= r[0] and x < r[0] + r[2] and y >= r[1] and y < r[1] + r[3];
}

fn near(a: [4]i32, b: [4]i32) bool {
    return @abs(a[0] - b[0]) < 32 and @abs(a[1] - b[1]) < 32;
}

fn join(a: [4]i32, b: [4]i32) [4]i32 {
    const x0 = @min(a[0], b[0]);
    const y0 = @min(a[1], b[1]);
    return .{ x0, y0, @max(a[0] + a[2], b[0] + b[2]) - x0, @max(a[1] + a[3], b[1] + b[3]) - y0 };
}

fn overlaps(c: Canvas, x: i32, y: i32, w: i32, h: i32) bool {
    return x < c.width and x + w > c.min_x and y < c.height and y + h > c.min_y;
}

/// Draw the scene inside the clip of `c`. Each part draws only when it is
/// in the clip, so a small area costs little.
fn scene(s: *const Shown, c: Canvas) void {
    c.clear(BG);
    if (overlaps(c, 0, 0, W, bar_h + 2)) topBar(s, c);
    // The net: a dashed line down the centre of the field.
    var y: i32 = bar_h + 10;
    while (y < H) : (y += 24) c.fill(net_x, y, 4, 14, EDGE);
    c.fill(left_x, s.paddle[0], paddle_w, paddle_h, LEFT);
    c.fill(right_x, s.paddle[1], paddle_w, paddle_h, RIGHT);
    if (s.ball) |b| c.fill(b[0], b[1], b[2], b[3], TEXT);
    if (s.phase == .ready or s.phase == .over) if (overlaps(c, 100, 170, W - 200, 160)) message(s, c);
}

fn topBar(s: *const Shown, c: Canvas) void {
    c.fill(0, bar_h, W, 2, EDGE);
    var b: [4]u8 = undefined;
    const l = std.fmt.bufPrint(&b, "{d}", .{s.score[0]}) catch "";
    _ = c.text(fonts.t32, W / 4 - @divTrunc(cv.textWidth(fonts.t32, l, 2), 2), 4, l, 2, LEFT);
    const r = std.fmt.bufPrint(&b, "{d}", .{s.score[1]}) catch "";
    _ = c.text(fonts.t32, 3 * W / 4 - @divTrunc(cv.textWidth(fonts.t32, r, 2), 2), 4, r, 2, RIGHT);
    if (s.auto[0]) _ = c.text(fonts.t16, W / 4 - 52 - 32, 28, "auto", 1, DIM);
    // Close is at the top right, so each "auto" goes to the left of its score.
    if (s.auto[1]) _ = c.text(fonts.t16, 3 * W / 4 - 52 - 32, 28, "auto", 1, DIM);
    const e = exit_rect;
    c.fill(e[0], e[1], e[2], e[3], if (s.exit_down) KEY_DOWN else CARD);
    c.outline(e[0], e[1], e[2], e[3], TEXT);
    const tw = cv.textWidth(fonts.t24, "Close", 1);
    _ = c.text(fonts.t24, e[0] + @divTrunc(e[2] - tw, 2), e[1] + @divTrunc(e[3] - 24, 2), "Close", 1, TEXT);
}

fn message(s: *const Shown, c: Canvas) void {
    c.fill(100, 170, W - 200, 160, CARD);
    c.outline(100, 170, W - 200, 160, EDGE);
    const title, const col: u32 = if (s.phase == .ready)
        .{ "Pong", TEXT }
    else if (s.score[0] > s.score[1]) .{ "Left wins", LEFT } else .{ "Right wins", RIGHT };
    _ = c.text(fonts.t32, @divTrunc(W - cv.textWidth(fonts.t32, title, 1), 2), 196, title, 1, col);
    const lines = if (s.phase == .ready)
        [2][]const u8{ "Move your paddle with a finger on your side.", "Touch the screen to start." }
    else
        [2][]const u8{ "", "Touch the screen to play again." };
    for (lines, 0..) |t, i| {
        const y: i32 = 250 + @as(i32, @intCast(i)) * 30;
        _ = c.text(fonts.t24, @divTrunc(W - cv.textWidth(fonts.t24, t, 1), 2), y, t, 1, DIM);
    }
}

/// A game in play, for --png: the score 3 to 5, the ball on its way left.
pub fn demo(now_ms: i64) Game {
    var g = Game.init(now_ms);
    g.phase = .play;
    g.side[0].score = 3;
    g.side[1].score = 5;
    g.side[0].y = 150;
    g.side[1].y = 300;
    g.side[0].last_touch_ms = now_ms;
    g.side[1].last_touch_ms = now_ms;
    g.bx = 260;
    g.by = 210;
    g.vx = -400;
    g.vy = 150;
    return g;
}

// ---- tests ----------------------------------------------------------------------

test "pong: a touch starts, the ball serves, the paddle follows the finger" {
    var g = Game.init(0);
    _ = g.update(&.{}, 16);
    try std.testing.expect(g.phase == .ready);
    _ = g.update(&.{.{ .id = 1, .x = 100, .y = 300 }}, 32);
    try std.testing.expect(g.phase == .serve);
    var t: i64 = 32;
    while (t < 1200) : (t += 16) _ = g.update(&.{.{ .id = 1, .x = 100, .y = 300 }}, t);
    try std.testing.expect(g.phase == .play);
    try std.testing.expectEqual(300 - paddle_hf / 2, g.side[0].y);
    // Nobody touched the right side: it plays by itself.
    try std.testing.expect(g.side[1].auto(t));
    try std.testing.expect(!g.side[0].auto(t));
}

test "pong: the ball bounces off a wall and a paddle" {
    var g = demo(0);
    g.bx = 400;
    g.by = H - ball_f - 1;
    g.vx = 0;
    g.vy = 300;
    _ = g.move(0.01, 0);
    try std.testing.expect(g.vy < 0);
    g.bx = left_x + paddle_w + 1;
    g.by = g.side[0].y + paddle_hf / 2 - ball_f / 2;
    g.vx = -500;
    g.vy = 0;
    _ = g.move(0.004, 0);
    try std.testing.expect(g.vx > 500);
    try std.testing.expect(@abs(g.vy) < 1);
}

test "pong: a miss scores for the other side, and 11 wins" {
    var g = demo(0);
    g.side[0].y = field_top;
    g.bx = 2;
    g.by = H - ball_f - 2;
    g.vx = -800;
    g.vy = 0;
    var t: i64 = 0;
    while (g.phase == .play and t < 1000) : (t += 16) _ = g.update(&.{}, t);
    try std.testing.expectEqual(@as(u8, 6), g.side[1].score);
    try std.testing.expect(g.phase == .serve);
    try std.testing.expectEqual(@as(u1, 0), g.serve_to);
    g.side[1].score = win_score - 1;
    g.phase = .play;
    g.bx = 2;
    g.vx = -800;
    while (g.phase == .play) : (t += 16) _ = g.update(&.{}, t);
    try std.testing.expect(g.phase == .over);
}

test "pong: Close is a tap on the button, a drag off it does nothing" {
    var g = Game.init(0);
    const ex = exit_rect[0] + 10;
    _ = g.update(&.{.{ .id = 4, .x = ex, .y = 30 }}, 10);
    _ = g.update(&.{.{ .id = 4, .x = 100, .y = 300 }}, 20);
    try std.testing.expectEqual(Action.none, g.update(&.{}, 30));
    _ = g.update(&.{.{ .id = 5, .x = ex, .y = 30 }}, 40);
    try std.testing.expectEqual(Action.exit, g.update(&.{}, 50));
}

test "pong: exit after 2 minutes with no touch" {
    var g = Game.init(0);
    try std.testing.expectEqual(Action.none, g.update(&.{}, idle_ms - 1));
    try std.testing.expectEqual(Action.exit, g.update(&.{}, idle_ms));
}

test "pong: a frame draws only the areas that changed" {
    var pixels: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &pixels, .width = W, .height = H, .stride = W };
    var g = demo(0);
    g.drawAll(c, 0);
    _ = g.update(&.{ .{ .id = 1, .x = 100, .y = 200 }, .{ .id = 2, .x = 700, .y = 340 } }, 16);
    var rects: [8][4]i32 = undefined;
    const n = g.drawChanged(c, 16, &rects);
    var area: i32 = 0;
    for (rects[0..n]) |r| area += r[2] * r[3];
    try std.testing.expect(n >= 1 and n <= 3);
    try std.testing.expect(area < 10_000);
    // The same pixels as a full draw.
    var full: [W * H]u32 = undefined;
    var g2 = g;
    g2.drawAll(.{ .pixels = &full, .width = W, .height = H, .stride = W }, 16);
    try std.testing.expect(std.mem.eql(u32, &pixels, &full));
}

test "pong: the game gets faster as the points go up" {
    try std.testing.expect(serveSpeed(10) > serveSpeed(0));
    try std.testing.expect(topSpeed(20) > topSpeed(0));
    try std.testing.expect(hitSpeedUp(20) > hitSpeedUp(0));
    // At the highest top speed, one 4 ms step is less than the paddle width.
    try std.testing.expect(topSpeed(2 * (win_score - 1)) * 0.004 < paddle_w);
}
