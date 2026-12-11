//! The sensors of this tablet: Shelly H&T Gen3 thermometers that send
//! their readings to the tablet on the home network (REQ-HOUSE-034). The
//! readings stay on the tablet. Nothing about a sensor goes to the house
//! server (REQ-HOUSE-035).
//!
//! - `Store`: the sensors (id, name, the tablet address in the sensor's
//!   webhooks), kept in /cfg/sensors.json. The panel writes the file only
//!   when it changes.
//! - `History`: 48 h of 15-minute buckets for each sensor, in RAM. The
//!   panel writes it to /cfg/sensor-history.bin at most once each 5
//!   minutes (REQ-HOUSE-038).
//! - `sensor_year.zig`: one year of hourly buckets for each sensor, in RAM
//!   and in /cfg/sensor-year.bin (REQ-HOUSE-054). `Store.year` points to
//!   it, so Remove and "Delete all readings" remove its hours too.
//! - `parseRequest`: a reading from the HTTP request of a sensor webhook.
//! - `rpcPair`, `rpcRebind`: the Shelly RPC bodies (JSON-RPC 2.0) that the
//!   tablet sends to a sensor. See SHELLY.md.
//! - `rooms`: the sensors as room cards for view.zig.
//!
//! This file has no I/O: main.zig reads and writes the files and the
//! sockets. So the tests can run on a PC.

const std = @import("std");
const model = @import("model.zig");
const hist = @import("history.zig");
const yr = @import("sensor_year.zig");
const energy = @import("energy.zig");
pub const Year = yr.Year;

/// The default name of a new sensor.
pub const default_name = "Kitchen";

/// The most sensors of one tablet. The panel shows 3 cards in a row
/// (view.max_rooms), and pages through the rest (REQ-HOUSE-037).
pub const max_sensors = 12;
pub const max_name = 24;
/// The most room cards on show: the tablet's sensors and the server's rooms.
pub const max_cards = max_sensors + 8;
/// A sensor id: the 12 hex digits of its MAC address, in lower case. The
/// setup network name ends with it ("ShellyHTG3-<12 hex>").
pub const id_len = 12;
/// The TCP port where the tablet receives the readings (REQ-HOUSE-036).
pub const port: u16 = 8780;
/// The path of the readings, under /api (CLAUDE.md).
pub const path = "/api/sensor";
/// The setup network of a Shelly H&T Gen3: this prefix, then the id.
pub const ap_prefix = "ShellyHTG3-";

/// 15-minute buckets over 48 hours.
pub const bucket_s: i64 = 15 * 60;
pub const history_hours = 48;
pub const n_buckets: usize = history_hours * 3600 / bucket_s;
/// On battery the sensor reports a change of 0.5 C or 5 %, and at least
/// each 2 hours. So with no report, the value stays: the history fills
/// the buckets up to a new reading when the gap is less than this.
pub const hold_s: i64 = 150 * 60;
/// A tile goes grey when its sensor sends nothing for this time.
pub const stale_s: i64 = hold_s;
/// The history goes to flash at most once each 5 minutes (REQ-HOUSE-038).
pub const flush_every_s: i64 = 5 * 60;

/// A short text in a fixed buffer.
pub fn Str(comptime n: usize) type {
    return struct {
        buf: [n]u8 = undefined,
        len: u8 = 0,

        const Self = @This();

        pub fn set(s: *Self, v: []const u8) void {
            s.len = @intCast(@min(v.len, n));
            @memcpy(s.buf[0..s.len], v[0..s.len]);
        }

        pub fn get(s: *const Self) []const u8 {
            return s.buf[0..s.len];
        }

        pub fn eql(s: *const Self, v: []const u8) bool {
            return std.mem.eql(u8, s.get(), v);
        }
    };
}

pub const Ip = Str(15);

pub const Reading = struct {
    /// Celsius.
    t: ?f32 = null,
    /// Relative humidity, %.
    h: ?f32 = null,
    /// Battery, %.
    battery: ?u8 = null,
};

pub const Sensor = struct {
    id: [id_len]u8 = @splat('0'),
    name: Str(max_name) = .{},
    /// The tablet address in the sensor's webhooks. When the tablet gets
    /// another address, the panel sends the new one to the sensor the
    /// next time that it is awake (REQ-HOUSE-036).
    hook_ip: Ip = .{},
    /// The sensor's setup network is off. The panel turns it off at the
    /// first reading on the home network.
    ap_off: bool = false,

    // In RAM, and in the history file.
    /// The last reading, and when it came (Unix seconds; 0: none).
    last: Reading = .{},
    at_s: i64 = 0,
    /// The sensor's address at its last reading (RAM only).
    ip: Ip = .{},
};

/// A name from the keyboard: printable ASCII, no space at the ends, 1 to
/// max_name characters.
pub fn validName(name: []const u8) bool {
    const t = std.mem.trim(u8, name, " ");
    if (t.len == 0 or t.len > max_name or t.len != name.len) return false;
    for (t) |c| if (c < 32 or c > 126) return false;
    return true;
}

/// A sensor id from a text: 12 hex digits, in any case. Null for another
/// text.
pub fn parseId(text: []const u8) ?[id_len]u8 {
    if (text.len != id_len) return null;
    var id: [id_len]u8 = undefined;
    for (text, 0..) |c, i| id[i] = switch (c) {
        '0'...'9', 'a'...'f' => c,
        'A'...'F' => c + 32,
        else => return null,
    };
    return id;
}

/// The tablet remembers a removed sensor for this time (REQ-HOUSE-048).
pub const gone_ms: i64 = 60 * 60 * 1000;

/// A removed sensor (RAM only): its id, its address, and when it was
/// removed (monotonic ms).
pub const Gone = struct {
    id: [id_len]u8,
    ip: Ip,
    at_ms: i64,
};

