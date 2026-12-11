//! One year of hourly sensor readings (REQ-HOUSE-054).
//!
//! The 48 h history in sensors.zig keeps 15-minute buckets. This file
//! keeps one bucket for each sensor and each hour, for 366 days: the mean,
//! the minimum and the maximum of the temperature and of the humidity.
//!
//! - `Year`: the hours of each sensor, in RAM (a ring of 366 x 24 hours).
//! - `fromHistory`: the bucket of one hour, from the four 15-minute values
//!   of the 48 h history.
//! - The file (/cfg/sensor-year.bin): a log of records. The panel adds one
//!   record at the end of each hour (all sensors in one record), and writes
//!   the full file again only to remove old hours or removed sensors.
//!
//! This file has no I/O: main.zig reads and writes the file. So the tests
//! can run on a PC.
//!
//! The file format. Little endian. Values are tenths, and `none` (-32768)
//! is no value.
//!
//!   "NTSY" 0x01                   the header
//!   then records, each:
//!     "YR"                        the start of a record
//!     u16 len                     the length of the body
//!     body:
//!       u32 hour                  Unix seconds / 3600
//!       u8 count                  the sensors in the record
//!       count x (id [12]u8, t_mean i16, t_min i16, t_max i16,
//!                h_mean i16, h_min i16, h_max i16)
//!     u32 crc                     CRC-32 of the body
//!
//! A record for an hour that the file has already replaces the values of
//! each sensor in it. The load skips a record with a bad length or a bad
//! CRC (a power cut during a write), and looks for the next "YR".

const std = @import("std");
const sensors = @import("sensors.zig");
const energy = @import("energy.zig");

pub const id_len = sensors.id_len;
pub const max_sensors = sensors.max_sensors;
pub const keep_days = 366;
pub const n_hours: usize = keep_days * 24;
pub const hour_s: i64 = 3600;
pub const none: i16 = std.math.minInt(i16);

pub const file_magic = "NTSY\x01";
const rec_magic = "YR";
const entry_len = id_len + 6 * 2;
/// A record with `n` sensors, in bytes: 85 with 3 sensors, 301 with 12.
pub fn recordLen(n: usize) usize {
    return rec_magic.len + 2 + 4 + 1 + n * entry_len + 4;
}

/// The panel writes the full file again when it has more than this many
/// hours older than the 366 days (REQ-HOUSE-054).
pub const slack_hours: i64 = 7 * 24;
/// At most one compaction each day.
pub const compact_every_s: i64 = 24 * 3600;
/// The end of each hour closes the hours since the last record, at most
/// this many (the 48 h history has no older buckets).
pub const close_max: i64 = sensors.history_hours;

/// A sum of values, for a Stat.
pub const Acc = struct {
    sum: f64 = 0,
    n: f64 = 0,
    lo: f64 = std.math.floatMax(f64),
    hi: f64 = -std.math.floatMax(f64),

    pub fn add(a: *Acc, v: f64) void {
        a.sum += v;
        a.n += 1;
        a.lo = @min(a.lo, v);
        a.hi = @max(a.hi, v);
    }

    pub fn stat(a: Acc) Stat {
        if (a.n == 0) return .{};
        return .{ .mean = tenths(a.sum / a.n), .min = tenths(a.lo), .max = tenths(a.hi) };
    }
};

/// The mean, minimum and maximum of one value in one hour, in tenths.
pub const Stat = struct {
    mean: i16 = none,
    min: i16 = none,
    max: i16 = none,

    pub fn has(s: Stat) bool {
        return s.mean != none;
    }

    /// The statistics of the values that are not null.
    pub fn of(vals: []const ?f64) Stat {
        var a: Acc = .{};
        for (vals) |p| if (p) |v| a.add(v);
        return a.stat();
    }

    pub fn meanF(s: Stat) ?f64 {
        return fromTenths(s.mean);
    }
};

pub const Hour = struct {
    t: Stat = .{},
    h: Stat = .{},

    pub fn get(x: *const Hour, which: sensors.Which) Stat {
        return if (which == .t) x.t else x.h;
    }

    pub fn ptr(x: *Hour, which: sensors.Which) *Stat {
        return if (which == .t) &x.t else &x.h;
    }

    pub fn has(x: Hour) bool {
        return x.t.has() or x.h.has();
    }
};

fn tenths(v: f64) i16 {
    return @intFromFloat(std.math.clamp(@round(v * 10), -3000, 3000));
}

fn fromTenths(v: i16) ?f64 {
    return if (v == none) null else @as(f64, @floatFromInt(v)) / 10;
}

