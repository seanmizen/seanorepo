//! Snake for one player on the 800x480 screen (REQ-HOUSE-022).
//!
//! A swipe of `swipe_px` or more turns the snake up, down, left or right.
//! The snake cannot turn back on itself. Each food makes the snake one cell
//! longer and adds one point. A hit on a wall or on the snake ends the
//! game. The snake gets a little faster for each point.
//!
//! The top bar shows the score, the best score of this tablet, and the best
//! score of all tablets when the server gives one. The game-over screen
//! shows the top 10 of all tablets (REQ-HOUSE-023). Close (top right, as on
//! each panel screen, REQ-HOUSE-021) goes back to the panel. The game goes
//! back by itself after 2 minutes with no touch.
//!
//! This file has no I/O: main.zig gives the fingers, the time, this
//! tablet's best score and the score board. `update` returns `.over` once
//! at the end of each game, so main.zig can keep the best score and post
//! it. `drawChanged` draws only the cells that changed since the last draw,
//! as Pong does.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");
const ui = @import("setup.zig");
const pong = @import("pong.zig");

const Canvas = cv.Canvas;

pub const W = 800;
pub const H = 480;

// The colours of view.zig and pong.zig.
const BG: u32 = 0x000000;
const EDGE: u32 = 0x1f262d;
const CARD: u32 = 0x0d1115;
const TEXT: u32 = 0xe8eaec;
const DIM: u32 = 0x87909a;
const ACCENT: u32 = 0x4fb3ff;
const BODY: u32 = 0x4cd07a;
const HEAD: u32 = 0xa8f0c0;
const FOOD: u32 = 0xffb02e;

/// The top bar holds the scores and Close. The grid is below it.
pub const bar_h: i32 = 72;
pub const cell: i32 = 24;
pub const cols = 32;
pub const rows = 16;
const ncells = cols * rows;
const field_x: i32 = (W - cols * cell) / 2;
const field_y: i32 = bar_h + 8;

/// A move of the finger of this length or more is a swipe.
pub const swipe_px: i32 = 30;
/// After this time with no touch, the game ends (REQ-HOUSE-022).
pub const idle_ms: i64 = pong.idle_ms;
/// A touch starts a new game only after this time on the game-over screen.
const over_pause_ms: i64 = 1500;
const start_len = 3;

// The snake gets faster as the score goes up (REQ-HOUSE-022).
const step_start_ms: i64 = 160;
const step_min_ms: i64 = 70;
const step_less_ms: i64 = 3;

/// The time of one step of the snake: 3 ms less for each point, 70 ms at
/// the least (from 160 ms at 0 points to 70 ms at 30 points).
pub fn stepMs(score: u32) i64 {
    return @max(step_start_ms - step_less_ms * @as(i64, score), step_min_ms);
}

/// Close: the same button and tap area as on the other panel screens
/// (setup.btn_close, REQ-HOUSE-021).
const exit_rect = ui.btn_close;
const exit_hit: ui.Rect = .{ .x = 640, .y = 0, .w = 160, .h = 56 };

pub const Contact = pong.Contact;
pub const max_contacts = pong.max_contacts;

pub const Action = enum { none, exit, over };
const Phase = enum { ready, play, over };
pub const Dir = enum { up, down, left, right };
const Kind = enum(u8) { empty, body, head, food };

/// The score board of all tablets: the top 10 (REQ-HOUSE-023).
pub const Board = struct {
    pub const max = 10;
    pub const name_max = 24;
    n: usize = 0,
    names: [max][name_max]u8 = undefined,
    name_len: [max]usize = @splat(0),
    scores: [max]u32 = @splat(0),

    pub fn add(b: *Board, who: []const u8, score: u32) void {
        if (b.n == max) return;
        const l = @min(who.len, name_max);
        @memcpy(b.names[b.n][0..l], who[0..l]);
        b.name_len[b.n] = l;
        b.scores[b.n] = score;
        b.n += 1;
    }

    pub fn name(b: *const Board, k: usize) []const u8 {
        return b.names[k][0..b.name_len[k]];
    }
};