pub const Store = struct {
    items: [max_sensors]Sensor = undefined,
    n: usize = 0,
    hist: [max_sensors]History = undefined,
    /// The sensors removed in the last gone_ms (REQ-HOUSE-048).
    gone: [4]?Gone = @splat(null),
    /// One year of hourly buckets (REQ-HOUSE-054). Null: none (a copy of
    /// the store, the tests).
    year: ?*Year = null,

    pub fn list(s: *const Store) []const Sensor {
        return s.items[0..s.n];
    }

    pub fn find(s: *const Store, id: [id_len]u8) ?usize {
        for (s.items[0..s.n], 0..) |*x, i| if (std.mem.eql(u8, &x.id, &id)) return i;
        return null;
    }

    pub fn full(s: *const Store) bool {
        return s.n >= max_sensors;
    }

    /// The default name of a new sensor: always "Kitchen" (Sean's choice).
    /// The neighbour types the room on the name screen (REQ-HOUSE-034).
    pub fn defaultName(_: *const Store) []const u8 {
        return default_name;
    }

    /// Add a sensor, or update the one with this id (a second pairing of
    /// the same sensor keeps its name and history). Returns its index, or
    /// null when the store is full.
    pub fn add(s: *Store, id: [id_len]u8, name: []const u8, hook_ip: []const u8) ?usize {
        // A sensor that is paired again is not a removed sensor: its setup
        // network stays off (REQ-HOUSE-048).
        for (&s.gone) |*g| if (g.*) |x| if (std.mem.eql(u8, &x.id, &id)) {
            g.* = null;
        };
        if (s.find(id)) |i| {
            s.items[i].hook_ip.set(hook_ip);
            s.items[i].ap_off = false;
            return i;
        }
        if (s.full()) return null;
        const i = s.n;
        s.items[i] = .{ .id = id };
        s.items[i].name.set(name);
        s.items[i].hook_ip.set(hook_ip);
        s.hist[i] = .{};
        s.n += 1;
        return i;
    }

    /// Remove sensor `i`. The store remembers its id and address for
    /// gone_ms after `now_ms` (REQ-HOUSE-048).
    pub fn remove(s: *Store, i: usize, now_ms: i64) void {
        if (i >= s.n) return;
        // The oldest entry goes when the list is full.
        var slot: usize = 0;
        for (s.gone, 0..) |g, k| {
            const x = g orelse {
                slot = k;
                break;
            };
            if (x.at_ms < (s.gone[slot] orelse x).at_ms) slot = k;
        }
        s.gone[slot] = .{ .id = s.items[i].id, .ip = s.items[i].ip, .at_ms = now_ms };
        // Its hours of the year go too (REQ-HOUSE-054).
        if (s.year) |y| y.drop(s.items[i].id);
        var k = i;
        while (k + 1 < s.n) : (k += 1) {
            s.items[k] = s.items[k + 1];
            s.hist[k] = s.hist[k + 1];
        }
        s.n -= 1;
    }

    /// A reading from sensor `id`, which is not in the store, at `now_ms`.
    /// When the sensor was removed in the last gone_ms, returns it and
    /// forgets it: the panel turns its setup network on again, once
    /// (REQ-HOUSE-048).
    pub fn takeGone(s: *Store, id: [id_len]u8, now_ms: i64) ?Gone {
        for (&s.gone) |*g| {
            const x = g.* orelse continue;
            if (now_ms - x.at_ms >= gone_ms) {
                g.* = null;
                continue;
            }
            if (!std.mem.eql(u8, &x.id, &id)) continue;
            g.* = null;
            return x;
        }
        return null;
    }

    pub fn rename(s: *Store, i: usize, name: []const u8) bool {
        if (i >= s.n or !validName(name)) return false;
        s.items[i].name.set(name);
        return true;
    }

    /// A reading of sensor `i` at `at_s` (Unix seconds), from address `ip`.
    pub fn record(s: *Store, i: usize, r: Reading, at_s: i64, ip: []const u8) void {
        const x = &s.items[i];
        const prev = x.at_s;
        // A webhook gives one value from the event and the other from the
        // status. Keep the old value when one is missing.
        if (r.t) |v| x.last.t = v;
        if (r.h) |v| x.last.h = v;
        if (r.battery) |v| x.last.battery = v;
        x.at_s = at_s;
        x.ip.set(ip);
        s.hist[i].add(at_s, x.last, prev);
    }

    /// Delete the readings of each sensor: the history, the hours of the
    /// year and the last reading. The sensors stay paired (REQ-HOUSE-046).
    pub fn clearHistory(s: *Store) void {
        if (s.year) |y| y.clear();
        for (s.items[0..s.n], 0..) |*x, i| {
            s.hist[i] = .{};
            x.last = .{};
            x.at_s = 0;
        }
    }

    /// The sensor with this name (capitals and small letters are the same).
    pub fn findName(s: *const Store, name: []const u8) ?usize {
        for (s.items[0..s.n], 0..) |*x, i| {
            if (std.ascii.eqlIgnoreCase(x.name.get(), name)) return i;
        }
        return null;
    }

    /// Add the series of a developer import to the history (REQ-HOUSE-047).
    /// A series goes to the paired sensor with its `id`, or with its `name`
    /// as the label. The import adds no sensor: a series with no paired
    /// sensor is skipped, and its name goes in `unmatched`. Points older
    /// than 366 days, points in the future and values out of range are
    /// skipped. The points of the last 48 h go into the 15-minute buckets:
    /// each bucket keeps its last point. With `year`, the points of each
    /// hour before the hour now also go into the year (REQ-HOUSE-054): an
    /// hour that the tablet has already keeps its values.
    pub fn importJson(s: *Store, gpa: std.mem.Allocator, json: []const u8, now_s: i64) !ImportResult {
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        const doc = try std.json.parseFromSliceLeaky(ImportDoc, arena.allocator(), json, .{ .ignore_unknown_fields = true });
        var res: ImportResult = .{};
        for (doc.series) |ser| {
            const which: Which = if (std.mem.eql(u8, ser.metric, "temp"))
                .t
            else if (std.mem.eql(u8, ser.metric, "humidity"))
                .h
            else {
                res.skipped_series += 1;
                continue;
            };
            const by_id: ?usize = if (ser.id) |t| (if (parseId(t)) |id| s.find(id) else null) else null;
            const i = by_id orelse s.findName(ser.name) orelse {
                res.skipped_series += 1;
                res.addUnmatched(ser.name);
                continue;
            };
            const pts = ser.points;
            std.mem.sort([2]f64, pts, {}, struct {
                fn lt(_: void, a: [2]f64, b: [2]f64) bool {
                    return a[0] < b[0];
                }
            }.lt);
            const x = &s.items[i];
            const oldest = now_s - @as(i64, n_buckets) * bucket_s;
            const year_oldest = now_s - @as(i64, yr.n_hours) * yr.hour_s;
            const cur = @divFloor(now_s, yr.hour_s);
            // The points of one hour, for the year.
            var acc: yr.Acc = .{};
            var hour: i64 = 0;
            for (pts) |pt| {
                if (!std.math.isFinite(pt[0]) or !std.math.isFinite(pt[1])) {
                    res.skipped_points += 1;
                    continue;
                }
                const at: i64 = @intFromFloat(std.math.clamp(pt[0], 0, 1e12));
                const v: f32 = @floatCast(pt[1]);
                const ok_v = if (which == .t) v >= -40 and v <= 85 else v >= 0 and v <= 100;
                if (at <= year_oldest or at > now_s or !ok_v) {
                    res.skipped_points += 1;
                    continue;
                }
                res.points += 1;
                const hr = @divFloor(at, yr.hour_s);
                if (s.year) |y| if (hr < cur) {
                    if (hr != hour) {
                        y.fill(x.id, hour, which, acc.stat());
                        acc = .{};
                    }
                    hour = hr;
                    acc.add(v);
                };
                if (at <= oldest) continue;
                s.hist[i].put(at, which, v);
                // The newest point is the last reading too.
                if (at >= x.at_s) {
                    x.at_s = at;
                    if (which == .t) x.last.t = v else x.last.h = v;
                }
            }
            if (s.year) |y| y.fill(x.id, hour, which, acc.stat());
            res.series += 1;
        }
        // The year file gets a full write (REQ-HOUSE-054).
        if (s.year) |y| if (res.points > 0) {
            y.must_rewrite = true;
        };
        return res;
    }

    // ---- /cfg/sensors.json ------------------------------------------------

    const Doc = struct {
        sensors: []const struct {
            id: []const u8,
            name: []const u8,
            hook_ip: []const u8 = "",
            ap_off: bool = false,
        } = &.{},
    };

    /// Read the file. A bad file gives no sensors.
    pub fn load(s: *Store, json: []const u8) void {
        s.n = 0;
        var buf: [8192]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&buf);
        const doc = std.json.parseFromSliceLeaky(Doc, fba.allocator(), json, .{ .ignore_unknown_fields = true }) catch return;
        for (doc.sensors) |d| {
            const id = parseId(d.id) orelse continue;
            if (!validName(d.name) or s.find(id) != null) continue;
            const i = s.add(id, d.name, d.hook_ip) orelse break;
            s.items[i].ap_off = d.ap_off;
        }
    }

    pub fn save(s: *const Store, w: *std.Io.Writer) !void {
        try w.writeAll("{\"sensors\":[");
        for (s.items[0..s.n], 0..) |*x, i| {
            if (i > 0) try w.writeAll(",");
            try w.writeAll("{\"id\":");
            try std.json.Stringify.value(@as([]const u8, &x.id), .{}, w);
            try w.writeAll(",\"name\":");
            try std.json.Stringify.value(x.name.get(), .{}, w);
            try w.writeAll(",\"hook_ip\":");
            try std.json.Stringify.value(x.hook_ip.get(), .{}, w);
            try w.print(",\"ap_off\":{}}}", .{x.ap_off});
        }
        try w.writeAll("]}\n");
    }

    // ---- /cfg/sensor-history.bin ------------------------------------------
    //
    // "NTSH", version 1, count, then for each sensor: id (12 bytes), the
    // newest bucket (i64), the last reading (at_s i64, t i16, h i16,
    // battery u8), then n_buckets x (t i16, h i16). Little endian. Values
    // are tenths; `none` is no value.

    pub const hist_magic = "NTSH\x01";
    pub const hist_size = hist_magic.len + 1 + max_sensors * (id_len + 8 + 8 + 2 + 2 + 1 + n_buckets * 4);

    pub fn saveHistory(s: *const Store, w: *std.Io.Writer) !void {
        try w.writeAll(hist_magic);
        try w.writeByte(@intCast(s.n));
        for (s.items[0..s.n], 0..) |*x, i| {
            const h = &s.hist[i];
            try w.writeAll(&x.id);
            try w.writeInt(i64, h.newest, .little);
            try w.writeInt(i64, x.at_s, .little);
            try w.writeInt(i16, tenths(x.last.t), .little);
            try w.writeInt(i16, tenths(x.last.h), .little);
            try w.writeByte(x.last.battery orelse 255);
            for (0..n_buckets) |k| {
                try w.writeInt(i16, h.t[k], .little);
                try w.writeInt(i16, h.h[k], .little);
            }
        }
    }

    /// Read the history of the sensors in the store. A sensor that is not
    /// in the store is skipped. A bad file reads nothing.
    pub fn loadHistory(s: *Store, data: []const u8) void {
        var r: std.Io.Reader = .fixed(data);
        const magic = r.take(hist_magic.len) catch return;
        if (!std.mem.eql(u8, magic, hist_magic)) return;
        const count = r.takeByte() catch return;
        for (0..count) |_| {
            const id = (r.takeArray(id_len) catch return).*;
            var h: History = .{};
            h.newest = r.takeInt(i64, .little) catch return;
            const at_s = r.takeInt(i64, .little) catch return;
            const t = r.takeInt(i16, .little) catch return;
            const rh = r.takeInt(i16, .little) catch return;
            const b = r.takeByte() catch return;
            for (0..n_buckets) |k| {
                h.t[k] = r.takeInt(i16, .little) catch return;
                h.h[k] = r.takeInt(i16, .little) catch return;
            }
            const i = s.find(id) orelse continue;
            s.hist[i] = h;
            s.items[i].at_s = at_s;
            s.items[i].last = .{ .t = fromTenths(t), .h = fromTenths(rh), .battery = if (b <= 100) b else null };
        }
    }
};

const none: i16 = std.math.minInt(i16);

fn tenths(v: ?f32) i16 {
    const x = v orelse return none;
    return @intFromFloat(std.math.clamp(@round(x * 10), -3000, 3000));
}

fn fromTenths(v: i16) ?f32 {
    return if (v == none) null else @as(f32, @floatFromInt(v)) / 10;
}

// ---- the web page (REQ-HOUSE-041) ----------------------------------------------

