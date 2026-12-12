//! The Energy tile: electricity and gas usage from the Glow API of the
//! Bright app (REQ-HOUSE-049 to REQ-HOUSE-052). GLOW.md has the API
//! contract, and the points of it that are not confirmed.
//!
//! - `Config`: the Bright email and password, and the resource ids, kept
//!   in /cfg/energy.json (mode 0600). The tablet needs the password to log
//!   in again when the token expires (REQ-HOUSE-051).
//! - `Data`: 48 h of half-hours for each resource, in RAM only. After a
//!   restart, the tablet gets them again.
//! - `Worker`: the login and the reads. It runs on its own thread
//!   (main.zig), so it never stops the drawing or the touch
//!   (REQ-HOUSE-052). Its HTTP goes through `Http`, so the tests use a
//!   fake Glow server.
//! - `Link`: the commands of the Energy screen (add, remove) and the state
//!   that the screen shows. `Share`: the readings, for the cards of the
//!   screen and of the web page. `Share` has no email and no password.
//! - `Cards`: the Electricity and Gas cards for view.zig (REQ-HOUSE-049).

const std = @import("std");
const netcall = @import("netcall.zig");
const builtin = @import("builtin");
const model = @import("model.zig");
const hist = @import("history.zig");

/// The Glow API. --glow-base changes it for a test server on this machine
/// only (`baseAllowed`).
pub const default_base = "https://api.glowmarkt.com/api/v0-1/";
/// The application id of the Bright app, from the open-source clients.
pub const application_id = "b0f1b774-a586-4f72-9edd-27ead8aa7a8d";

/// Half-hours over 48 hours.
pub const slot_s: i64 = 30 * 60;
pub const history_hours = 48;
pub const n_slots: usize = history_hours * 3600 / slot_s;
/// A card dims when its newest half-hour is older than this.
pub const stale_s: i64 = 26 * 3600;
/// Never two reads closer than this (REQ-HOUSE-052).
pub const poll_min_s: i64 = 30 * 60;
/// An account with no meter: the tablet checks again this often.
pub const no_meter_every_s: i64 = 3600;
/// Each read starts up to this late, so that the tablets do not all ask
/// at the same second.
pub const jitter_max_s: i64 = 120;
/// The wait after 1, 2, 3 and 4 or more failed reads.
pub const backoff_s = [_]i64{ 3600, 2 * 3600, 4 * 3600, 6 * 3600 };
/// Log in again when the token expires in less than this.
pub const token_margin_s: i64 = 3600;
/// 7d and 30d (REQ-HOUSE-053): read only while the range is on show, and
/// never more often than this.
pub const range_every_s: i64 = 30 * 60;
/// 7d: 56 bars of 3 hours. 30d: 30 bars of one UK day.
pub const week_bars: usize = 56;
pub const week_step_s: i64 = 3 * 3600;
pub const month_bars: usize = 30;

pub const max_email = 96;
pub const max_password = 96;
pub const max_id = 64;
pub const max_token = 2048;

/// A short text in a fixed buffer. `wipe` writes zeros over it.
pub fn Text(comptime n: usize) type {
    return struct {
        buf: [n]u8 = undefined,
        len: usize = 0,
        const Self = @This();

        pub fn set(t: *Self, v: []const u8) void {
            t.len = @min(v.len, n);
            @memcpy(t.buf[0..t.len], v[0..t.len]);
        }

        pub fn get(t: *const Self) []const u8 {
            return t.buf[0..t.len];
        }

        pub fn wipe(t: *Self) void {
            std.crypto.secureZero(u8, &t.buf);
            t.len = 0;
        }
    };
}

pub const Fuel = enum { electricity, gas };
pub const Kind = enum { usage, cost };
const fuels = [_]Fuel{ .electricity, .gas };
const kinds = [_]Kind{ .usage, .cost };

/// The Glow classifier of each resource.
pub fn classify(c: []const u8) ?struct { Fuel, Kind } {
    const eql = std.mem.eql;
    if (eql(u8, c, "electricity.consumption")) return .{ .electricity, .usage };
    if (eql(u8, c, "electricity.consumption.cost")) return .{ .electricity, .cost };
    if (eql(u8, c, "gas.consumption")) return .{ .gas, .usage };
    if (eql(u8, c, "gas.consumption.cost")) return .{ .gas, .cost };
    return null;
}

/// An id from the server goes into a URL path: letters, digits and
/// hyphens only.
pub fn validId(id: []const u8) bool {
    if (id.len == 0 or id.len > max_id) return false;
    for (id) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', '-' => {},
        else => return false,
    };
    return true;
}

/// The base URL of --glow-base: the Glow API, or a test server on this
/// machine. The password goes to no other address (REQ-HOUSE-051).
pub fn baseAllowed(base: []const u8) bool {
    if (std.mem.startsWith(u8, base, "https://api.glowmarkt.com/")) return true;
    for ([_][]const u8{ "http://127.0.0.1:", "http://localhost:" }) |p| {
        if (std.mem.startsWith(u8, base, p) and base.len > p.len and std.ascii.isDigit(base[p.len])) return true;
    }
    return false;
}

// ---- the file ------------------------------------------------------------------

pub const Resources = struct {
    ids: [2][2]Text(max_id) = @splat(@splat(.{})),

    pub fn id(r: *const Resources, f: Fuel, k: Kind) []const u8 {
        return r.ids[@backingInt(f)][@backingInt(k)].get();
    }

    pub fn has(r: *const Resources, f: Fuel, k: Kind) bool {
        return r.id(f, k).len > 0;
    }

    /// The account has a meter: a usage resource.
    pub fn any(r: *const Resources) bool {
        return r.has(.electricity, .usage) or r.has(.gas, .usage);
    }
};

/// /cfg/energy.json.
pub const Config = struct {
    email: Text(max_email) = .{},
    password: Text(max_password) = .{},
    res: Resources = .{},

    const File = struct {
        email: []const u8 = "",
        password: []const u8 = "",
        electricity_usage: []const u8 = "",
        electricity_cost: []const u8 = "",
        gas_usage: []const u8 = "",
        gas_cost: []const u8 = "",
    };

    /// Null when the file is not good (no email or no password).
    pub fn parse(json: []const u8) ?Config {
        var mem: [8192]u8 = undefined;
        var fba: std.heap.FixedBufferAllocator = .init(&mem);
        defer std.crypto.secureZero(u8, &mem);
        const f = std.json.parseFromSliceLeaky(File, fba.allocator(), json, .{ .ignore_unknown_fields = true }) catch return null;
        if (f.email.len == 0 or f.password.len == 0 or f.email.len > max_email or f.password.len > max_password) return null;
        var c: Config = .{};
        c.email.set(f.email);
        c.password.set(f.password);
        const ids = [_][]const u8{ f.electricity_usage, f.electricity_cost, f.gas_usage, f.gas_cost };
        for (ids, 0..) |v, i| if (validId(v)) c.res.ids[i / 2][i % 2].set(v);
        return c;
    }

    pub fn write(c: *const Config, w: *std.Io.Writer) !void {
        try std.json.Stringify.value(File{
            .email = c.email.get(),
            .password = c.password.get(),
            .electricity_usage = c.res.id(.electricity, .usage),
            .electricity_cost = c.res.id(.electricity, .cost),
            .gas_usage = c.res.id(.gas, .usage),
            .gas_cost = c.res.id(.gas, .cost),
        }, .{}, w);
        try w.writeByte('\n');
    }

    pub fn wipe(c: *Config) void {
        c.email.wipe();
        c.password.wipe();
        c.res = .{};
    }
};

// ---- the answers of the API --------------------------------------------------------

pub const Auth = union(enum) {
    /// `exp`: when the token expires (Unix seconds), when the answer says.
    ok: struct { token: []const u8, exp: ?i64 },
    refused,
};

fn object(v: std.json.Value) ?std.json.ObjectMap {
    return if (v == .object) v.object else null;
}

fn str(o: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = o.get(key) orelse return null;
    return if (v == .string) v.string else null;
}

fn num(v: std.json.Value) ?f64 {
    return switch (v) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        .number_string => |s| std.fmt.parseFloat(f64, s) catch null,
        else => null,
    };
}

/// The answer of `POST auth`. `valid: false` is a refused login. The
/// expiry is not confirmed: `exp` in seconds, or in milliseconds.
pub fn parseAuth(a: std.mem.Allocator, body: []const u8) !Auth {
    const v = try std.json.parseFromSliceLeaky(std.json.Value, a, body, .{});
    const o = object(v) orelse return error.BadAnswer;
    const valid = o.get("valid") orelse return error.BadAnswer;
    if (valid != .bool) return error.BadAnswer;
    if (!valid.bool) return .refused;
    const token = str(o, "token") orelse return error.BadAnswer;
    if (token.len == 0 or token.len > max_token) return error.BadAnswer;
    var exp: ?i64 = null;
    if (o.get("exp")) |e| if (num(e)) |x| {
        const s: i64 = @intFromFloat(@floor(x));
        exp = if (s > 100_000_000_000) @divTrunc(s, 1000) else s;
    };
    return .{ .ok = .{ .token = token, .exp = exp } };
}

/// The ids of `GET virtualentity`.
pub fn parseEntities(a: std.mem.Allocator, body: []const u8, out: [][]const u8) !usize {
    const v = try std.json.parseFromSliceLeaky(std.json.Value, a, body, .{});
    if (v != .array) return error.BadAnswer;
    var n: usize = 0;
    for (v.array.items) |it| {
        const o = object(it) orelse continue;
        const id = str(o, "veId") orelse continue;
        if (!validId(id) or n == out.len) continue;
        out[n] = id;
        n += 1;
    }
    return n;
}

/// The resources of `GET virtualentity/{veId}/resources`. The first
/// resource of each classifier wins. Ids that `res` has stay.
pub fn parseResources(a: std.mem.Allocator, body: []const u8, res: *Resources) !void {
    const v = try std.json.parseFromSliceLeaky(std.json.Value, a, body, .{});
    const o = object(v) orelse return error.BadAnswer;
    const list = o.get("resources") orelse return error.BadAnswer;
    if (list != .array) return error.BadAnswer;
    for (list.array.items) |it| {
        const r = object(it) orelse continue;
        const id = str(r, "resourceId") orelse continue;
        const fk = classify(str(r, "classifier") orelse continue) orelse continue;
        if (!validId(id)) continue;
        const t = &res.ids[@backingInt(fk[0])][@backingInt(fk[1])];
        if (t.len == 0) t.set(id);
    }
}

pub const Point = struct { t: i64, v: ?f64 };

/// The points of `GET resource/{id}/readings`, in kWh or in pounds. The
/// units are "kWh" or "pence". "Wh" and pounds also work. Other units are
/// pence for a cost and kWh for a usage (the contract).
pub fn parseReadings(a: std.mem.Allocator, body: []const u8, kind: Kind) ![]Point {
    const v = try std.json.parseFromSliceLeaky(std.json.Value, a, body, .{});
    const o = object(v) orelse return error.BadAnswer;
    const units = str(o, "units") orelse "";
    const scale: f64 = if (std.ascii.eqlIgnoreCase(units, "Wh"))
        0.001
    else if (std.ascii.eqlIgnoreCase(units, "GBP") or std.ascii.eqlIgnoreCase(units, "pounds"))
        1
    else if (kind == .cost)
        0.01
    else
        1;
    const data = o.get("data") orelse return error.BadAnswer;
    if (data != .array) return error.BadAnswer;
    const out = try a.alloc(Point, data.array.items.len);
    var n: usize = 0;
    for (data.array.items) |it| {
        if (it != .array or it.array.items.len < 2) continue;
        const t = num(it.array.items[0]) orelse continue;
        const x = num(it.array.items[1]);
        // A value below 0 is not a usage: missing.
        const val: ?f64 = if (x) |y| (if (y >= 0 and std.math.isFinite(y)) y * scale else null) else null;
        out[n] = .{ .t = @intFromFloat(@floor(t)), .v = val };
        n += 1;
    }
    return out[0..n];
}

/// "2026-12-11T10:30:00", UTC (the API takes `offset=0`).
pub fn isoUtc(buf: *[19]u8, t: i64) []const u8 {
    const es: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@max(t, 0)) };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}", .{
        yd.year, md.month.numeric(), md.day_index + 1, ds.getHoursIntoDay(), ds.getMinutesIntoHour(), ds.getSecondsIntoMinute(),
    }) catch unreachable;
}

