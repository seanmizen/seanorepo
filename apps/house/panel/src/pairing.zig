//! "Add sensor": the tablet pairs a Shelly H&T Gen3 by itself, with no app
//! (REQ-HOUSE-034). The flow:
//!
//! 1. scanning: "Scanning for your sensor...", with the sensor guide under
//!    it. The tablet scans for the sensor's setup network every few
//!    seconds. After about 4 minutes with no sensor: "Sensor not found.
//!    Press the black button once more." The scan goes on. Close stops it.
//! 2. connecting: "Sensor found. Connecting...". `sensor-net setup` joins
//!    the sensor's setup network, sends the requests of
//!    `sensors.rpcPair` (the home Wi-Fi, and the webhooks to the tablet),
//!    then joins the home Wi-Fi again.
//! 3. naming: "Which room is this sensor in?". The name starts as "Kitchen".
//! 4. waiting: until the first reading comes on the home network.
//! 5. done: "Done. The sensor is paired - you may put it back together
//!    now.", a note about "SET" on the sensor's screen, and the reading.
//!
//! The network steps are behind `Net`, so the tests use a fake network.
//! This file has no I/O: main.zig gives the touch events, the time and a
//! `Net` that runs the scripts. So --png can draw every screen.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");
const ui = @import("setup.zig");
const sensors = @import("sensors.zig");
const sensor_guide = @import("sensor_guide.zig");

const Canvas = cv.Canvas;
const Rect = ui.Rect;
const W = ui.W;
const H = ui.H;

// The colours of view.zig.
const BG: u32 = 0x000000;
const CARD: u32 = 0x0d1115;
const EDGE: u32 = 0x1f262d;
const TEXT: u32 = 0xe8eaec;
const DIM: u32 = 0x87909a;
const GOOD: u32 = 0x4cd07a;
const WARN: u32 = 0xffb02e;
const BAD: u32 = 0xff4f5e;
const ACCENT: u32 = 0x4fb3ff;

/// A scan starts this long after the last one ends.
pub const scan_every_ms: i64 = 4000;
/// "Sensor not found" after this time with no sensor.
pub const not_found_ms: i64 = 4 * 60 * 1000;
/// The setup script ends in about a minute. After this time with no end,
/// the panel stops waiting for it.
pub const setup_limit_ms: i64 = 150 * 1000;
/// "Press the black button once more." after this time on the waiting
/// screen. The waiting goes on.
pub const no_reading_ms: i64 = 30 * 1000;

/// The tap area of Close (REQ-HOUSE-021).
pub const hit_close: Rect = .{ .x = 640, .y = 0, .w = 160, .h = 56 };
const btn_save: Rect = .{ .x = 632, .y = 8, .w = 160, .h = 38 };
const btn_done: Rect = .{ .x = 320, .y = 380, .w = 160, .h = 52 };

/// The network steps (main.zig runs them; the tests fake them).
pub const Net = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        /// Start a scan of the Wi-Fi networks.
        startScan: *const fn (ptr: *anyopaque) void,
        /// The output of `iw dev wlan0 scan`, once, when the scan is done.
        /// Null while it runs.
        scanResult: *const fn (ptr: *anyopaque, buf: []u8) ?[]const u8,
        /// Join the setup network `ssid`, send `requests` (one JSON-RPC
        /// request on each line) to the sensor, then join the home Wi-Fi
        /// again. False when it cannot start.
        startSetup: *const fn (ptr: *anyopaque, ssid: []const u8, requests: []const u8) bool,
        /// The lines that the setup wrote so far (see `Progress`).
        setupProgress: *const fn (ptr: *anyopaque, buf: []u8) []const u8,
    };

    fn startScan(n: Net) void {
        n.vtable.startScan(n.ptr);
    }
    fn scanResult(n: Net, buf: []u8) ?[]const u8 {
        return n.vtable.scanResult(n.ptr, buf);
    }
    fn startSetup(n: Net, ssid: []const u8, requests: []const u8) bool {
        return n.vtable.startSetup(n.ptr, ssid, requests);
    }
    fn setupProgress(n: Net, buf: []u8) []const u8 {
        return n.vtable.setupProgress(n.ptr, buf);
    }
};