/// What the last draw showed, to find the cells that changed.
const Shown = struct {
    grid: [ncells]Kind = @splat(.empty),
    score: u32 = 0,
    best: u32 = 0,
    all_best: ?u32 = null,
    exit_down: bool = false,
    phase: Phase = .ready,
    board_ver: u32 = 0,
    has_board: bool = false,
};

pub const Game = struct {
    /// The cells of the snake, tail first, in a ring: `body[(tail + i) % ncells]`.
    body: [ncells]u16 = undefined,
    tail: usize = 0,
    len: usize = 0,
    grid: [ncells]Kind = @splat(.empty),
    dir: Dir = .right,
    /// Turns from swipes that wait for the next steps.
    turns: [2]Dir = undefined,
    nturns: usize = 0,
    food: u16 = 0,
    score: u32 = 0,
    phase: Phase = .ready,
    phase_ms: i64 = 0,
    last_step_ms: i64 = 0,
    last_touch_ms: i64 = 0,
    rng: u32 = 0x9e3779b9,

    /// This tablet's best score. main.zig reads it from --best-file.
    best: u32 = 0,
    /// The top 10 of all tablets, when the server gave it.
    board: Board = .{},
    has_board: bool = false,
    board_ver: u32 = 0,

    /// The fingers of the last update, the finger that pressed Close, and
    /// the finger that steers (with the point where its swipe started).
    prev: [max_contacts]i32 = @splat(-1),
    nprev: usize = 0,
    exit_id: ?i32 = null,
    exit_in: bool = false,
    swipe_id: ?i32 = null,
    swipe_at: [2]i32 = .{ 0, 0 },

    shown: Shown = .{},

    pub fn init(now_ms: i64, best: u32) Game {
        var g: Game = .{ .best = best, .phase_ms = now_ms, .last_touch_ms = now_ms, .rng = @truncate(@as(u64, @bitCast(now_ms)) | 1) };
        g.reset(now_ms);
        g.phase = .ready;
        return g;
    }

    /// Give the score board from the server (REQ-HOUSE-023).
    pub fn setBoard(g: *Game, b: Board) void {
        g.board = b;
        g.has_board = true;
        g.board_ver +%= 1;
    }

    /// The best score of all tablets, or null with no board.
    pub fn allBest(g: *const Game) ?u32 {
        if (!g.has_board) return null;
        const top = if (g.board.n > 0) g.board.scores[0] else 0;
        return @max(top, g.best);
    }

    /// A new snake of `start_len` cells in the middle, to the right.
    fn reset(g: *Game, now_ms: i64) void {
        g.grid = @splat(.empty);
        g.tail = 0;
        g.len = 0;
        g.nturns = 0;
        g.dir = .right;
        g.score = 0;
        const y = @divTrunc(rows, 2);
        var x: i32 = @divTrunc(cols, 2) - start_len;
        while (x < @divTrunc(cols, 2)) : (x += 1) g.push(at(x, y));
        g.placeFood();
        g.phase = .play;
        g.phase_ms = now_ms;
        g.last_step_ms = now_ms;
    }

    fn push(g: *Game, c: u16) void {
        if (g.len > 0) g.grid[g.head()] = .body;
        g.body[(g.tail + g.len) % ncells] = c;
        g.len += 1;
        g.grid[c] = .head;
    }

    pub fn head(g: *const Game) u16 {
        return g.body[(g.tail + g.len - 1) % ncells];
    }

    fn random(g: *Game) u32 {
        g.rng ^= g.rng << 13;
        g.rng ^= g.rng >> 17;
        g.rng ^= g.rng << 5;
        return g.rng;
    }

    /// Food on a random empty cell. With no empty cell, no food.
    fn placeFood(g: *Game) void {
        const free = ncells - g.len;
        if (free == 0) return;
        var k = g.random() % free;
        for (0..ncells) |i| if (g.grid[i] == .empty) {
            if (k == 0) {
                g.food = @intCast(i);
                g.grid[i] = .food;
                return;
            }
            k -= 1;
        };
    }

    /// Give the fingers that are down now, and move the game to `now_ms`.
    pub fn update(g: *Game, contacts: []const Contact, now_ms: i64) Action {
        const n = @min(contacts.len, max_contacts);
        var new_touch = false;
        for (contacts[0..n]) |t| {
            g.last_touch_ms = now_ms;
            const p: [2]i32 = .{ t.x, t.y };
            const new = std.mem.indexOfScalar(i32, g.prev[0..g.nprev], t.id) == null;
            if (new and exit_hit.has(p)) {
                g.exit_id = t.id;
            } else if (new) {
                new_touch = true;
                if (g.swipe_id == null) {
                    g.swipe_id = t.id;
                    g.swipe_at = p;
                }
            }
            if (g.exit_id == t.id) {
                g.exit_in = exit_hit.has(p);
                continue;
            }
            if (g.swipe_id == t.id) g.swipe(p);
        }
        // A finger came up: Close exits when the finger is still on it.
        if (g.exit_id) |id| if (!has(contacts[0..n], id)) {
            g.exit_id = null;
            if (g.exit_in) return .exit;
        };
        if (g.swipe_id) |id| if (!has(contacts[0..n], id)) {
            g.swipe_id = null;
        };
        g.nprev = n;
        for (contacts[0..n], 0..) |t, i| g.prev[i] = t.id;

        if (now_ms - g.last_touch_ms >= idle_ms) return .exit;

        switch (g.phase) {
            .ready => if (new_touch) g.reset(now_ms),
            .over => if (new_touch and now_ms - g.phase_ms >= over_pause_ms) g.reset(now_ms),
            .play => {},
        }
        if (g.phase != .play) return .none;
        // Catch up the steps that are due, but not more than two at once:
        // after a long stop of the loop, the snake does not jump.
        if (now_ms - g.last_step_ms > 2 * stepMs(g.score)) g.last_step_ms = now_ms - stepMs(g.score);
        while (now_ms - g.last_step_ms >= stepMs(g.score)) {
            g.last_step_ms += stepMs(g.score);
            if (!g.step()) {
                g.phase = .over;
                g.phase_ms = now_ms;
                g.best = @max(g.best, g.score);
                return .over;
            }
        }
        return .none;
    }

    /// A move of the steering finger. Each `swipe_px` along one axis is
    /// one turn, so one long swipe can turn two times.
    fn swipe(g: *Game, p: [2]i32) void {
        const dx = p[0] - g.swipe_at[0];
        const dy = p[1] - g.swipe_at[1];
        if (@max(@abs(dx), @abs(dy)) < swipe_px) return;
        g.swipe_at = p;
        g.turn(if (@abs(dx) > @abs(dy))
            (if (dx > 0) Dir.right else Dir.left)
        else if (dy > 0) Dir.down else Dir.up);
    }

    /// Keep a turn for the next step. A turn back on itself, or in the
    /// direction it goes already, does nothing.
    pub fn turn(g: *Game, d: Dir) void {
        const last = if (g.nturns > 0) g.turns[g.nturns - 1] else g.dir;
        if (d == last or d == opposite(last) or g.nturns == g.turns.len) return;
        g.turns[g.nturns] = d;
        g.nturns += 1;
    }

    /// One step. False when the snake hits a wall or itself.
    fn step(g: *Game) bool {
        if (g.nturns > 0) {
            g.dir = g.turns[0];
            g.turns[0] = g.turns[1];
            g.nturns -= 1;
        }
        const next = g.nextCell(g.head(), g.dir) orelse return false;
        const eats = g.grid[next] == .food;
        if (!eats) {
            // The tail moves first, so the head can go where the tail was.
            g.grid[g.body[g.tail]] = .empty;
            g.tail = (g.tail + 1) % ncells;
            g.len -= 1;
        }
        if (g.grid[next] == .body or g.grid[next] == .head) return false;
        g.push(next);
        if (eats) {
            g.score += 1;
            if (g.len == ncells) return false;
            g.placeFood();
        }
        return true;
    }

    /// The cell next to `c` in direction `d`, or null at a wall.
    fn nextCell(_: *const Game, c: u16, d: Dir) ?u16 {
        var x: i32 = @intCast(c % cols);
        var y: i32 = @intCast(c / cols);
        switch (d) {
            .up => y -= 1,
            .down => y += 1,
            .left => x -= 1,
            .right => x += 1,
        }
        if (x < 0 or y < 0 or x >= cols or y >= rows) return null;
        return at(x, y);
    }

    /// A simple player, for --bench and the tests: go to the food, and do
    /// not go into a wall or the snake when another way is free.
    pub fn autoSteer(g: *Game) void {
        const h = g.head();
        const hx: i32 = @intCast(h % cols);
        const hy: i32 = @intCast(h / cols);
        const fx: i32 = @intCast(g.food % cols);
        const fy: i32 = @intCast(g.food / cols);
        const want = [4]Dir{
            if (fx > hx) .right else .left,
            if (fy > hy) .down else .up,
            if (fx > hx) .left else .right,
            if (fy > hy) .up else .down,
        };
        for (want) |d| {
            if (d == opposite(g.dir)) continue;
            const c = g.nextCell(h, d) orelse continue;
            if (g.grid[c] == .body) continue;
            g.nturns = 0;
            if (d != g.dir) g.turn(d);
            return;
        }
    }

    // ---- drawing ------------------------------------------------------------

    fn snapshot(g: *const Game) Shown {
        return .{
            .grid = g.grid,
            .score = g.score,
            .best = @max(g.best, g.score),
            .all_best = if (g.allBest()) |a| @max(a, g.score) else null,
            .exit_down = g.exit_id != null and g.exit_in,
            .phase = g.phase,
            .board_ver = g.board_ver,
            .has_board = g.has_board,
        };
    }

    /// Draw the whole screen.
    pub fn drawAll(g: *Game, c: Canvas) void {
        g.shown = g.snapshot();
        scene(g, c);
    }

    /// Draw the cells that changed since the last draw. Returns their
    /// areas, for the copy to the framebuffer. A new phase or score board
    /// draws the whole screen (one rectangle).
    pub fn drawChanged(g: *Game, c: Canvas, out: *[16][4]i32) usize {
        const old = g.shown;
        const new = g.snapshot();
        g.shown = new;
        var n: usize = 0;
        full: {
            if (old.phase != new.phase or old.board_ver != new.board_ver) break :full;
            if (old.score != new.score or old.best != new.best or !std.meta.eql(old.all_best, new.all_best) or old.exit_down != new.exit_down) {
                out[n] = .{ 0, 0, W, bar_h };
                n += 1;
            }
            for (0..ncells) |i| if (old.grid[i] != new.grid[i]) {
                if (n == out.len) break :full;
                out[n] = cellRect(@intCast(i));
                n += 1;
            };
            for (out[0..n]) |r| scene(g, c.clipped(r[0], r[1], r[2], r[3]));
            return n;
        }
        out[0] = .{ 0, 0, W, H };
        scene(g, c);
        return 1;
    }
};

