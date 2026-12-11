//! The Energy screen: the "Energy" row of the settings menu opens it
//! (REQ-HOUSE-050).
//!
//! 1. info: with no account, a line about the Bright app and "Add Bright
//!    account". With an account, its email and Remove. An account with no
//!    meter yet says so.
//! 2. add: "Bright email" and "Bright password" on the on-screen keyboard
//!    of the Wi-Fi setup (setup.zig `Keyboard`). The password shows as
//!    dots, with a Show button. Add starts the check.
//! 3. checking: "Checking..." while the tablet logs in.
//! 4. wrong: Bright refused the email and password. Try again goes back to
//!    add.
//! 5. no_answer: the tablet could not reach Bright. Try again goes back
//!    to add.
//! 6. remove: "Remove Bright account?" (Cancel, Remove).
//!
//! This file has no I/O: main.zig gives the touch events and the state of
//! the worker (`energy.View`), and sends the commands (`energy.Link`). So
//! --png can draw every screen.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");
const ui = @import("setup.zig");
const energy = @import("energy.zig");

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
const BAD: u32 = 0xff4f5e;
const ACCENT: u32 = 0x4fb3ff;

// The words on the screens (REQ-HOUSE-050). One word for one thing:
// "Bright", "meter", "usage".
pub const title = "Energy";
pub const need_app = "You need the free Bright app, with your smart meter added to it.";
pub const add_button = "Add Bright account";
pub const email_label = "Bright email";
pub const password_label = "Bright password";
pub const add_hint = "Type the email and password that you use in the Bright app.";
pub const checking = "Checking...";
pub const wrong = "Bright did not accept this email and password. Check them in the Bright app, then try again.";
pub const no_answer = "The tablet could not reach Bright. Check that the tablet is on Wi-Fi, then try again.";
pub const no_meter = "Your Bright account has no meter yet. Bright can take up to 2 days after you sign up.";
pub const no_meter_check = "The tablet checks again each hour.";
pub const account_label = "Bright account";
pub const shows_home = "Your usage shows on the home screen.";
pub const refused = "Bright no longer accepts this email and password. Remove the account, then add it again.";
pub const remove_question = "Remove Bright account?";
pub const remove_lines = [_][]const u8{ "The tablet stops showing your usage,", "and forgets this email and password." };

pub const Screen = enum { info, add, checking, wrong, no_answer, remove };
/// `submit`: main.zig sends the email and password to the worker
/// (`energy.Link.submit`). `remove`: main.zig sends Remove.
pub const Action = enum { none, close, submit, remove };
const Field = enum { email, password };

/// The screen goes back to the panel after this time with no touch, as
/// the menu does.
pub const idle_ms: i64 = 2 * 60 * 1000;

/// The tap area of Close (REQ-HOUSE-021).
const hit_close: Rect = .{ .x = 640, .y = 0, .w = 160, .h = 56 };
const btn_add: Rect = .{ .x = 632, .y = 8, .w = 160, .h = 38 };
const email_rect: Rect = .{ .x = 16, .y = 66, .w = 768, .h = 52 };
const password_rect: Rect = .{ .x = 16, .y = 132, .w = 768, .h = 52 };
const show_rect: Rect = .{ .x = password_rect.x + password_rect.w - 92, .y = password_rect.y + 8, .w = 84, .h = password_rect.h - 16 };
/// "Add Bright account", "Try again" and Remove: one button in the middle.
const btn_main: Rect = .{ .x = 220, .y = 330, .w = 360, .h = 56 };
const btn_cancel: Rect = .{ .x = 220, .y = 330, .w = 170, .h = 52 };
const btn_remove: Rect = .{ .x = 410, .y = 330, .w = 170, .h = 52 };