/// The lines of `sensor-net setup` (utils/netthings/initramfs/sensor-net):
///   joined           on the sensor's setup network
///   info <json>      the answer to the first request
///   sent             the sensor took every request
///   fail join        the tablet could not join the setup network
///   fail send <n>    the sensor did not take request n
///   home ok <ip>     back on the home Wi-Fi, with this address (the end)
///   home fail        the tablet could not join the home Wi-Fi (the end)
pub const Progress = struct {
    joined: bool = false,
    mac: ?[sensors.id_len]u8 = null,
    sent: bool = false,
    failed: bool = false,
    /// The request that failed ("fail send <n>").
    failed_line: ?u32 = null,
    /// The end: null while the script runs.
    home: ?bool = null,
    home_ip: sensors.Ip = .{},

    /// The sensor took the requests. A failure from WiFi.SetConfig on
    /// (the sensor may leave its setup network, or start again, before
    /// the answer) counts as taken (see sensors.pair_wifi).
    pub fn took(p: Progress) bool {
        if (p.sent and !p.failed) return true;
        const n = p.failed_line orelse return false;
        return n >= sensors.pair_wifi and n <= sensors.pair_last;
    }

    pub fn parse(text: []const u8) Progress {
        var p: Progress = .{};
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \r\t");
            if (std.mem.eql(u8, line, "joined")) p.joined = true;
            if (std.mem.startsWith(u8, line, "info ")) p.mac = sensors.macFromInfo(line[5..]);
            if (std.mem.eql(u8, line, "sent")) p.sent = true;
            if (std.mem.startsWith(u8, line, "fail")) p.failed = true;
            if (std.mem.startsWith(u8, line, "fail send ")) p.failed_line = std.fmt.parseInt(u32, line["fail send ".len..], 10) catch null;
            if (std.mem.eql(u8, line, "home fail")) p.home = false;
            if (std.mem.startsWith(u8, line, "home ok")) {
                p.home = true;
                p.home_ip.set(std.mem.trim(u8, line["home ok".len..], " "));
            }
        }
        return p;
    }
};

pub const Phase = enum { no_wifi, scanning, connecting, naming, waiting, done, home_fail };
/// The status line of the scanning screen.
pub const Status = enum { scanning, not_found, connect_failed };

/// `done`: the Done button of the last screen. The panel goes to its home
/// screen (REQ-HOUSE-034).
pub const Action = enum { none, close, done };

/// The done screen (Sean's words).
pub const done_title = "Done. The sensor is paired - you may put it back together now.";
pub const done_note = "The sensor may still have \"SET\" on the screen. Don't worry about this! We are paired with it. Its screen will update soon.";

/// Text in centred lines of at most `max_w` pixels, broken at spaces.
/// Returns the number of lines.
fn wrapped(c: Canvas, f: anytype, y: i32, text: []const u8, max_w: i32, line_h: i32, col: u32) i32 {
    var rest: []const u8 = text;
    var n: i32 = 0;
    while (rest.len > 0) : (n += 1) {
        var end = rest.len;
        while (cv.textWidth(f, rest[0..end], 1) > max_w) {
            end = std.mem.lastIndexOfScalar(u8, rest[0 .. end - 1], ' ') orelse break;
        }
        centred(c, f, y + n * line_h, rest[0..end], col);
        rest = std.mem.trimStart(u8, rest[end..], " ");
    }
    return n;
}

/// The line under the name field.
pub const name_hint = "Type the room name. For example: Bedroom.";

/// A name on the on-screen keyboard. Pairing and "Rename sensor" use it.
pub const NameEntry = struct {
    text: sensors.Str(sensors.max_name) = .{},
    kb: ui.Keyboard = .{},
    down: ?[2]i32 = null,
    at: [2]i32 = .{ 0, 0 },

    pub fn init(start: []const u8) NameEntry {
        var e: NameEntry = .{};
        e.text.set(start);
        return e;
    }

    /// The name to keep: the text without spaces at the ends. Empty when
    /// it is not a good name.
    pub fn name(e: *const NameEntry) []const u8 {
        const t = std.mem.trim(u8, e.text.get(), " ");
        return if (sensors.validName(t)) t else "";
    }

    pub fn press(e: *NameEntry, x: i32, y: i32) void {
        e.down = .{ x, y };
        e.at = .{ x, y };
    }

    pub fn move(e: *NameEntry, x: i32, y: i32) void {
        if (e.down != null) e.at = .{ x, y };
    }

    pub const Tap = enum { none, save, back };

    /// A tap that starts and ends on the same key or button.
    pub fn release(e: *NameEntry, x: i32, y: i32, now_ms: i64, back: bool) Tap {
        const d = e.down orelse return .none;
        e.down = null;
        const up: [2]i32 = .{ x, y };
        if (btn_save.has(d)) return if (btn_save.has(up) and e.name().len > 0) .save else .none;
        if (back and ui.btn_back.has(d)) return if (ui.btn_back.has(up)) .back else .none;
        const k = e.kb.keyAt(d) orelse return .none;
        switch (e.kb.key(k, now_ms)) {
            .none => {},
            .char => |ch| if (e.text.len < sensors.max_name) {
                e.text.buf[e.text.len] = ch;
                e.text.len += 1;
            },
            .del => if (e.text.len > 0) {
                e.text.len -= 1;
            },
        }
        return .none;
    }

    fn isDown(e: *const NameEntry, r: Rect) bool {
        const d = e.down orelse return false;
        return r.has(d) and r.has(e.at);
    }

    /// The whole screen: a title, Save (top right), the name field, a hint
    /// and the keyboard. `back`: a Back button at the top left.
    pub fn draw(e: *const NameEntry, c: Canvas, title: []const u8, hint: []const u8, back: bool, now_ms: i64) void {
        c.clear(BG);
        c.fill(0, 0, W, ui.header_h, CARD);
        c.fill(0, ui.header_h, W, 1, EDGE);
        var tx: i32 = 16;
        if (back) {
            ui.button(c, ui.btn_back, "\u{2190} Back", TEXT, e.isDown(ui.btn_back));
            tx = 136;
        }
        _ = c.text(fonts.t24, tx, 14, title, 1, TEXT);
        const ok = e.name().len > 0;
        ui.button(c, btn_save, "Save", if (ok) GOOD else EDGE, ok and e.isDown(btn_save));
        const f: Rect = .{ .x = 16, .y = 76, .w = 768, .h = 52 };
        c.fill(f.x, f.y, f.w, f.h, CARD);
        c.outline(f.x, f.y, f.w, f.h, ACCENT);
        _ = c.text(fonts.t16, f.x + 10, f.y + 4, "Name", 1, DIM);
        const x = f.x + 10 + ui.label(c, fonts.t24, f.x + 10, f.y + 22, e.text.get(), f.w - 40, TEXT, true);
        if (@mod(@divTrunc(now_ms, 500), 2) == 0) c.fill(x + 1, f.y + 22, 2, 24, ACCENT);
        _ = c.text(fonts.t16, 26, 148, hint, 1, DIM);
        e.kb.draw(c, e.down, e.at);
    }
};