fn has(cs: []const Contact, id: i32) bool {
    for (cs) |t| if (t.id == id) return true;
    return false;
}

fn opposite(d: Dir) Dir {
    return switch (d) {
        .up => .down,
        .down => .up,
        .left => .right,
        .right => .left,
    };
}

fn at(x: i32, y: i32) u16 {
    return @intCast(y * cols + x);
}

fn cellRect(i: u16) [4]i32 {
    return .{ field_x + @as(i32, i % cols) * cell, field_y + @as(i32, i / cols) * cell, cell, cell };
}

fn overlaps(c: Canvas, x: i32, y: i32, w: i32, h: i32) bool {
    return x < c.width and x + w > c.min_x and y < c.height and y + h > c.min_y;
}

const msg_box: [4]i32 = .{ 110, 96, W - 220, 360 };

/// Draw the scene inside the clip of `c`. Each part draws only when it is
/// in the clip, so one cell costs little.
fn scene(g: *const Game, c: Canvas) void {
    const s = &g.shown;
    c.clear(BG);
    if (overlaps(c, 0, 0, W, bar_h + 2)) topBar(s, c);
    c.outline(field_x - 2, field_y - 2, cols * cell + 4, rows * cell + 4, EDGE);
    // Only the cells in the clip.
    const x0 = std.math.clamp(@divFloor(c.min_x - field_x, cell), 0, cols);
    const x1 = std.math.clamp(@divFloor(c.width - 1 - field_x, cell) + 1, 0, cols);
    const y0 = std.math.clamp(@divFloor(c.min_y - field_y, cell), 0, rows);
    const y1 = std.math.clamp(@divFloor(c.height - 1 - field_y, cell) + 1, 0, rows);
    var y = y0;
    while (y < y1) : (y += 1) {
        var x = x0;
        while (x < x1) : (x += 1) drawCell(c, at(x, y), s.grid[at(x, y)]);
    }
    if (s.phase != .play) {
        const m = msg_box;
        if (overlaps(c, m[0], m[1], m[2], m[3])) message(g, c);
    }
}