/// A copy of the store for the web server, which runs on its own thread.
/// The main loop puts a new copy after each change (`put`). The server
/// reads only the copy, behind a lock that each side holds for a copy or
/// one read.
pub const Share = struct {
    lock: std.atomic.Mutex = .unlocked,
    store: Store = .{},
    /// The year of the tablet (REQ-HOUSE-054), for the hourly rows of the
    /// CSV. It has its own lock. Null: no hourly rows.
    year: ?*Year = null,

    fn acquire(sh: *Share) void {
        while (!sh.lock.tryLock()) std.Thread.yield() catch {};
    }

    pub fn put(sh: *Share, s: *const Store) void {
        sh.acquire();
        defer sh.lock.unlock();
        sh.store.n = s.n;
        @memcpy(sh.store.items[0..s.n], s.items[0..s.n]);
        @memcpy(sh.store.hist[0..s.n], s.hist[0..s.n]);
    }

    /// Copy the store into `out`, for the sensor cards of the web page's
    /// view (`/api/view`).
    pub fn copy(sh: *Share, out: *Store) void {
        sh.acquire();
        defer sh.lock.unlock();
        out.n = sh.store.n;
        @memcpy(out.items[0..out.n], sh.store.items[0..out.n]);
        @memcpy(out.hist[0..out.n], sh.store.hist[0..out.n]);
    }

    /// The history of the web page: one row for each hour of the year with
    /// a value (the means), up to the 48 h history, then one row for each
    /// 15-minute bucket with a value. Each row has the start time of its
    /// hour or bucket (REQ-HOUSE-041, REQ-HOUSE-054).
    pub fn history(sh: *Share) hist.History {
        return .{ .ptr = sh, .vtable = &.{ .count = count, .sensor = sensorFn, .read = read } };
    }

    fn count(ptr: *anyopaque) usize {
        const sh: *Share = @ptrCast(@alignCast(ptr));
        sh.acquire();
        defer sh.lock.unlock();
        return sh.store.n;
    }

    fn sensorFn(ptr: *anyopaque, i: usize, out: *hist.Sensor) bool {
        const sh: *Share = @ptrCast(@alignCast(ptr));
        sh.acquire();
        defer sh.lock.unlock();
        if (i >= sh.store.n) return false;
        const x = &sh.store.items[i];
        out.* = hist.Sensor.init(&x.id, x.name.get());
        return true;
    }

    fn read(ptr: *anyopaque, id: []const u8, after_t: i64, out: []hist.Reading) usize {
        const sh: *Share = @ptrCast(@alignCast(ptr));
        const pid = parseId(id) orelse return 0;
        sh.acquire();
        defer sh.lock.unlock();
        const i = sh.store.find(pid) orelse return 0;
        const h = &sh.store.hist[i];
        var n: usize = 0;
        // The 48 h history starts here. The hours before it come from the
        // year.
        const cut: i64 = if (h.newest > 0) (h.newest - @as(i64, n_buckets) + 1) * bucket_s else std.math.maxInt(i64);
        if (sh.year) |y| {
            n = y.readRows(pid, after_t, cut, out);
            if (n == out.len) return n;
        }
        var b = h.newest - @as(i64, n_buckets) + 1;
        while (h.newest > 0 and b <= h.newest and n < out.len) : (b += 1) {
            const t = b * bucket_s;
            if (t <= after_t) continue;
            const sl = History.slot(b);
            const tc = fromTenths(h.t[sl]);
            const rh = fromTenths(h.h[sl]);
            if (tc == null and rh == null) continue;
            out[n] = .{ .t = t, .temp_c = tc, .hum_pct = rh };
            n += 1;
        }
        return n;
    }
};

/// The developer import: named series of points [Unix seconds, value].
pub const ImportDoc = struct {
    series: []ImportSeries = &.{},
};
pub const ImportSeries = struct {
    /// The label of a paired sensor (capitals and small letters are the
    /// same).
    name: []const u8 = "",
    /// Or the id of a paired sensor (12 hex digits). The id comes first.
    id: ?[]const u8 = null,
    /// "temp" (Celsius) or "humidity" (%).
    metric: []const u8,
    points: [][2]f64 = &.{},
};
pub const ImportResult = struct {
    series: usize = 0,
    points: usize = 0,
    skipped_series: usize = 0,
    skipped_points: usize = 0,
    /// The names of the first series with no paired sensor, for the log.
    unmatched: [8]Str(max_name) = @splat(.{}),
    n_unmatched: usize = 0,

    fn addUnmatched(r: *ImportResult, name: []const u8) void {
        if (r.n_unmatched == r.unmatched.len) return;
        r.unmatched[r.n_unmatched].set(name[0..@min(name.len, max_name)]);
        r.n_unmatched += 1;
    }
};
pub const Which = enum { t, h };

/// 48 h of 15-minute buckets: the last value in each bucket.
pub const History = struct {
    /// The bucket number (Unix seconds / bucket_s) of the newest bucket.
    newest: i64 = 0,
    t: [n_buckets]i16 = @splat(none),
    h: [n_buckets]i16 = @splat(none),

    fn slot(b: i64) usize {
        return @intCast(@mod(b, @as(i64, n_buckets)));
    }

    /// Move the window so that bucket `b` is the newest. The new buckets
    /// are empty.
    fn advance(hs: *History, b: i64) void {
        if (b <= hs.newest) return;
        const steps = @min(b - hs.newest, @as(i64, n_buckets));
        var k: i64 = 0;
        while (k < steps) : (k += 1) {
            const sl = slot(b - k);
            hs.t[sl] = none;
            hs.h[sl] = none;
        }
        hs.newest = b;
    }

    /// A reading at `at_s`. `prev_s` is the time of the reading before it
    /// (0: none). When the gap is less than hold_s, the buckets between
    /// them keep the old value: the sensor sends only a change.
    pub fn add(hs: *History, at_s: i64, r: Reading, prev_s: i64) void {
        const b = @divFloor(at_s, bucket_s);
        if (b <= hs.newest - @as(i64, n_buckets)) return;
        const pb = @divFloor(prev_s, bucket_s);
        const old_t = if (b > hs.newest and pb == hs.newest) hs.t[slot(pb)] else none;
        const old_h = if (b > hs.newest and pb == hs.newest) hs.h[slot(pb)] else none;
        hs.advance(b);
        if (prev_s > 0 and at_s - prev_s < hold_s and pb < b) {
            var k = @max(pb + 1, b - @as(i64, n_buckets) + 1);
            while (k < b) : (k += 1) {
                hs.t[slot(k)] = old_t;
                hs.h[slot(k)] = old_h;
            }
        }
        hs.t[slot(b)] = tenths(r.t);
        hs.h[slot(b)] = tenths(r.h);
    }

    /// One value at `at_s` (an import): the bucket keeps the last one.
    /// The other kind of value and the other buckets do not change.
    pub fn put(hs: *History, at_s: i64, which: Which, v: f32) void {
        const b = @divFloor(at_s, bucket_s);
        if (b <= hs.newest - @as(i64, n_buckets)) return;
        hs.advance(b);
        const arr = if (which == .t) &hs.t else &hs.h;
        arr[slot(b)] = tenths(v);
    }

    /// The last `out.len` buckets up to `now_s`, oldest first. The value of
    /// the last reading holds up to now when it is less than hold_s old.
    pub fn series(hs: *const History, which: enum { t, h }, now_s: i64, last_s: i64, out: []?f64) void {
        const arr = if (which == .t) &hs.t else &hs.h;
        const nb = @divFloor(now_s, bucket_s);
        const lb = @divFloor(last_s, bucket_s);
        const held: ?f64 = if (last_s > 0 and now_s - last_s < hold_s and lb == hs.newest) fromTenthsF(arr[slot(lb)]) else null;
        for (out, 0..) |*o, k| {
            const b = nb - @as(i64, @intCast(out.len - 1 - k));
            if (b > hs.newest) {
                o.* = if (b > lb) held else null;
            } else if (b <= hs.newest - @as(i64, n_buckets)) {
                o.* = null;
            } else o.* = fromTenthsF(arr[slot(b)]);
        }
    }
};

fn fromTenthsF(v: i16) ?f64 {
    return if (v == none) null else @as(f64, @floatFromInt(v)) / 10;
}

/// The flash writes of the history: at most one each flush_every_s, and
/// only after a change (REQ-HOUSE-038).
pub const Flush = struct {
    dirty: bool = false,
    last_s: i64 = 0,

    pub fn due(f: *const Flush, now_s: i64) bool {
        return f.dirty and now_s - f.last_s >= flush_every_s;
    }

    pub fn done(f: *Flush, now_s: i64) void {
        f.dirty = false;
        f.last_s = now_s;
    }
};

// ---- the receiver ---------------------------------------------------------------

pub const Report = struct {
    id: [id_len]u8,
    reading: Reading,
};

/// A reading from the first line of an HTTP request:
///   GET /api/sensor?id=<12 hex>&t=21.4&h=48&b=90 HTTP/1.1
/// A value that is missing, "null", or a token that the sensor could not
/// fill in, is no value. Null when the request is not a reading.
pub fn parseRequest(req: []const u8) ?Report {
    const eol = std.mem.indexOfAny(u8, req, "\r\n") orelse req.len;
    var it = std.mem.tokenizeScalar(u8, req[0..eol], ' ');
    const method = it.next() orelse return null;
    if (!std.mem.eql(u8, method, "GET") and !std.mem.eql(u8, method, "POST")) return null;
    const target = it.next() orelse return null;
    const q = std.mem.indexOfScalar(u8, target, '?') orelse return null;
    if (!std.mem.eql(u8, target[0..q], path)) return null;
    var id: ?[id_len]u8 = null;
    var r: Reading = .{};
    var params = std.mem.tokenizeScalar(u8, target[q + 1 ..], '&');
    while (params.next()) |p| {
        const e = std.mem.indexOfScalar(u8, p, '=') orelse continue;
        const k = p[0..e];
        const v = p[e + 1 ..];
        if (std.mem.eql(u8, k, "id")) {
            id = parseId(v);
        } else if (std.mem.eql(u8, k, "t")) {
            r.t = number(v, -40, 85);
        } else if (std.mem.eql(u8, k, "h")) {
            r.h = number(v, 0, 100);
        } else if (std.mem.eql(u8, k, "b")) {
            if (number(v, 0, 100)) |b| r.battery = @intFromFloat(@round(b));
        }
    }
    return .{ .id = id orelse return null, .reading = r };
}

/// A number in [lo, hi], or null.
fn number(v: []const u8, lo: f32, hi: f32) ?f32 {
    const x = std.fmt.parseFloat(f32, v) catch return null;
    if (!std.math.isFinite(x) or x < lo or x > hi) return null;
    return x;
}

