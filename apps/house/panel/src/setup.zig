//! The Wi-Fi setup screens (800x480, touch).
//!
//! 1. list: the networks of the last scan, strongest first, then "Other
//!    network...". Drag to scroll. Tap a network to choose it.
//! 2. entry: the password (and, for "Other network...", the name) on an
//!    on-screen keyboard. Connect starts /bin/wifi-apply.
//! 3. connecting: until wifi-apply writes its result.
//! 4. result: connected (Done), or the reason it failed (Try again).
//! 5. forget: "Forget <name>?" (Cancel, Forget). The saved network is the
//!    first row of the list, with a Forget button (REQ-HOUSE-024). Forget
//!    starts /bin/wifi-forget.
//! 6. forgetting: until wifi-forget writes its result.
//!
//! This file has no I/O: main.zig runs the scan, wifi-apply and
//! wifi-forget, and gives
//! the touch events and the results to Setup. So --png can draw every
//! screen.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");

const Canvas = cv.Canvas;

pub const W = 800;
pub const H = 480;

// The colours of view.zig. DIM is the one grey for secondary text.
const BG: u32 = 0x000000;
const CARD: u32 = 0x0d1115;
const EDGE: u32 = 0x1f262d;
const KEY: u32 = 0x1a2027;
const KEY_DOWN: u32 = 0x2f3a45;
const TEXT: u32 = 0xe8eaec;
const DIM: u32 = 0x87909a;
const GOOD: u32 = 0x4cd07a;
const WARN: u32 = 0xffb02e;
const BAD: u32 = 0xff4f5e;
const ACCENT: u32 = 0x4fb3ff;

pub const max_nets = 64;

pub const Net = struct {
    /// The SSID bytes (iw's \xNN escapes decoded).
    ssid: [32]u8 = undefined,
    len: u8 = 0,
    /// dBm.
    signal: i32 = -100,
    secure: bool = false,
    /// False for the saved network when the scan did not find it.
    in_range: bool = true,

    pub fn name(n: *const Net) []const u8 {
        return n.ssid[0..n.len];
    }
};

pub const Screen = enum { list, entry, connecting, result, forget, forgetting };
pub const Layer = enum { lower, upper, sym };
const Field = enum { ssid, psk };

pub const Action = enum { none, close, rescan, connect, forget };

pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,

    pub fn has(r: Rect, p: [2]i32) bool {
        return p[0] >= r.x and p[0] < r.x + r.w and p[1] >= r.y and p[1] < r.y + r.h;
    }
};

// Layout.
pub const header_h = 52;
const list_y = 56;
const row_h = 60;
const list_h = H - list_y;
pub const btn_close: Rect = .{ .x = 688, .y = 8, .w = 104, .h = 38 };
const btn_rescan: Rect = .{ .x = 568, .y = 8, .w = 112, .h = 38 };
pub const btn_back: Rect = .{ .x = 8, .y = 8, .w = 112, .h = 38 };
const btn_connect: Rect = .{ .x = 632, .y = 8, .w = 160, .h = 38 };
/// The two buttons of the forget screen and of a failed result.
const btn_left: Rect = .{ .x = 220, .y = 330, .w = 170, .h = 52 };
const btn_right: Rect = .{ .x = 410, .y = 330, .w = 170, .h = 52 };
pub const kb_y = 228;
const key_pitch = 50;
/// A finger that moves more than this is a drag, not a tap.
pub const drag_px = 12;