// ---- UK time -----------------------------------------------------------------

/// The start of today in the UK (Europe/London), as Unix seconds. On the
/// days that the clocks change, today has 23 or 25 hours. The panel's own
/// UK time (`history.ukOffsetS`) gives the offset.
pub fn ukDayStart(now_s: i64) i64 {
    const local = now_s + hist.ukOffsetS(now_s);
    const midnight = local - @mod(local, 86400);
    // Midnight in BST is 23:00 UTC of the day before.
    if (hist.ukOffsetS(midnight - 3600) == 3600) return midnight - 3600;
    return midnight;
}

/// "Updated 14:30", "Updated yesterday 14:30" or "Updated 9 Dec 14:30":
/// the end of the newest half-hour, in UK time.
pub fn updatedText(buf: []u8, end_s: i64, now_s: i64) []const u8 {
    var tb: [16]u8 = undefined;
    const t = hist.ukTime(end_s, &tb);
    const hm = t[11..16];
    const days = @divFloor(ukDayStart(now_s) - ukDayStart(end_s) + 3 * 3600, 86400);
    if (end_s >= ukDayStart(now_s)) return std.fmt.bufPrint(buf, "Updated {s}", .{hm}) catch "";
    if (days <= 1) return std.fmt.bufPrint(buf, "Updated yesterday {s}", .{hm}) catch "";
    const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
    const mo = std.fmt.parseInt(usize, t[5..7], 10) catch 1;
    const day = std.fmt.parseInt(u8, t[8..10], 10) catch 1;
    return std.fmt.bufPrint(buf, "Updated {d} {s} {s}", .{ day, months[mo - 1], hm }) catch "";
}

/// "17:00": the end of the newest half-hour in UK time, for a narrow card.
pub fn updatedShort(buf: *[8]u8, end_s: i64) []const u8 {
    var tb: [16]u8 = undefined;
    const t = hist.ukTime(end_s, &tb);
    @memcpy(buf[0..5], t[11..16]);
    return buf[0..5];
}

// ---- the readings in RAM -------------------------------------------------------

/// 48 h of half-hours of one resource. A slot number is Unix seconds /
/// slot_s.
pub const Series = struct {
    /// The newest slot of the window.
    newest: i64 = 0,
    v: [n_slots]?f32 = @splat(null),
    /// The newest slot with a value. 0: none.
    last: i64 = 0,

    fn slot(b: i64) usize {
        return @intCast(@mod(b, @as(i64, n_slots)));
    }

    fn advance(s: *Series, b: i64) void {
        if (b <= s.newest) return;
        const steps = @min(b - s.newest, @as(i64, n_slots));
        var k: i64 = 0;
        while (k < steps) : (k += 1) s.v[slot(b - k)] = null;
        s.newest = b;
    }

    /// A point that starts at `t`. A missing value (null) does not erase a
    /// value from an earlier read.
    pub fn put(s: *Series, t: i64, v: ?f64) void {
        const b = @divFloor(t, slot_s);
        if (b <= s.newest - @as(i64, n_slots)) return;
        s.advance(b);
        const x = v orelse return;
        s.v[slot(b)] = @floatCast(x);
        if (b > s.last) s.last = b;
    }

    pub fn get(s: *const Series, b: i64) ?f32 {
        if (b > s.newest or b <= s.newest - @as(i64, n_slots)) return null;
        return s.v[slot(b)];
    }

    /// The sum of the half-hours that start in [from_s, to_s). Null when
    /// none of them has a value.
    pub fn sum(s: *const Series, from_s: i64, to_s: i64) ?f64 {
        var total: f64 = 0;
        var any = false;
        var b = @divFloor(from_s + slot_s - 1, slot_s);
        while (b * slot_s < to_s) : (b += 1) if (s.get(b)) |x| {
            total += x;
            any = true;
        };
        return if (any) total else null;
    }

    /// The last `out.len` slots up to the slot of `now_s`, oldest first.
    pub fn window(s: *const Series, now_s: i64, out: []?f64) void {
        const nb = @divFloor(now_s, slot_s);
        for (out, 0..) |*o, k| {
            const x = s.get(nb - @as(i64, @intCast(out.len - 1 - k)));
            o.* = if (x) |y| @floatCast(y) else null;
        }
    }

    /// The end of the newest half-hour with a value (Unix seconds).
    pub fn newestEnd(s: *const Series) ?i64 {
        return if (s.last > 0) (s.last + 1) * slot_s else null;
    }
};

/// The bars of the 7d or the 30d range (REQ-HOUSE-053): the sums of the
/// points of each bar. A bar with no point with a value is null.
pub const Long = struct {
    v: [week_bars]?f32 = @splat(null),
    n: usize = 0,
    step_s: i64 = 0,
    /// The start of the first bar.
    start_s: i64 = 0,
    /// When the tablet read it. 0: never.
    at_s: i64 = 0,

    pub fn init(n: usize, step_s: i64, start_s: i64) Long {
        return .{ .n = n, .step_s = step_s, .start_s = start_s };
    }

    /// Add a point at `t` to its bar. `nearest`: the bar whose start is
    /// nearest to `t` (a day of Glow can start at UTC or UK midnight).
    pub fn add(l: *Long, t: i64, v: ?f64, nearest: bool) void {
        const x = v orelse return;
        const d = t - l.start_s + (if (nearest) @divTrunc(l.step_s, 2) else 0);
        const i = @divFloor(d, l.step_s);
        if (i < 0 or i >= l.n) return;
        const k: usize = @intCast(i);
        l.v[k] = @floatCast(@as(f64, l.v[k] orelse 0) + x);
    }

    /// The sum of all the bars. Null when none has a value.
    pub fn total(l: *const Long) ?f64 {
        var t: f64 = 0;
        var any = false;
        for (l.v[0..l.n]) |p| if (p) |x| {
            t += x;
            any = true;
        };
        return if (any) t else null;
    }

    pub fn end(l: *const Long) i64 {
        return l.start_s + @as(i64, @intCast(l.n)) * l.step_s;
    }
};

/// The start of the 7d window: 56 bars of 3 hours in UK time, the last
/// one holds now.
pub fn weekStart(now_s: i64) i64 {
    const off = hist.ukOffsetS(now_s);
    const end = (@divFloor(now_s + off, week_step_s) + 1) * week_step_s - off;
    return end - @as(i64, week_bars) * week_step_s;
}

/// The start of the 30d window: UK midnight 29 days before today.
pub fn monthStart(now_s: i64) i64 {
    return ukDayStart(ukDayStart(now_s) - 29 * 86400 + 12 * 3600);
}

/// The `offset` of a P1D read, in minutes: UK days. BST is -60.
pub fn dayOffsetMin(now_s: i64) i64 {
    return -@divTrunc(hist.ukOffsetS(now_s), 60);
}

/// The readings of an account. `has` says which resources it has: a card
/// shows for each fuel with a usage resource, also before the first read.
pub const Data = struct {
    has: [2][2]bool = @splat(@splat(false)),
    s: [2][2]Series = @splat(@splat(.{})),
    /// 7d and 30d, read while the range is on show (REQ-HOUSE-053).
    week: [2][2]Long = @splat(@splat(.{})),
    month: [2][2]Long = @splat(@splat(.{})),

    pub fn long(d: *Data, range: u8, f: Fuel, k: Kind) *Long {
        return if (range == 1) &d.week[@backingInt(f)][@backingInt(k)] else &d.month[@backingInt(f)][@backingInt(k)];
    }

    pub fn longConst(d: *const Data, range: u8, f: Fuel, k: Kind) *const Long {
        return if (range == 1) &d.week[@backingInt(f)][@backingInt(k)] else &d.month[@backingInt(f)][@backingInt(k)];
    }

    pub fn series(d: *Data, f: Fuel, k: Kind) *Series {
        return &d.s[@backingInt(f)][@backingInt(k)];
    }

    pub fn get(d: *const Data, f: Fuel, k: Kind) *const Series {
        return &d.s[@backingInt(f)][@backingInt(k)];
    }

    pub fn hasRes(d: *const Data, f: Fuel, k: Kind) bool {
        return d.has[@backingInt(f)][@backingInt(k)];
    }

    pub fn setResources(d: *Data, r: *const Resources) void {
        for (fuels) |f| for (kinds) |k| {
            d.has[@backingInt(f)][@backingInt(k)] = r.has(f, k);
        };
    }

    /// The start of the next read: the newest half-hour held (it can
    /// change), or 48 h ago.
    pub fn fetchFrom(d: *const Data, f: Fuel, k: Kind, now_s: i64) i64 {
        const oldest = @divFloor(now_s - history_hours * 3600, slot_s) * slot_s + slot_s;
        const s = d.get(f, k);
        if (s.last == 0) return oldest;
        return @max(oldest, s.last * slot_s);
    }
};

/// The readings for the cards of the screen and of the web page. The
/// worker puts a copy after each read. It has no email and no password.
pub const Share = struct {
    lock: std.atomic.Mutex = .unlocked,
    data: Data = .{},
    rev: u32 = 0,

    fn acquire(sh: *Share) void {
        while (!sh.lock.tryLock()) std.Thread.yield() catch {};
    }

    pub fn put(sh: *Share, d: *const Data) void {
        sh.acquire();
        defer sh.lock.unlock();
        sh.data = d.*;
        sh.rev +%= 1;
    }

    /// Copy the readings into `out`. Returns the revision.
    pub fn copy(sh: *Share, out: *Data) u32 {
        sh.acquire();
        defer sh.lock.unlock();
        out.* = sh.data;
        return sh.rev;
    }
};

// ---- the cards ---------------------------------------------------------------

/// The Electricity and Gas cards for view.zig (REQ-HOUSE-049). Big:
/// today's cost in pounds (Sean's choice), and a tap shows today's usage
/// in kWh. The other metric is the small line under the graph. With no
/// cost resource, the usage is big and there is no cost line. The graph:
/// the half-hours of the last 48 h of the metric on show. The cards keep their own y axis
/// (`own_axis`): kWh is not a sensor metric. The buffers hold the cards,
/// so they must live as long as the dashboard.
pub const Cards = struct {
    rooms: [2]model.Room = undefined,
    metrics: [2][2]model.Metric = undefined,
    series: [2][2][n_slots]?f64 = undefined,
    notes: [2][2][48]u8 = undefined,
    shorts: [2][2][8]u8 = undefined,
    /// The UK midnights in the window of the graph.
    marks: [8]i64 = undefined,

    /// The cards for the web page: 48 h, with no range switch.
    pub fn build(cs: *Cards, d: *const Data, now_s: i64, dash_now: i64, hours: i32) []const model.Room {
        return cs.buildRange(d, now_s, dash_now, hours, 0, false);
    }

    /// The cards of range `range` (0: 48h, 1: 7d, 2: 30d). `switch_on`:
    /// the cards have the range switch (the tablet, REQ-HOUSE-053).
    pub fn buildRange(cs: *Cards, d: *const Data, now_s: i64, dash_now: i64, hours: i32, range: u8, switch_on: bool) []const model.Room {
        const nb: usize = @intCast(std.math.clamp(@divTrunc(@as(i64, hours) * 3600, slot_s), 2, n_slots));
        const today = ukDayStart(now_s);
        for (&cs.marks, 0..) |*m, i| m.* = if (i == 0) today else ukDayStart(cs.marks[i - 1] - 1);
        // The end of the slot of now: the end of the last bar.
        const end_s = (@divFloor(now_s, slot_s) + 1) * slot_s;
        var n: usize = 0;
        for (fuels) |f| {
            if (!d.hasRes(f, .usage)) continue;
            var nm: usize = 0;
            // The cost first: it is the big number.
            for ([_]Kind{ .cost, .usage }) |k| {
                if (!d.hasRes(f, k)) continue;
                const s = d.get(f, k);
                const bars = cs.series[n][nm][0..nb];
                s.window(now_s, bars);
                // The cost bars are in pence: whole numbers on the axis.
                if (k == .cost) for (bars) |*p| {
                    if (p.*) |v| p.* = v * 100;
                };
                const end = s.newestEnd();
                const note = if (end) |e| updatedText(&cs.notes[n][nm], e, now_s) else "";
                const short = if (end) |e| updatedShort(&cs.shorts[n][nm], e) else "";
                const age: ?i64 = if (end) |e| @max(dash_now - e, 0) else null;
                // Today: the half-hours since midnight, when one of them has
                // a value.
                const total = s.sum(today, now_s);
                cs.metrics[n][nm] = if (k == .usage)
                    .{ .metric = "energy", .label = "Today so far", .tray_label = "Usage", .unit = "kWh", .decimals = 1, .now = total, .age_s = age, .series = bars, .note = note, .note_short = short, .min_span = 0.5, .bars = true, .graph_unit = "kWh per half hour", .end_s = end_s, .marks = &cs.marks }
                else
                    .{ .metric = "cost", .label = "Today so far", .tray_label = "Cost", .unit = "", .prefix = "£", .decimals = 2, .now = total, .age_s = age, .series = bars, .note = note, .note_short = short, .min_span = 10, .bars = true, .aside = "(plus provider charges)", .graph_unit = "Pence per half hour", .end_s = end_s, .marks = cs.marks[0..3] };
                if (range == 1 or range == 2) longMetricImpl(cs, &cs.metrics[n][nm], &cs.series[n][nm], d.longConst(range, f, k), range, k);
                nm += 1;
            }
            cs.rooms[n] = .{
                .id = if (f == .electricity) "energy-electricity" else "energy-gas",
                .name = if (f == .electricity) "Electricity" else "Gas",
                .metrics = cs.metrics[n][0..nm],
                .stale_s = stale_s,
                .own_axis = true,
                .ranges = switch_on,
            };
            n += 1;
        }
        return cs.rooms[0..n];
    }
};