/// The answer to a request: 200 for a sensor of this tablet, else 404.
pub fn response(known: bool) []const u8 {
    return if (known)
        "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 3\r\nConnection: close\r\n\r\nok\n"
    else
        "HTTP/1.1 404 Not Found\r\nContent-Type: text/plain\r\nContent-Length: 10\r\nConnection: close\r\n\r\nunknown\n\r\n";
}

// ---- Shelly RPC -----------------------------------------------------------------

/// The setup network name of a Shelly H&T Gen3 gives the sensor id.
pub fn idFromSsid(ssid: []const u8) ?[id_len]u8 {
    if (!std.mem.startsWith(u8, ssid, ap_prefix)) return null;
    return parseId(ssid[ap_prefix.len..]);
}

/// The webhook URL of one event. The sensor fills in the ${...} tokens
/// (SHELLY.md). The event gives its own value, and the status gives the
/// other one.
fn hookUrl(w: *std.Io.Writer, tablet_ip: []const u8, id: [id_len]u8, ev: enum { t, h }) !void {
    try w.print("http://{s}:{d}{s}?id={s}", .{ tablet_ip, port, path, &id });
    switch (ev) {
        .t => try w.writeAll("&t=${ev.tC}&h=${status[\"humidity:0\"].rh}"),
        .h => try w.writeAll("&t=${status[\"temperature:0\"].tC}&h=${ev.rh}"),
    }
    try w.writeAll("&b=${status[\"devicepower:0\"].battery.percent}");
}

/// One JSON-RPC request on one line.
fn rpc(w: *std.Io.Writer, id: u32, method: []const u8, params: ?[]const u8) !void {
    try w.print("{{\"id\":{d},\"method\":\"{s}\"", .{ id, method });
    if (params) |p| try w.print(",\"params\":{s}", .{p});
    try w.writeAll("}\n");
}

fn hooks(w: *std.Io.Writer, tablet_ip: []const u8, id: [id_len]u8, first: u32) !void {
    try rpc(w, first, "Webhook.DeleteAll", null);
    var ub: [320]u8 = undefined;
    var pb: [640]u8 = undefined;
    inline for (.{ .{ "temperature.change", .t }, .{ "humidity.change", .h } }, 0..) |e, k| {
        var uw: std.Io.Writer = .fixed(&ub);
        try hookUrl(&uw, tablet_ip, id, e[1]);
        var pw: std.Io.Writer = .fixed(&pb);
        try pw.print("{{\"cid\":0,\"enable\":true,\"event\":\"{s}\",\"name\":\"netthings\",\"urls\":[", .{e[0]});
        try std.json.Stringify.value(uw.buffered(), .{}, &pw);
        try pw.writeAll("]}");
        try rpc(w, first + 1 + @as(u32, @intCast(k)), "Webhook.Create", pw.buffered());
    }
}

/// The requests of a pairing, on the sensor's setup network, one on each
/// line (`sensor-net setup` sends them in order):
/// 1. Shelly.GetDeviceInfo: the answer gives the MAC, to check the id.
/// 2. Webhook.DeleteAll, then a webhook for temperature.change and one for
///    humidity.change: the sensor sends each change to the tablet.
/// 3. WiFi.SetConfig: the home network of the tablet. Its setup network
///    stays on until the first reading comes on the home network (see
///    `rpcRebind`).
/// 4. Shelly.Reboot: the H&T Gen3 (firmware 1.4.5) takes WiFi.SetConfig,
///    answers `restart_required`, and does not join the home network until
///    it starts again. Without the reboot, the pairing needs a second press
///    of the black button (REQ-HOUSE-034).
/// The line of WiFi.SetConfig. The sensor may leave the setup network
/// before an answer comes from this line or a later one, so a failure of
/// these lines only is not a failure: the first reading on the home
/// network shows that the setup worked.
pub const pair_wifi: u32 = 5;
/// The line of the last pairing request (Shelly.Reboot).
pub const pair_last: u32 = 6;

pub fn rpcPair(w: *std.Io.Writer, tablet_ip: []const u8, id: [id_len]u8, ssid: []const u8, pass: []const u8) !void {
    try rpc(w, 1, "Shelly.GetDeviceInfo", null);
    try hooks(w, tablet_ip, id, 2);
    var pb: [512]u8 = undefined;
    var pw: std.Io.Writer = .fixed(&pb);
    try pw.writeAll("{\"config\":{\"sta\":{\"ssid\":");
    try std.json.Stringify.value(ssid, .{}, &pw);
    try pw.writeAll(",\"pass\":");
    try std.json.Stringify.value(pass, .{}, &pw);
    try pw.writeAll(",\"enable\":true,\"ipv4mode\":\"dhcp\"}}}");
    try rpc(w, pair_wifi, "WiFi.SetConfig", pw.buffered());
    try rpc(w, pair_last, "Shelly.Reboot", null);
}

/// The requests for a sensor on the home network while it is awake: new
/// webhooks with the tablet's address now (when `tablet_ip` is not the
/// address in its webhooks), and the setup network off (when it is
/// still on). Empty when there is nothing to do.
pub fn rpcRebind(w: *std.Io.Writer, x: *const Sensor, tablet_ip: []const u8) !void {
    if (!x.hook_ip.eql(tablet_ip)) try hooks(w, tablet_ip, x.id, 1);
    if (!x.ap_off) try rpc(w, 4, "WiFi.SetConfig", "{\"config\":{\"ap\":{\"enable\":false}}}");
}

/// The request that turns the setup network of a removed sensor on again
/// (REQ-HOUSE-048). Then a single press of the black button opens it.
pub fn rpcReopen(w: *std.Io.Writer) !void {
    try rpc(w, 1, "WiFi.SetConfig", "{\"config\":{\"ap\":{\"enable\":true}}}");
}

/// The sensor needs a visit: its webhooks have an old tablet address, or
/// its setup network is on.
pub fn needsRebind(x: *const Sensor, tablet_ip: []const u8) bool {
    return tablet_ip.len > 0 and (!x.hook_ip.eql(tablet_ip) or !x.ap_off);
}

/// The MAC in the answer to Shelly.GetDeviceInfo, as a sensor id.
pub fn macFromInfo(json: []const u8) ?[id_len]u8 {
    var buf: [4096]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    const Doc = struct { result: struct { mac: []const u8 = "" } = .{} };
    const doc = std.json.parseFromSliceLeaky(Doc, fba.allocator(), json, .{ .ignore_unknown_fields = true }) catch return null;
    return parseId(doc.result.mac);
}

// ---- the home network ---------------------------------------------------------

pub const Home = struct {
    ssid: Str(32) = .{},
    pass: Str(63) = .{},
};

/// The network and password from a wpa_supplicant file (the first
/// network). The SSID is hex (the panel's Wi-Fi setup writes it so) or in
/// quotes. Only a password in quotes can go to a sensor: a 64-digit hex
/// key is not a password. Null when the file has no such network.
pub fn homeFromConf(conf: []const u8) ?Home {
    var h: Home = .{};
    var have_ssid = false;
    var have_pass = false;
    var open = false;
    var lines = std.mem.splitScalar(u8, conf, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (std.mem.startsWith(u8, line, "ssid=") and !have_ssid) {
            const v = line["ssid=".len..];
            if (v.len >= 2 and v[0] == '"' and v[v.len - 1] == '"') {
                h.ssid.set(v[1 .. v.len - 1]);
            } else {
                if (v.len % 2 != 0 or v.len / 2 > 32) return null;
                var b: [32]u8 = undefined;
                const out = std.fmt.hexToBytes(&b, v) catch return null;
                h.ssid.set(out);
            }
            have_ssid = h.ssid.len > 0;
        } else if (std.mem.startsWith(u8, line, "psk=\"") and !have_pass) {
            // wpa_supplicant takes the text up to the last quote.
            const v = line["psk=\"".len..];
            const end = std.mem.lastIndexOfScalar(u8, v, '"') orelse return null;
            h.pass.set(v[0..end]);
            have_pass = true;
        } else if (std.mem.eql(u8, line, "key_mgmt=NONE")) {
            open = true;
        } else if (std.mem.eql(u8, line, "}") and have_ssid) break;
    }
    if (!have_ssid or !(have_pass or open)) return null;
    return h;
}

// ---- the display ----------------------------------------------------------------