/// The bucket of hour `hour` (Unix seconds / 3600) from the 48 h history:
/// the statistics of its four 15-minute values. The last value holds as
/// in the graph of 48h (`History.series`). `last_s` is the time of the
/// sensor's last reading.
pub fn fromHistory(hs: *const sensors.History, last_s: i64, hour: i64) Hour {
    // An hour before the 48 h window: no value (a fast path for 30d).
    if ((hour + 1) * hour_s <= (hs.newest - @as(i64, sensors.n_buckets) + 1) * sensors.bucket_s) return .{};
    var t: [4]?f64 = undefined;
    var h: [4]?f64 = undefined;
    const end = (hour + 1) * hour_s - 1;
    hs.series(.t, end, last_s, &t);
    hs.series(.h, end, last_s, &h);
    return .{ .t = Stat.of(&t), .h = Stat.of(&h) };
}

pub const Series = struct {
    id: [id_len]u8,
    hours: [n_hours]Hour,
};

/// The hours of the sensors in RAM, and the state of the file. The main
/// loop changes it. The web server reads it on its own thread
/// (`readRows`), so each change and each read of the web server holds
/// `lock`. A read on the main loop needs no lock.
pub const Year = struct {
    lock: std.atomic.Mutex = .unlocked,
    /// The newest hour in the ring. 0: no hour.
    newest: i64 = 0,
    n: usize = 0,
    ser: [max_sensors]Series = undefined,

    // The file. The main loop only.
    /// The last hour that the panel closed (a record, or no data).
    closed: i64 = 0,
    /// The oldest hour in the file. 0: none.
    file_oldest: i64 = 0,
    /// Write the full file now: a Remove, "Delete all readings", an import.
    must_rewrite: bool = false,
    /// The file has a bad record, a bad header or a sensor that is not
    /// paired: write it again at the next compaction.
    untidy: bool = false,
    /// The last full write (Unix seconds). 0: none since the start.
    last_compact_s: i64 = 0,
    /// One more at each change of the hours. The sensor cards build 7d
    /// and 30d again when it changes (`sensors.Cards`).
    gen: u32 = 0,

    /// The most bytes of one append (closeHours).
    pub const append_max = close_max * recordLen(max_sensors);

    fn acquire(y: *Year) void {
        while (!y.lock.tryLock()) std.Thread.yield() catch {};
    }

    fn slot(hour: i64) usize {
        return @intCast(@mod(hour, @as(i64, n_hours)));
    }

    pub fn find(y: *const Year, id: [id_len]u8) ?usize {
        for (y.ser[0..y.n], 0..) |*s, i| if (std.mem.eql(u8, &s.id, &id)) return i;
        return null;
    }

    /// True when the ring holds `hour`.
    pub fn holds(y: *const Year, hour: i64) bool {
        return y.newest > 0 and hour <= y.newest and hour > y.newest - @as(i64, n_hours);
    }

    /// The bucket of sensor `i` at `hour`. Empty when the ring does not
    /// hold the hour.
    pub fn get(y: *const Year, i: usize, hour: i64) Hour {
        if (i >= y.n or !y.holds(hour)) return .{};
        return y.ser[i].hours[slot(hour)];
    }

    fn series(y: *Year, id: [id_len]u8) ?usize {
        if (y.find(id)) |i| return i;
        if (y.n == max_sensors) return null;
        const i = y.n;
        y.ser[i].id = id;
        @memset(&y.ser[i].hours, .{});
        y.n += 1;
        return i;
    }

    /// Move the ring so that `hour` is the newest. The new hours are empty.
    fn advance(y: *Year, hour: i64) void {
        if (hour <= y.newest) return;
        const steps = @min(hour - y.newest, @as(i64, n_hours));
        var k: i64 = 0;
        while (k < steps) : (k += 1) {
            const sl = slot(hour - k);
            for (y.ser[0..y.n]) |*s| s.hours[sl] = .{};
        }
        y.newest = hour;
    }

    fn setLocked(y: *Year, id: [id_len]u8, hour: i64, v: Hour) void {
        y.gen +%= 1;
        if (y.newest > 0 and hour <= y.newest - @as(i64, n_hours)) return;
        const i = y.series(id) orelse return;
        y.advance(hour);
        y.ser[i].hours[slot(hour)] = v;
    }

    /// Set the bucket of sensor `id` at `hour`. An hour older than the
    /// ring is skipped.
    pub fn put(y: *Year, id: [id_len]u8, hour: i64, v: Hour) void {
        y.acquire();
        defer y.lock.unlock();
        y.setLocked(id, hour, v);
    }

    /// Set one value of the bucket, only when the bucket has no such value
    /// (an import: the hours of the tablet stay).
    pub fn fill(y: *Year, id: [id_len]u8, hour: i64, which: sensors.Which, st: Stat) void {
        if (!st.has()) return;
        y.acquire();
        defer y.lock.unlock();
        y.gen +%= 1;
        if (y.newest > 0 and hour <= y.newest - @as(i64, n_hours)) return;
        const i = y.series(id) orelse return;
        y.advance(hour);
        const p = y.ser[i].hours[slot(hour)].ptr(which);
        if (!p.has()) p.* = st;
    }

    /// Copy the hours into `out`, for a full write on another thread
    /// (durable.zig). The copy holds the lock.
    pub fn snapshot(y: *Year, out: *Year) void {
        y.acquire();
        defer y.lock.unlock();
        out.newest = y.newest;
        out.n = y.n;
        out.lock = .unlocked;
        @memcpy(out.ser[0..y.n], y.ser[0..y.n]);
    }

    /// Remove the hours of sensor `id` (Remove, REQ-HOUSE-054). The file
    /// gets a full write at once.
    pub fn drop(y: *Year, id: [id_len]u8) void {
        y.acquire();
        defer y.lock.unlock();
        const i = y.find(id) orelse return;
        y.gen +%= 1;
        var k = i;
        while (k + 1 < y.n) : (k += 1) y.ser[k] = y.ser[k + 1];
        y.n -= 1;
        y.must_rewrite = true;
    }

    /// Remove all hours ("Delete all readings on this tablet",
    /// REQ-HOUSE-046). The file gets a full write at once.
    pub fn clear(y: *Year) void {
        y.acquire();
        defer y.lock.unlock();
        y.n = 0;
        y.newest = 0;
        y.gen +%= 1;
        y.must_rewrite = true;
    }

    // ---- the CSV (REQ-HOUSE-041) ------------------------------------------

    /// The hourly rows of sensor `id` that are later than `after_t` and
    /// earlier than `before_t`, oldest first, at most `out.len`: one row
    /// for each hour with a value, at the start of the hour, with the
    /// means. Returns the number. The web server's thread calls it.
    pub fn readRows(y: *Year, id: [id_len]u8, after_t: i64, before_t: i64, out: []@import("history.zig").Reading) usize {
        y.acquire();
        defer y.lock.unlock();
        const i = y.find(id) orelse return 0;
        if (y.newest == 0) return 0;
        var hr = y.newest - @as(i64, n_hours) + 1;
        if (after_t >= hr * hour_s) hr = @divFloor(after_t, hour_s) + 1;
        var n: usize = 0;
        while (hr <= y.newest and hr * hour_s < before_t and n < out.len) : (hr += 1) {
            const b = y.ser[i].hours[slot(hr)];
            if (!b.has()) continue;
            out[n] = .{ .t = hr * hour_s, .temp_c = toF32(b.t.meanF()), .hum_pct = toF32(b.h.meanF()) };
            n += 1;
        }
        return n;
    }

    // ---- the file ---------------------------------------------------------

    /// Read the file. Only the sensors in `paired` are kept. A bad record
    /// is skipped: the rest of the file loads (REQ-HOUSE-054).
    pub fn load(y: *Year, data: []const u8, paired: []const sensors.Sensor) void {
        if (!std.mem.startsWith(u8, data, file_magic)) {
            if (data.len > 0) y.untidy = true;
        }
        var pos: usize = if (std.mem.startsWith(u8, data, file_magic)) file_magic.len else 0;
        while (pos + rec_magic.len + 2 <= data.len) {
            const at = pos;
            if (!std.mem.eql(u8, data[at .. at + 2], rec_magic)) {
                y.untidy = true;
                pos = nextMagic(data, at + 1);
                continue;
            }
            const len = std.mem.readInt(u16, data[at + 2 ..][0..2], .little);
            const end = at + 4 + @as(usize, len) + 4;
            if (end > data.len or len < 5) {
                y.untidy = true;
                pos = nextMagic(data, at + 1);
                continue;
            }
            const body = data[at + 4 .. at + 4 + len];
            const crc = std.mem.readInt(u32, data[at + 4 + len ..][0..4], .little);
            const count = body[4];
            if (crc != std.hash.Crc32.hash(body) or len != 5 + @as(usize, count) * entry_len) {
                y.untidy = true;
                pos = nextMagic(data, at + 1);
                continue;
            }
            const hour: i64 = std.mem.readInt(u32, body[0..4], .little);
            for (0..count) |k| {
                const e = body[5 + k * entry_len ..][0..entry_len];
                const id = e[0..id_len].*;
                var known = false;
                for (paired) |*p| known = known or std.mem.eql(u8, &p.id, &id);
                if (!known) {
                    y.untidy = true;
                    continue;
                }
                var v: [6]i16 = undefined;
                for (&v, 0..) |*x, j| x.* = std.mem.readInt(i16, e[id_len + 2 * j ..][0..2], .little);
                y.setLocked(id, hour, .{ .t = .{ .mean = v[0], .min = v[1], .max = v[2] }, .h = .{ .mean = v[3], .min = v[4], .max = v[5] } });
            }
            y.closed = @max(y.closed, hour);
            if (y.file_oldest == 0 or hour < y.file_oldest) y.file_oldest = hour;
            pos = end;
        }
        // A part of a record at the end.
        if (pos < data.len) y.untidy = true;
    }

    fn nextMagic(data: []const u8, from: usize) usize {
        if (from >= data.len) return data.len;
        return if (std.mem.indexOfPos(u8, data, from, rec_magic)) |p| p else data.len;
    }

    /// The most bytes of a full write with `n` sensors.
    pub fn fileMax(n: usize) usize {
        return file_magic.len + n_hours * recordLen(n);
    }

    /// The full file: the header, then one record for each hour with a
    /// value, oldest first. `w` must hold `fileMax(y.n)` bytes.
    pub fn writeFile(y: *const Year, w: *std.Io.Writer) !void {
        try w.writeAll(file_magic);
        if (y.newest == 0) return;
        var hr = y.newest - @as(i64, n_hours) + 1;
        while (hr <= y.newest) : (hr += 1) {
            var hs: [max_sensors]Hour = undefined;
            var ids: [max_sensors][id_len]u8 = undefined;
            var c: usize = 0;
            for (y.ser[0..y.n]) |*s| {
                const b = s.hours[slot(hr)];
                if (!b.has()) continue;
                hs[c] = b;
                ids[c] = s.id;
                c += 1;
            }
            if (c > 0) try writeRecord(w, hr, ids[0..c], hs[0..c]);
        }
    }

    /// The oldest hour with a value in the ring. 0: none.
    fn oldestHeld(y: *const Year) i64 {
        if (y.newest == 0) return 0;
        var hr = y.newest - @as(i64, n_hours) + 1;
        while (hr <= y.newest) : (hr += 1) {
            for (y.ser[0..y.n]) |*s| if (s.hours[slot(hr)].has()) return hr;
        }
        return 0;
    }

    /// Call after a full write of the file at `now_s`.
    pub fn wrote(y: *Year, now_s: i64) void {
        y.must_rewrite = false;
        y.untidy = false;
        y.last_compact_s = now_s;
        y.file_oldest = y.oldestHeld();
    }

    /// True when the file needs a full write now: at once after a Remove,
    /// "Delete all readings" or an import, and at most once each day to
    /// remove the hours older than 366 days (when there are more than
    /// slack_hours of them) or a bad record.
    pub fn rewriteDue(y: *const Year, now_s: i64) bool {
        if (y.must_rewrite) return true;
        if (y.last_compact_s != 0 and now_s - y.last_compact_s < compact_every_s) return false;
        if (y.untidy) return true;
        return y.file_oldest != 0 and y.newest != 0 and y.file_oldest <= y.newest - @as(i64, n_hours) - slack_hours;
    }

    /// Close the hours that ended before `now_s`: for each hour after the
    /// last closed hour (at most close_max), the bucket of each sensor
    /// from its 48 h history goes into the ring, and the records of the
    /// hours with a value go to `w` (one small append, REQ-HOUSE-054).
    /// Returns the number of records.
    pub fn closeHours(y: *Year, store: *const sensors.Store, now_s: i64, w: *std.Io.Writer) !usize {
        const cur = @divFloor(now_s, hour_s);
        if (cur - 1 == y.closed) return 0;
        // A clock that went back: close the last hours again.
        var hr = if (y.closed >= cur) cur - close_max else @max(y.closed + 1, cur - close_max);
        y.closed = cur - 1;
        var recs: usize = 0;
        while (hr < cur) : (hr += 1) {
            var hs: [max_sensors]Hour = undefined;
            var ids: [max_sensors][id_len]u8 = undefined;
            var c: usize = 0;
            for (store.items[0..store.n], 0..) |*x, i| {
                const b = fromHistory(&store.hist[i], x.at_s, hr);
                if (!b.has()) continue;
                y.put(x.id, hr, b);
                hs[c] = b;
                ids[c] = x.id;
                c += 1;
            }
            if (c == 0) continue;
            try writeRecord(w, hr, ids[0..c], hs[0..c]);
            recs += 1;
        }
        return recs;
    }
};