fn drawCell(c: Canvas, i: u16, k: Kind) void {
    const r = cellRect(i);
    switch (k) {
        .empty => {},
        .body => c.fill(r[0] + 1, r[1] + 1, cell - 2, cell - 2, BODY),
        .head => c.fill(r[0] + 1, r[1] + 1, cell - 2, cell - 2, HEAD),
        .food => c.fill(r[0] + 5, r[1] + 5, cell - 10, cell - 10, FOOD),
    }
}

/// One number with its label above it, from `x`.
fn stat(c: Canvas, x: i32, label: []const u8, v: ?u32, col: u32) void {
    _ = c.text(fonts.t16, x, 8, label, 1, DIM);
    var b: [12]u8 = undefined;
    const t = if (v) |n| std.fmt.bufPrint(&b, "{d}", .{n}) catch "" else "-";
    _ = c.text(fonts.t32, x, 28, t, 1, col);
}

fn topBar(s: *const Shown, c: Canvas) void {
    c.fill(0, bar_h, W, 2, EDGE);
    stat(c, 24, "Score", s.score, TEXT);
    stat(c, 184, "Best here", s.best, BODY);
    if (s.all_best) |a| stat(c, 344, "Best of all", a, FOOD);
    ui.button(c, exit_rect, "Close", TEXT, s.exit_down);
}