pub const Ui = struct {
    screen: Screen = .info,
    /// The state of the worker, from main.zig (`sync`).
    shown: energy.View = .{},
    email: energy.Text(energy.max_email) = .{},
    password: energy.Text(energy.max_password) = .{},
    field: Field = .email,
    show: bool = false,
    kb: ui.Keyboard = .{},
    down: ?[2]i32 = null,
    at: [2]i32 = .{ 0, 0 },
    last_touch_ms: i64 = 0,
    /// When the check started, for the bar that moves.
    started_ms: i64 = 0,

    pub fn open(now_ms: i64, v: energy.View) Ui {
        var u: Ui = .{ .last_touch_ms = now_ms, .shown = v };
        if (v.status == .checking) u.screen = .checking;
        return u;
    }

    /// True when the screen goes back to the panel.
    pub fn idle(u: *const Ui, now_ms: i64) bool {
        return now_ms - u.last_touch_ms >= idle_ms;
    }

    /// The state of the worker now. The checking screen shows the result
    /// when it comes.
    pub fn sync(u: *Ui, v: energy.View) void {
        u.shown = v;
        if (u.screen != .checking) return;
        u.screen = switch (v.status) {
            .checking => .checking,
            .wrong => .wrong,
            .no_answer => .no_answer,
            .none, .no_meter, .ok => .info,
        };
        if (u.screen == .info) u.password.wipe();
    }

    /// The account is kept (with or without a meter).
    pub fn hasAccount(u: *const Ui) bool {
        return u.shown.status == .ok or u.shown.status == .no_meter;
    }

    /// Write zeros over the password. main.zig calls it when the screen
    /// closes.
    pub fn wipe(u: *Ui) void {
        u.password.wipe();
    }

    pub fn canSubmit(u: *const Ui) bool {
        const e = u.email.get();
        const at = std.mem.indexOfScalar(u8, e, '@') orelse return false;
        return at > 0 and at + 1 < e.len and u.password.len > 0;
    }

    pub fn press(u: *Ui, x: i32, y: i32, now_ms: i64) void {
        u.down = .{ x, y };
        u.at = .{ x, y };
        u.last_touch_ms = now_ms;
    }

    pub fn move(u: *Ui, x: i32, y: i32, now_ms: i64) void {
        if (u.down == null) return;
        u.at = .{ x, y };
        u.last_touch_ms = now_ms;
    }

    /// A tap is a press and a release on the same button or key.
    pub fn release(u: *Ui, x: i32, y: i32, now_ms: i64) Action {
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
            .info => {
                if (tap(hit_close, d, up)) return .close;
                if (!tap(btn_main, d, up)) return .none;
                if (u.hasAccount()) {
                    u.screen = .remove;
                } else u.startAdd();
                return .none;
            },
            .add => {
                if (tap(ui.btn_back, d, up)) {
                    u.password.wipe();
                    u.screen = .info;
                    return .none;
                }
                if (tap(btn_add, d, up)) {
                    if (!u.canSubmit()) return .none;
                    u.screen = .checking;
                    u.started_ms = now_ms;
                    return .submit;
                }
                if (tap(show_rect, d, up)) {
                    u.show = !u.show;
                    return .none;
                }
                if (tap(email_rect, d, up)) {
                    u.field = .email;
                    return .none;
                }
                if (tap(password_rect, d, up)) {
                    u.field = .password;
                    return .none;
                }
                const k = u.kb.keyAt(d) orelse return .none;
                if (!k.r.has(up)) return .none;
                switch (u.kb.key(k, now_ms)) {
                    .none => {},
                    .char => |ch| u.append(ch),
                    .del => {
                        const t = u.focused();
                        if (t.len > 0) t.len -= 1;
                    },
                }
                return .none;
            },
            .checking => {
                if (tap(hit_close, d, up)) return .close;
                return .none;
            },
            .wrong, .no_answer => {
                if (tap(hit_close, d, up)) return .close;
                if (tap(btn_main, d, up)) {
                    u.screen = .add;
                    u.field = .password;
                }
                return .none;
            },
            .remove => {
                if (tap(hit_close, d, up)) return .close;
                if (tap(btn_cancel, d, up)) u.screen = .info;
                if (tap(btn_remove, d, up)) {
                    u.screen = .info;
                    u.shown = .{};
                    return .remove;
                }
                return .none;
            },
        }
    }

    fn startAdd(u: *Ui) void {
        u.screen = .add;
        u.field = if (u.email.len == 0) .email else .password;
        u.password.wipe();
        u.show = false;
        u.kb = .{};
    }

    fn focused(u: *Ui) *energy.Text(energy.max_email) {
        return if (u.field == .email) &u.email else &u.password;
    }

    fn append(u: *Ui, ch: u8) void {
        const t = u.focused();
        if (t.len < t.buf.len) {
            t.buf[t.len] = ch;
            t.len += 1;
        }
    }

    fn isDown(u: *const Ui, r: Rect) bool {
        const d = u.down orelse return false;
        return r.has(d) and r.has(u.at);
    }
};