fn toF32(v: ?f64) ?f32 {
    return if (v) |x| @floatCast(x) else null;
}

/// One record: the hour, and the bucket of each sensor.
pub fn writeRecord(w: *std.Io.Writer, hour: i64, ids: []const [id_len]u8, hs: []const Hour) !void {
    var body: [5 + max_sensors * entry_len]u8 = undefined;
    std.mem.writeInt(u32, body[0..4], @intCast(std.math.clamp(hour, 0, std.math.maxInt(u32))), .little);
    body[4] = @intCast(ids.len);
    for (ids, hs, 0..) |id, b, k| {
        const e = body[5 + k * entry_len ..][0..entry_len];
        e[0..id_len].* = id;
        const v = [6]i16{ b.t.mean, b.t.min, b.t.max, b.h.mean, b.h.min, b.h.max };
        for (v, 0..) |x, j| std.mem.writeInt(i16, e[id_len + 2 * j ..][0..2], x, .little);
    }
    const len = 5 + ids.len * entry_len;
    try w.writeAll(rec_magic);
    try w.writeInt(u16, @intCast(len), .little);
    try w.writeAll(body[0..len]);
    try w.writeInt(u32, std.hash.Crc32.hash(body[0..len]), .little);
}

// ---- the graphs of 7d and 30d (REQ-HOUSE-055) ----------------------------------