pub const Setup = struct {
    screen: Screen = .list,
    nets: [max_nets]Net = undefined,
    n: usize = 0,
    scanning: bool = false,
    /// Pixels the list is scrolled down.
    scroll: i32 = 0,

    // The finger.
    down: ?[2]i32 = null,
    at: [2]i32 = .{ 0, 0 },
    scroll0: i32 = 0,
    dragged: bool = false,

    // The entry screen.
    /// "Other network...": the user types the name too.
    hidden: bool = false,
    secure: bool = true,
    field: Field = .psk,
    ssid: [32]u8 = undefined,
    ssid_len: usize = 0,
    psk: [63]u8 = undefined,
    psk_len: usize = 0,
    kb: Keyboard = .{},
    show: bool = false,

    /// The saved network (/tmp/wifi-ssid), and its address when it is in
    /// use (/tmp/wifi-ip).
    cur_ssid: [32]u8 = undefined,
    cur_ssid_len: usize = 0,
    cur_ip: [16]u8 = undefined,
    cur_ip_len: usize = 0,

    result_ok: bool = false,
    /// The result is of wifi-forget, not of wifi-apply.
    result_forget: bool = false,
    result: [96]u8 = undefined,
    result_len: usize = 0,
    started_ms: i64 = 0,

    pub fn setCurrent(s: *Setup, ssid: []const u8, ip: []const u8) void {
        s.cur_ssid_len = @min(ssid.len, s.cur_ssid.len);
        @memcpy(s.cur_ssid[0..s.cur_ssid_len], ssid[0..s.cur_ssid_len]);
        s.cur_ip_len = @min(ip.len, s.cur_ip.len);
        @memcpy(s.cur_ip[0..s.cur_ip_len], ip[0..s.cur_ip_len]);
        s.pinSaved();
    }

    /// True when there is a saved network. Its row is the first row, with
    /// Forget.
    pub fn hasSaved(s: *const Setup) bool {
        return s.cur_ssid_len > 0 and s.n > 0;
    }

    pub fn savedSsid(s: *const Setup) []const u8 {
        return s.cur_ssid[0..s.cur_ssid_len];
    }

    pub fn setResult(s: *Setup, ok: bool, msg: []const u8) void {
        s.screen = .result;
        s.result_ok = ok;
        s.result_forget = false;
        s.result_len = @min(msg.len, s.result.len);
        @memcpy(s.result[0..s.result_len], msg[0..s.result_len]);
    }

    /// The result of wifi-forget. After "ok" there is no saved network,
    /// and the list shows no network in use (REQ-HOUSE-024).
    pub fn setForgotten(s: *Setup, ok: bool, msg: []const u8) void {
        if (ok) {
            s.setCurrent("", "");
            s.screen = .list;
            s.scrollTo(0);
            return;
        }
        s.setResult(false, msg);
        s.result_forget = true;
    }

    /// Put the saved network first in the list. The other networks follow,
    /// strongest first. When the scan did not find the saved network, it
    /// gets a row that is not in range, so Forget is always there
    /// (REQ-HOUSE-024).
    fn pinSaved(s: *Setup) void {
        // Remove the old row that is not in range, and sort again.
        var k: usize = 0;
        for (0..s.n) |i| if (s.nets[i].in_range) {
            s.nets[k] = s.nets[i];
            k += 1;
        };
        s.n = k;
        var i: usize = 1;
        while (i < s.n) : (i += 1) {
            const v = s.nets[i];
            var j = i;
            while (j > 0 and s.nets[j - 1].signal < v.signal) : (j -= 1) s.nets[j] = s.nets[j - 1];
            s.nets[j] = v;
        }
        if (s.cur_ssid_len > 0) {
            const saved = s.savedSsid();
            var at: ?usize = null;
            for (s.nets[0..s.n], 0..) |*net, x| if (std.mem.eql(u8, net.name(), saved)) {
                at = x;
                break;
            };
            var pinned: Net = .{ .in_range = false, .len = @intCast(saved.len) };
            if (at) |x| pinned = s.nets[x] else @memcpy(pinned.ssid[0..saved.len], saved);
            // A full list loses its weakest network.
            var j = at orelse @min(s.n, max_nets - 1);
            if (at == null and s.n < max_nets) s.n += 1;
            while (j > 0) : (j -= 1) s.nets[j] = s.nets[j - 1];
            s.nets[0] = pinned;
        }
        s.scroll = std.math.clamp(s.scroll, 0, s.maxScroll());
    }

    fn rows(s: *const Setup) i32 {
        return @intCast(s.n + 1); // + "Other network..."
    }

    pub fn scrollTo(s: *Setup, px: i32) void {
        s.scroll = std.math.clamp(px, 0, s.maxScroll());
    }

    fn maxScroll(s: *const Setup) i32 {
        return @max(0, s.rows() * row_h - list_h);
    }

    // ---- touch ----------------------------------------------------------

    pub fn press(s: *Setup, x: i32, y: i32) void {
        s.down = .{ x, y };
        s.at = .{ x, y };
        s.scroll0 = s.scroll;
        s.dragged = false;
    }

    pub fn move(s: *Setup, x: i32, y: i32) void {
        const d = s.down orelse return;
        s.at = .{ x, y };
        if (@abs(y - d[1]) > drag_px or @abs(x - d[0]) > drag_px) s.dragged = true;
        if (s.screen == .list and s.dragged and d[1] >= list_y)
            s.scroll = std.math.clamp(s.scroll0 - (y - d[1]), 0, s.maxScroll());
    }

    pub fn release(s: *Setup, x: i32, y: i32, now_ms: i64) Action {
        const d = s.down orelse return .none;
        s.down = null;
        if (s.dragged) return .none;
        const p: [2]i32 = .{ d[0], d[1] }; // where the tap started
        _ = x;
        _ = y;
        return switch (s.screen) {
            .list => s.tapList(p),
            .entry => s.tapEntry(p, now_ms),
            .connecting, .forgetting => .none,
            .result => s.tapResult(p),
            .forget => s.tapForget(p),
        };
    }

    fn tapList(s: *Setup, p: [2]i32) Action {
        if (btn_close.has(p)) return .close;
        if (btn_rescan.has(p)) return if (s.scanning) .none else .rescan;
        if (p[1] < list_y) return .none;
        const row = @divTrunc(p[1] - list_y + s.scroll, row_h);
        if (row < 0 or row >= s.rows()) return .none;
        const r: usize = @intCast(row);
        if (r == 0 and s.hasSaved()) {
            if (forgetRect(list_y - s.scroll).has(p)) {
                s.screen = .forget;
                return .none;
            }
            if (!s.nets[0].in_range) return .none;
        }
        s.psk_len = 0;
        s.kb = .{};
        s.show = false;
        if (r == s.n) {
            s.hidden = true;
            s.secure = true;
            s.ssid_len = 0;
            s.field = .ssid;
            s.screen = .entry;
            return .none;
        }
        const net = &s.nets[r];
        s.hidden = false;
        s.secure = net.secure;
        s.ssid_len = net.len;
        @memcpy(s.ssid[0..net.len], net.name());
        s.field = .psk;
        if (!net.secure) return s.startConnect();
        s.screen = .entry;
        return .none;
    }

    fn startConnect(s: *Setup) Action {
        s.screen = .connecting;
        s.started_ms = 0; // main.zig sets it
        return .connect;
    }

    fn canConnect(s: *const Setup) bool {
        if (s.hidden) return s.ssid_len > 0 and (s.psk_len == 0 or s.psk_len >= 8);
        return !s.secure or s.psk_len >= 8;
    }

    fn tapEntry(s: *Setup, p: [2]i32, now_ms: i64) Action {
        if (btn_back.has(p)) {
            s.screen = .list;
            return .none;
        }
        if (btn_connect.has(p)) return if (s.canConnect()) s.startConnect() else .none;
        const f = fieldRects(s);
        if (f.show.has(p)) {
            s.show = !s.show;
            return .none;
        }
        if (s.hidden and f.ssid.has(p)) {
            s.field = .ssid;
            return .none;
        }
        if (f.psk.has(p)) {
            s.field = .psk;
            return .none;
        }
        if (s.kb.keyAt(p)) |k| s.typeKey(k, now_ms);
        return .none;
    }

    fn typeKey(s: *Setup, k: Key, now_ms: i64) void {
        switch (s.kb.key(k, now_ms)) {
            .none => {},
            .char => |ch| s.append(ch),
            .del => {
                if (s.field == .ssid) {
                    if (s.ssid_len > 0) s.ssid_len -= 1;
                } else if (s.psk_len > 0) s.psk_len -= 1;
            },
        }
    }

    fn append(s: *Setup, ch: u8) void {
        if (s.field == .ssid) {
            if (s.ssid_len < s.ssid.len) {
                s.ssid[s.ssid_len] = ch;
                s.ssid_len += 1;
            }
        } else if (s.psk_len < s.psk.len) {
            s.psk[s.psk_len] = ch;
            s.psk_len += 1;
        }
    }

    fn tapForget(s: *Setup, p: [2]i32) Action {
        if (btn_close.has(p)) return .close;
        if (btn_left.has(p)) {
            s.screen = .list;
            return .none;
        }
        if (btn_right.has(p)) {
            s.screen = .forgetting;
            s.started_ms = 0; // main.zig sets it
            return .forget;
        }
        return .none;
    }

    fn tapResult(s: *Setup, p: [2]i32) Action {
        const b = resultButtons(s);
        if (b.primary.has(p)) {
            if (s.result_forget) {
                s.screen = .list;
                return .none;
            }
            if (s.result_ok) return .close;
            s.screen = .entry; // try again, with the same password
            if (!s.secure and !s.hidden) s.screen = .list;
            return .none;
        }
        if (b.secondary) |r| if (r.has(p)) {
            s.screen = .list;
            return .none;
        };
        return .none;
    }

    // ---- scan results -------------------------------------------------------

    /// Read `iw dev wlan0 scan` output. One entry per name: the strongest.
    pub fn setScan(s: *Setup, text: []const u8) void {
        s.n = 0;
        var cur: Net = .{};
        var have = false;
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |raw| {
            if (std.mem.startsWith(u8, raw, "BSS ")) {
                if (have) s.add(cur);
                cur = .{};
                have = true;
                continue;
            }
            const line = std.mem.trim(u8, raw, " \t\r");
            if (std.mem.startsWith(u8, line, "signal:")) {
                const v = std.mem.trim(u8, line["signal:".len..], " ");
                const end = std.mem.indexOfAny(u8, v, ". ") orelse v.len;
                cur.signal = std.fmt.parseInt(i32, v[0..end], 10) catch -100;
            } else if (std.mem.startsWith(u8, line, "SSID:")) {
                cur.len = @intCast(unescape(&cur.ssid, std.mem.trimStart(u8, line["SSID:".len..], " ")));
            } else if (std.mem.startsWith(u8, line, "RSN:") or std.mem.startsWith(u8, line, "WPA:")) {
                cur.secure = true;
            } else if (std.mem.startsWith(u8, line, "capability:") and std.mem.indexOf(u8, line, "Privacy") != null) {
                cur.secure = true;
            }
        }
        if (have) s.add(cur);
        // The saved network first, then the others, strongest first.
        s.pinSaved();
        s.scanning = false;
    }

    fn add(s: *Setup, net: Net) void {
        if (net.len == 0) return; // a hidden network: "Other network..."
        for (s.nets[0..s.n]) |*o| if (std.mem.eql(u8, o.name(), net.name())) {
            if (net.signal > o.signal) o.signal = net.signal;
            o.secure = o.secure or net.secure;
            return;
        };
        if (s.n == max_nets) return;
        s.nets[s.n] = net;
        s.n += 1;
    }

    /// The wpa_supplicant file for the chosen network. The SSID is in hex,
    /// so any byte is safe.
    pub fn writeConf(s: *const Setup, buf: []u8) ![]const u8 {
        var w: std.Io.Writer = .fixed(buf);
        try w.writeAll("network={\n\tssid=");
        for (s.ssid[0..s.ssid_len]) |b| try w.print("{x:0>2}", .{b});
        try w.writeAll("\n");
        if (s.hidden) try w.writeAll("\tscan_ssid=1\n");
        if (s.psk_len == 0) {
            try w.writeAll("\tkey_mgmt=NONE\n");
        } else {
            // wpa_supplicant takes the text up to the last quote, so a quote
            // in the password is safe.
            try w.print("\tpsk=\"{s}\"\n", .{s.psk[0..s.psk_len]});
        }
        try w.writeAll("}\n");
        return w.buffered();
    }

    pub fn chosenSsid(s: *const Setup) []const u8 {
        return s.ssid[0..s.ssid_len];
    }
};