// ---- drawing ------------------------------------------------------------------

/// Text in lines of at most `max` pixels, cut at spaces. Returns the y
/// under the last line.
pub fn wrapped(c: Canvas, font: fonts.Font, x: i32, y: i32, text: []const u8, max: i32, color: u32) i32 {
    const per: usize = @intCast(@divTrunc(max, font.w));
    var rest = text;
    var ly = y;
    while (rest.len > 0) {
        var cut = rest.len;
        if (rest.len > per) {
            cut = std.mem.lastIndexOfScalar(u8, rest[0 .. per + 1], ' ') orelse per;
        }
        _ = c.text(font, x, ly, std.mem.trimEnd(u8, rest[0..cut], " "), 1, color);
        rest = std.mem.trimStart(u8, rest[cut..], " ");
        ly += font.h + 10;
    }
    return ly;
}

pub fn draw(u: *const Ui, c: Canvas, now_ms: i64) void {
    c.clear(BG);
    if (u.screen == .add) return drawAdd(u, c, now_ms);
    ui.header(c, title);
    ui.button(c, ui.btn_close, "Close", TEXT, u.isDown(hit_close));
    switch (u.screen) {
        .add => unreachable,
        .info => drawInfo(u, c),
        .checking => {
            _ = c.text(fonts.t24, 64, 180, checking, 1, TEXT);
            // A bar that moves while the tablet waits.
            const x = 64 + @as(i32, @intCast(@mod(@divTrunc(now_ms - u.started_ms, 8), 600)));
            c.fill(64, 230, 672, 6, CARD);
            c.fill(@min(x, 736 - 72), 230, 72, 6, ACCENT);
        },
        .wrong, .no_answer => {
            _ = wrapped(c, fonts.t24, 64, 120, if (u.screen == .wrong) wrong else no_answer, 680, TEXT);
            ui.button(c, btn_main, "Try again", TEXT, u.isDown(btn_main));
        },
        .remove => {
            _ = c.text(fonts.t32, 64, 140, remove_question, 1, TEXT);
            _ = c.text(fonts.t24, 64, 204, remove_lines[0], 1, DIM);
            _ = c.text(fonts.t24, 64, 238, remove_lines[1], 1, DIM);
            ui.button(c, btn_cancel, "Cancel", TEXT, u.isDown(btn_cancel));
            ui.button(c, btn_remove, "Remove", BAD, u.isDown(btn_remove));
        },
    }
}

fn drawInfo(u: *const Ui, c: Canvas) void {
    if (!u.hasAccount()) {
        _ = wrapped(c, fonts.t24, 64, 120, need_app, 680, TEXT);
        ui.button(c, btn_main, add_button, ACCENT, u.isDown(btn_main));
        return;
    }
    var y: i32 = 80;
    if (u.shown.status == .no_meter) {
        y = wrapped(c, fonts.t24, 64, y, no_meter, 680, TEXT);
        y = wrapped(c, fonts.t24, 64, y, no_meter_check, 680, DIM) + 8;
    }
    _ = c.text(fonts.t16, 64, y, account_label, 1, DIM);
    _ = ui.label(c, fonts.t24, 64, y + 22, u.shown.email.get(), 680, TEXT, false);
    y += 68;
    if (u.shown.refused) {
        _ = wrapped(c, fonts.t24, 64, y, refused, 680, BAD);
    } else if (u.shown.status == .ok) {
        _ = wrapped(c, fonts.t24, 64, y, shows_home, 680, DIM);
    }
    ui.button(c, btn_main, "Remove", BAD, u.isDown(btn_main));
}