pub const Pairing = struct {
    phase: Phase = .scanning,
    status: Status = .scanning,
    guide: sensor_guide.Guide,

    /// The home network and the tablet's address now. The sensor gets
    /// both.
    home: sensors.Home = .{},
    tablet_ip: sensors.Ip = .{},

    /// When the scan for this try started (for "Sensor not found").
    try_ms: i64,
    scanning: bool = false,
    next_scan_ms: i64 = 0,

    ssid: sensors.Str(32) = .{},
    id: [sensors.id_len]u8 = undefined,
    setup_ms: i64 = 0,
    progress: Progress = .{},

    /// The sensor in the store, after the setup.
    index: usize = 0,
    /// Unix seconds when the setup ended: a reading after it is new.
    paired_s: i64 = 0,
    wait_ms: i64 = 0,
    entry: NameEntry = .{},

    /// The store changed: main.zig writes it to /cfg.
    changed: bool = false,

    down: ?[2]i32 = null,
    at: [2]i32 = .{ 0, 0 },

    /// Start the flow. With no home network (or no address), the tablet
    /// cannot give the sensor a network: the no_wifi screen says so.
    pub fn start(home: ?sensors.Home, tablet_ip: []const u8, now_ms: i64) Pairing {
        var p: Pairing = .{ .guide = sensor_guide.Guide.open(now_ms), .try_ms = now_ms, .next_scan_ms = now_ms };
        if (home) |h| p.home = h;
        p.tablet_ip.set(tablet_ip);
        if (home == null or tablet_ip.len == 0) p.phase = .no_wifi;
        return p;
    }

    /// Advance the flow: scans, the setup, the first reading.
    pub fn tick(p: *Pairing, now_ms: i64, now_s: i64, store: *sensors.Store, net: Net) void {
        switch (p.phase) {
            .scanning => p.tickScan(now_ms, net),
            .connecting => p.tickSetup(now_ms, now_s, store, net),
            .naming, .waiting => {
                if (p.index < store.n and store.items[p.index].at_s >= p.paired_s and p.phase == .waiting) p.phase = .done;
            },
            .no_wifi, .done, .home_fail => {},
        }
    }

    fn tickScan(p: *Pairing, now_ms: i64, net: Net) void {
        if (now_ms - p.try_ms >= not_found_ms and p.status == .scanning) p.status = .not_found;
        if (!p.scanning) {
            if (now_ms >= p.next_scan_ms) {
                net.startScan();
                p.scanning = true;
            }
            return;
        }
        var buf: [65536]u8 = undefined;
        const text = net.scanResult(&buf) orelse return;
        p.scanning = false;
        p.next_scan_ms = now_ms + scan_every_ms;
        var found: ?ui.Net = null;
        var su: ui.Setup = .{};
        su.setScan(text);
        for (su.nets[0..su.n]) |n| {
            if (sensors.idFromSsid(n.name()) == null) continue;
            if (found == null or n.signal > found.?.signal) found = n;
        }
        const n = found orelse return;
        p.ssid.set(n.name());
        p.id = sensors.idFromSsid(n.name()).?;
        var rb: [4096]u8 = undefined;
        var w: std.Io.Writer = .fixed(&rb);
        sensors.rpcPair(&w, p.tablet_ip.get(), p.id, p.home.ssid.get(), p.home.pass.get()) catch return;
        if (!net.startSetup(p.ssid.get(), w.buffered())) return;
        p.phase = .connecting;
        p.setup_ms = now_ms;
        p.progress = .{};
    }

    fn tickSetup(p: *Pairing, now_ms: i64, now_s: i64, store: *sensors.Store, net: Net) void {
        var buf: [4096]u8 = undefined;
        p.progress = Progress.parse(net.setupProgress(&buf));
        const home = p.progress.home orelse {
            if (now_ms - p.setup_ms >= setup_limit_ms) p.phase = .home_fail;
            return;
        };
        if (!home) {
            p.phase = .home_fail;
            return;
        }
        const ok = p.progress.took() and
            (if (p.progress.mac) |m| std.mem.eql(u8, &m, &p.id) else true);
        if (!ok) {
            // Back to the scan. The sensor may still be awake: a scan
            // starts at once.
            p.phase = .scanning;
            p.status = .connect_failed;
            p.try_ms = now_ms;
            p.next_scan_ms = now_ms;
            return;
        }
        // The webhooks have the address from before the setup. When the
        // tablet came back with another one, hook_ip differs, and the
        // panel sends the new one at the next visit (REQ-HOUSE-036).
        const i = store.add(p.id, store.defaultName(), p.tablet_ip.get()) orelse {
            p.phase = .home_fail;
            return;
        };
        p.index = i;
        p.paired_s = now_s;
        p.changed = true;
        p.entry = NameEntry.init(store.items[i].name.get());
        p.phase = .naming;
    }

    /// A reading on the home network from sensor `id`, which is not in
    /// the store, while the scan runs: the sensor was paired before (with
    /// this tablet or another one), so its setup network can be off. Its
    /// webhooks point at this tablet already, so the tablet adopts it: the
    /// name screen, then Done. The reading is the first reading. The panel
    /// turns the setup network off at the visit, as after a setup
    /// (REQ-HOUSE-048). Returns its index. Null when the flow does not
    /// scan, the sensor is in the store, or the store is full.
    pub fn adopt(p: *Pairing, id: [sensors.id_len]u8, r: sensors.Reading, ip: []const u8, now_s: i64, store: *sensors.Store) ?usize {
        if (p.phase != .scanning or store.find(id) != null) return null;
        const i = store.add(id, store.defaultName(), p.tablet_ip.get()) orelse return null;
        store.record(i, r, now_s, ip);
        p.id = id;
        p.index = i;
        p.paired_s = now_s;
        p.changed = true;
        p.entry = NameEntry.init(store.items[i].name.get());
        p.phase = .naming;
        return i;
    }

    pub fn press(p: *Pairing, x: i32, y: i32) void {
        p.down = .{ x, y };
        p.at = .{ x, y };
        switch (p.phase) {
            .scanning => p.guide.press(x, y),
            .naming => p.entry.press(x, y),
            else => {},
        }
    }

    pub fn move(p: *Pairing, x: i32, y: i32) void {
        if (p.down != null) p.at = .{ x, y };
        switch (p.phase) {
            .scanning => p.guide.move(x, y),
            .naming => p.entry.move(x, y),
            else => {},
        }
    }

    pub fn release(p: *Pairing, x: i32, y: i32, now_ms: i64, store: *sensors.Store) Action {
        const d = p.down orelse return .none;
        p.down = null;
        const up: [2]i32 = .{ x, y };
        switch (p.phase) {
            .scanning => return if (p.guide.release(x, y, now_ms) == .close) .close else .none,
            // The setup runs to its end: no Close (it would leave the
            // tablet off the home Wi-Fi).
            .connecting => return .none,
            .naming => switch (p.entry.release(x, y, now_ms, false)) {
                .save => {
                    _ = store.rename(p.index, p.entry.name());
                    p.changed = true;
                    p.phase = if (store.items[p.index].at_s >= p.paired_s) .done else .waiting;
                    p.wait_ms = now_ms;
                    return .none;
                },
                .none, .back => return .none,
            },
            .done => {
                if (btn_done.has(d) and btn_done.has(up)) return .done;
                return if (hit_close.has(d) and hit_close.has(up)) .close else .none;
            },
            .no_wifi, .waiting, .home_fail => return if (hit_close.has(d) and hit_close.has(up)) .close else .none,
        }
    }

    fn isDown(p: *const Pairing, r: Rect) bool {
        const d = p.down orelse return false;
        return r.has(d) and r.has(p.at);
    }

    /// The status line of the scanning screen (Guide.status).
    pub fn statusText(p: *const Pairing) []const u8 {
        return switch (p.status) {
            .scanning => "Scanning for your sensor...",
            .not_found => "Sensor not found. Press the black button once more.",
            .connect_failed => "Could not connect. Press the black button once more.",
        };
    }
};