fn longMetricImpl(cs: *Cards, m: *model.Metric, buf: *[n_slots]?f64, l: *const Long, range: u8, k: Kind) void {
    const bars = buf[0..l.n];
    // 7d cost: pence per 3 hours. 30d cost: pounds per day.
    const scale: f64 = if (k == .cost and range == 1) 100 else 1;
    for (bars, 0..) |*p, i| p.* = if (l.at_s == 0) null else if (l.v[i]) |x| @as(f64, x) * scale else null;
    m.series = bars;
    m.now = if (l.at_s == 0) null else l.total();
    m.label = if (range == 1) "Last 7 days" else "Last 30 days";
    m.slot_s = l.step_s;
    m.end_s = l.end();
    m.x_labels = if (range == 1) &model.week_x_labels else &model.month_x_labels;
    m.marks = if (range == 1) cs.marks[0..] else &.{};
    m.marks_faint = true;
    if (k == .cost) {
        m.graph_unit = if (range == 1) "Pence per 3 hours" else "£ per day";
        m.min_span = if (range == 1) 20 else 5;
    } else {
        m.graph_unit = if (range == 1) "kWh per 3 hours" else "kWh per day";
        m.min_span = if (range == 1) 1 else 10;
    }
}

// ---- the link to the Energy screen ---------------------------------------------

/// What the Energy screen shows.
/// - none: no account.
/// - checking: the tablet logs in with a new email and password.
/// - wrong: Bright refused the new email and password. Nothing is kept.
/// - no_answer: the tablet could not reach Bright. Nothing is kept.
/// - no_meter: the account is kept, and has no meter yet.
/// - ok: the account is kept, and has a meter.
pub const Status = enum { none, checking, wrong, no_answer, no_meter, ok };

pub const View = struct {
    status: Status = .none,
    email: Text(max_email) = .{},
    /// A kept account that Bright refused at a later login.
    refused: bool = false,
};

const Creds = struct { email: Text(max_email) = .{}, password: Text(max_password) = .{} };
const Cmd = union(enum) { add: Creds, remove };

/// The commands of the Energy screen and the state that it shows, between
/// the main loop and the worker. Each command adds 1 to `gen`. The worker
/// shows a result only when `gen` did not change while it worked, so a
/// Remove wins over a read that ends later.
pub const Link = struct {
    lock: std.atomic.Mutex = .unlocked,
    gen: u32 = 0,
    cmd: ?Cmd = null,
    shown: View = .{},
    /// The range on show (0: 48h, 1: 7d, 2: 30d). The worker reads 7d or
    /// 30d only while it is on show (REQ-HOUSE-053).
    range: u8 = 0,

    pub fn setRange(l: *Link, r: u8) void {
        l.acquire();
        defer l.lock.unlock();
        l.range = r;
    }

    fn wantRange(l: *Link) u8 {
        l.acquire();
        defer l.lock.unlock();
        return l.range;
    }

    fn acquire(l: *Link) void {
        while (!l.lock.tryLock()) std.Thread.yield() catch {};
    }

    /// "Add": log in with this email and password.
    pub fn submit(l: *Link, email: []const u8, password: []const u8) void {
        l.acquire();
        defer l.lock.unlock();
        var c: Creds = .{};
        c.email.set(email);
        c.password.set(password);
        if (l.cmd) |*old| if (old.* == .add) old.add.password.wipe();
        l.cmd = .{ .add = c };
        l.gen +%= 1;
        l.shown = .{ .status = .checking };
        l.shown.email.set(email);
    }

    /// "Remove": forget the account and its readings.
    pub fn remove(l: *Link) void {
        l.acquire();
        defer l.lock.unlock();
        if (l.cmd) |*old| if (old.* == .add) old.add.password.wipe();
        l.cmd = .remove;
        l.gen +%= 1;
        l.shown = .{};
    }

    pub fn view(l: *Link) View {
        l.acquire();
        defer l.lock.unlock();
        return l.shown;
    }

    fn take(l: *Link) struct { cmd: ?Cmd, gen: u32 } {
        l.acquire();
        defer l.lock.unlock();
        const c = l.cmd;
        l.cmd = null;
        return .{ .cmd = c, .gen = l.gen };
    }

    /// Show `v`, when no command came after generation `gen`.
    fn publish(l: *Link, gen: u32, v: View) bool {
        l.acquire();
        defer l.lock.unlock();
        if (l.gen != gen or l.cmd != null) return false;
        l.shown = v;
        return true;
    }
};

// ---- HTTP ----------------------------------------------------------------------

pub const Method = enum { GET, POST };
pub const Response = struct { status: u16, body: []const u8 };

/// One HTTP request to the API. main.zig gives `ClientHttp`. The tests
/// give a fake Glow server.
pub const Http = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        /// The body goes into `out`. `token`: the session token, or null
        /// (the login).
        request: *const fn (ptr: *anyopaque, method: Method, url: []const u8, token: ?[]const u8, body: ?[]const u8, out: []u8) anyerror!Response,
    };

    fn request(h: Http, method: Method, url: []const u8, token: ?[]const u8, body: ?[]const u8, out: []u8) anyerror!Response {
        return h.vtable.request(h.ptr, method, url, token, body, out);
    }
};

/// `Http` with std.http.Client: TLS, with the certificate check. A
/// redirect is an error, so the token goes to no other host. Each request
/// has a time limit (netcall.zig, REQ-HOUSE-056).
pub const ClientHttp = struct {
    client: *std.http.Client,
    limit: std.Io.Duration = .fromSeconds(netcall.limit_s),

    pub fn http(c: *ClientHttp) Http {
        return .{ .ptr = c, .vtable = &.{ .request = request } };
    }

    fn request(ptr: *anyopaque, method: Method, url: []const u8, token: ?[]const u8, body: ?[]const u8, out: []u8) anyerror!Response {
        const c: *ClientHttp = @ptrCast(@alignCast(ptr));
        // The TLS check uses the time of the first load of the CA bundle.
        // Set it again, as main.zig does (REQ-HOUSE-027).
        if (c.client.now != null) c.client.now = std.Io.Clock.real.now(c.client.io);
        var w: std.Io.Writer = .fixed(out);
        const hdrs = [_]std.http.Header{
            .{ .name = "applicationId", .value = application_id },
            .{ .name = "token", .value = token orelse "" },
        };
        const res = try netcall.fetchWithin(c.client, .{
            .location = .{ .url = url },
            .method = if (method == .POST) .POST else .GET,
            .payload = body,
            .response_writer = &w,
            .redirect_behavior = .not_allowed,
            .headers = .{ .content_type = if (body != null) .{ .override = "application/json" } else .default },
            .extra_headers = hdrs[0..if (token != null) 2 else 1],
        }, c.limit);
        return .{ .status = @backingInt(res.status), .body = w.buffered() };
    }
};

// ---- the schedule --------------------------------------------------------------

/// The next :05 or :35 after `now_s` (REQ-HOUSE-052).
pub fn nextSlot(now_s: i64) i64 {
    const hour = now_s - @mod(now_s, 3600);
    const m = @mod(now_s, 3600);
    if (m < 5 * 60) return hour + 5 * 60;
    if (m < 35 * 60) return hour + 35 * 60;
    return hour + 3600 + 5 * 60;
}

pub const Schedule = struct {
    next_s: i64 = 0,
    fails: u32 = 0,

    pub fn due(s: *const Schedule, now_s: i64) bool {
        return now_s >= s.next_s;
    }

    /// A good read: the next one at :05 or :35, `jitter_s` late, and at
    /// least poll_min_s after this one.
    pub fn ok(s: *Schedule, now_s: i64, jitter_s: i64) void {
        s.fails = 0;
        s.next_s = @max(nextSlot(now_s) + jitter_s, now_s + poll_min_s);
    }

    /// A failed read: wait 1 h, then 2 h, then 4 h, then 6 h each time.
    pub fn fail(s: *Schedule, now_s: i64) void {
        s.next_s = now_s + backoff_s[@min(s.fails, backoff_s.len - 1)];
        s.fails +|= 1;
    }
};

// ---- the worker ----------------------------------------------------------------

/// Where the worker keeps the file. `save(null)` removes it.
pub const Store = struct {
    ptr: *anyopaque,
    save: *const fn (ptr: *anyopaque, json: ?[]const u8) bool,
};

fn log(comptime fmt: []const u8, args: anytype) void {
    if (builtin.is_test) return;
    std.debug.print("house-panel: energy: " ++ fmt ++ "\n", args);
}