fn centre(c: Canvas, font: fonts.Font, y: i32, t: []const u8, col: u32) void {
    _ = c.text(font, @divTrunc(W - cv.textWidth(font, t, 1), 2), y, t, 1, col);
}

fn message(g: *const Game, c: Canvas) void {
    const m = msg_box;
    const s = &g.shown;
    if (s.phase == .ready) {
        // A smaller box below the snake, so the snake shows.
        c.fill(m[0], 316, m[2], 132, CARD);
        c.outline(m[0], 316, m[2], 132, EDGE);
        centre(c, fonts.t32, 328, "Snake", BODY);
        centre(c, fonts.t24, 372, "Swipe up, down, left or right to steer.", DIM);
        centre(c, fonts.t24, 406, "Touch the screen to start.", DIM);
        return;
    }
    c.fill(m[0], m[1], m[2], m[3], CARD);
    c.outline(m[0], m[1], m[2], m[3], EDGE);
    centre(c, fonts.t32, m[1] + 12, "Game over", TEXT);
    var b: [64]u8 = undefined;
    const line = std.fmt.bufPrint(&b, "Score {d}    Best here {d}", .{ s.score, s.best }) catch "";
    centre(c, fonts.t24, m[1] + 52, line, DIM);
    const bottom = m[1] + m[3] - 36;
    if (s.has_board) {
        // The top 10: two columns of 5 (REQ-HOUSE-023).
        _ = c.text(fonts.t16, m[0] + 24, m[1] + 92, "Best of all tablets", 1, DIM);
        const bd = &g.board;
        if (bd.n == 0) _ = c.text(fonts.t24, m[0] + 24, m[1] + 116, "No scores yet.", 1, DIM);
        for (0..bd.n) |k| {
            const col: i32 = @intCast(k / 5);
            const row: i32 = @intCast(k % 5);
            const x = m[0] + 24 + col * 284;
            const y = m[1] + 116 + row * 36;
            var nb: [4]u8 = undefined;
            const rank = std.fmt.bufPrint(&nb, "{d}.", .{k + 1}) catch "";
            _ = c.text(fonts.t24, x + 36 - cv.textWidth(fonts.t24, rank, 1), y, rank, 1, DIM);
            _ = ui.label(c, fonts.t24, x + 44, y, bd.name(k), 168, TEXT, false);
            const sc = std.fmt.bufPrint(&nb, "{d}", .{bd.scores[k]}) catch "";
            _ = c.text(fonts.t24, x + 260 - cv.textWidth(fonts.t24, sc, 1), y, sc, 1, if (k == 0) FOOD else TEXT);
        }
    } else {
        const bl = std.fmt.bufPrint(&b, "The best score on this tablet is {d}.", .{s.best}) catch "";
        centre(c, fonts.t24, m[1] + 160, bl, TEXT);
    }
    centre(c, fonts.t24, bottom, "Touch the screen to play again.", ACCENT);
}