/// Decode iw's \xNN escapes. Returns the length.
fn unescape(out: *[32]u8, in: []const u8) usize {
    var n: usize = 0;
    var i: usize = 0;
    while (i < in.len and n < out.len) {
        if (in[i] == '\\' and i + 3 < in.len + 0 and in[i + 1] == 'x') {
            if (std.fmt.parseInt(u8, in[i + 2 .. i + 4], 16)) |b| {
                out[n] = b;
                n += 1;
                i += 4;
                continue;
            } else |_| {}
        }
        out[n] = in[i];
        n += 1;
        i += 1;
    }
    return n;
}

// ---- the keyboard -------------------------------------------------------------

pub const KeyKind = enum { char, shift, del, layer, space };
pub const Key = struct { r: Rect, kind: KeyKind, ch: u8 = 0, label: []const u8 = "" };

const rows_lower = [_][]const u8{ "1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm" };
const rows_upper = [_][]const u8{ "1234567890", "QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM" };
const rows_sym = [_][]const u8{ "!@#$%^&*()", "-_=+[]{}\\|", ";:'\",.<>/", "?`~" };

/// The on-screen keyboard in the lower part of the screen (from y = kb_y).
/// The Wi-Fi password entry and the sensor name entry (pairing.zig) use it.
pub const Keyboard = struct {
    layer: Layer = .lower,
    caps: bool = false,
    last_shift_ms: i64 = -10_000,

    /// What a key gives to the text field.
    pub const Out = union(enum) { none, char: u8, del };

    /// The key at `p`, or null.
    pub fn keyAt(kb: *const Keyboard, p: [2]i32) ?Key {
        var keys: [48]Key = undefined;
        const n = layout(kb.layer, &keys);
        for (keys[0..n]) |k| if (k.r.has(p)) return k;
        return null;
    }

    /// Use key `k`. Shift is one capital letter, two shifts in 0.5 s are
    /// caps lock.
    pub fn key(kb: *Keyboard, k: Key, now_ms: i64) Out {
        switch (k.kind) {
            .char => {
                if (kb.layer == .upper and !kb.caps) kb.layer = .lower;
                return .{ .char = k.ch };
            },
            .space => return .{ .char = ' ' },
            .del => return .del,
            .shift => {
                if (kb.layer == .upper and !kb.caps and now_ms - kb.last_shift_ms < 500) {
                    kb.caps = true;
                } else if (kb.layer == .upper) {
                    kb.layer = .lower;
                    kb.caps = false;
                } else {
                    kb.layer = .upper;
                    kb.caps = false;
                }
                kb.last_shift_ms = now_ms;
            },
            .layer => {
                kb.layer = if (kb.layer == .sym) .lower else .sym;
                kb.caps = false;
            },
        }
        return .none;
    }

    /// Draw the keys. `down` and `at`: the finger, for the pressed key.
    pub fn draw(kb: *const Keyboard, c: Canvas, down: ?[2]i32, at: [2]i32) void {
        var keys: [48]Key = undefined;
        const n = layout(kb.layer, &keys);
        for (keys[0..n]) |k| {
            const pressed = if (down) |d| k.r.has(d) and k.r.has(at) else false;
            const special = k.kind != .char;
            c.fill(k.r.x, k.r.y, k.r.w, k.r.h, if (pressed) KEY_DOWN else if (special) CARD else KEY);
            var one: [1]u8 = .{k.ch};
            const t: []const u8 = if (k.kind == .char) &one else k.label;
            var col: u32 = TEXT;
            if (k.kind == .shift and kb.layer == .upper) col = ACCENT;
            const tw = cv.textWidth(fonts.t24, t, 1);
            _ = c.text(fonts.t24, k.r.x + @divTrunc(k.r.w - tw, 2), k.r.y + 12, t, 1, col);
            if (k.kind == .shift and kb.caps) c.fill(k.r.x + 44, k.r.y + 38, 30, 3, ACCENT);
        }
    }
};