/// The bucket of sensor `i` of `store` at `hour`: from the 48 h history
/// when it has a value there (the newest hours, also the hour now), else
/// from the year.
pub fn hourOf(store: *const sensors.Store, y: ?*const Year, i: usize, hour: i64) Hour {
    const x = &store.items[i];
    var b = fromHistory(&store.hist[i], x.at_s, hour);
    if (b.t.has() and b.h.has()) return b;
    const yi = if (y) |yy| yy.find(x.id) else null;
    if (yi) |k| {
        const o = y.?.get(k, hour);
        if (!b.t.has()) b.t = o.t;
        if (!b.h.has()) b.h = o.h;
    }
    return b;
}

/// The 7d line: the hourly means of the last 168 hours, up to the hour of
/// `now_s`. A hour with no value is null (a gap).
pub fn week(store: *const sensors.Store, y: ?*const Year, i: usize, now_s: i64, which: sensors.Which, out: *[week_points]?f64) void {
    const cur = @divFloor(now_s, hour_s);
    for (out, 0..) |*o, k| {
        const hr = cur - @as(i64, week_points - 1) + @as(i64, @intCast(k));
        o.* = hourOf(store, y, i, hr).get(which).meanF();
    }
}

pub const week_points = 7 * 24;
pub const month_points = 30;