fn drawField(u: *const Ui, c: Canvas, r: Rect, name: []const u8, value: []const u8, focused: bool, masked: bool, now_ms: i64) void {
    c.fill(r.x, r.y, r.w, r.h, CARD);
    c.outline(r.x, r.y, r.w, r.h, if (focused) ACCENT else EDGE);
    _ = c.text(fonts.t16, r.x + 10, r.y + 4, name, 1, DIM);
    const room: i32 = r.w - 120;
    var x = r.x + 10;
    if (masked and !u.show) {
        var bb: [energy.max_password * 3]u8 = undefined;
        var n: usize = 0;
        const fit: usize = @intCast(@divTrunc(room, fonts.t24.w));
        for (0..@min(value.len, fit)) |_| {
            @memcpy(bb[n..][0..3], "\u{2022}");
            n += 3;
        }
        x += c.text(fonts.t24, x, r.y + 22, bb[0..n], 1, TEXT);
    } else {
        x += ui.label(c, fonts.t24, x, r.y + 22, value, room, TEXT, true);
    }
    // The cursor blinks in the focused field.
    if (focused and @mod(@divTrunc(now_ms, 500), 2) == 0) c.fill(x + 1, r.y + 22, 2, 24, ACCENT);
}

fn drawAdd(u: *const Ui, c: Canvas, now_ms: i64) void {
    c.fill(0, 0, W, ui.header_h, CARD);
    c.fill(0, ui.header_h, W, 1, EDGE);
    ui.button(c, ui.btn_back, "\u{2190} Back", TEXT, u.isDown(ui.btn_back));
    _ = c.text(fonts.t24, 136, 14, account_label, 1, TEXT);
    const ok = u.canSubmit();
    ui.button(c, btn_add, "Add", if (ok) GOOD else EDGE, ok and u.isDown(btn_add));
    drawField(u, c, email_rect, email_label, u.email.get(), u.field == .email, false, now_ms);
    drawField(u, c, password_rect, password_label, u.password.get(), u.field == .password, true, now_ms);
    ui.button(c, show_rect, if (u.show) "Hide" else "Show", DIM, u.isDown(show_rect));
    _ = c.text(fonts.t16, 26, 196, add_hint, 1, DIM);
    u.kb.draw(c, u.down, u.at);
}

// ---- tests ----------------------------------------------------------------------

const testing = std.testing;

fn tapAt(u: *Ui, p: [2]i32) Action {
    u.press(p[0], p[1], 0);
    return u.release(p[0], p[1], 0);
}

fn centre(r: Rect) [2]i32 {
    return .{ r.x + @divTrunc(r.w, 2), r.y + @divTrunc(r.h, 2) };
}

/// Type `s` on the keyboard, key by key.
fn typeText(u: *Ui, s: []const u8) !void {
    for (s) |ch| {
        var found: ?[2]i32 = null;
        for ([_]ui.Layer{ .lower, .upper, .sym }) |layer| {
            u.kb.layer = layer;
            var y: i32 = ui.kb_y + 10;
            while (y < H and found == null) : (y += 10) {
                var x: i32 = 5;
                while (x < W) : (x += 10) if (u.kb.keyAt(.{ x, y })) |k| if (k.kind == .char and k.ch == ch) {
                    found = .{ x, y };
                    break;
                };
            }
            if (found != null) break;
        }
        _ = tapAt(u, found orelse return error.NoKey);
    }
}