fn layout(layer: Layer, out: *[48]Key) usize {
    const rs = switch (layer) {
        .lower => rows_lower,
        .upper => rows_upper,
        .sym => rows_sym,
    };
    var n: usize = 0;
    const kh = key_pitch - 2;
    for (rs, 0..) |row, r| {
        const y: i32 = kb_y + @as(i32, @intCast(r)) * key_pitch;
        const x0: i32 = switch (r) {
            0, 1 => 1,
            2 => 41,
            else => 121,
        };
        for (row, 0..) |ch, i| {
            out[n] = .{ .r = .{ .x = x0 + @as(i32, @intCast(i)) * 80, .y = y, .w = 78, .h = kh }, .kind = .char, .ch = ch };
            n += 1;
        }
    }
    const y3: i32 = kb_y + 3 * key_pitch;
    const y4: i32 = kb_y + 4 * key_pitch;
    if (layer != .sym) {
        out[n] = .{ .r = .{ .x = 1, .y = y3, .w = 118, .h = kh }, .kind = .shift, .label = "\u{2191}" };
        n += 1;
    }
    out[n] = .{ .r = .{ .x = 681, .y = y3, .w = 118, .h = kh }, .kind = .del, .label = "\u{2190}" };
    n += 1;
    out[n] = .{ .r = .{ .x = 1, .y = y4, .w = 158, .h = kh }, .kind = .layer, .label = if (layer == .sym) "abc" else "?123" };
    n += 1;
    out[n] = .{ .r = .{ .x = 161, .y = y4, .w = 478, .h = kh }, .kind = .space, .label = "space" };
    n += 1;
    out[n] = .{ .r = .{ .x = 641, .y = y4, .w = 78, .h = kh }, .kind = .char, .ch = '.' };
    n += 1;
    out[n] = .{ .r = .{ .x = 721, .y = y4, .w = 78, .h = kh }, .kind = .char, .ch = '@' };
    n += 1;
    return n;
}