/// The 30d band: for each UK day of the last 30 (today is the last), the
/// mean of the hourly means, the lowest minimum and the highest maximum.
/// A day with no value is null in all three.
pub fn month(store: *const sensors.Store, y: ?*const Year, i: usize, now_s: i64, which: sensors.Which, mean: *[month_points]?f64, lo: *[month_points]?f64, hi: *[month_points]?f64) void {
    for (0..month_points) |k| {
        const d = monthDay(store, y, i, now_s, which, k);
        mean[k] = d[0];
        lo[k] = d[1];
        hi[k] = d[2];
    }
}

/// The start of day `k` (0 to 29) of 30d: a UK midnight.
pub fn monthDayStart(now_s: i64, k: usize) i64 {
    return energy.ukDayStart(energy.monthStart(now_s) + @as(i64, @intCast(k)) * 86400 + 12 * 3600);
}

/// Day `k` of `month`: the mean, the lowest and the highest value.
pub fn monthDay(store: *const sensors.Store, y: ?*const Year, i: usize, now_s: i64, which: sensors.Which, k: usize) [3]?f64 {
    const day = monthDayStart(now_s, k);
    // The next UK midnight: 23, 24 or 25 hours later.
    const next = energy.ukDayStart(day + 36 * 3600);
    var sum: f64 = 0;
    var n: f64 = 0;
    var l: ?f64 = null;
    var h: ?f64 = null;
    var hr = @divFloor(day, hour_s);
    while (hr * hour_s < next) : (hr += 1) {
        const st = hourOf(store, y, i, hr).get(which);
        const m = st.meanF() orelse continue;
        sum += m;
        n += 1;
        const a = fromTenths(st.min) orelse m;
        const b = fromTenths(st.max) orelse m;
        l = if (l) |v| @min(v, a) else a;
        h = if (h) |v| @max(v, b) else b;
    }
    return .{ if (n > 0) sum / n else null, l, h };
}

// ---- tests ----------------------------------------------------------------------

const testing = std.testing;
const id_a = sensors.parseId("0000000000a1").?;
const id_b = sensors.parseId("0000000000b2").?;
const t0: i64 = 1_800_000_000 - @mod(1_800_000_000, 3600);

fn hourV(t: f32, h: f32) Hour {
    return .{ .t = .{ .mean = tenths(t), .min = tenths(t - 1), .max = tenths(t + 1) }, .h = .{ .mean = tenths(h), .min = tenths(h - 2), .max = tenths(h + 2) } };
}

fn newYear() !*Year {
    const y = try testing.allocator.create(Year);
    y.* = .{};
    return y;
}

fn twoSensors(s: *sensors.Store) void {
    s.* = .{};
    _ = s.add(id_a, "Kitchen", "");
    _ = s.add(id_b, "Bedroom", "");
}

