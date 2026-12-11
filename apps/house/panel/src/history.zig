//! The sensor history that the tablet's web page gives as CSV
//! (REQ-HOUSE-041).
//!
//! `History` is a small interface: list the sensors, and read the readings
//! of one sensor, oldest first, in chunks. The sensor store of the tablet
//! (the in-RAM history of the paired sensors) gives the real one. `Fake`
//! gives made-up readings for the tests and for `--serve-demo`. `empty`
//! has no sensors.
//!
//! The web server reads on its own thread. An implementation that another
//! thread changes must lock in each call. `read` takes a time cursor (the
//! time of the last reading that the caller has), not an index, so a
//! history that drops its oldest readings between two calls gives no
//! reading twice and skips none of the new ones.

const std = @import("std");

pub const Reading = struct {
    /// Unix seconds, UTC. The CSV gives UK time (`ukTime`).
    t: i64,
    temp_c: ?f32 = null,
    hum_pct: ?f32 = null,
};

pub const max_id = 32;
pub const max_name = 48;

/// A sensor: its id (for the URL and the CSV) and the name that people see.
pub const Sensor = struct {
    id_buf: [max_id]u8 = undefined,
    id_len: u8 = 0,
    name_buf: [max_name]u8 = undefined,
    name_len: u8 = 0,

    pub fn init(id_: []const u8, name_: []const u8) Sensor {
        var s: Sensor = .{};
        s.id_len = @intCast(@min(id_.len, max_id));
        @memcpy(s.id_buf[0..s.id_len], id_[0..s.id_len]);
        s.name_len = @intCast(@min(name_.len, max_name));
        @memcpy(s.name_buf[0..s.name_len], name_[0..s.name_len]);
        return s;
    }

    pub fn id(s: *const Sensor) []const u8 {
        return s.id_buf[0..s.id_len];
    }

    /// The name, or the id when there is no name.
    pub fn name(s: *const Sensor) []const u8 {
        return if (s.name_len > 0) s.name_buf[0..s.name_len] else s.id();
    }
};

pub const History = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        /// The number of sensors now.
        count: *const fn (ptr: *anyopaque) usize,
        /// Copy sensor `i` into `out`. False when there is no sensor `i`
        /// (the list can change between two calls).
        sensor: *const fn (ptr: *anyopaque, i: usize, out: *Sensor) bool,
        /// Copy the readings of sensor `id` that are later than `after_t`,
        /// oldest first, at most `out.len`. Returns the number. 0: no more.
        read: *const fn (ptr: *anyopaque, id: []const u8, after_t: i64, out: []Reading) usize,
    };

    pub fn count(h: History) usize {
        return h.vtable.count(h.ptr);
    }

    pub fn sensor(h: History, i: usize, out: *Sensor) bool {
        return h.vtable.sensor(h.ptr, i, out);
    }

    pub fn read(h: History, id: []const u8, after_t: i64, out: []Reading) usize {
        return h.vtable.read(h.ptr, id, after_t, out);
    }

    /// True when a sensor has this id.
    pub fn has(h: History, id: []const u8) bool {
        var s: Sensor = .{};
        for (0..h.count()) |i| {
            if (h.sensor(i, &s) and std.mem.eql(u8, s.id(), id)) return true;
        }
        return false;
    }
};

/// A history with no sensors.
pub const empty: History = .{ .ptr = @constCast(&empty_state), .vtable = &.{
    .count = struct {
        fn f(_: *anyopaque) usize {
            return 0;
        }
    }.f,
    .sensor = struct {
        fn f(_: *anyopaque, _: usize, _: *Sensor) bool {
            return false;
        }
    }.f,
    .read = struct {
        fn f(_: *anyopaque, _: []const u8, _: i64, _: []Reading) usize {
            return 0;
        }
    }.f,
} };
var empty_state: u8 = 0;