const Fields = struct { ssid: Rect, psk: Rect, show: Rect };

fn fieldRects(s: *const Setup) Fields {
    const psk_y: i32 = if (s.hidden) 132 else 96;
    const psk: Rect = .{ .x = 16, .y = psk_y, .w = 768, .h = 52 };
    return .{
        .ssid = .{ .x = 16, .y = 66, .w = 768, .h = 52 },
        .psk = psk,
        .show = .{ .x = psk.x + psk.w - 92, .y = psk.y + 8, .w = 84, .h = psk.h - 16 },
    };
}

const ResultButtons = struct { primary: Rect, secondary: ?Rect };

fn resultButtons(s: *const Setup) ResultButtons {
    if (s.result_ok or s.result_forget) return .{ .primary = .{ .x = 320, .y = 330, .w = 160, .h = 52 }, .secondary = null };
    return .{ .primary = btn_left, .secondary = btn_right };
}

/// The Forget button in the row of the saved network, for a row at `y`.
/// The tap area is 44 px high or more (REQ-HOUSE-024).
pub fn forgetRect(y: i32) Rect {
    return .{ .x = 588, .y = y + 8, .w = 136, .h = 44 };
}

// ---- drawing ------------------------------------------------------------------

/// Text with bytes outside ASCII shown as '?', clipped to `max` pixels. The
/// end shows when `tail` (so the last letters typed stay visible).
pub fn label(c: Canvas, font: fonts.Font, x: i32, y: i32, s: []const u8, max: i32, color: u32, tail: bool) i32 {
    var buf: [96]u8 = undefined;
    const fit: usize = @intCast(@max(@divTrunc(max, font.w), 1));
    var src = s;
    if (src.len > fit) src = if (tail) src[src.len - fit ..] else src[0..fit];
    for (src, 0..) |b, i| buf[i] = if (b >= 32 and b < 127) b else '?';
    return c.text(font, x, y, buf[0..src.len], 1, color);
}

pub fn button(c: Canvas, r: Rect, text: []const u8, color: u32, pressed: bool) void {
    c.fill(r.x, r.y, r.w, r.h, if (pressed) KEY_DOWN else CARD);
    c.outline(r.x, r.y, r.w, r.h, color);
    const tw = cv.textWidth(fonts.t24, text, 1);
    _ = c.text(fonts.t24, r.x + @divTrunc(r.w - tw, 2), r.y + @divTrunc(r.h - 24, 2), text, 1, color);
}

fn isDown(s: *const Setup, r: Rect) bool {
    const d = s.down orelse return false;
    return !s.dragged and r.has(d) and r.has(s.at);
}

fn bars(c: Canvas, x: i32, y: i32, dbm: i32) void {
    const lv: i32 = if (dbm >= -55) 4 else if (dbm >= -65) 3 else if (dbm >= -75) 2 else 1;
    var i: i32 = 0;
    while (i < 4) : (i += 1) {
        const h = 6 + i * 5;
        c.fill(x + i * 8, y + 22 - h, 6, h, if (i < lv) TEXT else EDGE);
    }
}

fn padlock(c: Canvas, x: i32, y: i32, color: u32) void {
    c.outline(x + 3, y, 10, 10, color);
    c.outline(x + 4, y + 1, 8, 9, color);
    c.fill(x, y + 9, 16, 12, color);
}

pub fn draw(s: *const Setup, c: Canvas, now_ms: i64) void {
    c.clear(BG);
    switch (s.screen) {
        .list => drawList(s, c, now_ms),
        .entry => drawEntry(s, c, now_ms),
        .connecting => drawConnecting(s, c, now_ms),
        .result => drawResult(s, c),
        .forget => drawForget(s, c),
        .forgetting => {
            var b: [96]u8 = undefined;
            const t = std.fmt.bufPrint(&b, "Forgetting {s}", .{s.savedSsid()}) catch "Forgetting";
            drawWait(s, c, now_ms, t, "This takes a few seconds.");
        },
    }
}

pub fn header(c: Canvas, title: []const u8) void {
    c.fill(0, 0, W, header_h, CARD);
    c.fill(0, header_h, W, 1, EDGE);
    _ = c.text(fonts.t32, 16, 10, title, 1, TEXT);
}