test "year: append and load, each hour and each sensor" {
    var s: sensors.Store = undefined;
    twoSensors(&s);
    const y = try newYear();
    defer testing.allocator.destroy(y);
    var buf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try w.writeAll(file_magic);
    const h0 = @divFloor(t0, hour_s);
    try writeRecord(&w, h0, &.{ id_a, id_b }, &.{ hourV(20, 50), hourV(18, 60) });
    try writeRecord(&w, h0 + 1, &.{id_a}, &.{hourV(21, 51)});
    try testing.expectEqual(file_magic.len + recordLen(2) + recordLen(1), w.buffered().len);
    y.load(w.buffered(), s.list());
    try testing.expect(!y.untidy);
    try testing.expectEqual(h0 + 1, y.closed);
    try testing.expectEqual(h0, y.file_oldest);
    try testing.expectEqual(@as(?f64, 21), y.get(y.find(id_a).?, h0 + 1).t.meanF());
    try testing.expectEqual(@as(?f64, 49), fromTenths(y.get(y.find(id_a).?, h0 + 1).h.min));
    try testing.expectEqual(@as(?f64, 60), y.get(y.find(id_b).?, h0).h.meanF());
    try testing.expect(!y.get(y.find(id_b).?, h0 + 1).has());
    // A full write gives the same file.
    const out = try testing.allocator.alloc(u8, Year.fileMax(y.n));
    defer testing.allocator.free(out);
    var fw: std.Io.Writer = .fixed(out);
    try y.writeFile(&fw);
    try testing.expectEqualSlices(u8, w.buffered(), fw.buffered());
}

test "year: a torn last record is skipped, and the records before it load" {
    var s: sensors.Store = undefined;
    twoSensors(&s);
    var buf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try w.writeAll(file_magic);
    const h0 = @divFloor(t0, hour_s);
    try writeRecord(&w, h0, &.{id_a}, &.{hourV(20, 50)});
    try writeRecord(&w, h0 + 1, &.{id_a}, &.{hourV(21, 50)});
    const full = w.buffered();
    // Each cut inside the last record: the first record loads.
    var cut = full.len - recordLen(1) + 1;
    while (cut < full.len) : (cut += 1) {
        const y = try newYear();
        defer testing.allocator.destroy(y);
        y.load(full[0..cut], s.list());
        try testing.expect(y.untidy);
        try testing.expectEqual(h0, y.closed);
        try testing.expectEqual(@as(?f64, 20), y.get(0, h0).t.meanF());
        try testing.expect(!y.get(0, h0 + 1).has());
    }
    // A bad CRC in the middle: the record after it loads.
    var bad: [4096]u8 = undefined;
    @memcpy(bad[0..full.len], full);
    bad[file_magic.len + 9] ^= 0x40;
    const y = try newYear();
    defer testing.allocator.destroy(y);
    y.load(bad[0..full.len], s.list());
    try testing.expect(y.untidy);
    try testing.expect(!y.get(0, h0).has());
    try testing.expectEqual(@as(?f64, 21), y.get(0, h0 + 1).t.meanF());
    // A bad header, then appends after it: the records load.
    const y2 = try newYear();
    defer testing.allocator.destroy(y2);
    @memcpy(bad[0..full.len], full);
    bad[0] = 'X';
    y2.load(bad[0..full.len], s.list());
    try testing.expect(y2.untidy);
    try testing.expectEqual(@as(?f64, 21), y2.get(0, h0 + 1).t.meanF());
    // Garbage only, and an empty file.
    const y3 = try newYear();
    defer testing.allocator.destroy(y3);
    y3.load("YR\xff\xff garbage YR", s.list());
    y3.load("", s.list());
    try testing.expectEqual(@as(usize, 0), y3.n);
}

test "year: hours older than 366 days are dropped, and compaction writes them out" {
    var s: sensors.Store = undefined;
    twoSensors(&s);
    const y = try newYear();
    defer testing.allocator.destroy(y);
    var buf: [8192]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try w.writeAll(file_magic);
    const h0 = @divFloor(t0, hour_s);
    // An old hour, then an hour 366 days and 8 days later.
    try writeRecord(&w, h0, &.{id_a}, &.{hourV(20, 50)});
    const late = h0 + @as(i64, n_hours) + slack_hours + 24;
    try writeRecord(&w, late, &.{id_a}, &.{hourV(22, 40)});
    y.load(w.buffered(), s.list());
    try testing.expect(!y.holds(h0));
    try testing.expect(!y.get(0, h0).has());
    try testing.expectEqual(h0, y.file_oldest);
    // The file has more than 7 days of old hours: one compaction now, then
    // none for a day.
    const now = late * hour_s + 10;
    try testing.expect(y.rewriteDue(now));
    const out = try testing.allocator.alloc(u8, Year.fileMax(y.n));
    defer testing.allocator.free(out);
    var fw: std.Io.Writer = .fixed(out);
    try y.writeFile(&fw);
    y.wrote(now);
    try testing.expectEqual(file_magic.len + recordLen(1), fw.buffered().len);
    try testing.expectEqual(late, y.file_oldest);
    try testing.expect(!y.rewriteDue(now + 60));
    // A bad record waits for the day to pass.
    y.untidy = true;
    try testing.expect(!y.rewriteDue(now + compact_every_s - 1));
    try testing.expect(y.rewriteDue(now + compact_every_s));
    // Fewer than 7 days of old hours: no compaction.
    const y2 = try newYear();
    defer testing.allocator.destroy(y2);
    var w2: std.Io.Writer = .fixed(&buf);
    try w2.writeAll(file_magic);
    try writeRecord(&w2, h0, &.{id_a}, &.{hourV(20, 50)});
    try writeRecord(&w2, h0 + @as(i64, n_hours) + 24, &.{id_a}, &.{hourV(20, 50)});
    y2.load(w2.buffered(), s.list());
    try testing.expect(!y2.rewriteDue(now));
}