/// Room cards for view.zig: one for each sensor, with temperature and
/// humidity. `now_s`: Unix seconds now; `dash_now`: the `now` of the
/// dashboard that the cards go into. The buffers hold the cards, so they
/// must live as long as the dashboard.
pub const Cards = struct {
    rooms: [max_sensors]model.Room = undefined,
    metrics: [max_sensors][2]model.Metric = undefined,
    series: [max_sensors][2][@max(n_buckets, yr.week_points)]?f64 = undefined,
    /// The daily minimum and maximum of 30d.
    band: [max_sensors][2][2][yr.month_points]?f64 = undefined,
    /// The UK midnights in the window of 7d (its day lines).
    marks: [8]i64 = undefined,
    /// The series of 7d and 30d stay from one build to the next
    /// (REQ-HOUSE-055): the panel builds the cards each 50 ms, and a full
    /// build of 30d reads 720 hours for each sensor. `cache[i]` says what
    /// the series of card i were built from.
    cache: [max_sensors]?CacheKey = @splat(null),
    /// The full builds and the builds of the newest hours or days only
    /// (for the tests and `--bench`).
    full_builds: usize = 0,
    part_builds: usize = 0,

    const CacheKey = struct {
        range: u8,
        /// The hour of now: an hour closes when it changes.
        hour: i64,
        /// Year.gen: an import, a Remove, a load.
        gen: u32,
        id: [id_len]u8,
        name: Str(max_name),
        /// The last reading of the sensor.
        at_s: i64,

        /// The same key, but for the time of the last reading.
        fn sameBut(a: CacheKey, b: CacheKey) bool {
            return a.range == b.range and a.hour == b.hour and a.gen == b.gen and
                std.mem.eql(u8, &a.id, &b.id) and std.mem.eql(u8, a.name.get(), b.name.get());
        }
    };

    /// Build the series of 7d or 30d of card i, all of them or (with
    /// `from_s`) only the hours or days from the time `from_s`.
    fn buildLong(cs: *Cards, s: *const Store, i: usize, now_s: i64, range: u8, from_s: ?i64) void {
        for ([_]Which{ .t, .h }, 0..) |which, k| {
            const buf = &cs.series[i][k];
            if (range == 1) {
                const cur = @divFloor(now_s, yr.hour_s);
                const first = cur - @as(i64, yr.week_points - 1);
                const from: i64 = if (from_s) |f| @max(@divFloor(f, yr.hour_s), first) else first;
                var hr = from;
                while (hr <= cur) : (hr += 1) buf[@intCast(hr - first)] = yr.hourOf(s, s.year, i, hr).get(which).meanF();
            } else {
                var d: usize = 0;
                if (from_s) |f| {
                    d = yr.month_points - 1;
                    while (d > 0 and yr.monthDayStart(now_s, d) > f) d -= 1;
                }
                while (d < yr.month_points) : (d += 1) {
                    const v = yr.monthDay(s, s.year, i, now_s, which, d);
                    buf[d] = v[0];
                    cs.band[i][k][0][d] = v[1];
                    cs.band[i][k][1][d] = v[2];
                }
            }
        }
    }

    /// The cards of 48 h, with no range switch (the web page).
    pub fn build(cs: *Cards, s: *const Store, now_s: i64, dash_now: i64, hours: i32) []const model.Room {
        return cs.buildRange(s, now_s, dash_now, hours, 0, false);
    }

    /// The cards of range `range` (0: 48h, 1: 7d, 2: 30d). `switch_on`:
    /// the cards have the range switch of the Energy card (the tablet,
    /// REQ-HOUSE-055). 7d and 30d come from `s.year` and the 48 h history.
    pub fn buildRange(cs: *Cards, s: *const Store, now_s: i64, dash_now: i64, hours: i32, range: u8, switch_on: bool) []const model.Room {
        const nb: usize = @intCast(std.math.clamp(@divTrunc(@as(i64, hours) * 3600, bucket_s), 2, n_buckets));
        const today = energy.ukDayStart(now_s);
        for (&cs.marks, 0..) |*m, i| m.* = if (i == 0) today else energy.ukDayStart(cs.marks[i - 1] - 1);
        for (s.items[0..s.n], 0..) |*x, i| {
            const age: ?i64 = if (x.at_s > 0) @max(dash_now - x.at_s, 0) else null;
            if (range == 1 or range == 2) {
                const key: CacheKey = .{ .range = range, .hour = @divFloor(now_s, yr.hour_s), .gen = if (s.year) |y| y.gen else 0, .id = x.id, .name = x.name, .at_s = x.at_s };
                if (cs.cache[i]) |old| {
                    if (old.sameBut(key) and old.at_s == key.at_s) {
                        // No change.
                    } else if (old.sameBut(key) and old.at_s > 0 and key.at_s > old.at_s) {
                        // A new reading: the hours (or days) from the
                        // last reading before it. The 48 h history fills
                        // the buckets since then.
                        cs.buildLong(s, i, now_s, range, old.at_s);
                        cs.part_builds += 1;
                    } else {
                        cs.buildLong(s, i, now_s, range, null);
                        cs.full_builds += 1;
                    }
                } else {
                    cs.buildLong(s, i, now_s, range, null);
                    cs.full_builds += 1;
                }
                cs.cache[i] = key;
            } else cs.cache[i] = null;
            cs.metrics[i] = .{
                .{ .metric = "temp", .label = "Temp", .unit = "°C", .decimals = 1, .now = if (x.last.t) |v| v else null, .age_s = age },
                .{ .metric = "humidity", .label = "Humidity", .unit = "%", .decimals = 0, .now = if (x.last.h) |v| v else null, .age_s = age },
            };
            for ([_]Which{ .t, .h }, 0..) |which, k| {
                const m = &cs.metrics[i][k];
                const buf = &cs.series[i][k];
                switch (range) {
                    1 => {
                        m.series = buf[0..yr.week_points];
                        m.slot_s = yr.hour_s;
                        m.end_s = (@divFloor(now_s, yr.hour_s) + 1) * yr.hour_s;
                        m.x_labels = &model.week_x_labels;
                        m.marks = &cs.marks;
                        m.marks_faint = true;
                    },
                    2 => {
                        const lo = &cs.band[i][k][0];
                        const hi = &cs.band[i][k][1];
                        m.series = buf[0..yr.month_points];
                        m.band_lo = lo;
                        m.band_hi = hi;
                        m.slot_s = 86400;
                        m.x_labels = &model.month_x_labels;
                    },
                    else => {
                        s.hist[i].series(if (which == .t) .t else .h, now_s, x.at_s, buf[0..nb]);
                        m.series = buf[0..nb];
                    },
                }
            }
            cs.rooms[i] = .{ .id = &x.id, .name = x.name.get(), .metrics = &cs.metrics[i], .stale_s = stale_s, .ranges = switch_on };
        }
        // The cards after the last sensor: no cache (a sensor was removed).
        for (cs.cache[s.n..]) |*c| c.* = null;
        return cs.rooms[0..s.n];
    }

    /// The dashboard on show: the cards of the sensors in `s` first, then
    /// the cards in `extra` (the Energy tile, REQ-HOUSE-049), then the
    /// rooms of the server dashboard `d`. The tablet screen and the web
    /// page's view (`/api/view`) both use it, so both show the same cards.
    /// With no sensors and no `extra`, `d`. With no `d`, a dashboard at
    /// `now_s` with only the tablet's cards, in the time zone
    /// `tz_offset_min`. `out` and `rooms` hold the result, so they must
    /// live as long as it.
    pub fn merge(cs: *Cards, s: *const Store, d: ?*const model.Dashboard, out: *model.Dashboard, rooms: []model.Room, now_s: i64, tz_offset_min: i32, extra: []const model.Room) ?*const model.Dashboard {
        return cs.mergeRange(s, d, out, rooms, now_s, tz_offset_min, extra, 0, false);
    }

    /// `merge`, with the sensor cards on range `range` and with the range
    /// switch when `switch_on` (the tablet, REQ-HOUSE-055).
    pub fn mergeRange(cs: *Cards, s: *const Store, d: ?*const model.Dashboard, out: *model.Dashboard, rooms: []model.Room, now_s: i64, tz_offset_min: i32, extra: []const model.Room, range: u8, switch_on: bool) ?*const model.Dashboard {
        if (s.n == 0 and extra.len == 0) return d;
        out.* = if (d) |x| x.* else .{ .now = now_s, .tz_offset_min = tz_offset_min };
        const own = cs.buildRange(s, now_s, out.now, out.history_hours, range, switch_on);
        var n: usize = 0;
        for (own) |r| {
            if (n == rooms.len) break;
            rooms[n] = r;
            n += 1;
        }
        for (extra) |r| {
            if (n == rooms.len) break;
            rooms[n] = r;
            n += 1;
        }
        for (out.rooms) |r| {
            if (n == rooms.len) break;
            rooms[n] = r;
            n += 1;
        }
        out.rooms = rooms[0..n];
        return out;
    }
};

// ---- tests ----------------------------------------------------------------------

const testing = std.testing;
const id_a = parseId("a8032ab636ec").?;
const id_b = parseId("A8032AB636ED").?;

test "store: default names, add, the same sensor again, rename, remove" {
    var s: Store = .{};
    try testing.expectEqualStrings("Kitchen", s.defaultName());
    try testing.expectEqual(@as(?usize, 0), s.add(id_a, "Sensor 1", "10.0.0.5"));
    try testing.expectEqual(@as(?usize, 1), s.add(id_b, "Kitchen", "10.0.0.5"));
    // Always "Kitchen", also when a sensor has that name.
    try testing.expectEqualStrings("Kitchen", s.defaultName());
    try testing.expectEqualStrings("a8032ab636ed", &s.items[1].id);
    // A second pairing of the same sensor keeps its name.
    s.items[0].ap_off = true;
    try testing.expectEqual(@as(?usize, 0), s.add(id_a, "Sensor 9", "10.0.0.6"));
    try testing.expectEqualStrings("Sensor 1", s.items[0].name.get());
    try testing.expectEqualStrings("10.0.0.6", s.items[0].hook_ip.get());
    try testing.expect(!s.items[0].ap_off);
    try testing.expect(s.rename(1, "Bedroom 2"));
    try testing.expect(!s.rename(1, ""));
    try testing.expect(!s.rename(1, " x"));
    try testing.expect(!s.rename(1, "a name that is far too long for a tile"));
    s.remove(0, 0);
    try testing.expectEqual(@as(usize, 1), s.n);
    try testing.expectEqualStrings("Bedroom 2", s.items[0].name.get());
    try testing.expectEqualStrings("Kitchen", s.defaultName());
    var k: usize = 1;
    while (!s.full()) : (k += 1) {
        var ib: [12]u8 = undefined;
        _ = std.fmt.bufPrint(&ib, "{x:0>12}", .{k}) catch unreachable;
        try testing.expect(s.add(parseId(&ib).?, "c", "") != null);
    }
    try testing.expectEqual(@as(usize, max_sensors), s.n);
    try testing.expectEqual(@as(?usize, null), s.add(parseId("0000000000ff").?, "f", ""));
}