fn drawList(s: *const Setup, c: Canvas, now_ms: i64) void {
    // The rows first: the header covers the ones that scroll under it.
    const rows = s.rows();
    var r: i32 = @divTrunc(s.scroll, row_h);
    while (r < rows) : (r += 1) {
        const y = list_y + r * row_h - s.scroll;
        if (y >= H) break;
        const row: Rect = .{ .x = 0, .y = y, .w = W, .h = row_h };
        const saved = r == 0 and s.hasSaved();
        const fr = forgetRect(y);
        const on_forget = saved and isDown(s, fr);
        const tappable = !saved or s.nets[0].in_range;
        if (tappable and !on_forget and isDown(s, row) and s.down.?[1] >= list_y) c.fill(0, y, W, row_h - 1, KEY);
        c.fill(16, y + row_h - 1, W - 32, 1, EDGE);
        if (r == rows - 1) {
            _ = c.text(fonts.t24, 64, y + 18, "Other network...", 1, ACCENT);
            continue;
        }
        const net = &s.nets[@intCast(r)];
        if (net.in_range) {
            bars(c, 20, y + 18, net.signal);
            if (net.secure) padlock(c, 748, y + 18, DIM) else _ = c.text(fonts.t16, 740, y + 22, "open", 1, DIM);
        }
        if (!saved) {
            _ = label(c, fonts.t24, 64, y + 18, net.name(), 520, TEXT, false);
            continue;
        }
        // The saved network: its state, and Forget (REQ-HOUSE-024).
        _ = label(c, fonts.t24, 64, y + 18, net.name(), 392, if (net.in_range) TEXT else DIM, false);
        const state: []const u8 = if (s.cur_ip_len > 0) "connected" else if (net.in_range or s.scanning) "saved" else "not in range";
        _ = c.text(fonts.t16, 464, y + 22, state, 1, if (s.cur_ip_len > 0) GOOD else DIM);
        button(c, fr, "Forget", BAD, on_forget);
    }
    if (s.n == 0 or (s.n == 1 and !s.nets[0].in_range)) {
        const msg = if (s.scanning) "Looking for networks..." else "No networks found. Tap Rescan.";
        _ = c.text(fonts.t24, 64, list_y + rows * row_h + 20 - s.scroll, msg, 1, DIM);
    }
    // Scrollbar, when the list is longer than the screen.
    const total = rows * row_h;
    if (total > list_h) {
        const bh = @max(@divTrunc(list_h * list_h, total), 24);
        const by = list_y + @divTrunc((list_h - bh) * s.scroll, s.maxScroll());
        c.fill(W - 6, list_y, 4, list_h, CARD);
        c.fill(W - 6, by, 4, bh, DIM);
    }

    header(c, "Wi-Fi");
    var sb: [80]u8 = undefined;
    const status = if (s.cur_ip_len > 0)
        std.fmt.bufPrint(&sb, "on {s}  {s}", .{ s.cur_ssid[0..s.cur_ssid_len], s.cur_ip[0..s.cur_ip_len] }) catch ""
    else
        "not connected";
    _ = label(c, fonts.t16, 130, 20, status, 420, if (s.cur_ip_len > 0) GOOD else WARN, false);
    if (s.scanning) {
        const dots = [_][]const u8{ "   ", ".  ", ".. ", "..." };
        var bb: [16]u8 = undefined;
        const t = std.fmt.bufPrint(&bb, "Scan{s}", .{dots[@intCast(@mod(@divTrunc(now_ms, 400), 4))]}) catch "Scan";
        button(c, btn_rescan, t, DIM, false);
    } else button(c, btn_rescan, "Rescan", ACCENT, isDown(s, btn_rescan));
    button(c, btn_close, "Close", TEXT, isDown(s, btn_close));
}

fn drawField(s: *const Setup, c: Canvas, r: Rect, name: []const u8, value: []const u8, focused: bool, masked: bool, now_ms: i64) void {
    c.fill(r.x, r.y, r.w, r.h, CARD);
    c.outline(r.x, r.y, r.w, r.h, if (focused) ACCENT else EDGE);
    _ = c.text(fonts.t16, r.x + 10, r.y + 4, name, 1, DIM);
    const room: i32 = r.w - 20 - (if (masked or r.h == 0) @as(i32, 100) else 100);
    var x = r.x + 10;
    if (masked and !s.show) {
        var bb: [63 * 3]u8 = undefined;
        var n: usize = 0;
        const fit: usize = @intCast(@divTrunc(room, fonts.t24.w));
        const k = @min(value.len, fit);
        for (0..k) |_| {
            @memcpy(bb[n..][0..3], "\u{2022}");
            n += 3;
        }
        x += c.text(fonts.t24, x, r.y + 22, bb[0..n], 1, TEXT);
    } else {
        x += label(c, fonts.t24, x, r.y + 22, value, room, TEXT, true);
    }
    // The cursor blinks in the focused field.
    if (focused and @mod(@divTrunc(now_ms, 500), 2) == 0) c.fill(x + 1, r.y + 22, 2, 24, ACCENT);
}

fn drawEntry(s: *const Setup, c: Canvas, now_ms: i64) void {
    c.fill(0, 0, W, header_h, CARD);
    c.fill(0, header_h, W, 1, EDGE);
    button(c, btn_back, "\u{2190} Back", TEXT, isDown(s, btn_back));
    const title = if (s.hidden) "Other network" else s.ssid[0..s.ssid_len];
    _ = label(c, fonts.t24, 136, 14, title, 480, TEXT, false);
    const ok = s.canConnect();
    button(c, btn_connect, "Connect", if (ok) GOOD else EDGE, ok and isDown(s, btn_connect));

    const f = fieldRects(s);
    if (s.hidden) drawField(s, c, f.ssid, "Network name", s.ssid[0..s.ssid_len], s.field == .ssid, false, now_ms);
    drawField(s, c, f.psk, if (s.hidden) "Password (empty for an open network)" else "Password", s.psk[0..s.psk_len], s.field == .psk, true, now_ms);
    button(c, f.show, if (s.show) "hide" else "show", DIM, isDown(s, f.show));
    if (!s.hidden) {
        var hb: [48]u8 = undefined;
        const hint = if (s.psk_len < 8)
            std.fmt.bufPrint(&hb, "{d} characters. At least 8.", .{s.psk_len}) catch ""
        else
            std.fmt.bufPrint(&hb, "{d} characters.", .{s.psk_len}) catch "";
        _ = c.text(fonts.t16, 26, 156, hint, 1, DIM);
    }

    s.kb.draw(c, if (s.dragged) null else s.down, s.at);
}