/// A game in play, for --png: score 24, a long snake, the best scores 30
/// and 54.
pub fn demo(now_ms: i64) Game {
    var g = Game.init(now_ms, 30);
    g.reset(now_ms);
    g.grid = @splat(.empty);
    g.tail = 0;
    g.len = 0;
    // A path that turns: right, down, left, down, right.
    const path = [_][3]i32{ .{ 4, 3, 0 }, .{ 12, 3, 1 }, .{ 12, 7, 2 }, .{ 7, 7, 1 }, .{ 7, 10, 0 }, .{ 13, 10, 0 } };
    var x: i32 = path[0][0];
    var y: i32 = path[0][1];
    g.push(at(x, y));
    for (path[1..]) |p| {
        while (x != p[0] or y != p[1]) {
            x += std.math.sign(p[0] - x);
            y += std.math.sign(p[1] - y);
            g.push(at(x, y));
        }
    }
    g.dir = .right;
    g.score = @intCast(g.len - start_len);
    g.food = at(20, 10);
    g.grid[g.food] = .food;
    var bd: Board = .{};
    bd.add("Hall tablet", 54);
    g.setBoard(bd);
    return g;
}

/// The game-over screen, for --png: the top 10 of all tablets.
pub fn demoOver(now_ms: i64) Game {
    var g = demo(now_ms);
    g.phase = .over;
    const names = [_][]const u8{ "Hall tablet", "Flat 3 kitchen", "Lounge", "Nan's tablet", "Hall tablet 2", "Office", "Flat 1", "Landing", "Garage", "Spare room" };
    const scores = [_]u32{ 54, 41, 37, 30, 26, 19, 15, 12, 8, 3 };
    var bd: Board = .{};
    for (names, scores) |n, s| bd.add(n, s);
    g.setBoard(bd);
    return g;
}