/// The login and the reads, on the worker thread. `step` does what is due
/// and returns. Nothing here logs the email, the password or the token
/// (REQ-HOUSE-051).
pub const Worker = struct {
    http: Http,
    /// The API, with "/" at the end.
    base: []const u8 = default_base,
    store: Store,
    link: *Link,
    share: *Share,

    cfg: Config = .{},
    has_cfg: bool = false,
    /// In RAM only (REQ-HOUSE-051).
    token: Text(max_token) = .{},
    token_exp: ?i64 = null,
    data: Data = .{},
    sched: Schedule = .{},
    prng: std.Random.DefaultPrng = .init(1),
    /// A kept account that Bright refused at a later login.
    refused: bool = false,
    /// The next time that 7d and 30d can be read (REQ-HOUSE-053).
    range_next: [2]i64 = .{ 0, 0 },
    /// The answer of the last request.
    buf: [64 * 1024]u8 = undefined,

    /// The account of /cfg/energy.json. The first read is at once.
    pub fn load(w: *Worker, json: []const u8) void {
        var c = Config.parse(json) orelse return;
        defer c.wipe();
        w.cfg = c;
        w.has_cfg = true;
        w.data.setResources(&w.cfg.res);
        w.sched = .{};
        w.share.put(&w.data);
        _ = w.link.publish(w.link.gen, w.shownView());
    }

    fn shownView(w: *const Worker) View {
        var v: View = .{ .status = if (!w.has_cfg) .none else if (w.cfg.res.any()) .ok else .no_meter, .refused = w.refused };
        if (w.has_cfg) v.email.set(w.cfg.email.get());
        return v;
    }

    pub fn step(w: *Worker, now_s: i64) void {
        const t = w.link.take();
        if (t.cmd) |cmd| switch (cmd) {
            .remove => return w.forget(),
            .add => |creds| {
                var c = creds;
                defer c.password.wipe();
                return w.check(&c, t.gen, now_s);
            },
        };
        if (w.has_cfg and w.sched.due(now_s)) w.poll(t.gen, now_s);
        const want = w.link.wantRange();
        if ((want == 1 or want == 2) and w.has_cfg and w.cfg.res.any() and now_s >= w.range_next[want - 1]) w.pollRange(t.gen, want, now_s);
    }

    /// Read the 7d or the 30d bars (REQ-HOUSE-053). Good or bad, the next
    /// read of this range is range_every_s later.
    fn pollRange(w: *Worker, gen: u32, range: u8, now_s: i64) void {
        w.range_next[range - 1] = now_s + range_every_s;
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        w.pollRangeOnce(arena.allocator(), range, now_s) catch |err| {
            log("read of {s} failed: {s}", .{ if (range == 1) "7d" else "30d", @errorName(err) });
        };
        _ = w.link.publish(gen, w.shownView());
    }

    fn pollRangeOnce(w: *Worker, a: std.mem.Allocator, range: u8, now_s: i64) !void {
        var ub: [512]u8 = undefined;
        for (fuels) |f| for (kinds) |k| {
            if (!w.cfg.res.has(f, k)) continue;
            const id = w.cfg.res.id(f, k);
            var fb: [19]u8 = undefined;
            var tb: [19]u8 = undefined;
            const to = isoUtc(&tb, now_s);
            var l: Long = undefined;
            const u = if (range == 1) blk: {
                // 7d: hours (PT1H), summed into bars of 3 hours.
                l = Long.init(week_bars, week_step_s, weekStart(now_s));
                break :blk try w.url(&ub, "resource/{s}/readings?from={s}&to={s}&period=PT1H&offset=0&function=sum&nulls=1", .{ id, isoUtc(&fb, l.start_s), to });
            } else blk: {
                // 30d: UK days (P1D, offset -60 in BST).
                l = Long.init(month_bars, 86400, monthStart(now_s));
                break :blk try w.url(&ub, "resource/{s}/readings?from={s}&to={s}&period=P1D&offset={d}&function=sum&nulls=1", .{ id, isoUtc(&fb, l.start_s), to, dayOffsetMin(now_s) });
            };
            const body = try w.get(a, u, now_s);
            for (try parseReadings(a, body, k)) |p| if (p.t <= now_s) l.add(p.t, p.v, range == 2);
            l.at_s = now_s;
            w.data.long(range, f, k).* = l;
        };
        w.share.put(&w.data);
    }

    /// Remove: the file, the account, the token and the readings.
    fn forget(w: *Worker) void {
        _ = w.store.save(w.store.ptr, null);
        w.cfg.wipe();
        w.has_cfg = false;
        w.token.wipe();
        w.token_exp = null;
        w.refused = false;
        w.data = .{};
        w.sched = .{};
        w.range_next = .{ 0, 0 };
        w.share.put(&w.data);
        log("account removed", .{});
    }

    /// "Add": log in, find the meter, keep the account.
    fn check(w: *Worker, c: *Creds, gen: u32, now_s: i64) void {
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        const a = arena.allocator();
        w.token.wipe();
        const r = w.login(a, c.email.get(), c.password.get(), now_s) catch {
            log("no answer to the login", .{});
            _ = w.link.publish(gen, .{ .status = .no_answer });
            return;
        };
        if (!r) {
            log("Bright refused the email and password", .{});
            _ = w.link.publish(gen, .{ .status = .wrong });
            return;
        }
        var res: Resources = .{};
        w.discover(a, &res) catch {
            log("no answer to the meter list", .{});
            _ = w.link.publish(gen, .{ .status = .no_answer });
            return;
        };
        // Close or Remove came while the tablet checked: keep nothing.
        if (w.link.gen != gen) return;
        w.cfg.wipe();
        w.cfg.email.set(c.email.get());
        w.cfg.password.set(c.password.get());
        w.cfg.res = res;
        w.has_cfg = true;
        w.refused = false;
        w.data = .{};
        w.range_next = .{ 0, 0 };
        w.data.setResources(&res);
        w.save();
        w.share.put(&w.data);
        if (res.any()) {
            log("account added", .{});
            w.sched = .{ .next_s = now_s };
            _ = w.link.publish(gen, w.shownView());
            w.poll(gen, now_s);
        } else {
            log("account added, no meter yet", .{});
            w.sched = .{ .next_s = now_s + no_meter_every_s };
            _ = w.link.publish(gen, w.shownView());
        }
    }

    fn save(w: *Worker) void {
        var b: [1024]u8 = undefined;
        defer std.crypto.secureZero(u8, &b);
        var fw: std.Io.Writer = .fixed(&b);
        w.cfg.write(&fw) catch return;
        if (!w.store.save(w.store.ptr, fw.buffered())) log("cannot keep the account", .{});
    }

    fn url(w: *const Worker, buf: []u8, comptime fmt: []const u8, args: anytype) ![]const u8 {
        var uw: std.Io.Writer = .fixed(buf);
        try uw.writeAll(w.base);
        try uw.print(fmt, args);
        return uw.buffered();
    }

    /// True: logged in. False: Bright refused the email and password.
    fn login(w: *Worker, a: std.mem.Allocator, email: []const u8, password: []const u8, now_s: i64) !bool {
        var bb: [512]u8 = undefined;
        defer std.crypto.secureZero(u8, &bb);
        var bw: std.Io.Writer = .fixed(&bb);
        try std.json.Stringify.value(.{ .username = email, .password = password }, .{}, &bw);
        var ub: [256]u8 = undefined;
        const r = try w.http.request(.POST, try w.url(&ub, "auth", .{}), null, bw.buffered(), &w.buf);
        defer std.crypto.secureZero(u8, &w.buf);
        // Glow answers a refused login with 401 or with valid: false.
        if (r.status == 401 or r.status == 403) return false;
        if (r.status != 200) return error.HttpStatus;
        switch (try parseAuth(a, r.body)) {
            .refused => return false,
            .ok => |ok| {
                w.token.set(ok.token);
                w.token_exp = ok.exp;
                _ = now_s;
                return true;
            },
        }
    }

    /// A GET with the token. A 401 or a 404 logs in again once, then
    /// tries once more. Glow answers a bad or expired token with
    /// 404 {"error":"Not found"} (GLOW.md, seen on 2026-12-11).
    fn get(w: *Worker, a: std.mem.Allocator, u: []const u8, now_s: i64) ![]const u8 {
        try w.ensureToken(a, now_s);
        var r = try w.http.request(.GET, u, w.token.get(), null, &w.buf);
        if (r.status == 401 or r.status == 404) {
            w.token.wipe();
            try w.ensureToken(a, now_s);
            r = try w.http.request(.GET, u, w.token.get(), null, &w.buf);
        }
        if (r.status == 401 or r.status == 404) return error.Unauthorized;
        if (r.status != 200) return error.HttpStatus;
        return r.body;
    }

    /// Only the login, for `house-panel --glow-login-test`. True: logged
    /// in. The token is wiped at once: nobody sees it.
    pub fn loginTest(w: *Worker, email: []const u8, password: []const u8) !bool {
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        defer w.token.wipe();
        return w.login(arena.allocator(), email, password, 0);
    }

    fn ensureToken(w: *Worker, a: std.mem.Allocator, now_s: i64) !void {
        if (w.token.len > 0) {
            const exp = w.token_exp orelse return;
            if (now_s < exp - token_margin_s) return;
        }
        if (!try w.login(a, w.cfg.email.get(), w.cfg.password.get(), now_s)) {
            w.refused = true;
            return error.Refused;
        }
        w.refused = false;
    }

    /// The resources of each virtual entity of the account.
    fn discover(w: *Worker, a: std.mem.Allocator, res: *Resources) !void {
        var ub: [256]u8 = undefined;
        const body = try w.get(a, try w.url(&ub, "virtualentity", .{}), 0);
        var ids: [8][]const u8 = undefined;
        const n = try parseEntities(a, try a.dupe(u8, body), &ids);
        for (ids[0..n]) |id| {
            const rb = try w.get(a, try w.url(&ub, "virtualentity/{s}/resources", .{id}), 0);
            try parseResources(a, rb, res);
        }
    }

    /// One read of each resource: `catchup`, then the readings from the
    /// newest half-hour held. An account with no meter looks for one.
    fn poll(w: *Worker, gen: u32, now_s: i64) void {
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        const a = arena.allocator();
        w.pollOnce(a, now_s) catch |err| {
            log("read failed: {s}", .{@errorName(err)});
            w.sched.fail(now_s);
            _ = w.link.publish(gen, w.shownView());
            return;
        };
        _ = w.link.publish(gen, w.shownView());
    }

    fn pollOnce(w: *Worker, a: std.mem.Allocator, now_s: i64) !void {
        if (!w.cfg.res.any()) {
            var res: Resources = .{};
            try w.discover(a, &res);
            if (!res.any()) {
                w.sched.next_s = now_s + no_meter_every_s;
                return;
            }
            w.cfg.res = res;
            w.data.setResources(&res);
            w.save();
            log("the meter is there now", .{});
        }
        var ub: [512]u8 = undefined;
        for (fuels) |f| for (kinds) |k| {
            if (!w.cfg.res.has(f, k)) continue;
            const id = w.cfg.res.id(f, k);
            // catchup asks Glow for the newest data. Its answer does not
            // matter, but a 401 or a refused login does.
            _ = w.get(a, try w.url(&ub, "resource/{s}/catchup", .{id}), now_s) catch |err| switch (err) {
                error.Refused, error.Unauthorized => return err,
                else => {},
            };
            var fb: [19]u8 = undefined;
            var tb: [19]u8 = undefined;
            const from = isoUtc(&fb, w.data.fetchFrom(f, k, now_s));
            const to = isoUtc(&tb, now_s);
            const body = try w.get(a, try w.url(&ub, "resource/{s}/readings?from={s}&to={s}&period=PT30M&offset=0&function=sum&nulls=1", .{ id, from, to }), now_s);
            const pts = try parseReadings(a, body, k);
            const s = w.data.series(f, k);
            for (pts) |p| if (p.t <= now_s) s.put(p.t, p.v);
        };
        w.share.put(&w.data);
        w.sched.ok(now_s, w.prng.random().intRangeAtMost(i64, 0, jitter_max_s));
    }
};

// ---- demo data -----------------------------------------------------------------

/// Made-up readings for the --png screens and --serve-demo: 48 h of
/// half-hours up to an hour ago, and the 7d and 30d bars. A base load of
/// 0.1 to 0.2 kWh at night, a morning and an evening peak of up to about
/// 1.5 kWh, and a kettle now and then. The cost is 24.5p for each kWh.
pub fn demoData(d: *Data, now_s: i64, gas: bool) void {
    d.* = .{};
    for (fuels) |f| for (kinds) |k| {
        if (f == .gas and !gas) continue;
        d.has[@backingInt(f)][@backingInt(k)] = true;
    };
    // Days before this one get a day factor, so that the 30d bars differ.
    const steady = @divFloor(now_s, 86400) - 2;
    for (fuels) |f| for (kinds) |k| {
        d.week[@backingInt(f)][@backingInt(k)] = Long.init(week_bars, week_step_s, weekStart(now_s));
        d.month[@backingInt(f)][@backingInt(k)] = Long.init(month_bars, 86400, monthStart(now_s));
    };
    const end = @divFloor(now_s, slot_s) - 1;
    var b = @divFloor(monthStart(now_s), slot_s);
    while (b < end) : (b += 1) {
        const t = b * slot_s;
        const e = demoKwh(b, steady);
        const g = demoGas(b);
        for (fuels) |f| {
            if (f == .gas and !gas) continue;
            const u = if (f == .electricity) e else g;
            const c = if (f == .electricity) e * 0.245 else g * 0.063;
            if (t > now_s - history_hours * 3600) {
                d.series(f, .usage).put(t, u);
                d.series(f, .cost).put(t, c);
            }
            for ([_]u8{ 1, 2 }) |r| {
                d.long(r, f, .usage).add(t, u, false);
                d.long(r, f, .cost).add(t, c, false);
            }
        }
    }
    for (fuels) |f| for (kinds) |k| {
        d.week[@backingInt(f)][@backingInt(k)].at_s = now_s;
        d.month[@backingInt(f)][@backingInt(k)].at_s = now_s;
    };
}

fn demoRandom(b: i64) [2]f64 {
    var x: u64 = @as(u64, @bitCast(b)) *% 0x9E3779B97F4A7C15;
    x ^= x >> 29;
    x *%= 0xBF58476D1CE4E5B9;
    x ^= x >> 32;
    return .{ @as(f64, @floatFromInt(x & 0xffff)) / 65535.0, @as(f64, @floatFromInt((x >> 16) & 0xffff)) / 65535.0 };
}

fn demoHour(t: i64) f64 {
    return @as(f64, @floatFromInt(@mod(t + hist.ukOffsetS(t), 86400))) / 3600.0;
}