fn drawConnecting(s: *const Setup, c: Canvas, now_ms: i64) void {
    var b: [96]u8 = undefined;
    const t = std.fmt.bufPrint(&b, "Connecting to {s}", .{s.ssid[0..s.ssid_len]}) catch "Connecting";
    drawWait(s, c, now_ms, t, "This takes up to 30 seconds.");
}

/// A screen that waits for a script: a text, and a bar that moves.
fn drawWait(s: *const Setup, c: Canvas, now_ms: i64, t: []const u8, hint: []const u8) void {
    header(c, "Wi-Fi");
    _ = label(c, fonts.t24, 64, 180, t, 680, TEXT, false);
    // A bar that moves while we wait.
    const elapsed = now_ms - s.started_ms;
    const x = 64 + @as(i32, @intCast(@mod(@divTrunc(elapsed, 8), 600)));
    c.fill(64, 230, 672, 6, CARD);
    c.fill(@min(x, 736 - 72), 230, 72, 6, ACCENT);
    _ = c.text(fonts.t16, 64, 260, hint, 1, DIM);
}

/// "Forget <name>?", with Cancel and Forget. Close stays at the top
/// right (REQ-HOUSE-021).
fn drawForget(s: *const Setup, c: Canvas) void {
    header(c, "Wi-Fi");
    button(c, btn_close, "Close", TEXT, isDown(s, btn_close));
    var b: [96]u8 = undefined;
    const t = std.fmt.bufPrint(&b, "Forget {s}?", .{s.savedSsid()}) catch "Forget?";
    _ = label(c, fonts.t32, 64, 140, t, 680, TEXT, false);
    _ = c.text(fonts.t24, 64, 204, "The tablet stops using this network now.", 1, DIM);
    _ = c.text(fonts.t24, 64, 238, "To use it again, type its password.", 1, DIM);
    button(c, btn_left, "Cancel", TEXT, isDown(s, btn_left));
    button(c, btn_right, "Forget", BAD, isDown(s, btn_right));
}

fn drawResult(s: *const Setup, c: Canvas) void {
    header(c, "Wi-Fi");
    var b: [96]u8 = undefined;
    const t = if (s.result_forget)
        std.fmt.bufPrint(&b, "Could not forget {s}", .{s.savedSsid()}) catch "Could not forget"
    else if (s.result_ok)
        std.fmt.bufPrint(&b, "Connected to {s}", .{s.ssid[0..s.ssid_len]}) catch "Connected"
    else
        std.fmt.bufPrint(&b, "Could not connect to {s}", .{s.ssid[0..s.ssid_len]}) catch "Could not connect";
    _ = label(c, fonts.t24, 64, 170, t, 680, if (s.result_ok and !s.result_forget) GOOD else BAD, false);
    _ = label(c, fonts.t24, 64, 220, s.result[0..s.result_len], 680, TEXT, false);
    const bt = resultButtons(s);
    if (s.result_forget) {
        button(c, bt.primary, "Networks", ACCENT, isDown(s, bt.primary));
    } else if (s.result_ok) {
        button(c, bt.primary, "Done", GOOD, isDown(s, bt.primary));
    } else {
        button(c, bt.primary, "Try again", TEXT, isDown(s, bt.primary));
        if (bt.secondary) |r| button(c, r, "Networks", ACCENT, isDown(s, r));
    }
}

// ---- tests ----------------------------------------------------------------------

test "scan: one entry per name, strongest first, escapes decoded" {
    var s: Setup = .{};
    s.setScan("BSS 00:00:00:00:00:01(on wlan0) -- associated\n" ++
        "\tsignal: -45.00 dBm\n\tSSID: example-net\n\tRSN:\t * Version: 1\n" ++
        "BSS 11:22:33:44:55:66(on wlan0)\n" ++
        "\tsignal: -80.00 dBm\n\tSSID: cafe\\x20wifi\n\tcapability: ESS ShortSlotTime (0x0401)\n" ++
        "BSS 00:00:00:00:00:02(on wlan0)\n" ++
        "\tsignal: -40.00 dBm\n\tSSID: example-net\n\tcapability: ESS Privacy (0x0411)\n" ++
        "BSS aa:bb:cc:dd:ee:ff(on wlan0)\n" ++
        "\tsignal: -50.00 dBm\n\tSSID: \n");
    try std.testing.expectEqual(@as(usize, 2), s.n);
    try std.testing.expectEqualStrings("example-net", s.nets[0].name());
    try std.testing.expectEqual(@as(i32, -40), s.nets[0].signal);
    try std.testing.expect(s.nets[0].secure);
    try std.testing.expectEqualStrings("cafe wifi", s.nets[1].name());
    try std.testing.expect(!s.nets[1].secure);
}

test "conf: hex SSID, quoted password, open network" {
    var s: Setup = .{};
    @memcpy(s.ssid[0..2], "ab");
    s.ssid_len = 2;
    @memcpy(s.psk[0..9], "pa\"ss wd!");
    s.psk_len = 9;
    var buf: [256]u8 = undefined;
    try std.testing.expectEqualStrings("network={\n\tssid=6162\n\tpsk=\"pa\"ss wd!\"\n}\n", try s.writeConf(&buf));
    s.psk_len = 0;
    try std.testing.expectEqualStrings("network={\n\tssid=6162\n\tkey_mgmt=NONE\n}\n", try s.writeConf(&buf));
}