// ---- drawing ------------------------------------------------------------------

pub fn draw(p: *const Pairing, c: Canvas, now_ms: i64, store: *const sensors.Store) void {
    switch (p.phase) {
        .scanning => drawScanning(p, c, now_ms),
        .connecting => drawConnecting(p, c, now_ms),
        .naming => p.entry.draw(c, "Which room is this sensor in?", name_hint, false, now_ms),
        .waiting => drawWaiting(p, c, now_ms),
        .done => drawDone(p, c, store),
        .home_fail => drawMessage(p, c, "The tablet could not join your Wi-Fi again.", "Open Settings, then Wi-Fi, and join your network.", BAD),
        .no_wifi => drawMessage(p, c, "The tablet is not on your Wi-Fi.", "Open Settings, then Wi-Fi, and join your network first.", WARN),
    }
}

/// The sensor guide (REQ-HOUSE-032), with the status line in place of its
/// title.
fn drawScanning(p: *const Pairing, c: Canvas, now_ms: i64) void {
    var g = p.guide;
    g.status = p.statusText();
    sensor_guide.draw(&g, c, now_ms);
}

fn header(p: *const Pairing, c: Canvas, close: bool) void {
    c.clear(BG);
    ui.header(c, "Add sensor");
    if (close) ui.button(c, ui.btn_close, "Close", TEXT, p.isDown(hit_close));
}