test "store: the file keeps names, ids and addresses; a bad file gives no sensors" {
    var s: Store = .{};
    _ = s.add(id_a, "Kids' \"room\"", "10.0.0.5");
    _ = s.add(id_b, "Hall", "10.0.0.5");
    s.items[1].ap_off = true;
    var buf: [1024]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try s.save(&w);
    var t: Store = .{};
    t.load(w.buffered());
    try testing.expectEqual(@as(usize, 2), t.n);
    try testing.expectEqualStrings("Kids' \"room\"", t.items[0].name.get());
    try testing.expectEqualStrings("10.0.0.5", t.items[0].hook_ip.get());
    try testing.expect(!t.items[0].ap_off and t.items[1].ap_off);
    t.load("{\"sensors\":[{\"id\":\"xyz\",\"name\":\"a\"},{\"id\":\"a8032ab636ec\",\"name\":\"\"}]}");
    try testing.expectEqual(@as(usize, 0), t.n);
    t.load("not json");
    try testing.expectEqual(@as(usize, 0), t.n);
}

test "receiver: a reading from the request line" {
    const r = parseRequest("GET /api/sensor?id=A8032AB636EC&t=21.4&h=48.5&b=90 HTTP/1.1\r\nHost: x\r\n\r\n").?;
    try testing.expectEqualStrings("a8032ab636ec", &r.id);
    try testing.expectApproxEqAbs(@as(f32, 21.4), r.reading.t.?, 0.001);
    try testing.expectApproxEqAbs(@as(f32, 48.5), r.reading.h.?, 0.001);
    try testing.expectEqual(@as(?u8, 90), r.reading.battery);
    // A value the sensor could not fill in, "null", or out of range.
    const n = parseRequest("GET /api/sensor?id=a8032ab636ec&t=null&h=%24%7Bev.rh%7D&b=250 HTTP/1.1\r\n").?;
    try testing.expect(n.reading.t == null and n.reading.h == null and n.reading.battery == null);
    try testing.expect(parseRequest("GET /api/sensor?t=1 HTTP/1.1\r\n") == null);
    try testing.expect(parseRequest("GET /other?id=a8032ab636ec HTTP/1.1\r\n") == null);
    try testing.expect(parseRequest("DELETE /api/sensor?id=a8032ab636ec HTTP/1.1\r\n") == null);
    try testing.expect(parseRequest("") == null);
    try testing.expect(parseRequest("GET /api/sensor?id=a8032ab636ec&t=1e9").?.reading.t == null);
}

test "receiver: the store keeps the other value when a webhook has one" {
    var s: Store = .{};
    _ = s.add(id_a, "a", "10.0.0.5");
    s.record(0, .{ .t = 20, .h = 50 }, 1_000_000, "10.0.0.9");
    s.record(0, .{ .t = 21 }, 1_000_100, "10.0.0.9");
    try testing.expectEqual(@as(?f32, 21), s.items[0].last.t);
    try testing.expectEqual(@as(?f32, 50), s.items[0].last.h);
    try testing.expectEqualStrings("10.0.0.9", s.items[0].ip.get());
}

test "history: buckets, the value holds between reports, gaps stay empty" {
    var h: History = .{};
    const t0: i64 = 1_800_000_000 - @mod(1_800_000_000, bucket_s);
    h.add(t0, .{ .t = 20, .h = 50 }, 0);
    // The next report 1 h later: the 3 buckets between hold 20.
    h.add(t0 + 3600, .{ .t = 21, .h = 52 }, t0);
    var out: [6]?f64 = undefined;
    h.series(.t, t0 + 3600, t0 + 3600, &out);
    try testing.expectEqual(@as(?f64, null), out[0]);
    try testing.expectEqual(@as(?f64, 20), out[1]);
    try testing.expectEqual(@as(?f64, 20), out[4]);
    try testing.expectEqual(@as(?f64, 21), out[5]);
    // 1 h later, no report: the last value holds up to now.
    h.series(.t, t0 + 7200, t0 + 3600, &out);
    try testing.expectEqual(@as(?f64, 21), out[5]);
    try testing.expectEqual(@as(?f64, 21), out[1]);
    // 3 h later, no report: the sensor is silent, so no value.
    h.series(.t, t0 + 3600 + 3 * 3600, t0 + 3600, &out);
    try testing.expectEqual(@as(?f64, null), out[5]);
    // A report after a gap of 3 h: the gap stays empty.
    h.add(t0 + 4 * 3600, .{ .t = 18, .h = 40 }, t0 + 3600);
    h.series(.t, t0 + 4 * 3600, t0 + 4 * 3600, &out);
    try testing.expectEqual(@as(?f64, null), out[4]);
    try testing.expectEqual(@as(?f64, 18), out[5]);
    var hs: [6]?f64 = undefined;
    h.series(.h, t0 + 4 * 3600, t0 + 4 * 3600, &hs);
    try testing.expectEqual(@as(?f64, 40), hs[5]);
    // 3 days later: all of the old window is gone.
    h.add(t0 + 3 * 86400, .{ .t = 19 }, t0 + 4 * 3600);
    var all: [n_buckets]?f64 = undefined;
    h.series(.t, t0 + 3 * 86400, t0 + 3 * 86400, &all);
    var some: usize = 0;
    for (all) |v| some += @intFromBool(v != null);
    try testing.expectEqual(@as(usize, 1), some);
}

test "history: the file keeps the buckets and the last reading" {
    var s: Store = .{};
    _ = s.add(id_a, "a", "");
    _ = s.add(id_b, "b", "");
    s.record(1, .{ .t = 22.3, .h = 41, .battery = 77 }, 1_800_000_000, "10.0.0.9");
    var buf: [Store.hist_size]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try s.saveHistory(&w);
    var t: Store = .{};
    _ = t.add(id_b, "b", "");
    t.loadHistory(w.buffered());
    try testing.expectEqual(@as(i64, 1_800_000_000), t.items[0].at_s);
    try testing.expectApproxEqAbs(@as(f32, 22.3), t.items[0].last.t.?, 0.01);
    try testing.expectEqual(@as(?u8, 77), t.items[0].last.battery);
    var out: [1]?f64 = undefined;
    t.hist[0].series(.h, 1_800_000_000, 1_800_000_000, &out);
    try testing.expectEqual(@as(?f64, 41), out[0]);
    t.loadHistory("NTSH\x01\x05short");
    try testing.expectEqual(@as(i64, 1_800_000_000), t.items[0].at_s);
}

test "flush: at most one write each 5 minutes, and only after a change" {
    var f: Flush = .{};
    try testing.expect(!f.due(1000));
    f.dirty = true;
    try testing.expect(f.due(1000));
    f.done(1000);
    f.dirty = true;
    try testing.expect(!f.due(1000 + flush_every_s - 1));
    try testing.expect(f.due(1000 + flush_every_s));
}

test "rpc: the pairing requests, one JSON request on each line" {
    var buf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try rpcPair(&w, "10.0.0.5", id_a, "home \"net\"", "pa ss\\");
    var lines = std.mem.tokenizeScalar(u8, w.buffered(), '\n');
    var methods: [8][]const u8 = undefined;
    var n: usize = 0;
    var arena: [16384]u8 = undefined;
    var names: [256]u8 = undefined;
    var nfba = std.heap.FixedBufferAllocator.init(&names);
    while (lines.next()) |line| : (n += 1) {
        var fba = std.heap.FixedBufferAllocator.init(&arena);
        const v = try std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), line, .{});
        methods[n] = try nfba.allocator().dupe(u8, v.object.get("method").?.string);
        if (std.mem.eql(u8, methods[n], "Webhook.Create")) {
            const p = v.object.get("params").?.object;
            const url = p.get("urls").?.array.items[0].string;
            try testing.expect(url.len <= 300);
            try testing.expect(std.mem.startsWith(u8, url, "http://10.0.0.5:8780/api/sensor?id=a8032ab636ec&t="));
            try testing.expect(std.mem.indexOf(u8, url, "${") != null);
        }
        if (std.mem.eql(u8, methods[n], "WiFi.SetConfig")) {
            const sta = v.object.get("params").?.object.get("config").?.object.get("sta").?.object;
            try testing.expectEqualStrings("home \"net\"", sta.get("ssid").?.string);
            try testing.expectEqualStrings("pa ss\\", sta.get("pass").?.string);
        }
    }
    try testing.expectEqual(@as(usize, pair_last), n);
    try testing.expectEqualStrings("WiFi.SetConfig", methods[pair_wifi - 1]);
    try testing.expectEqualStrings("Shelly.Reboot", methods[pair_last - 1]);
    try testing.expectEqualStrings("Shelly.GetDeviceInfo", methods[0]);
    try testing.expectEqualStrings("Webhook.DeleteAll", methods[1]);
    try testing.expectEqualStrings("WiFi.SetConfig", methods[4]);
}

test "rpc: a visit sends only what the sensor needs" {
    var x: Sensor = .{ .id = id_a };
    x.hook_ip.set("10.0.0.5");
    x.ap_off = true;
    try testing.expect(!needsRebind(&x, "10.0.0.5"));
    try testing.expect(!needsRebind(&x, ""));
    var buf: [2048]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try rpcRebind(&w, &x, "10.0.0.5");
    try testing.expectEqual(@as(usize, 0), w.buffered().len);
    x.ap_off = false;
    try rpcRebind(&w, &x, "10.0.0.5");
    try testing.expect(std.mem.indexOf(u8, w.buffered(), "Webhook") == null);
    try testing.expect(std.mem.indexOf(u8, w.buffered(), "\"enable\":false") != null);
    w = .fixed(&buf);
    x.ap_off = true;
    try testing.expect(needsRebind(&x, "10.0.0.7"));
    try rpcRebind(&w, &x, "10.0.0.7");
    try testing.expect(std.mem.indexOf(u8, w.buffered(), "http://10.0.0.7:8780/") != null);
    try testing.expect(std.mem.indexOf(u8, w.buffered(), "WiFi.SetConfig") == null);
}