/// Made-up readings: two sensors, one reading each `step_s` from `start`.
/// The bedroom has no humidity in each tenth reading, as a sensor that
/// sends only the temperature.
pub const Fake = struct {
    start: i64 = 1_796_083_200, // 2026-12-01T00:00:00Z
    step_s: i64 = 600,
    n: usize = 288, // 2 days
    sensors: [2]Sensor = .{ Sensor.init("living-room", "Living room"), Sensor.init("bedroom", "Bedroom") },

    pub fn history(f: *Fake) History {
        return .{ .ptr = f, .vtable = &.{ .count = count, .sensor = sensorFn, .read = read } };
    }

    fn count(ptr: *anyopaque) usize {
        const f: *Fake = @ptrCast(@alignCast(ptr));
        return f.sensors.len;
    }

    fn sensorFn(ptr: *anyopaque, i: usize, out: *Sensor) bool {
        const f: *Fake = @ptrCast(@alignCast(ptr));
        if (i >= f.sensors.len) return false;
        out.* = f.sensors[i];
        return true;
    }

    /// Reading k of sensor `which`.
    pub fn reading(f: *const Fake, which: usize, k: usize) Reading {
        const kk: i64 = @intCast(k);
        const base: f32 = if (which == 0) 19.0 else 17.0;
        return .{
            .t = f.start + kk * f.step_s,
            .temp_c = base + @as(f32, @floatFromInt(k % 30)) / 10.0,
            .hum_pct = if (which == 1 and k % 10 == 9) null else @as(f32, @floatFromInt(40 + k % 20)),
        };
    }

    fn read(ptr: *anyopaque, id: []const u8, after_t: i64, out: []Reading) usize {
        const f: *Fake = @ptrCast(@alignCast(ptr));
        const which: usize = for (f.sensors, 0..) |s, i| {
            if (std.mem.eql(u8, s.id(), id)) break i;
        } else return 0;
        // The first reading later than after_t.
        var k: usize = if (after_t < f.start) 0 else @intCast(@divFloor(after_t - f.start, f.step_s) + 1);
        var n: usize = 0;
        while (k < f.n and n < out.len) : (k += 1) {
            out[n] = f.reading(which, k);
            n += 1;
        }
        return n;
    }
};

// ---- CSV ------------------------------------------------------------------------

/// The header of the CSV of one sensor. The CSV of all sensors has a
/// `sensor` column first.
pub const csv_header = "time,temperature_c,humidity_pct\r\n";
pub const csv_header_all = "sensor,time,temperature_c,humidity_pct\r\n";

/// True for an id that can be in a URL and a file name: 1 to 32 of
/// A-Z a-z 0-9 - _.
pub fn validId(id: []const u8) bool {
    if (id.len == 0 or id.len > max_id) return false;
    for (id) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', '-', '_' => {},
        else => return false,
    };
    return true;
}

/// The days from 1970-01-01 to the date y-m-d (proleptic Gregorian).
fn daysOf(y: i64, m: i64, d: i64) i64 {
    const yy = if (m <= 2) y - 1 else y;
    const era = @divFloor(yy, 400);
    const yoe = yy - era * 400;
    const mp = if (m > 2) m - 3 else m + 9;
    const doy = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

/// The days from 1970-01-01 to the last Sunday of month m (March or
/// October: 31 days). 1970-01-01 was a Thursday.
fn lastSunday(y: i64, m: i64) i64 {
    const d = daysOf(y, m, 31);
    return d - @mod(d + 4, 7);
}

/// The UK offset from UTC at the Unix seconds `t`, in seconds: 3600 in
/// BST, else 0 (GMT). BST starts at 01:00 UTC on the last Sunday of March
/// and stops at 01:00 UTC on the last Sunday of October. The tablet has no
/// time zone data, so the panel calculates it (as `nt-update` does).
pub fn ukOffsetS(t: i64) i64 {
    const es: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@max(t, 0)) };
    const y: i64 = es.getEpochDay().calculateYearDay().year;
    const from = lastSunday(y, 3) * 86400 + 3600;
    const to = lastSunday(y, 10) * 86400 + 3600;
    return if (t >= from and t < to) 3600 else 0;
}

/// Unix seconds as UK time (GMT or BST), to the minute: "2026-12-11 10:45".
/// Excel, Numbers and Google Sheets read this as a date and time.
pub fn ukTime(t: i64, buf: *[16]u8) []const u8 {
    const es: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@max(t + ukOffsetS(t), 0)) };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{
        yd.year, md.month.numeric(), md.day_index + 1, ds.getHoursIntoDay(), ds.getMinutesIntoHour(),
    }) catch unreachable;
}

fn writeRow(w: *std.Io.Writer, sensor_id: ?[]const u8, r: Reading) std.Io.Writer.Error!void {
    if (sensor_id) |s| try w.print("{s},", .{s});
    var tb: [16]u8 = undefined;
    try w.writeAll(ukTime(r.t, &tb));
    try w.writeByte(',');
    if (r.temp_c) |v| try w.print("{d:.1}", .{v});
    try w.writeByte(',');
    if (r.hum_pct) |v| try w.print("{d:.1}", .{v});
    try w.writeAll("\r\n");
}

/// Write the readings of one sensor, in chunks, oldest first.
fn writeSensor(h: History, w: *std.Io.Writer, id: []const u8, with_id: bool) std.Io.Writer.Error!void {
    var chunk: [128]Reading = undefined;
    var after: i64 = std.math.minInt(i64);
    while (true) {
        const n = h.read(id, after, &chunk);
        if (n == 0) return;
        for (chunk[0..n]) |r| try writeRow(w, if (with_id) id else null, r);
        after = chunk[n - 1].t;
    }
}