fn centred(c: Canvas, font: fonts.Font, y: i32, t: []const u8, col: u32) void {
    _ = c.text(font, @divTrunc(W - cv.textWidth(font, t, 1), 2), y, t, 1, col);
}

/// A bar that moves while the tablet waits.
fn waitBar(c: Canvas, y: i32, elapsed: i64) void {
    const x = 64 + @as(i32, @intCast(@mod(@divTrunc(elapsed, 8), 600)));
    c.fill(64, y, 672, 6, CARD);
    c.fill(@min(x, 736 - 72), y, 72, 6, ACCENT);
}

fn drawConnecting(p: *const Pairing, c: Canvas, now_ms: i64) void {
    header(p, c, false);
    centred(c, fonts.t32, 150, "Sensor found. Connecting...", GOOD);
    const step = if (p.progress.sent)
        "Joining your Wi-Fi again."
    else if (p.progress.joined)
        "Giving the sensor your Wi-Fi details."
    else
        "Joining the sensor.";
    centred(c, fonts.t24, 210, step, TEXT);
    waitBar(c, 260, now_ms - p.setup_ms);
    centred(c, fonts.t16, 290, "This takes up to a minute. The tablet is off your Wi-Fi for this time.", DIM);
}

fn drawWaiting(p: *const Pairing, c: Canvas, now_ms: i64) void {
    header(p, c, true);
    centred(c, fonts.t32, 140, "Waiting for the first reading...", TEXT);
    if (now_ms - p.wait_ms >= no_reading_ms) {
        centred(c, fonts.t24, 190, "Try pressing the black button once more.", WARN);
    }
    waitBar(c, 230, now_ms - p.wait_ms);
    centred(c, fonts.t16, 260, "The sensor is set up. Its first reading comes over your Wi-Fi.", DIM);
}

fn drawDone(p: *const Pairing, c: Canvas, store: *const sensors.Store) void {
    header(p, c, true);
    const title_y = 66;
    const n = wrapped(c, fonts.t32, title_y, done_title, W - 64, 40, GOOD);
    const note_y = title_y + n * 40 + 10;
    const m = wrapped(c, fonts.t24, note_y, done_note, W - 96, 30, DIM);
    // The name and the reading, under the words.
    const y = note_y + m * 30 + 14;
    if (p.index < store.n) {
        const x = &store.items[p.index];
        centred(c, fonts.t24, y, x.name.get(), TEXT);
        var b: [64]u8 = undefined;
        const t = readingText(&b, x.last);
        _ = c.text(fonts.t32, @divTrunc(W - cv.textWidth(fonts.t32, t, 1), 2), y + 34, t, 1, TEXT);
    }
    ui.button(c, btn_done, "Done", GOOD, p.isDown(btn_done));
}

fn drawMessage(p: *const Pairing, c: Canvas, t: []const u8, hint: []const u8, col: u32) void {
    header(p, c, true);
    centred(c, fonts.t24, 170, t, col);
    centred(c, fonts.t16, 220, hint, DIM);
}

/// "21.4 °C   48 %", with "--" for a value that is missing.
pub fn readingText(buf: []u8, r: sensors.Reading) []const u8 {
    var tb: [16]u8 = undefined;
    var hb: [16]u8 = undefined;
    const t = if (r.t) |v| std.fmt.bufPrint(&tb, "{d:.1}", .{v}) catch "--" else "--";
    const h = if (r.h) |v| std.fmt.bufPrint(&hb, "{d:.0}", .{v}) catch "--" else "--";
    return std.fmt.bufPrint(buf, "{s} °C   {s} %", .{ t, h }) catch "";
}