/// The demo kWh of the half-hour `b`. A day before `steady_day` gets a
/// day factor of 0.8 to 1.25.
pub fn demoKwh(b: i64, steady_day: i64) f64 {
    const t = b * slot_s;
    const r = demoRandom(b);
    const h = demoHour(t);
    const morning = @exp(-((h - 7.5) * (h - 7.5)) / 0.8);
    const evening = @exp(-((h - 18.75) * (h - 18.75)) / 2.0);
    const awake = h >= 7 and h < 23;
    var e = 0.11 + 0.08 * r[0] + 0.75 * morning + 1.0 * evening * (0.8 + 0.3 * r[1]);
    if (awake) e += 0.05 + 0.08 * r[1];
    // A kettle now and then, away from the peaks.
    if (awake and r[1] > 0.88 and morning + evening < 0.3) e += 0.5;
    const day = @divFloor(t, 86400);
    if (day < steady_day) e *= 0.8 + 0.45 * demoRandom(day *% 7919)[0];
    return @round(e * 1000) / 1000;
}

fn demoGas(b: i64) f64 {
    const h = demoHour(b * slot_s);
    const morning = @exp(-((h - 7.5) * (h - 7.5)) / 0.8);
    const evening = @exp(-((h - 18.75) * (h - 18.75)) / 2.0);
    return @round((0.3 + 2.4 * morning + 1.8 * evening + 0.2 * demoRandom(b)[0]) * 1000) / 1000;
}

// ---- tests ---------------------------------------------------------------------

const testing = std.testing;

test "energy: parse the login answer, with and without an expiry" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ok = try parseAuth(a, "{\"valid\":true,\"token\":\"abc.def\",\"exp\":1797000000,\"accountId\":\"x\"}");
    try testing.expectEqualStrings("abc.def", ok.ok.token);
    try testing.expectEqual(@as(?i64, 1797000000), ok.ok.exp);
    // An expiry in milliseconds.
    try testing.expectEqual(@as(?i64, 1797000000), (try parseAuth(a, "{\"valid\":true,\"token\":\"t\",\"exp\":1797000000000}")).ok.exp);
    // No expiry: the tablet logs in again at the first 401.
    try testing.expectEqual(@as(?i64, null), (try parseAuth(a, "{\"valid\":true,\"token\":\"t\"}")).ok.exp);
    try testing.expect(try parseAuth(a, "{\"valid\":false,\"error\":\"bad\"}") == .refused);
    try testing.expectError(error.BadAnswer, parseAuth(a, "{\"valid\":true}"));
    try testing.expectError(error.BadAnswer, parseAuth(a, "[]"));
}

test "energy: parse the virtual entities and the resources" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ids: [4][]const u8 = undefined;
    try testing.expectEqual(@as(usize, 0), try parseEntities(a, "[]", &ids));
    try testing.expectEqual(@as(usize, 1), try parseEntities(a, "[{\"veId\":\"ve-1\",\"name\":\"DCC Sourced\",\"postalCode\":\"AB1 2CD\"},{\"name\":\"no id\"},{\"veId\":\"../x\"}]", &ids));
    try testing.expectEqualStrings("ve-1", ids[0]);
    var r: Resources = .{};
    try parseResources(a,
        \\{"resources":[{"resourceId":"r-e","name":"electricity consumption","classifier":"electricity.consumption","baseUnit":"kWh"},
        \\{"resourceId":"r-ec","classifier":"electricity.consumption.cost","baseUnit":"pence"},
        \\{"resourceId":"r-x","classifier":"electricity.consumption"},
        \\{"resourceId":"r-o","classifier":"something.else"}]}
    , &r);
    try testing.expectEqualStrings("r-e", r.id(.electricity, .usage));
    try testing.expectEqualStrings("r-ec", r.id(.electricity, .cost));
    try testing.expect(!r.has(.gas, .usage) and r.any());
    try parseResources(a, "{\"resources\":[{\"resourceId\":\"r-g\",\"classifier\":\"gas.consumption\"},{\"resourceId\":\"r-gc\",\"classifier\":\"gas.consumption.cost\"}]}", &r);
    try testing.expectEqualStrings("r-g", r.id(.gas, .usage));
    try testing.expectEqualStrings("r-e", r.id(.electricity, .usage));
}

test "energy: parse the readings, with missing points, kWh and pence" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const p = try parseReadings(a, "{\"status\":\"OK\",\"units\":\"kWh\",\"data\":[[1796000000,0.25],[1796001800,null],[1796003600,0],[1796005400,-1]]}", .usage);
    try testing.expectEqual(@as(usize, 4), p.len);
    try testing.expectEqual(@as(?f64, 0.25), p[0].v);
    try testing.expectEqual(@as(i64, 1796001800), p[1].t);
    try testing.expectEqual(@as(?f64, null), p[1].v);
    try testing.expectEqual(@as(?f64, 0), p[2].v);
    try testing.expectEqual(@as(?f64, null), p[3].v);
    const c = try parseReadings(a, "{\"units\":\"pence\",\"data\":[[1796000000,12.5]]}", .cost);
    try testing.expectApproxEqAbs(@as(f64, 0.125), c[0].v.?, 1e-9);
    const wh = try parseReadings(a, "{\"units\":\"Wh\",\"data\":[[1796000000,250]]}", .usage);
    try testing.expectApproxEqAbs(@as(f64, 0.25), wh[0].v.?, 1e-9);
    try testing.expectError(error.BadAnswer, parseReadings(a, "{\"units\":\"kWh\"}", .usage));
}

test "energy: the file keeps the account and the resources, a bad file gives none" {
    var c: Config = .{};
    c.email.set("person@example.com");
    c.password.set("pa\"ss\\word");
    c.res.ids[0][0].set("r-e");
    var b: [512]u8 = undefined;
    var w: std.Io.Writer = .fixed(&b);
    try c.write(&w);
    const back = Config.parse(w.buffered()).?;
    try testing.expectEqualStrings("person@example.com", back.email.get());
    try testing.expectEqualStrings("pa\"ss\\word", back.password.get());
    try testing.expectEqualStrings("r-e", back.res.id(.electricity, .usage));
    try testing.expect(!back.res.has(.gas, .usage));
    try testing.expect(Config.parse("{}") == null);
    try testing.expect(Config.parse("not json") == null);
    // An id that is not safe in a URL is dropped.
    try testing.expect(!Config.parse("{\"email\":\"a@example.com\",\"password\":\"p\",\"gas_usage\":\"../x\"}").?.res.has(.gas, .usage));
}

test "energy: the base URL is the Glow API or this machine" {
    try testing.expect(baseAllowed(default_base));
    try testing.expect(baseAllowed("http://127.0.0.1:8099/api/v0-1/"));
    try testing.expect(baseAllowed("http://localhost:8099/"));
    try testing.expect(!baseAllowed("http://api.glowmarkt.com/api/v0-1/"));
    try testing.expect(!baseAllowed("https://api.glowmarkt.com.example.com/"));
    try testing.expect(!baseAllowed("http://127.0.0.1.example.com:80/"));
    try testing.expect(!baseAllowed("https://example.com/"));
}

test "energy: today starts at UK midnight, also on the days that the clocks change" {
    // 2026-12-11 10:45 UTC (GMT): today starts at 2026-12-11 00:00 UTC.
    try testing.expectEqual(@as(i64, 1_796_947_200), ukDayStart(1_796_985_900));
    // Just after midnight and just before.
    try testing.expectEqual(@as(i64, 1_796_947_200), ukDayStart(1_796_947_200));
    try testing.expectEqual(@as(i64, 1_796_947_200 - 86400), ukDayStart(1_796_947_199));
    // 2026-07-01 10:00 UTC (BST): today starts at 2026-06-30 23:00 UTC.
    const july: i64 = 1_782_900_000;
    try testing.expectEqual(july - 11 * 3600, ukDayStart(july));
    // 23:30 UTC on 30 June is 00:30 BST on 1 July: the same day.
    try testing.expectEqual(july - 11 * 3600, ukDayStart(july - 10 * 3600 - 1800));
    // 2026-03-29: the clocks go forward at 01:00 UTC. The day starts at
    // 00:00 UTC (GMT) and has 23 hours.
    const spring: i64 = 1_774_746_000;
    try testing.expectEqual(spring - 3600, ukDayStart(spring + 5 * 3600));
    try testing.expectEqual(spring - 3600 + 23 * 3600, ukDayStart(spring - 3600 + 23 * 3600));
    // 2026-10-25: the clocks go back at 01:00 UTC. The day starts at
    // 23:00 UTC the day before (BST) and has 25 hours.
    const autumn: i64 = 1_792_890_000;
    try testing.expectEqual(autumn - 2 * 3600, ukDayStart(autumn + 5 * 3600));
    try testing.expectEqual(autumn - 2 * 3600 + 25 * 3600, ukDayStart(autumn - 2 * 3600 + 25 * 3600));
    try testing.expectEqual(autumn - 2 * 3600, ukDayStart(autumn - 2 * 3600 + 25 * 3600 - 1));
}

test "energy: today's usage is the half-hours since UK midnight" {
    var s: Series = .{};
    const day = ukDayStart(1_796_985_900);
    // 23:00 and 23:30 yesterday, then 00:00 to 09:30 today.
    var t = day - 3600;
    while (t < day + 10 * 3600) : (t += slot_s) s.put(t, 0.5);
    s.put(day + 3600, null); // a missing point does not erase a value
    try testing.expectApproxEqAbs(@as(f64, 10), s.sum(day, 1_796_985_900).?, 1e-6);
    try testing.expectEqual(@as(?i64, day + 10 * 3600), s.newestEnd());
    // Just after midnight: no half-hour of today yet.
    try testing.expectEqual(@as(?f64, null), s.sum(day + 10 * 3600, day + 10 * 3600 + 600));
    // The window: the last slots up to now, oldest first.
    var out: [4]?f64 = undefined;
    s.window(day + 10 * 3600 + 60, &out);
    try testing.expectEqual(@as(?f64, 0.5), out[2]);
    try testing.expectEqual(@as(?f64, null), out[3]);
    // In BST, today starts at 23:00 UTC: the 23:00 UTC half-hour is today.
    var b: Series = .{};
    const july: i64 = 1_782_900_000;
    b.put(july - 11 * 3600 - slot_s, 1);
    b.put(july - 11 * 3600, 2);
    try testing.expectApproxEqAbs(@as(f64, 2), b.sum(ukDayStart(july), july).?, 1e-6);
}

test "energy: the Updated line in UK time" {
    var b: [48]u8 = undefined;
    const now: i64 = 1_796_985_900; // 10:45 GMT
    try testing.expectEqualStrings("Updated 10:30", updatedText(&b, now - 15 * 60, now));
    try testing.expectEqualStrings("Updated yesterday 22:00", updatedText(&b, now - 12 * 3600 - 45 * 60, now));
    try testing.expectEqualStrings("Updated 9 Dec 10:30", updatedText(&b, now - 2 * 86400 - 15 * 60, now));
    // The half-hour that ends at midnight: "00:00" of today.
    try testing.expectEqualStrings("Updated 00:00", updatedText(&b, ukDayStart(now), now));
    try testing.expectEqualStrings("Updated yesterday 23:30", updatedText(&b, ukDayStart(now) - 1800, now));
    // BST: 13:30 UTC is 14:30.
    try testing.expectEqualStrings("Updated 14:30", updatedText(&b, 1_782_900_000 + 3 * 3600 + 1800, 1_782_900_000 + 4 * 3600));
}

test "energy: reads at :05 and :35, never closer than 30 minutes, back off after errors" {
    try testing.expectEqual(@as(i64, 1_796_983_200 + 5 * 60), nextSlot(1_796_983_200));
    try testing.expectEqual(@as(i64, 1_796_983_200 + 35 * 60), nextSlot(1_796_983_200 + 5 * 60));
    try testing.expectEqual(@as(i64, 1_796_983_200 + 3600 + 5 * 60), nextSlot(1_796_983_200 + 35 * 60));
    var s: Schedule = .{};
    const t0: i64 = 1_796_983_200 + 5 * 60 + 100;
    s.ok(t0, 120);
    try testing.expectEqual(@as(i64, 1_796_983_200 + 35 * 60 + 120), s.next_s);
    // A first read at :33 waits until 30 minutes after it.
    s.ok(1_796_983_200 + 33 * 60, 0);
    try testing.expectEqual(@as(i64, 1_796_983_200 + 63 * 60), s.next_s);
    var k: usize = 0;
    const want = [_]i64{ 3600, 7200, 4 * 3600, 6 * 3600, 6 * 3600 };
    while (k < want.len) : (k += 1) {
        s.fail(t0);
        try testing.expectEqual(t0 + want[k], s.next_s);
    }
    s.ok(t0, 0);
    try testing.expectEqual(@as(u32, 0), s.fails);
}