test "energy screen: Add, type the email and the password, Add sends them (REQ-HOUSE-050)" {
    var u = Ui.open(0, .{});
    try testing.expect(u.screen == .info);
    // Add is the button under the line about the Bright app.
    _ = tapAt(&u, centre(btn_main));
    try testing.expect(u.screen == .add and u.field == .email);
    try testing.expect(!u.canSubmit());
    try typeText(&u, "a@example.com");
    try testing.expectEqualStrings("a@example.com", u.email.get());
    try testing.expectEqual(Action.none, tapAt(&u, centre(btn_add)));
    _ = tapAt(&u, centre(password_rect));
    try typeText(&u, "pw1");
    try testing.expectEqualStrings("pw1", u.password.get());
    // Show turns the dots off and on.
    _ = tapAt(&u, centre(show_rect));
    try testing.expect(u.show);
    try testing.expectEqual(Action.submit, tapAt(&u, centre(btn_add)));
    try testing.expect(u.screen == .checking);
    // The worker says: wrong. Try again keeps the email.
    u.sync(.{ .status = .wrong });
    try testing.expect(u.screen == .wrong);
    _ = tapAt(&u, centre(btn_main));
    try testing.expect(u.screen == .add and u.field == .password);
    try testing.expectEqualStrings("a@example.com", u.email.get());
    _ = tapAt(&u, centre(btn_add));
    var v: energy.View = .{ .status = .ok };
    v.email.set("a@example.com");
    u.sync(v);
    try testing.expect(u.screen == .info and u.hasAccount());
    // The password is gone from the screen after the check.
    try testing.expectEqual(@as(usize, 0), u.password.len);
}

test "energy screen: Remove asks first, Close is at the top right" {
    var v: energy.View = .{ .status = .no_meter };
    v.email.set("a@example.com");
    var u = Ui.open(0, v);
    _ = tapAt(&u, centre(btn_main));
    try testing.expect(u.screen == .remove);
    _ = tapAt(&u, centre(btn_cancel));
    try testing.expect(u.screen == .info);
    _ = tapAt(&u, centre(btn_main));
    try testing.expectEqual(Action.remove, tapAt(&u, centre(btn_remove)));
    try testing.expect(u.screen == .info and !u.hasAccount());
    for (std.enums.values(Screen)) |s| {
        if (s == .add) continue;
        u.screen = s;
        try testing.expectEqual(Action.close, tapAt(&u, .{ 760, 20 }));
    }
    // The add screen has Back, not Close.
    u.screen = .add;
    try testing.expectEqual(Action.none, tapAt(&u, centre(ui.btn_back)));
    try testing.expect(u.screen == .info);
    try testing.expect(u.idle(idle_ms));
}

test "energy screen: each screen draws, the words fit" {
    var pixels: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &pixels, .width = W, .height = H, .stride = W };
    var u = Ui.open(0, .{});
    for (std.enums.values(Screen)) |s| {
        u.screen = s;
        draw(&u, c, 0);
    }
    u.shown.status = .no_meter;
    u.shown.refused = true;
    u.screen = .info;
    draw(&u, c, 0);
    // Lines that do not wrap fit in the screen.
    for ([_][]const u8{remove_question}) |t| try testing.expect(cv.textWidth(fonts.t32, t, 1) <= 680);
    for (remove_lines) |t| try testing.expect(cv.textWidth(fonts.t24, t, 1) <= 680);
    try testing.expect(cv.textWidth(fonts.t16, add_hint, 1) <= 760);
    try testing.expect(cv.textWidth(fonts.t24, add_button, 1) <= btn_main.w - 20);
    // No jargon on the screens.
    for ([_][]const u8{ need_app, wrong, no_answer, no_meter, no_meter_check, shows_home, refused, add_hint }) |t| {
        for ([_][]const u8{ "API", "token", "DCC", "MQTT", "Glow" }) |j| try testing.expect(std.mem.indexOf(u8, t, j) == null);
    }
}