// ---- tests ----------------------------------------------------------------------

const testing = std.testing;

/// A network for the tests: scans give `scan`, and the setup writes
/// `progress`.
pub const FakeNet = struct {
    scan: []const u8 = "",
    scan_ready: bool = true,
    scans: usize = 0,
    setup_ok: bool = true,
    setup_ssid: [32]u8 = undefined,
    setup_ssid_len: usize = 0,
    requests: [4096]u8 = undefined,
    requests_len: usize = 0,
    progress: []const u8 = "",

    pub fn net(f: *FakeNet) Net {
        return .{ .ptr = f, .vtable = &.{ .startScan = startScan, .scanResult = scanResult, .startSetup = startSetup, .setupProgress = setupProgress } };
    }

    fn startScan(ptr: *anyopaque) void {
        const f: *FakeNet = @ptrCast(@alignCast(ptr));
        f.scans += 1;
    }
    fn scanResult(ptr: *anyopaque, buf: []u8) ?[]const u8 {
        const f: *FakeNet = @ptrCast(@alignCast(ptr));
        if (!f.scan_ready) return null;
        @memcpy(buf[0..f.scan.len], f.scan);
        return buf[0..f.scan.len];
    }
    fn startSetup(ptr: *anyopaque, ssid: []const u8, requests: []const u8) bool {
        const f: *FakeNet = @ptrCast(@alignCast(ptr));
        @memcpy(f.setup_ssid[0..ssid.len], ssid);
        f.setup_ssid_len = ssid.len;
        @memcpy(f.requests[0..requests.len], requests);
        f.requests_len = requests.len;
        return f.setup_ok;
    }
    fn setupProgress(ptr: *anyopaque, buf: []u8) []const u8 {
        const f: *FakeNet = @ptrCast(@alignCast(ptr));
        @memcpy(buf[0..f.progress.len], f.progress);
        return buf[0..f.progress.len];
    }
};

const scan_none = "BSS 00:00:00:00:00:01(on wlan0)\n\tsignal: -40.00 dBm\n\tSSID: home\n\tRSN:\t * Version: 1\n";
const scan_sensor = scan_none ++
    "BSS 00:00:00:00:00:02(on wlan0)\n\tsignal: -70.00 dBm\n\tSSID: ShellyHTG3-A8032AB636EC\n" ++
    "BSS 00:00:00:00:00:03(on wlan0)\n\tsignal: -50.00 dBm\n\tSSID: ShellyHTG3-A8032AB636ED\n";
const info_ed = "info {\"id\":1,\"src\":\"x\",\"result\":{\"mac\":\"A8032AB636ED\",\"app\":\"HTG3\"}}\n";

fn testHome() sensors.Home {
    var h: sensors.Home = .{};
    h.ssid.set("home");
    h.pass.set("secret12");
    return h;
}

test "pairing: no sensor in 4 minutes is \"not found\", and the scan goes on" {
    var store: sensors.Store = .{};
    var f: FakeNet = .{ .scan = scan_none };
    var p = Pairing.start(testHome(), "10.0.0.5", 0);
    try testing.expectEqualStrings("Scanning for your sensor...", p.statusText());
    var t: i64 = 0;
    while (t < not_found_ms + 10_000) : (t += 500) p.tick(t, 0, &store, f.net());
    try testing.expect(p.phase == .scanning);
    try testing.expect(p.status == .not_found);
    try testing.expectEqualStrings("Sensor not found. Press the black button once more.", p.statusText());
    // A scan every few seconds, not more.
    try testing.expect(f.scans >= 40 and f.scans <= 70);
    // The sensor wakes: found.
    f.scan = scan_sensor;
    p.tick(t + scan_every_ms, 0, &store, f.net());
    p.tick(t + scan_every_ms, 0, &store, f.net());
    try testing.expect(p.phase == .connecting);
}