test "year: the end of each hour closes it from the 48 h history, in one append" {
    var s: sensors.Store = undefined;
    twoSensors(&s);
    const y = try newYear();
    defer testing.allocator.destroy(y);
    s.year = y;
    const h0 = @divFloor(t0, hour_s);
    // Made-up readings: kitchen 20 at :00 and 22 at :30. Bedroom: none.
    s.record(0, .{ .t = 20, .h = 50 }, t0, "");
    s.record(0, .{ .t = 22, .h = 50 }, t0 + 1800, "");
    var buf: [16384]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    y.closed = h0 - 1;
    // In the hour: nothing to close.
    try testing.expectEqual(@as(usize, 0), try y.closeHours(&s, t0 + 3000, &w));
    // After the hour: one record, with the kitchen only.
    try testing.expectEqual(@as(usize, 1), try y.closeHours(&s, t0 + 3600 + 5, &w));
    try testing.expectEqual(recordLen(1), w.buffered().len);
    const b = y.get(y.find(id_a).?, h0);
    // The four 15-minute values: 20, 20, 22, 22.
    try testing.expectEqual(@as(?f64, 21), b.t.meanF());
    try testing.expectEqual(@as(i16, 200), b.t.min);
    try testing.expectEqual(@as(i16, 220), b.t.max);
    try testing.expectEqual(@as(usize, 0), try y.closeHours(&s, t0 + 3600 + 60, &w));
    // The panel was off for 5 hours: one append for all of them. The last
    // value holds for 2.5 h after the last reading.
    w = .fixed(&buf);
    try testing.expectEqual(@as(usize, 2), try y.closeHours(&s, t0 + 6 * 3600, &w));
    try testing.expectEqual(2 * recordLen(1), w.buffered().len);
    try testing.expectEqual(h0 + 5, y.closed);
    // The load of the appends gives the same hours.
    const y2 = try newYear();
    defer testing.allocator.destroy(y2);
    var fb: [16384]u8 = undefined;
    var fw: std.Io.Writer = .fixed(&fb);
    try y.writeFile(&fw);
    y2.load(fw.buffered(), s.list());
    try testing.expectEqual(@as(?f64, 22), y2.get(0, h0 + 2).t.meanF());
    try testing.expectEqual(h0 + 2, y2.closed);
}

test "year: an upgrade from a tablet with only the 48 h file keeps its history" {
    // The old tablet: sensors and the 48 h file, no year file.
    var old: sensors.Store = undefined;
    twoSensors(&old);
    const h0 = @divFloor(t0, hour_s);
    for (0..40) |k| old.record(1, .{ .t = 18 + @as(f32, @floatFromInt(k % 4)), .h = 55 }, t0 - 30 * 3600 + @as(i64, @intCast(k)) * 900, "");
    const hb = try testing.allocator.alloc(u8, sensors.Store.hist_size);
    defer testing.allocator.free(hb);
    var hw: std.Io.Writer = .fixed(hb);
    try old.saveHistory(&hw);
    // The new panel starts: the 48 h file loads as before, the year is
    // empty, and the first hour close fills it from the 48 h history.
    var s: sensors.Store = undefined;
    twoSensors(&s);
    s.loadHistory(hw.buffered());
    const y = try newYear();
    defer testing.allocator.destroy(y);
    y.load("", s.list());
    s.year = y;
    try testing.expectEqual(old.items[1].at_s, s.items[1].at_s);
    var buf: [16384]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    const recs = try y.closeHours(&s, t0, &w);
    try testing.expect(recs >= 10);
    try testing.expectEqual(@as(?f64, 55), y.get(y.find(id_b).?, h0 - 30).h.meanF());
    try testing.expect(y.find(id_a) == null);
    // The 48 h file format did not change.
    try testing.expectEqualStrings("NTSH\x01", hb[0..5]);
}