// ---- tests ----------------------------------------------------------------------

fn swipeFrom(g: *Game, id: i32, x0: i32, y0: i32, x1: i32, y1: i32, t: i64) void {
    _ = g.update(&.{.{ .id = id, .x = x0, .y = y0 }}, t);
    _ = g.update(&.{.{ .id = id, .x = x1, .y = y1 }}, t + 1);
    _ = g.update(&.{}, t + 2);
}

test "snake: a tap starts, the snake moves one cell for each step" {
    var g = Game.init(0, 0);
    _ = g.update(&.{}, 1000);
    try std.testing.expect(g.phase == .ready);
    _ = g.update(&.{.{ .id = 1, .x = 300, .y = 300 }}, 1000);
    _ = g.update(&.{}, 1001);
    try std.testing.expect(g.phase == .play);
    const h0 = g.head();
    _ = g.update(&.{}, 1000 + stepMs(0));
    try std.testing.expectEqual(h0 + 1, g.head());
    try std.testing.expectEqual(@as(usize, start_len), g.len);
}

test "snake: a swipe of 30 px turns, a shorter one does not, no turn back" {
    var g = Game.init(0, 0);
    g.reset(0);
    // 20 px: no turn.
    swipeFrom(&g, 1, 300, 300, 300, 320, 0);
    try std.testing.expectEqual(@as(usize, 0), g.nturns);
    // Left is back on itself: no turn.
    swipeFrom(&g, 2, 300, 300, 260, 300, 10);
    try std.testing.expectEqual(@as(usize, 0), g.nturns);
    // 30 px down: a turn.
    swipeFrom(&g, 3, 300, 300, 305, 330, 20);
    try std.testing.expectEqual(@as(usize, 1), g.nturns);
    const h0 = g.head();
    _ = g.update(&.{}, stepMs(0));
    try std.testing.expect(g.dir == .down);
    try std.testing.expectEqual(h0 + cols, g.head());
}

test "snake: food makes it one cell longer and adds a point" {
    var g = Game.init(0, 0);
    g.reset(0);
    g.grid[g.food] = .empty;
    g.food = g.head() + 1;
    g.grid[g.food] = .food;
    _ = g.update(&.{}, stepMs(0));
    try std.testing.expectEqual(@as(u32, 1), g.score);
    try std.testing.expectEqual(@as(usize, start_len + 1), g.len);
    try std.testing.expect(g.grid[g.food] == .food);
}

test "snake: a wall ends the game, and the best score goes up" {
    var g = Game.init(0, 2);
    g.reset(0);
    g.score = 5;
    var t: i64 = 0;
    var a: Action = .none;
    while (a == .none and t < 60_000) {
        t += 16;
        a = g.update(&.{}, t);
    }
    try std.testing.expectEqual(Action.over, a);
    try std.testing.expect(g.phase == .over);
    try std.testing.expectEqual(@as(u32, 5), g.best);
    // A touch at once does not start a new game. After the pause it does.
    _ = g.update(&.{.{ .id = 9, .x = 300, .y = 300 }}, t + 100);
    try std.testing.expect(g.phase == .over);
    _ = g.update(&.{}, t + 200);
    _ = g.update(&.{.{ .id = 10, .x = 300, .y = 300 }}, t + over_pause_ms + 1);
    try std.testing.expect(g.phase == .play);
    try std.testing.expectEqual(@as(u32, 0), g.score);
}

test "snake: a hit on itself ends the game" {
    var g = Game.init(0, 0);
    g.reset(0);
    // Make it 5 long, then turn down, left, up into itself.
    g.len = 0;
    g.grid = @splat(.empty);
    for (0..5) |k| g.push(at(@intCast(5 + k), 5));
    g.turn(.down);
    try std.testing.expect(g.step());
    g.turn(.left);
    try std.testing.expect(g.step());
    g.turn(.up);
    try std.testing.expect(!g.step());
}