test "keyboard: shift is one letter, double shift is caps lock" {
    var s: Setup = .{ .screen = .entry, .secure = true };
    const shift: Key = .{ .r = .{ .x = 0, .y = 0, .w = 0, .h = 0 }, .kind = .shift };
    s.typeKey(shift, 0);
    s.typeKey(.{ .r = shift.r, .kind = .char, .ch = 'A' }, 100);
    s.typeKey(.{ .r = shift.r, .kind = .char, .ch = 'b' }, 200);
    try std.testing.expectEqualStrings("Ab", s.psk[0..s.psk_len]);
    s.typeKey(shift, 1000);
    s.typeKey(shift, 1200);
    try std.testing.expect(s.kb.caps);
    s.typeKey(.{ .r = shift.r, .kind = .char, .ch = 'C' }, 1300);
    try std.testing.expect(s.kb.layer == .upper);
}

test "list: a drag scrolls and is not a tap" {
    var s: Setup = .{};
    s.n = 20;
    for (0..20) |i| s.nets[i] = .{ .len = 1, .secure = true };
    s.press(400, 300);
    s.move(400, 200);
    try std.testing.expectEqual(@as(i32, 100), s.scroll);
    try std.testing.expectEqual(Action.none, s.release(400, 200, 0));
    try std.testing.expect(s.screen == .list);
    s.press(400, 400);
    s.move(400, -2000);
    try std.testing.expectEqual(s.maxScroll(), s.scroll);
}

const test_scan = "BSS 00:00:00:00:00:01(on wlan0)\n\tsignal: -40.00 dBm\n\tSSID: strong\n\tRSN:\t * Version: 1\n" ++
    "BSS 00:00:00:00:00:02(on wlan0)\n\tsignal: -70.00 dBm\n\tSSID: home\n\tRSN:\t * Version: 1\n";

/// A tap at `p`: press and release at the same place.
fn tap(s: *Setup, p: [2]i32) Action {
    s.press(p[0], p[1]);
    return s.release(p[0], p[1], 0);
}

fn centre(r: Rect) [2]i32 {
    return .{ r.x + @divTrunc(r.w, 2), r.y + @divTrunc(r.h, 2) };
}

test "forget: the network in use is first, Forget asks to confirm, Cancel goes back (REQ-HOUSE-024)" {
    var s: Setup = .{};
    s.setCurrent("home", "10.9.8.154");
    s.setScan(test_scan);
    try std.testing.expectEqual(@as(usize, 2), s.n);
    try std.testing.expectEqualStrings("home", s.nets[0].name());
    try std.testing.expect(s.nets[0].in_range);
    try std.testing.expectEqualStrings("strong", s.nets[1].name());
    const f = forgetRect(list_y);
    try std.testing.expect(f.h >= 44 and f.w >= 44);
    try std.testing.expectEqual(Action.none, tap(&s, centre(f)));
    try std.testing.expect(s.screen == .forget);
    try std.testing.expectEqual(Action.none, tap(&s, centre(btn_left)));
    try std.testing.expect(s.screen == .list);
    _ = tap(&s, centre(f));
    try std.testing.expectEqual(Action.close, tap(&s, centre(btn_close)));
    s.screen = .forget;
    try std.testing.expectEqual(Action.forget, tap(&s, centre(btn_right)));
    try std.testing.expect(s.screen == .forgetting);
}

test "forget: a saved network that is not in range has a row with Forget (REQ-HOUSE-024)" {
    var s: Setup = .{};
    s.setCurrent("away", "");
    s.setScan(test_scan);
    try std.testing.expectEqual(@as(usize, 3), s.n);
    try std.testing.expectEqualStrings("away", s.nets[0].name());
    try std.testing.expect(!s.nets[0].in_range);
    // A tap on the row, not on Forget, does nothing.
    try std.testing.expectEqual(Action.none, tap(&s, .{ 200, list_y + 30 }));
    try std.testing.expect(s.screen == .list);
    _ = tap(&s, centre(forgetRect(list_y)));
    try std.testing.expect(s.screen == .forget);
    // A new scan keeps one row for it.
    s.setScan(test_scan);
    try std.testing.expectEqual(@as(usize, 3), s.n);
}

test "forget: after Forget, no network is in use and no row has Forget (REQ-HOUSE-024)" {
    var s: Setup = .{};
    s.setCurrent("away", "");
    s.setScan(test_scan);
    s.screen = .forgetting;
    s.setForgotten(true, "");
    try std.testing.expect(s.screen == .list);
    try std.testing.expect(!s.hasSaved());
    try std.testing.expectEqual(@as(usize, 2), s.n);
    try std.testing.expectEqualStrings("strong", s.nets[0].name());
    // The first row is a network to join again.
    _ = tap(&s, centre(forgetRect(list_y)));
    try std.testing.expect(s.screen == .entry);

    var t: Setup = .{};
    t.setCurrent("home", "10.9.8.154");
    t.setScan(test_scan);
    t.screen = .forgetting;
    t.setForgotten(false, "Cannot remove the saved network from /cfg.");
    try std.testing.expect(t.screen == .result and t.result_forget);
    _ = tap(&t, centre(resultButtons(&t).primary));
    try std.testing.expect(t.screen == .list and t.hasSaved());
}