test "year: Remove drops the hours of the sensor, Delete all drops all hours" {
    var s: sensors.Store = undefined;
    twoSensors(&s);
    const y = try newYear();
    defer testing.allocator.destroy(y);
    s.year = y;
    const h0 = @divFloor(t0, hour_s);
    y.put(id_a, h0, hourV(20, 50));
    y.put(id_b, h0, hourV(18, 60));
    s.remove(0, 1000);
    try testing.expect(y.must_rewrite);
    try testing.expect(y.find(id_a) == null);
    try testing.expectEqual(@as(?f64, 18), y.get(y.find(id_b).?, h0).t.meanF());
    var buf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try y.writeFile(&w);
    y.wrote(t0);
    try testing.expect(std.mem.indexOf(u8, w.buffered(), "0000000000a1") == null);
    try testing.expect(std.mem.indexOf(u8, w.buffered(), "0000000000b2") != null);
    s.clearHistory();
    try testing.expect(y.must_rewrite);
    try testing.expectEqual(@as(usize, 0), y.n);
    w = .fixed(&buf);
    try y.writeFile(&w);
    try testing.expectEqualStrings(file_magic, w.buffered());
    // A file with the hours of a removed sensor: they do not load.
    const y2 = try newYear();
    defer testing.allocator.destroy(y2);
    var w2: std.Io.Writer = .fixed(&buf);
    try w2.writeAll(file_magic);
    try writeRecord(&w2, h0, &.{ id_a, id_b }, &.{ hourV(20, 50), hourV(18, 60) });
    y2.load(w2.buffered(), s.list());
    try testing.expect(y2.find(id_a) == null);
    try testing.expect(y2.untidy);
}

test "year: the CSV rows, the hours before the 48 h, oldest first" {
    const y = try newYear();
    defer testing.allocator.destroy(y);
    const h0 = @divFloor(t0, hour_s);
    for (0..10) |k| if (k != 4) y.put(id_a, h0 + @as(i64, @intCast(k)), hourV(20 + @as(f32, @floatFromInt(k)), 50));
    const Reading = @import("history.zig").Reading;
    var out: [3]Reading = undefined;
    try testing.expectEqual(@as(usize, 3), y.readRows(id_a, std.math.minInt(i64), std.math.maxInt(i64), &out));
    try testing.expectEqual(t0, out[0].t);
    try testing.expectEqual(@as(?f32, 22), out[2].temp_c);
    // Hour 4 has no value: no row.
    try testing.expectEqual(@as(usize, 3), y.readRows(id_a, out[2].t, std.math.maxInt(i64), &out));
    try testing.expectEqual(t0 + 5 * 3600, out[1].t);
    // Only the hours before the cut.
    try testing.expectEqual(@as(usize, 2), y.readRows(id_a, std.math.minInt(i64), t0 + 2 * 3600, &out));
    try testing.expectEqual(@as(usize, 0), y.readRows(id_b, std.math.minInt(i64), std.math.maxInt(i64), &out));
}

test "year: 7d is hourly with gaps, 30d is a daily band, and less data shows only what there is" {
    var s: sensors.Store = undefined;
    twoSensors(&s);
    const y = try newYear();
    defer testing.allocator.destroy(y);
    s.year = y;
    const now = t0 + 1800;
    const cur = @divFloor(now, hour_s);
    // 3 days of made-up hours, before the 48 h history, with one gap hour.
    var hr = cur - 72;
    while (hr < cur - 48) : (hr += 1) if (hr != cur - 60) y.put(id_a, hr, hourV(20, 50));
    var wk: [week_points]?f64 = undefined;
    week(&s, y, 0, now, .t, &wk);
    try testing.expectEqual(@as(?f64, null), wk[0]);
    try testing.expectEqual(@as(?f64, 20), wk[week_points - 1 - 72]);
    try testing.expectEqual(@as(?f64, null), wk[week_points - 1 - 60]);
    var mean: [month_points]?f64 = undefined;
    var lo: [month_points]?f64 = undefined;
    var hi: [month_points]?f64 = undefined;
    month(&s, y, 0, now, .t, &mean, &lo, &hi);
    var days: usize = 0;
    for (mean, lo, hi) |m, l, h| if (m) |v| {
        days += 1;
        try testing.expectEqual(@as(f64, 20), v);
        try testing.expectEqual(@as(?f64, 19), l);
        try testing.expectEqual(@as(?f64, 21), h);
    };
    try testing.expect(days >= 1 and days <= 3);
    try testing.expectEqual(@as(?f64, null), mean[0]);
    // The 48 h history wins over the year for the newest hours.
    s.record(0, .{ .t = 25, .h = 40 }, now - 600, "");
    week(&s, y, 0, now, .t, &wk);
    try testing.expectEqual(@as(?f64, 25), wk[week_points - 1]);
}