test "energy: the cards: Electricity and Gas, today's usage and cost, own y axis" {
    const now: i64 = 1_796_985_900;
    var d: Data = .{};
    demoData(&d, now, true);
    var cs: Cards = .{};
    const rooms = cs.build(&d, now, now, 48);
    try testing.expectEqual(@as(usize, 2), rooms.len);
    try testing.expectEqualStrings("Electricity", rooms[0].name);
    try testing.expectEqualStrings("Gas", rooms[1].name);
    try testing.expect(rooms[0].own_axis);
    try testing.expectEqual(@as(?i64, stale_s), rooms[0].stale_s);
    // The cost is the first metric (big), the usage the second.
    const m = rooms[0].metrics;
    try testing.expectEqual(@as(usize, 2), m.len);
    try testing.expectEqualStrings("£", m[0].prefix);
    try testing.expectEqual(@as(u8, 2), m[0].decimals);
    try testing.expectEqualStrings("cost", m[0].metric);
    try testing.expectEqualStrings("kWh", m[1].unit);
    try testing.expectEqual(n_slots, m[0].series.len);
    try testing.expectApproxEqAbs(d.get(.electricity, .usage).sum(ukDayStart(now), now).?, m[1].now.?, 1e-9);
    try testing.expectApproxEqAbs(m[1].now.? * 0.245, m[0].now.?, 1e-3);
    try testing.expectEqualStrings("Updated 10:00", m[0].note);
    try testing.expectEqualStrings("10:00", m[0].note_short);
    try testing.expectEqualStrings("Pence per half hour", m[0].graph_unit);
    try testing.expectEqualStrings("(plus provider charges)", m[0].aside);
    try testing.expectEqualStrings("", m[1].aside);
    try testing.expectEqualStrings("kWh per half hour", m[1].graph_unit);
    try testing.expectEqualStrings("Today so far", m[0].label);
    try testing.expect(m[0].bars and m[1].bars);
    try testing.expectEqual(ukDayStart(now), m[0].marks[0]);
    try testing.expectEqual(@as(?i64, 45 * 60), m[1].age_s);
    // Electricity only, with no cost resource: one card, the usage big,
    // no cost line.
    var e: Data = .{};
    e.has[0][0] = true;
    const one = cs.build(&e, now, now, 48);
    try testing.expectEqual(@as(usize, 1), one.len);
    try testing.expectEqual(@as(usize, 1), one[0].metrics.len);
    try testing.expectEqualStrings("kWh", one[0].metrics[0].unit);
    try testing.expectEqual(@as(?f64, null), one[0].metrics[0].now);
    try testing.expectEqual(@as(?i64, null), one[0].metrics[0].age_s);
    // No resources: no card.
    try testing.expectEqual(@as(usize, 0), cs.build(&Data{}, now, now, 48).len);
}

test "energy: the big numbers are the sums of today's bars (the demo data)" {
    // 17:53 GMT, as the --png demo.
    const now: i64 = 1_796_000_000 + 17 * 3600;
    var d: Data = .{};
    demoData(&d, now, true);
    var cs: Cards = .{};
    const rooms = cs.build(&d, now, now, 48);
    const today = ukDayStart(now);
    for (rooms) |room| for (room.metrics) |m| {
        // The start of bar k: the slot of now, k slots back from the end.
        var total: f64 = 0;
        const nb = @divFloor(now, slot_s);
        for (m.series, 0..) |p, k| {
            const start = (nb - @as(i64, @intCast(m.series.len - 1 - k))) * slot_s;
            if (start >= today) total += p orelse 0;
        }
        // The cost bars are in pence, the big number in pounds.
        const big = if (std.mem.eql(u8, m.metric, "cost")) m.now.? * 100 else m.now.?;
        try testing.expectApproxEqAbs(total, big, 1e-6);
    };
    // The demo looks real: a base load at night, peaks of 1.0 to 1.5 kWh.
    const e = d.get(.electricity, .usage);
    var lo: f32 = 10;
    var hi: f32 = 0;
    for (e.v) |p| if (p) |v| {
        lo = @min(lo, v);
        hi = @max(hi, v);
    };
    try testing.expect(lo >= 0.1 and lo <= 0.2);
    try testing.expect(hi >= 1.0 and hi <= 2.0);
    // The cost is 24.5p for each kWh.
    try testing.expectApproxEqAbs(@as(f64, e.get(e.last).? * 0.245), d.get(.electricity, .cost).get(e.last).?, 1e-6);
}

// ---- a fake Glow server -------------------------------------------------------------

/// The Glow API for the tests, from the contract (GLOW.md). The tests
/// change its fields to make each case.
const Fake = struct {
    refuse: bool = false,
    no_entity: bool = false,
    gas: bool = false,
    /// Each 4th point of a reading is null.
    nulls: bool = false,
    /// The readings answer with this status.
    readings_status: u16 = 200,
    /// The token of the login number n is "tok-n". Only `valid` works.
    logins: u32 = 0,
    valid: u32 = 1,
    /// Each login gives a token that does not work.
    broken: bool = false,
    /// After this many readings, the token of the login now stops working.
    expire_after: ?u32 = null,
    /// The answer to a bad token. The real Glow API answers 404 (seen on
    /// 2026-12-11), not 401.
    bad_token_status: u16 = 404,
    exp: ?i64 = null,
    reads: u32 = 0,
    catchups: u32 = 0,
    /// Reads with period PT1H and P1D, and the offset of the last P1D.
    hour_reads: u32 = 0,
    day_reads: u32 = 0,
    day_offset: ?i64 = null,
    /// The last login body, and each request that did not have the right
    /// applicationId.
    login_body: [256]u8 = undefined,
    login_len: usize = 0,
    bad_app_id: u32 = 0,

    const ve = "[{\"veId\":\"ve-0001\",\"name\":\"DCC Sourced\",\"postalCode\":\"AB1 2CD\"}]";

    fn respond(f: *Fake, method: Method, path: []const u8, app_id: []const u8, token: ?[]const u8, body: ?[]const u8, out: []u8) Response {
        if (!std.mem.eql(u8, app_id, application_id)) f.bad_app_id += 1;
        var w: std.Io.Writer = .fixed(out);
        if (std.mem.eql(u8, path, "auth")) {
            if (method != .POST) return .{ .status = 405, .body = "" };
            const b = body orelse "";
            f.login_len = @min(b.len, f.login_body.len);
            @memcpy(f.login_body[0..f.login_len], b[0..f.login_len]);
            if (f.refuse) return .{ .status = 200, .body = "{\"valid\":false}" };
            f.logins += 1;
            if (!f.broken) f.valid = f.logins;
            w.print("{{\"valid\":true,\"token\":\"tok-{d}\"", .{f.logins}) catch {};
            if (f.exp) |e| w.print(",\"exp\":{d}", .{e}) catch {};
            w.writeAll("}") catch {};
            return .{ .status = 200, .body = w.buffered() };
        }
        var tb: [16]u8 = undefined;
        const want = std.fmt.bufPrint(&tb, "tok-{d}", .{f.valid}) catch "";
        if (token == null or !std.mem.eql(u8, token.?, want)) return .{ .status = f.bad_token_status, .body = if (f.bad_token_status == 404) "{\"error\":\"Not found\"}" else "{\"error\":\"token\"}" };
        if (std.mem.eql(u8, path, "virtualentity")) return .{ .status = 200, .body = if (f.no_entity) "[]" else ve };
        if (std.mem.eql(u8, path, "virtualentity/ve-0001/resources")) {
            w.writeAll("{\"veId\":\"ve-0001\",\"resources\":[{\"resourceId\":\"e-use\",\"classifier\":\"electricity.consumption\",\"baseUnit\":\"kWh\"},{\"resourceId\":\"e-cost\",\"classifier\":\"electricity.consumption.cost\",\"baseUnit\":\"pence\"}") catch {};
            if (f.gas) w.writeAll(",{\"resourceId\":\"g-use\",\"classifier\":\"gas.consumption\",\"baseUnit\":\"kWh\"},{\"resourceId\":\"g-cost\",\"classifier\":\"gas.consumption.cost\",\"baseUnit\":\"pence\"}") catch {};
            w.writeAll("]}") catch {};
            return .{ .status = 200, .body = w.buffered() };
        }
        if (std.mem.startsWith(u8, path, "resource/") and std.mem.endsWith(u8, path, "/catchup")) {
            f.catchups += 1;
            return .{ .status = 200, .body = "{\"status\":\"OK\"}" };
        }
        if (std.mem.startsWith(u8, path, "resource/") and std.mem.indexOf(u8, path, "/readings?") != null) {
            if (f.readings_status != 200) return .{ .status = f.readings_status, .body = "{\"error\":\"server\"}" };
            f.reads += 1;
            if (f.expire_after) |n| if (f.reads == n) {
                f.valid = 0;
            };
            const from = parseIso(query(path, "from") orelse return .{ .status = 400, .body = "" }) orelse return .{ .status = 400, .body = "" };
            const to = parseIso(query(path, "to") orelse return .{ .status = 400, .body = "" }) orelse return .{ .status = 400, .body = "" };
            const cost = std.mem.indexOf(u8, path, "-cost/") != null;
            w.print("{{\"status\":\"OK\",\"units\":\"{s}\",\"data\":[", .{if (cost) "pence" else "kWh"}) catch {};
            const period = query(path, "period") orelse "PT30M";
            if (!std.mem.eql(u8, period, "PT30M")) {
                // PT1H: 1 kWh (25p) each hour. P1D: 24 kWh (600p) each
                // day, from `from`. Up to `to`.
                const hour = std.mem.eql(u8, period, "PT1H");
                if (!hour and !std.mem.eql(u8, period, "P1D")) return .{ .status = 400, .body = "" };
                if (hour) f.hour_reads += 1 else {
                    f.day_reads += 1;
                    f.day_offset = std.fmt.parseInt(i64, query(path, "offset") orelse "", 10) catch null;
                }
                const step: i64 = if (hour) 3600 else 86400;
                var t = if (hour) from - @mod(from, step) else from;
                var k: usize = 0;
                while (t < to) : (t += step) {
                    if (k > 0) w.writeAll(",") catch {};
                    const v: f64 = if (hour) 1 else 24;
                    w.print("[{d},{d}]", .{ t, if (cost) v * 25 else v }) catch {};
                    k += 1;
                }
                w.writeAll("]}") catch {};
                return .{ .status = 200, .body = w.buffered() };
            }
            var t = from - @mod(from, slot_s);
            var k: usize = 0;
            // The newest half-hour that Glow has ends 30 minutes before `to`.
            while (t + slot_s <= to - slot_s) : (t += slot_s) {
                if (k > 0) w.writeAll(",") catch {};
                if (f.nulls and k % 4 == 3) w.print("[{d},null]", .{t}) catch {} else w.print("[{d},{d}]", .{ t, if (cost) @as(f64, 12.5) else 0.5 }) catch {};
                k += 1;
            }
            w.writeAll("]}") catch {};
            return .{ .status = 200, .body = w.buffered() };
        }
        return .{ .status = 404, .body = "{}" };
    }

    fn query(path: []const u8, key: []const u8) ?[]const u8 {
        const q = std.mem.indexOfScalar(u8, path, '?') orelse return null;
        var it = std.mem.splitScalar(u8, path[q + 1 ..], '&');
        while (it.next()) |kv| {
            const e = std.mem.indexOfScalar(u8, kv, '=') orelse continue;
            if (std.mem.eql(u8, kv[0..e], key)) return kv[e + 1 ..];
        }
        return null;
    }

    fn parseIso(s: []const u8) ?i64 {
        if (s.len != 19) return null;
        const y = std.fmt.parseInt(i64, s[0..4], 10) catch return null;
        const mo = std.fmt.parseInt(u8, s[5..7], 10) catch return null;
        const d = std.fmt.parseInt(i64, s[8..10], 10) catch return null;
        const h = std.fmt.parseInt(i64, s[11..13], 10) catch return null;
        const mi = std.fmt.parseInt(i64, s[14..16], 10) catch return null;
        const se = std.fmt.parseInt(i64, s[17..19], 10) catch return null;
        var days: i64 = 0;
        var yy: i64 = 1970;
        while (yy < y) : (yy += 1) days += if (std.time.epoch.isLeapYear(@intCast(yy))) 366 else 365;
        var m: u8 = 1;
        while (m < mo) : (m += 1) days += std.time.epoch.getDaysInMonth(@intCast(y), @fromBackingInt(@intCast(m)));
        days += d - 1;
        return days * 86400 + h * 3600 + mi * 60 + se;
    }

    /// The fake as `Http`, with no socket: the path after the base URL.
    fn http(f: *Fake) Http {
        return .{ .ptr = f, .vtable = &.{ .request = request } };
    }

    fn request(ptr: *anyopaque, method: Method, url: []const u8, token: ?[]const u8, body: ?[]const u8, out: []u8) anyerror!Response {
        const f: *Fake = @ptrCast(@alignCast(ptr));
        if (!std.mem.startsWith(u8, url, default_base)) return error.WrongHost;
        return f.respond(method, url[default_base.len..], application_id, token, body, out);
    }
};