/// The CSV of the sensor `id`, or of all sensors (null).
pub fn writeCsv(h: History, w: *std.Io.Writer, id: ?[]const u8) std.Io.Writer.Error!void {
    if (id) |one| {
        try w.writeAll(csv_header);
        return writeSensor(h, w, one, false);
    }
    try w.writeAll(csv_header_all);
    var s: Sensor = .{};
    for (0..h.count()) |i| {
        if (!h.sensor(i, &s)) break;
        try writeSensor(h, w, s.id(), true);
    }
}

// ---- tests ----------------------------------------------------------------------

test "history: UK times, GMT in winter and BST in summer" {
    var b: [16]u8 = undefined;
    try std.testing.expectEqualStrings("1970-01-01 00:00", ukTime(0, &b));
    try std.testing.expectEqualStrings("2026-12-01 00:00", ukTime(1_796_083_200, &b));
    try std.testing.expectEqualStrings("2026-12-11 10:45", ukTime(1_796_985_900, &b));
    try std.testing.expectEqualStrings("2028-02-29 23:59", ukTime(1_835_481_599, &b));
    // 2026-07-01T12:00:00Z is 13:00 BST.
    try std.testing.expectEqualStrings("2026-07-01 13:00", ukTime(1_782_907_200, &b));
}

test "history: UK time across the BST switches" {
    var b: [16]u8 = undefined;
    // 2026: BST from 2026-03-29T01:00:00Z to 2026-10-25T01:00:00Z.
    const spring: i64 = 1_774_746_000;
    const autumn: i64 = 1_792_890_000;
    try std.testing.expectEqual(0, ukOffsetS(spring - 1));
    try std.testing.expectEqual(3600, ukOffsetS(spring));
    try std.testing.expectEqual(3600, ukOffsetS(autumn - 1));
    try std.testing.expectEqual(0, ukOffsetS(autumn));
    // The clocks go from 01:00 to 02:00 in spring.
    try std.testing.expectEqualStrings("2026-03-29 00:59", ukTime(spring - 60, &b));
    try std.testing.expectEqualStrings("2026-03-29 02:00", ukTime(spring, &b));
    // The clocks go from 02:00 back to 01:00 in autumn.
    try std.testing.expectEqualStrings("2026-10-25 01:59", ukTime(autumn - 60, &b));
    try std.testing.expectEqualStrings("2026-10-25 01:00", ukTime(autumn, &b));
    // 2027: the last Sundays are 28 March and 31 October.
    try std.testing.expectEqual(0, ukOffsetS(1_806_195_600 - 1));
    try std.testing.expectEqual(3600, ukOffsetS(1_806_195_600));
    try std.testing.expectEqual(3600, ukOffsetS(1_824_944_400 - 1));
    try std.testing.expectEqual(0, ukOffsetS(1_824_944_400));
}

test "history: the CSV of one sensor" {
    var f: Fake = .{ .n = 3 };
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeCsv(f.history(), &aw.writer, "living-room");
    try std.testing.expectEqualStrings(
        "time,temperature_c,humidity_pct\r\n" ++
            "2026-12-01 00:00,19.0,40.0\r\n" ++
            "2026-12-01 00:10,19.1,41.0\r\n" ++
            "2026-12-01 00:20,19.2,42.0\r\n",
        aw.written(),
    );
}

test "history: the CSV of all sensors, an empty field for a missing value" {
    var f: Fake = .{ .n = 10 };
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeCsv(f.history(), &aw.writer, null);
    const out = aw.written();
    try std.testing.expect(std.mem.startsWith(u8, out, csv_header_all ++ "living-room,2026-12-01 00:00,19.0,40.0\r\n"));
    try std.testing.expect(std.mem.endsWith(u8, out, "bedroom,2026-12-01 01:30,17.9,\r\n"));
    try std.testing.expectEqual(1 + 2 * 10, std.mem.count(u8, out, "\r\n"));
}

test "history: the CSV reads in chunks, with no reading twice" {
    var f: Fake = .{}; // 288 readings: more than one chunk
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeCsv(f.history(), &aw.writer, "bedroom");
    try std.testing.expectEqual(1 + 288, std.mem.count(u8, aw.written(), "\r\n"));
    try std.testing.expectEqual(1, std.mem.count(u8, aw.written(), "2026-12-01 21:20"));
}

test "history: an unknown sensor and the empty history give only the header" {
    var f: Fake = .{};
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeCsv(f.history(), &aw.writer, "garage");
    try writeCsv(empty, &aw.writer, null);
    try std.testing.expectEqualStrings(csv_header ++ csv_header_all, aw.written());
    try std.testing.expect(f.history().has("bedroom"));
    try std.testing.expect(!f.history().has("garage"));
}

test "history: valid ids" {
    try std.testing.expect(validId("living-room"));
    try std.testing.expect(validId("shellyhtg3_1"));
    try std.testing.expect(!validId(""));
    try std.testing.expect(!validId("../etc"));
    try std.testing.expect(!validId("a b"));
    try std.testing.expect(!validId(&(@as([33]u8, @splat('a')))));
}