test "pairing: found, set up, named, first reading, done" {
    var store: sensors.Store = .{};
    var f: FakeNet = .{ .scan = scan_sensor };
    var p = Pairing.start(testHome(), "10.0.0.5", 1000);
    p.tick(1000, 100, &store, f.net());
    p.tick(1100, 100, &store, f.net());
    try testing.expect(p.phase == .connecting);
    // The strongest sensor network.
    try testing.expectEqualStrings("ShellyHTG3-A8032AB636ED", f.setup_ssid[0..f.setup_ssid_len]);
    const req = f.requests[0..f.requests_len];
    try testing.expect(std.mem.indexOf(u8, req, "\"secret12\"") != null);
    try testing.expect(std.mem.indexOf(u8, req, "http://10.0.0.5:8780/api/sensor?id=a8032ab636ed") != null);
    f.progress = "joined\n" ++ info_ed;
    p.tick(5000, 104, &store, f.net());
    try testing.expect(p.phase == .connecting and p.progress.joined and !p.progress.sent);
    f.progress = "joined\n" ++ info_ed ++ "sent\nhome ok 10.0.0.5\n";
    p.tick(9000, 108, &store, f.net());
    try testing.expect(p.phase == .naming);
    try testing.expect(p.changed);
    try testing.expectEqual(@as(usize, 1), store.n);
    try testing.expectEqualStrings("Kitchen", p.entry.text.get());
    // Type another name, and save.
    p.entry.text.set("Bedroom");
    p.press(700, 20);
    try testing.expectEqual(Action.none, p.release(700, 20, 9500, &store));
    try testing.expect(p.phase == .waiting);
    try testing.expectEqualStrings("Bedroom", store.items[0].name.get());
    p.tick(10_000, 110, &store, f.net());
    try testing.expect(p.phase == .waiting);
    store.record(0, .{ .t = 21.4, .h = 48 }, 111, "10.0.0.9");
    p.tick(11_000, 111, &store, f.net());
    try testing.expect(p.phase == .done);
    p.press(400, 400);
    try testing.expectEqual(Action.done, p.release(400, 400, 12_000, &store));
}

test "pairing: a reading from a sensor that was paired before: adopted, named, done" {
    var store: sensors.Store = .{};
    var f: FakeNet = .{ .scan = scan_none };
    const id_x = sensors.parseId("0000000000c3").?;
    var p = Pairing.start(testHome(), "10.0.0.5", 0);
    p.tick(0, 100, &store, f.net());
    const i = p.adopt(id_x, .{ .t = 19.5, .h = 51 }, "10.0.0.41", 101, &store).?;
    try testing.expect(p.phase == .naming and p.changed);
    try testing.expectEqualStrings("0000000000c3", &store.items[i].id);
    try testing.expectEqualStrings("10.0.0.5", store.items[i].hook_ip.get());
    try testing.expectEqualStrings("10.0.0.41", store.items[i].ip.get());
    // The setup network goes off at the visit, as after a setup.
    try testing.expect(!store.items[i].ap_off and sensors.needsRebind(&store.items[i], "10.0.0.5"));
    // Not again, and not on another screen.
    try testing.expect(p.adopt(id_x, .{}, "10.0.0.41", 102, &store) == null);
    var q = Pairing.start(testHome(), "10.0.0.5", 0);
    q.phase = .waiting;
    try testing.expect(q.adopt(sensors.parseId("0000000000c4").?, .{}, "10.0.0.42", 102, &store) == null);
    // The reading is the first reading: Save gives Done.
    p.entry.text.set("Hall");
    p.press(700, 20);
    _ = p.release(700, 20, 1000, &store);
    try testing.expect(p.phase == .done);
    try testing.expectEqualStrings("Hall", store.items[i].name.get());
}

test "pairing: the sensor fails to connect: back to the scan, and the try again message" {
    var store: sensors.Store = .{};
    var f: FakeNet = .{ .scan = scan_sensor };
    var p = Pairing.start(testHome(), "10.0.0.5", 0);
    p.tick(0, 0, &store, f.net());
    p.tick(10, 0, &store, f.net());
    f.progress = "fail join\nhome ok 10.0.0.5\n";
    p.tick(20_000, 20, &store, f.net());
    try testing.expect(p.phase == .scanning);
    try testing.expect(p.status == .connect_failed);
    try testing.expectEqual(@as(usize, 0), store.n);
    // A request that the sensor does not take, and a wrong sensor.
    f.progress = "";
    p.tick(20_000, 20, &store, f.net());
    p.tick(20_010, 20, &store, f.net());
    try testing.expect(p.phase == .connecting);
    f.progress = "joined\n" ++ info_ed ++ "fail send 3\nhome ok 10.0.0.5\n";
    p.tick(40_000, 40, &store, f.net());
    try testing.expect(p.phase == .scanning and store.n == 0);
    p.tick(40_000, 40, &store, f.net());
    p.tick(40_010, 40, &store, f.net());
    f.progress = "joined\ninfo {\"result\":{\"mac\":\"000000000001\"}}\nsent\nhome ok 10.0.0.5\n";
    p.tick(60_000, 60, &store, f.net());
    try testing.expect(p.phase == .scanning and store.n == 0);
    // No answer to the last request (the sensor left its setup network):
    // the first reading decides.
    p.tick(60_000, 60, &store, f.net());
    p.tick(60_010, 60, &store, f.net());
    f.progress = "joined\n" ++ info_ed ++ "fail send 5\nhome ok 10.0.0.5\n";
    p.tick(80_000, 80, &store, f.net());
    try testing.expect(p.phase == .naming and store.n == 1);
    // No answer to the reboot: also not a failure.
    try testing.expect(Progress.parse("joined\nfail send 6\nhome ok 10.0.0.5\n").took());
    try testing.expect(!Progress.parse("joined\nfail send 4\nhome ok 10.0.0.5\n").took());
}