const TestStore = struct {
    buf: [1024]u8 = undefined,
    len: usize = 0,
    has: bool = false,
    saves: u32 = 0,

    fn store(t: *TestStore) Store {
        return .{ .ptr = t, .save = save };
    }

    fn save(ptr: *anyopaque, json: ?[]const u8) bool {
        const t: *TestStore = @ptrCast(@alignCast(ptr));
        t.saves += 1;
        const j = json orelse {
            t.has = false;
            return true;
        };
        t.len = j.len;
        @memcpy(t.buf[0..j.len], j);
        t.has = true;
        return true;
    }
};

const Rig = struct {
    fake: Fake = .{},
    store: TestStore = .{},
    link: Link = .{},
    share: Share = .{},
    w: Worker = undefined,

    fn init(r: *Rig) void {
        r.w = .{ .http = r.fake.http(), .store = r.store.store(), .link = &r.link, .share = &r.share };
    }
};

/// 2026-12-11 10:45 UTC.
const t_now: i64 = 1_796_985_900;

test "fake Glow: a good login keeps the account, finds the electricity meter and reads 48 h" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    r.* = .{};
    r.init();
    r.link.submit("person@example.com", "example-password");
    try testing.expectEqual(Status.checking, r.link.view().status);
    r.w.step(t_now);
    const v = r.link.view();
    try testing.expectEqual(Status.ok, v.status);
    try testing.expectEqualStrings("person@example.com", v.email.get());
    // The login body has the email and the password, as JSON.
    try testing.expectEqualStrings("{\"username\":\"person@example.com\",\"password\":\"example-password\"}", r.fake.login_body[0..r.fake.login_len]);
    try testing.expectEqual(@as(u32, 0), r.fake.bad_app_id);
    // The file: the account and the resources.
    const c = Config.parse(r.store.buf[0..r.store.len]).?;
    try testing.expectEqualStrings("example-password", c.password.get());
    try testing.expectEqualStrings("e-use", c.res.id(.electricity, .usage));
    try testing.expect(!c.res.has(.gas, .usage));
    // The first read at once: catchup and readings of both resources.
    try testing.expectEqual(@as(u32, 2), r.fake.catchups);
    try testing.expectEqual(@as(u32, 2), r.fake.reads);
    var d: Data = .{};
    _ = r.share.copy(&d);
    const s = d.get(.electricity, .usage);
    try testing.expectEqual(@as(?i64, @divFloor(t_now, slot_s) * slot_s - slot_s), s.newestEnd());
    try testing.expectApproxEqAbs(@as(f64, 0.125), d.get(.electricity, .cost).get(s.last).?, 1e-6);
    var cs: Cards = .{};
    try testing.expectEqual(@as(usize, 1), cs.build(&d, t_now, t_now, 48).len);
    // The next read is at :35 or later, not before.
    try testing.expect(r.w.sched.next_s >= t_now + poll_min_s);
    r.w.step(t_now + 60);
    try testing.expectEqual(@as(u32, 2), r.fake.reads);
    // The next read starts at the newest half-hour held.
    r.w.step(r.w.sched.next_s);
    try testing.expectEqual(@as(u32, 4), r.fake.reads);
    try testing.expectEqual(@as(u32, 1), r.fake.logins);
}

test "fake Glow: a wrong login keeps nothing" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    r.* = .{ .fake = .{ .refuse = true } };
    r.init();
    r.link.submit("person@example.com", "wrong-password");
    r.w.step(t_now);
    try testing.expectEqual(Status.wrong, r.link.view().status);
    try testing.expectEqual(@as(u32, 0), r.store.saves);
    try testing.expect(!r.w.has_cfg);
    try testing.expectEqual(@as(usize, 0), r.w.cfg.password.len);
}

test "fake Glow: no virtual entity: the account stays, the tablet checks again each hour" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    r.* = .{ .fake = .{ .no_entity = true } };
    r.init();
    r.link.submit("person@example.com", "example-password");
    r.w.step(t_now);
    try testing.expectEqual(Status.no_meter, r.link.view().status);
    try testing.expect(r.store.has);
    try testing.expectEqual(t_now + no_meter_every_s, r.w.sched.next_s);
    r.w.step(t_now + 1800);
    try testing.expectEqual(@as(u32, 0), r.fake.reads);
    // Bright finds the meter: the next check reads it.
    r.fake.no_entity = false;
    r.fake.gas = true;
    r.w.step(t_now + no_meter_every_s);
    try testing.expectEqual(Status.ok, r.link.view().status);
    try testing.expectEqual(@as(u32, 4), r.fake.reads);
    try testing.expectEqualStrings("g-use", Config.parse(r.store.buf[0..r.store.len]).?.res.id(.gas, .usage));
}

test "fake Glow: electricity and gas give two cards, null points stay missing" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    r.* = .{ .fake = .{ .gas = true, .nulls = true } };
    r.init();
    r.link.submit("person@example.com", "example-password");
    r.w.step(t_now);
    var d: Data = .{};
    _ = r.share.copy(&d);
    var cs: Cards = .{};
    const rooms = cs.build(&d, t_now, t_now, 48);
    try testing.expectEqual(@as(usize, 2), rooms.len);
    try testing.expectEqualStrings("Gas", rooms[1].name);
    var nulls: usize = 0;
    var vals: usize = 0;
    for (rooms[1].metrics[1].series) |p| {
        if (p == null) nulls += 1 else vals += 1;
    }
    try testing.expect(vals > 60 and nulls > 20);
}

test "fake Glow: a token that goes bad in a session (404, as the real API) logs in again once" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    // The token stops working after the first reading: Glow answers 404.
    r.* = .{ .fake = .{ .expire_after = 1 } };
    r.init();
    r.link.submit("person@example.com", "example-password");
    r.w.step(t_now);
    try testing.expectEqual(Status.ok, r.link.view().status);
    try testing.expectEqual(@as(u32, 2), r.fake.logins);
    try testing.expectEqual(@as(u32, 0), r.w.sched.fails);
    try testing.expect(r.w.data.get(.electricity, .usage).newestEnd() != null);
    // A token that each login loses at once: one more login, then a
    // failed read, not a loop.
    r.fake.expire_after = null;
    r.fake.broken = true;
    r.fake.valid = 0;
    r.w.step(r.w.sched.next_s);
    try testing.expectEqual(@as(u32, 3), r.fake.logins);
    try testing.expectEqual(@as(u32, 1), r.w.sched.fails);
}

test "fake Glow: 7d and 30d are read only while on show, then at most each 30 minutes (REQ-HOUSE-053)" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    r.* = .{};
    r.init();
    r.link.submit("person@example.com", "example-password");
    r.w.step(t_now);
    try testing.expectEqual(Status.ok, r.link.view().status);
    // 48h on show: no 7d or 30d read.
    r.w.step(t_now + 5);
    try testing.expectEqual(@as(u32, 0), r.fake.hour_reads + r.fake.day_reads);
    // 7d: hours (PT1H), summed into 56 bars of 3 hours.
    r.link.setRange(1);
    r.w.step(t_now + 10);
    try testing.expectEqual(@as(u32, 2), r.fake.hour_reads);
    var d: Data = .{};
    _ = r.share.copy(&d);
    const wk = d.long(1, .electricity, .usage);
    try testing.expectEqual(weekStart(t_now + 10), wk.start_s);
    try testing.expectApproxEqAbs(@as(f32, 3), wk.v[0].?, 1e-6);
    var cs: Cards = .{};
    const rooms = cs.buildRange(&d, t_now + 10, t_now + 10, 48, 1, true);
    const m = rooms[0].metrics;
    try testing.expect(rooms[0].ranges);
    try testing.expectEqualStrings("Pence per 3 hours", m[0].graph_unit);
    try testing.expectEqualStrings("Last 7 days", m[0].label);
    try testing.expectEqual(week_bars, m[0].series.len);
    // A bar of 3 hours at 25p: 75p. The big number is the sum, in pounds.
    try testing.expectApproxEqAbs(@as(f64, 75), m[0].series[0].?, 1e-6);
    try testing.expectApproxEqAbs(wk.total().? * 0.25, m[0].now.?, 1e-6);
    try testing.expectEqualStrings("kWh per 3 hours", m[1].graph_unit);
    // Not again before 30 minutes.
    r.w.step(t_now + 20 * 60);
    try testing.expectEqual(@as(u32, 2), r.fake.hour_reads);
    r.w.step(t_now + 10 + range_every_s);
    try testing.expectEqual(@as(u32, 4), r.fake.hour_reads);
    // 30d: UK days (P1D). In December the offset is 0.
    r.link.setRange(2);
    r.w.step(t_now + 30);
    try testing.expectEqual(@as(u32, 2), r.fake.day_reads);
    try testing.expectEqual(@as(?i64, 0), r.fake.day_offset);
    _ = r.share.copy(&d);
    const rooms2 = cs.buildRange(&d, t_now + 30, t_now + 30, 48, 2, true);
    const m2 = rooms2[0].metrics;
    try testing.expectEqualStrings("£ per day", m2[0].graph_unit);
    try testing.expectEqualStrings("Last 30 days", m2[0].label);
    try testing.expectEqual(month_bars, m2[0].series.len);
    // A day of 600p: £6 a bar, 30 bars.
    try testing.expectApproxEqAbs(@as(f64, 6), m2[0].series[0].?, 1e-6);
    try testing.expectApproxEqAbs(@as(f64, 180), m2[0].now.?, 1e-6);
    try testing.expectEqualStrings("kWh per day", m2[1].graph_unit);
    // Back to 48h: no more 7d or 30d reads.
    r.link.setRange(0);
    r.w.step(t_now + 3 * range_every_s);
    try testing.expectEqual(@as(u32, 4), r.fake.hour_reads);
    try testing.expectEqual(@as(u32, 2), r.fake.day_reads);
    // The web page gets no range switch.
    try testing.expect(!cs.build(&d, t_now, t_now, 48)[0].ranges);
}

test "energy: 30d reads UK days: offset -60 in BST, and the day bars start at UK midnight" {
    // 2026-07-02 12:00 UTC (BST).
    const summer: i64 = 1_782_993_600;
    try testing.expectEqual(@as(i64, -60), dayOffsetMin(summer));
    try testing.expectEqual(@as(i64, 0), dayOffsetMin(t_now));
    const start = monthStart(summer);
    try testing.expectEqual(ukDayStart(summer) - 29 * 86400, start);
    // A day of Glow at UTC midnight or at UK midnight goes in the same bar.
    var l = Long.init(month_bars, 86400, start);
    l.add(start, 1, true);
    l.add(start + 3600, 2, true);
    try testing.expectApproxEqAbs(@as(f32, 3), l.v[0].?, 1e-6);
    try testing.expectEqual(@as(?f32, null), l.v[1]);
    // 7d: 56 bars of 3 hours, the last one holds now.
    try testing.expect(weekStart(t_now) + @as(i64, week_bars) * week_step_s > t_now);
    try testing.expect(weekStart(t_now) + @as(i64, week_bars - 1) * week_step_s <= t_now);
}