test "ids: from the setup network name and from the device info" {
    try testing.expectEqualStrings("a8032ab636ec", &idFromSsid("ShellyHTG3-A8032AB636EC").?);
    try testing.expect(idFromSsid("ShellyPlus2PM-A8032AB636EC") == null);
    try testing.expect(idFromSsid("ShellyHTG3-A8032AB636") == null);
    try testing.expectEqualStrings("a8032ab636ec", &macFromInfo("{\"id\":1,\"src\":\"x\",\"result\":{\"id\":\"shellyhtg3-a8032ab636ec\",\"mac\":\"A8032AB636EC\",\"app\":\"HTG3\"}}").?);
    try testing.expect(macFromInfo("{\"id\":1,\"error\":{\"code\":401}}") == null);
}

test "home: the network and password from a wpa_supplicant file" {
    const h = homeFromConf("network={\n\tssid=6162\n\tpsk=\"pa\"ss wd!\"\n}\n").?;
    try testing.expectEqualStrings("ab", h.ssid.get());
    try testing.expectEqualStrings("pa\"ss wd!", h.pass.get());
    const q = homeFromConf("ctrl_interface=/run\nnetwork={\n  ssid=\"my net\"\n  psk=\"secret12\"\n}\n").?;
    try testing.expectEqualStrings("my net", q.ssid.get());
    const o = homeFromConf("network={\n\tssid=6162\n\tkey_mgmt=NONE\n}\n").?;
    try testing.expectEqual(@as(u8, 0), o.pass.len);
    // A hex key is not a password.
    try testing.expect(homeFromConf("network={\n\tssid=6162\n\tpsk=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n}\n") == null);
    try testing.expect(homeFromConf("") == null);
}

test "cards: one card for each sensor, with a graph of the right length" {
    var s: Store = .{};
    _ = s.add(id_a, "Lounge", "");
    s.record(0, .{ .t = 20.5, .h = 45 }, 1_800_000_000, "");
    var cs: Cards = .{};
    const rooms = cs.build(&s, 1_800_000_060, 1_800_000_060, 48);
    try testing.expectEqual(@as(usize, 1), rooms.len);
    try testing.expectEqualStrings("Lounge", rooms[0].name);
    try testing.expectEqual(@as(usize, n_buckets), rooms[0].metrics[0].series.len);
    try testing.expectEqual(@as(?i64, 60), rooms[0].metrics[0].age_s);
    try testing.expectEqual(@as(?f64, 45), rooms[0].metrics[1].now);
    const short = cs.build(&s, 1_800_000_060, 1_800_000_060, 24);
    try testing.expectEqual(@as(usize, n_buckets / 2), short[0].metrics[0].series.len);
}

test "import: a paired sensor by its label or its id, no new sensor, 48 h of buckets" {
    var s: Store = .{};
    _ = s.add(id_a, "Kitchen", "10.0.0.5");
    _ = s.add(id_b, "Bedroom", "10.0.0.5");
    const now: i64 = 1_800_000_000;
    // Made-up values.
    var jb: [1024]u8 = undefined;
    const json = try std.fmt.bufPrint(&jb,
        \\{{"series":[
        \\ {{"name":"kitchen","metric":"temp","points":[[{d},20.5],[{d},21],[{d},19],[{d},99]]}},
        \\ {{"name":"Lounge","id":"A8032AB636ED","metric":"humidity","points":[[{d},55],[{d},120]]}},
        \\ {{"name":"Lounge","metric":"temp","points":[[{d},18.25]]}},
        \\ {{"name":"Kitchen","metric":"pressure","points":[[{d},1000]]}}
        \\]}}
    , .{ now - 3600, now - 600, now - 50 * 3600, now - 60, now - 1800, now - 900, now - 1800, now });
    const r = try s.importJson(testing.allocator, json, now);
    try testing.expectEqual(@as(usize, 2), r.series);
    try testing.expectEqual(@as(usize, 2), r.skipped_series);
    // "Lounge" (temp) has no paired sensor: skipped, and named for the log.
    try testing.expectEqual(@as(usize, 1), r.n_unmatched);
    try testing.expectEqualStrings("Lounge", r.unmatched[0].get());
    // 99 C and 120 % are skipped. The point of 50 h ago is for the year
    // only: it is older than the 48 h buckets.
    try testing.expectEqual(@as(usize, 2), r.skipped_points);
    try testing.expectEqual(@as(usize, 4), r.points);
    // No new sensor, and the labels do not change.
    try testing.expectEqual(@as(usize, 2), s.n);
    try testing.expectEqualStrings("Bedroom", s.items[1].name.get());
    // The newest point is the last reading. The id goes before the name.
    try testing.expectEqual(@as(?f32, 21), s.items[0].last.t);
    try testing.expectEqual(now - 600, s.items[0].at_s);
    try testing.expectEqual(@as(?f32, 55), s.items[1].last.h);
    var out: [8]?f64 = undefined;
    s.hist[0].series(.t, now, s.items[0].at_s, &out);
    try testing.expectEqual(@as(?f64, 21), out[7]);
    try testing.expectEqual(@as(?f64, 20.5), out[3]);
    // A bad file is an error.
    try testing.expectError(error.SyntaxError, s.importJson(testing.allocator, "{]", now));
}

test "import: the points of the last year fill the hours of the year, the hours of the tablet stay" {
    var s: Store = .{};
    _ = s.add(id_a, "Kitchen", "10.0.0.5");
    const y = try testing.allocator.create(Year);
    defer testing.allocator.destroy(y);
    y.* = .{};
    s.year = y;
    const now: i64 = 1_800_000_000 - @mod(1_800_000_000, 3600) + 1200;
    const h = @divFloor(now, 3600);
    // The tablet has hour h-100 already.
    y.put(id_a, h - 100, .{ .t = .{ .mean = 150, .min = 150, .max = 150 } });
    // Made-up values: two points in hour h-200, one in h-100, one 400
    // days ago, one in the hour now.
    var jb: [512]u8 = undefined;
    const json = try std.fmt.bufPrint(&jb,
        \\{{"series":[{{"name":"Kitchen","metric":"temp","points":[[{d},20],[{d},22],[{d},30],[{d},10],[{d},19]]}}]}}
    , .{ (h - 200) * 3600 + 60, (h - 200) * 3600 + 1800, (h - 100) * 3600, now - 400 * 86400, now - 60 });
    const r = try s.importJson(testing.allocator, json, now);
    try testing.expectEqual(@as(usize, 4), r.points);
    try testing.expectEqual(@as(usize, 1), r.skipped_points);
    try testing.expect(y.must_rewrite);
    const b = y.get(y.find(id_a).?, h - 200);
    try testing.expectEqual(@as(i16, 210), b.t.mean);
    try testing.expectEqual(@as(i16, 200), b.t.min);
    try testing.expectEqual(@as(i16, 220), b.t.max);
    try testing.expectEqual(@as(i16, 150), y.get(0, h - 100).t.mean);
    // The hour now is not closed: it is in the 48 h buckets only.
    try testing.expect(!y.get(0, h).t.has());
    try testing.expectEqual(@as(?f32, 19), s.items[0].last.t);
}

test "share: the CSV has the hours of the year before the 15-minute rows" {
    var s: Store = .{};
    _ = s.add(id_a, "Kitchen", "10.0.0.5");
    const y = try testing.allocator.create(Year);
    defer testing.allocator.destroy(y);
    y.* = .{};
    const t0: i64 = 1_800_000_000 - @mod(1_800_000_000, 3600);
    // Made-up values: 3 hours 5 days ago, and readings now.
    for (0..3) |k| y.put(id_a, @divFloor(t0, 3600) - 120 + @as(i64, @intCast(k)), .{ .t = .{ .mean = 180 }, .h = .{ .mean = 500 } });
    s.record(0, .{ .t = 20, .h = 50 }, t0, "10.0.0.9");
    s.record(0, .{ .t = 21, .h = 50 }, t0 + bucket_s, "10.0.0.9");
    // An hour in the 48 h window: the 15-minute rows have it, not the year.
    y.put(id_a, @divFloor(t0, 3600) - 1, .{ .t = .{ .mean = 190 } });
    const sh = try testing.allocator.create(Share);
    defer testing.allocator.destroy(sh);
    sh.* = .{ .year = y };
    sh.put(&s);
    var out: [4]hist.Reading = undefined;
    const h = sh.history();
    try testing.expectEqual(@as(usize, 4), h.read("a8032ab636ec", std.math.minInt(i64), &out));
    try testing.expectEqual(t0 - 120 * 3600, out[0].t);
    try testing.expectEqual(@as(?f32, 18), out[0].temp_c);
    try testing.expectEqual(@as(?f32, 50), out[2].hum_pct);
    try testing.expectEqual(t0, out[3].t);
    try testing.expectEqual(@as(usize, 1), h.read("a8032ab636ec", out[3].t, &out));
    try testing.expectEqual(@as(?f32, 21), out[0].temp_c);
}