test "pairing: the tablet cannot join its Wi-Fi again, or the setup never ends" {
    var store: sensors.Store = .{};
    var f: FakeNet = .{ .scan = scan_sensor };
    var p = Pairing.start(testHome(), "10.0.0.5", 0);
    p.tick(0, 0, &store, f.net());
    p.tick(10, 0, &store, f.net());
    f.progress = "joined\nsent\nhome fail\n";
    p.tick(30_000, 30, &store, f.net());
    try testing.expect(p.phase == .home_fail);
    p.press(760, 20);
    try testing.expectEqual(Action.close, p.release(760, 20, 31_000, &store));

    var q = Pairing.start(testHome(), "10.0.0.5", 0);
    f.progress = "";
    q.tick(0, 0, &store, f.net());
    q.tick(10, 0, &store, f.net());
    q.tick(setup_limit_ms - 1, 0, &store, f.net());
    try testing.expect(q.phase == .connecting);
    // No Close while the tablet is off the home Wi-Fi.
    q.press(760, 20);
    try testing.expectEqual(Action.none, q.release(760, 20, 0, &store));
    q.tick(setup_limit_ms + 10, 0, &store, f.net());
    try testing.expect(q.phase == .home_fail);
}

test "pairing: the tablet comes back with another address: the sensor keeps the old one until a visit" {
    var store: sensors.Store = .{};
    var f: FakeNet = .{ .scan = scan_sensor };
    var p = Pairing.start(testHome(), "10.0.0.5", 0);
    p.tick(0, 0, &store, f.net());
    p.tick(10, 0, &store, f.net());
    f.progress = "joined\n" ++ info_ed ++ "sent\nhome ok 10.0.0.77\n";
    p.tick(30_000, 30, &store, f.net());
    try testing.expect(p.phase == .naming);
    try testing.expectEqualStrings("10.0.0.5", store.items[0].hook_ip.get());
    try testing.expect(sensors.needsRebind(&store.items[0], "10.0.0.77"));
}

test "pairing: Close stops the scan; no Wi-Fi gives a message" {
    var store: sensors.Store = .{};
    var p = Pairing.start(testHome(), "10.0.0.5", 0);
    p.press(760, 20);
    try testing.expectEqual(Action.close, p.release(760, 20, 100, &store));
    const q = Pairing.start(null, "10.0.0.5", 0);
    try testing.expect(q.phase == .no_wifi);
    const r = Pairing.start(testHome(), "", 0);
    try testing.expect(r.phase == .no_wifi);
}

test "name entry: the keyboard types, delete, and Save needs a name" {
    var e = NameEntry.init("Sensor 1");
    var keys_hit: usize = 0;
    // Delete 8 times: the field is empty, and Save does nothing.
    const del: [2]i32 = .{ 740, ui.kb_y + 3 * 50 + 20 };
    for (0..8) |_| {
        e.press(del[0], del[1]);
        _ = e.release(del[0], del[1], 0, false);
        keys_hit += 1;
    }
    try testing.expectEqual(@as(u8, 0), e.text.len);
    e.press(700, 20);
    try testing.expectEqual(NameEntry.Tap.none, e.release(700, 20, 0, false));
    // "q" is the first key of the second row.
    e.press(40, ui.kb_y + 50 + 20);
    _ = e.release(40, ui.kb_y + 50 + 20, 0, false);
    try testing.expectEqualStrings("q", e.text.get());
    e.press(700, 20);
    try testing.expectEqual(NameEntry.Tap.save, e.release(700, 20, 0, false));
    e.press(40, 20);
    try testing.expectEqual(NameEntry.Tap.back, e.release(40, 20, 0, true));
}

test "pairing: each screen draws, and the status line fits beside Close" {
    var pixels: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &pixels, .width = W, .height = H, .stride = W };
    var store: sensors.Store = .{};
    _ = store.add(sensors.parseId("a8032ab636ed").?, "Kitchen", "10.0.0.5");
    var p = Pairing.start(testHome(), "10.0.0.5", 0);
    for (std.enums.values(Status)) |s| {
        p.status = s;
        try testing.expect(16 + cv.textWidth(fonts.t24, p.statusText(), 1) <= ui.btn_close.x - 8);
    }
    for (std.enums.values(Phase)) |ph| {
        p.phase = ph;
        draw(&p, c, 1000, &store);
    }
    var b: [64]u8 = undefined;
    try testing.expectEqualStrings("21.4 °C   -- %", readingText(&b, .{ .t = 21.4 }));
}