test "fake Glow: a 401 in a session logs in again once" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    // The token stops working after the first reading: a 401.
    r.* = .{ .fake = .{ .expire_after = 1, .bad_token_status = 401 } };
    r.init();
    r.link.submit("person@example.com", "example-password");
    r.w.step(t_now);
    try testing.expectEqual(Status.ok, r.link.view().status);
    try testing.expectEqual(@as(u32, 2), r.fake.logins);
    try testing.expectEqual(@as(u32, 0), r.w.sched.fails);
    // A token that each login loses at once: one more login, then a
    // failed read, not a loop.
    r.fake.expire_after = null;
    r.fake.broken = true;
    r.fake.valid = 0;
    r.w.step(r.w.sched.next_s);
    try testing.expectEqual(@as(u32, 3), r.fake.logins);
    try testing.expectEqual(@as(u32, 1), r.w.sched.fails);
}

test "fake Glow: a token that expires soon is renewed before the read" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    r.* = .{ .fake = .{ .exp = t_now + 2 * 3600 } };
    r.init();
    r.link.submit("person@example.com", "example-password");
    r.w.step(t_now);
    try testing.expectEqual(@as(u32, 1), r.fake.logins);
    // Two hours later the token has less than an hour left.
    r.fake.exp = t_now + 9 * 86400;
    r.w.step(t_now + 3600 + 600);
    try testing.expectEqual(@as(u32, 2), r.fake.logins);
    try testing.expectEqual(@as(u32, 0), r.w.sched.fails);
}

test "fake Glow: a 500 backs off 1 h, then 2 h, and the readings stay" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    r.* = .{};
    r.init();
    r.link.submit("person@example.com", "example-password");
    r.w.step(t_now);
    var d: Data = .{};
    _ = r.share.copy(&d);
    const had = d.get(.electricity, .usage).last;
    r.fake.readings_status = 500;
    const t1 = r.w.sched.next_s;
    r.w.step(t1);
    try testing.expectEqual(t1 + 3600, r.w.sched.next_s);
    r.w.step(t1 + 1800);
    try testing.expectEqual(t1 + 3600, r.w.sched.next_s);
    r.w.step(t1 + 3600);
    try testing.expectEqual(t1 + 3600 + 7200, r.w.sched.next_s);
    _ = r.share.copy(&d);
    try testing.expectEqual(had, d.get(.electricity, .usage).last);
    try testing.expectEqual(Status.ok, r.link.view().status);
    r.fake.readings_status = 200;
    r.w.step(t1 + 3600 + 7200);
    try testing.expectEqual(@as(u32, 0), r.w.sched.fails);
}

test "fake Glow: Remove forgets the file, the account and the readings; a restart reads again" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    r.* = .{};
    r.init();
    r.link.submit("person@example.com", "example-password");
    r.w.step(t_now);
    const saved = r.store.buf[0..r.store.len];
    // A restart: the file, and the readings again at once.
    const r2 = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r2);
    r2.* = .{};
    r2.init();
    r2.w.load(saved);
    try testing.expectEqual(Status.ok, r2.link.view().status);
    r2.w.step(t_now + 60);
    try testing.expectEqual(@as(u32, 2), r2.fake.reads);
    // Remove.
    r.link.remove();
    try testing.expectEqual(Status.none, r.link.view().status);
    r.w.step(t_now + 120);
    try testing.expect(!r.store.has and !r.w.has_cfg);
    try testing.expectEqual(@as(usize, 0), r.w.token.len);
    var d: Data = .{};
    _ = r.share.copy(&d);
    var cs: Cards = .{};
    try testing.expectEqual(@as(usize, 0), cs.build(&d, t_now, t_now, 48).len);
    r.w.step(t_now + 86400);
    try testing.expectEqual(@as(u32, 2), r.fake.reads);
}

test "fake Glow: a Remove that comes during a read wins" {
    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    r.* = .{};
    r.init();
    r.link.submit("person@example.com", "example-password");
    const t = r.link.take();
    r.link.remove();
    var c = t.cmd.?.add;
    r.w.check(&c, t.gen, t_now);
    try testing.expectEqual(Status.none, r.link.view().status);
    try testing.expect(!r.store.has and !r.w.has_cfg);
}

// ---- the fake Glow server on a socket, with std.http.Client -------------------------

const linux = std.os.linux;

const SocketFake = struct {
    fake: Fake = .{},
    fd: i32 = -1,
    port: u16 = 0,
    stop: std.atomic.Value(bool) = .init(false),
    /// A header line that must not reach the server.
    leaked: std.atomic.Value(bool) = .init(false),

    fn listen(s: *SocketFake) !void {
        const rc = linux.socket(linux.AF.INET, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0);
        if (linux.errno(rc) != .SUCCESS) return error.Socket;
        s.fd = @intCast(rc);
        const addr: linux.sockaddr.in = .{ .port = 0, .addr = std.mem.nativeToBig(u32, 0x7f000001) };
        if (linux.errno(linux.bind(s.fd, @ptrCast(&addr), @sizeOf(linux.sockaddr.in))) != .SUCCESS) return error.Bind;
        if (linux.errno(linux.listen(s.fd, 8)) != .SUCCESS) return error.Listen;
        var got: linux.sockaddr.in = undefined;
        var len: linux.socklen_t = @sizeOf(linux.sockaddr.in);
        _ = linux.getsockname(s.fd, @ptrCast(&got), &len);
        s.port = std.mem.bigToNative(u16, got.port);
    }

    fn run(s: *SocketFake) void {
        while (!s.stop.load(.acquire)) {
            const rc = linux.accept4(s.fd, null, null, linux.SOCK.CLOEXEC);
            if (linux.errno(rc) != .SUCCESS) continue;
            const fd: i32 = @intCast(rc);
            s.serve(fd);
            _ = linux.close(fd);
        }
    }

    fn serve(s: *SocketFake, fd: i32) void {
        var buf: [8192]u8 = undefined;
        var n: usize = 0;
        const head_end = while (true) {
            if (std.mem.indexOf(u8, buf[0..n], "\r\n\r\n")) |k| break k;
            const r = linux.read(fd, buf[n..].ptr, buf.len - n);
            if (linux.errno(r) != .SUCCESS or r == 0) return;
            n += r;
        };
        const head = buf[0..head_end];
        const eol = std.mem.indexOf(u8, head, "\r\n") orelse return;
        var it = std.mem.splitScalar(u8, head[0..eol], ' ');
        const m = it.next() orelse return;
        const target = it.next() orelse return;
        var app_id: []const u8 = "";
        var token: ?[]const u8 = null;
        var length: usize = 0;
        var lines = std.mem.splitSequence(u8, head[eol + 2 ..], "\r\n");
        while (lines.next()) |line| {
            const c = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            const name = line[0..c];
            const val = std.mem.trim(u8, line[c + 1 ..], " ");
            if (std.ascii.eqlIgnoreCase(name, "applicationId")) app_id = val;
            if (std.ascii.eqlIgnoreCase(name, "token")) token = val;
            if (std.ascii.eqlIgnoreCase(name, "content-length")) length = std.fmt.parseInt(usize, val, 10) catch 0;
            if (std.ascii.eqlIgnoreCase(name, "authorization")) s.leaked.store(true, .release);
        }
        const body_start = head_end + 4;
        while (n < body_start + length and n < buf.len) {
            const r = linux.read(fd, buf[n..].ptr, buf.len - n);
            if (linux.errno(r) != .SUCCESS or r == 0) return;
            n += r;
        }
        const prefix = "/api/v0-1/";
        if (!std.mem.startsWith(u8, target, prefix)) return;
        var out: [32768]u8 = undefined;
        const method: Method = if (std.mem.eql(u8, m, "POST")) .POST else .GET;
        const res = s.fake.respond(method, target[prefix.len..], app_id, token, if (length > 0) buf[body_start .. body_start + length] else null, &out);
        var hb: [160]u8 = undefined;
        const h = std.fmt.bufPrint(&hb, "HTTP/1.1 {d} X\r\nContent-Type: application/json\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n", .{ res.status, res.body.len }) catch return;
        _ = linux.write(fd, h.ptr, h.len);
        _ = linux.write(fd, res.body.ptr, res.body.len);
    }
};

test "fake Glow on a socket: std.http.Client logs in, reads, and logs in again after a bad token (404)" {
    const s = try testing.allocator.create(SocketFake);
    defer testing.allocator.destroy(s);
    s.* = .{ .fake = .{ .gas = true, .expire_after = 2 } };
    try s.listen();
    defer _ = linux.close(s.fd);
    const th = try std.Thread.spawn(.{}, SocketFake.run, .{s});
    defer {
        s.stop.store(true, .release);
        // One more connection ends the accept.
        const rc = linux.socket(linux.AF.INET, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0);
        const fd: i32 = @intCast(rc);
        const addr: linux.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, s.port), .addr = std.mem.nativeToBig(u32, 0x7f000001) };
        _ = linux.connect(fd, @ptrCast(&addr), @sizeOf(linux.sockaddr.in));
        _ = linux.close(fd);
        th.join();
    }

    var client: std.http.Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer client.deinit();
    var ch: ClientHttp = .{ .client = &client };
    var base_buf: [64]u8 = undefined;
    const base = try std.fmt.bufPrint(&base_buf, "http://127.0.0.1:{d}/api/v0-1/", .{s.port});
    try testing.expect(baseAllowed(base));

    const r = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r);
    r.* = .{};
    r.w = .{ .http = ch.http(), .base = base, .store = r.store.store(), .link = &r.link, .share = &r.share };
    r.link.submit("person@example.com", "example-password");
    r.w.step(t_now);
    try testing.expectEqual(Status.ok, r.link.view().status);
    try testing.expectEqual(@as(u32, 0), s.fake.bad_app_id);
    try testing.expect(!s.leaked.load(.acquire));
    try testing.expectEqual(@as(u32, 2), s.fake.logins);
    try testing.expectEqual(@as(u32, 4), s.fake.reads);
    var d: Data = .{};
    _ = r.share.copy(&d);
    try testing.expect(d.get(.gas, .usage).last > 0);

    // A wrong login through the socket.
    s.fake.refuse = true;
    const r2 = try testing.allocator.create(Rig);
    defer testing.allocator.destroy(r2);
    r2.* = .{};
    r2.w = .{ .http = ch.http(), .base = base, .store = r2.store.store(), .link = &r2.link, .share = &r2.share };
    r2.link.submit("person@example.com", "wrong-password");
    r2.w.step(t_now);
    try testing.expectEqual(Status.wrong, r2.link.view().status);

    // A 500 through the socket: the read fails and backs off.
    s.fake.refuse = false;
    s.fake.readings_status = 500;
    r.w.step(r.w.sched.next_s);
    try testing.expectEqual(@as(u32, 1), r.w.sched.fails);
}

test "a Glow server that accepts and never answers: the request fails after the time limit (REQ-HOUSE-056)" {
    // A listen socket that nobody accepts from: the kernel completes the
    // connection, and the request waits for an answer that never comes.
    const rc = linux.socket(linux.AF.INET, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0);
    try testing.expect(linux.errno(rc) == .SUCCESS);
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    const addr: linux.sockaddr.in = .{ .port = 0, .addr = std.mem.nativeToBig(u32, 0x7f000001) };
    try testing.expect(linux.errno(linux.bind(fd, @ptrCast(&addr), @sizeOf(linux.sockaddr.in))) == .SUCCESS);
    try testing.expect(linux.errno(linux.listen(fd, 8)) == .SUCCESS);
    var got: linux.sockaddr.in = undefined;
    var len: linux.socklen_t = @sizeOf(linux.sockaddr.in);
    _ = linux.getsockname(fd, @ptrCast(&got), &len);

    var client: std.http.Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer client.deinit();
    var ch: ClientHttp = .{ .client = &client, .limit = .fromSeconds(1) };
    var ub: [64]u8 = undefined;
    const url = try std.fmt.bufPrint(&ub, "http://127.0.0.1:{d}/api/v0-1/auth", .{std.mem.bigToNative(u16, got.port)});
    var out: [256]u8 = undefined;
    var t0: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &t0);
    try testing.expectError(error.Timeout, ch.http().request(.GET, url, null, null, &out));
    var t1: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &t1);
    try testing.expect(t1.sec - t0.sec < 4);
}