test "cards: 7d has 168 hourly points and day lines, 30d has 30 days and a band, both with the range switch" {
    var s: Store = .{};
    _ = s.add(id_a, "Lounge", "");
    s.record(0, .{ .t = 20.5, .h = 45 }, 1_800_000_000, "");
    var cs: Cards = .{};
    const w = cs.buildRange(&s, 1_800_000_060, 1_800_000_060, 48, 1, true);
    try testing.expect(w[0].ranges);
    try testing.expectEqual(@as(usize, 168), w[0].metrics[0].series.len);
    try testing.expectEqual(@as(?f64, 20.5), w[0].metrics[0].series[167]);
    try testing.expectEqual(@as(?f64, null), w[0].metrics[0].series[0]);
    try testing.expectEqual(@as(i64, 3600), w[0].metrics[1].slot_s);
    try testing.expectEqualStrings("-7d", w[0].metrics[1].x_labels[0]);
    const m = cs.buildRange(&s, 1_800_000_060, 1_800_000_060, 48, 2, true);
    try testing.expectEqual(@as(usize, 30), m[0].metrics[0].series.len);
    try testing.expectEqual(@as(usize, 30), m[0].metrics[1].band_hi.len);
    try testing.expectEqual(@as(?f64, 45), m[0].metrics[1].series[29]);
    try testing.expectEqual(@as(?f64, null), m[0].metrics[1].band_lo[0]);
    try testing.expectEqualStrings("-30d", m[0].metrics[0].x_labels[0]);
    // The web page: 48 h and no switch.
    try testing.expect(!cs.build(&s, 1_800_000_060, 1_800_000_060, 48)[0].ranges);
}

test "cards: 7d and 30d build again only after a new range, hour, reading, year change, rename or remove" {
    const y = try testing.allocator.create(Year);
    defer testing.allocator.destroy(y);
    y.* = .{};
    var s: Store = .{ .year = y };
    _ = s.add(id_a, "Lounge", "");
    _ = s.add(id_b, "Hall", "");
    const t0: i64 = 1_800_000_000 - @mod(1_800_000_000, 3600);
    // Made-up readings.
    s.record(0, .{ .t = 20, .h = 45 }, t0 + 60, "");
    s.record(1, .{ .t = 18, .h = 50 }, t0 + 60, "");
    const cs = try testing.allocator.create(Cards);
    defer testing.allocator.destroy(cs);
    cs.* = .{};
    const fresh = try testing.allocator.create(Cards);
    defer testing.allocator.destroy(fresh);
    const Check = struct {
        /// The cards in `cs` are the same as a full build.
        fn same(c: *const Cards, f: *Cards, st: *const Store, now: i64, range: u8) !void {
            f.* = .{};
            const r = f.buildRange(st, now, now, 48, range, true);
            for (r, 0..) |room, i| for (room.metrics, 0..) |m, k| {
                try testing.expectEqualSlices(?f64, m.series, c.rooms[i].metrics[k].series);
                try testing.expectEqualSlices(?f64, m.band_lo, c.rooms[i].metrics[k].band_lo);
                try testing.expectEqualSlices(?f64, m.band_hi, c.rooms[i].metrics[k].band_hi);
            };
        }
    };
    var now = t0 + 600;
    _ = cs.buildRange(&s, now, now, 48, 1, true);
    try testing.expectEqual(@as(usize, 2), cs.full_builds);
    // No change: no build, also 20 minutes later.
    _ = cs.buildRange(&s, now, now, 48, 1, true);
    now += 1200;
    _ = cs.buildRange(&s, now, now, 48, 1, true);
    try testing.expectEqual(@as(usize, 2), cs.full_builds);
    try testing.expectEqual(@as(usize, 0), cs.part_builds);
    // A reading of one sensor: only its newest hours.
    s.record(0, .{ .t = 22, .h = 44 }, now, "");
    _ = cs.buildRange(&s, now, now, 48, 1, true);
    try testing.expectEqual(@as(usize, 2), cs.full_builds);
    try testing.expectEqual(@as(usize, 1), cs.part_builds);
    try Check.same(cs, fresh, &s, now, 1);
    // The next hour: all cards.
    now += 3600;
    _ = cs.buildRange(&s, now, now, 48, 1, true);
    try testing.expectEqual(@as(usize, 4), cs.full_builds);
    try Check.same(cs, fresh, &s, now, 1);
    // Another range: all cards. A reading on 30d: one part build.
    _ = cs.buildRange(&s, now, now, 48, 2, true);
    try testing.expectEqual(@as(usize, 6), cs.full_builds);
    s.record(1, .{ .t = 17, .h = 52 }, now + 5, "");
    _ = cs.buildRange(&s, now + 5, now + 5, 48, 2, true);
    try testing.expectEqual(@as(usize, 6), cs.full_builds);
    try testing.expectEqual(@as(usize, 2), cs.part_builds);
    try Check.same(cs, fresh, &s, now + 5, 2);
    // A change of the year (an import): all cards.
    y.fill(id_a, @divFloor(t0, 3600) - 100, .t, .{ .mean = 190, .min = 180, .max = 200 });
    _ = cs.buildRange(&s, now + 5, now + 5, 48, 2, true);
    try testing.expectEqual(@as(usize, 8), cs.full_builds);
    // A rename: that card.
    try testing.expect(s.rename(1, "Landing"));
    _ = cs.buildRange(&s, now + 5, now + 5, 48, 2, true);
    try testing.expectEqual(@as(usize, 9), cs.full_builds);
    // A remove: the year changes, and the card of Hall moves to place 0.
    s.remove(0, 0);
    _ = cs.buildRange(&s, now + 5, now + 5, 48, 2, true);
    try testing.expectEqual(@as(usize, 10), cs.full_builds);
    try testing.expect(cs.cache[1] == null);
    try Check.same(cs, fresh, &s, now + 5, 2);
    // 48h has no cache. Back to 7d: a full build.
    _ = cs.buildRange(&s, now + 5, now + 5, 48, 0, true);
    try testing.expect(cs.cache[0] == null);
    _ = cs.buildRange(&s, now + 5, now + 5, 48, 1, true);
    try testing.expectEqual(@as(usize, 11), cs.full_builds);
    try testing.expectEqual(@as(usize, 2), cs.part_builds);
}

test "store: delete all readings, the sensors stay" {
    var s: Store = .{};
    _ = s.add(id_a, "Kitchen", "10.0.0.5");
    s.record(0, .{ .t = 20, .h = 50, .battery = 90 }, 1_800_000_000, "10.0.0.9");
    s.clearHistory();
    try testing.expectEqual(@as(usize, 1), s.n);
    try testing.expectEqual(@as(i64, 0), s.items[0].at_s);
    try testing.expectEqual(@as(?f32, null), s.items[0].last.t);
    var out: [4]?f64 = undefined;
    s.hist[0].series(.t, 1_800_000_000, 0, &out);
    for (out) |o| try testing.expectEqual(@as(?f64, null), o);
}

test "share: the web page reads a copy of the store, in chunks, oldest first" {
    var s: Store = .{};
    _ = s.add(id_a, "Kitchen", "10.0.0.5");
    const t0: i64 = 1_800_000_000;
    // Made-up values, one each 15 minutes.
    for (0..5) |k| s.record(0, .{ .t = 20 + @as(f32, @floatFromInt(k)), .h = 50 }, t0 + @as(i64, @intCast(k)) * bucket_s, "10.0.0.9");
    var sh: Share = .{};
    sh.put(&s);
    const h = sh.history();
    try testing.expectEqual(@as(usize, 1), h.count());
    var x: hist.Sensor = .{};
    try testing.expect(h.sensor(0, &x));
    try testing.expectEqualStrings("a8032ab636ec", x.id());
    try testing.expectEqualStrings("Kitchen", x.name());
    var out: [3]hist.Reading = undefined;
    try testing.expectEqual(@as(usize, 3), h.read("a8032ab636ec", 0, &out));
    try testing.expectEqual(t0, out[0].t);
    try testing.expectEqual(@as(?f32, 20), out[0].temp_c);
    const n = h.read("a8032ab636ec", out[2].t, &out);
    try testing.expectEqual(@as(usize, 2), n);
    try testing.expectEqual(@as(?f32, 24), out[1].temp_c);
    try testing.expectEqual(@as(usize, 0), h.read("a8032ab636ec", out[1].t, &out));
    try testing.expectEqual(@as(usize, 0), h.read("nothere", 0, &out));
    // A change in the store shows only after the next put.
    s.clearHistory();
    try testing.expectEqual(@as(usize, 3), h.read("a8032ab636ec", 0, &out));
    sh.put(&s);
    try testing.expectEqual(@as(usize, 0), h.read("a8032ab636ec", 0, &out));
}

test "removed sensor: remembered for 1 h, taken once at its next reading, forgotten when paired again" {
    const id_x = parseId("0000000000a1").?;
    const id_y = parseId("0000000000b2").?;
    var s: Store = .{};
    _ = s.add(id_x, "Kitchen", "10.0.0.5");
    _ = s.add(id_y, "Bedroom", "10.0.0.5");
    s.record(0, .{ .t = 20 }, 100, "10.0.0.31");
    s.record(1, .{ .t = 20 }, 100, "10.0.0.32");
    s.remove(0, 1000);
    try testing.expectEqual(@as(usize, 1), s.n);
    // Another sensor, and the time limit.
    try testing.expect(s.takeGone(id_y, 2000) == null);
    try testing.expect(s.takeGone(id_x, 1000 + gone_ms) == null);
    s.remove(0, 5000);
    try testing.expectEqual(@as(usize, 0), s.n);
    // The next reading in the hour: taken once, with the address.
    const g = s.takeGone(id_y, 5000 + gone_ms - 1).?;
    try testing.expectEqualStrings("10.0.0.32", g.ip.get());
    try testing.expect(s.takeGone(id_y, 5000 + gone_ms - 1) == null);
    // Removed, then paired again: the store forgets it.
    _ = s.add(id_x, "Kitchen", "10.0.0.5");
    s.remove(0, 9000);
    _ = s.add(id_x, "Kitchen", "10.0.0.5");
    try testing.expect(s.takeGone(id_x, 9001) == null);
    var b: [128]u8 = undefined;
    var w: std.Io.Writer = .fixed(&b);
    try rpcReopen(&w);
    try testing.expectEqualStrings("{\"id\":1,\"method\":\"WiFi.SetConfig\",\"params\":{\"config\":{\"ap\":{\"enable\":true}}}}\n", w.buffered());
}