test "snake: the head can go where the tail was" {
    var g = Game.init(0, 0);
    g.reset(0);
    g.len = 0;
    g.grid = @splat(.empty);
    // A 2x2 loop of 4 cells: the head goes to the tail's cell.
    for ([_]u16{ at(5, 6), at(5, 5), at(6, 5), at(6, 6) }) |c| g.push(c);
    g.dir = .down;
    g.turn(.left);
    try std.testing.expect(g.step());
}

test "snake: Close is a tap on the button, a drag off it does nothing" {
    var g = Game.init(0, 0);
    const ex = exit_rect.x + 10;
    _ = g.update(&.{.{ .id = 4, .x = ex, .y = 30 }}, 10);
    _ = g.update(&.{.{ .id = 4, .x = 100, .y = 300 }}, 20);
    try std.testing.expectEqual(Action.none, g.update(&.{}, 30));
    try std.testing.expect(g.phase == .ready);
    _ = g.update(&.{.{ .id = 5, .x = ex, .y = 30 }}, 40);
    try std.testing.expectEqual(Action.exit, g.update(&.{}, 50));
}

test "snake: exit after 2 minutes with no touch" {
    var g = Game.init(0, 0);
    try std.testing.expectEqual(Action.none, g.update(&.{}, idle_ms - 1));
    try std.testing.expectEqual(Action.exit, g.update(&.{}, idle_ms));
}

test "snake: the snake gets faster as the score goes up" {
    try std.testing.expect(stepMs(10) < stepMs(0));
    try std.testing.expectEqual(step_min_ms, stepMs(1000));
}

test "snake: a step draws only the cells that changed" {
    var pixels: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &pixels, .width = W, .height = H, .stride = W };
    var g = demo(0);
    g.phase = .play;
    g.last_step_ms = 0;
    g.drawAll(c);
    _ = g.update(&.{}, stepMs(g.score));
    var rects: [16][4]i32 = undefined;
    const n = g.drawChanged(c, &rects);
    var area: i32 = 0;
    for (rects[0..n]) |r| area += r[2] * r[3];
    // The new head, the old head and the old tail.
    try std.testing.expectEqual(@as(usize, 3), n);
    try std.testing.expect(area <= 3 * cell * cell);
    // The same pixels as a full draw.
    var full: [W * H]u32 = undefined;
    var g2 = g;
    g2.drawAll(.{ .pixels = &full, .width = W, .height = H, .stride = W });
    try std.testing.expect(std.mem.eql(u32, &pixels, &full));
}

test "snake: the cells are 20 px or more, and the grid fits below the bar" {
    try std.testing.expect(cell >= 20);
    try std.testing.expect(field_y > bar_h and field_y + rows * cell <= H);
    try std.testing.expect(field_x >= 0 and field_x + cols * cell <= W);
}

test "snake: the auto player eats and stays alive for a while" {
    var g = Game.init(0, 0);
    g.reset(0);
    var t: i64 = 0;
    while (t < 60_000 and g.phase == .play) : (t += 16) {
        g.autoSteer();
        _ = g.update(&.{.{ .id = 1, .x = 300, .y = 300 }}, t);
    }
    try std.testing.expect(g.score >= 10);
}

test "snake: the best of all comes from the board, and the score board keeps 10" {
    var g = Game.init(0, 7);
    try std.testing.expectEqual(@as(?u32, null), g.allBest());
    var bd: Board = .{};
    for (0..12) |k| bd.add("a tablet with a very long name indeed", @intCast(40 - k));
    try std.testing.expectEqual(@as(usize, Board.max), bd.n);
    try std.testing.expectEqual(@as(usize, Board.name_max), bd.name(0).len);
    g.setBoard(bd);
    try std.testing.expectEqual(@as(?u32, 40), g.allBest());
}
