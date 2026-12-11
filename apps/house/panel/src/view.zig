//! The 800x480 layout: clock bar, up to three room cards, trains and the
//! District line. Positions are in pixels for the tablet's panel.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");
const model = @import("model.zig");
const icons = @import("icons.zig");

const Canvas = cv.Canvas;

pub const W = 800;
pub const H = 480;

const BG: u32 = 0x000000;
const CARD: u32 = 0x0d1115;
const EDGE: u32 = 0x1f262d;
const GRID: u32 = 0x2a323a;
const TEXT: u32 = 0xe8eaec;
const DIM: u32 = 0x87909a;
/// Two greys only. DIM: secondary text in a live section. STALE: all text,
/// lines and marks in a stale section (a little darker than DIM). The
/// "last updated" line is the one thing in a stale section that is not grey.
const STALE: u32 = 0x666d75;
/// Backgrounds that go grey when stale (the District title bar).
const STALE_BG: u32 = 0x262b30;
/// The hatch in a graph where there is no data.
const HATCH: u32 = 0x1c2229;
/// The dotted line at each midnight in a bar graph: brighter than GRID.
const MIDNIGHT: u32 = 0x5a6670;
/// The day lines of a 7d graph: between GRID and MIDNIGHT (REQ-HOUSE-053).
const DAYLINE: u32 = 0x424c55;
const GOOD: u32 = 0x4cd07a;
const WARN: u32 = 0xffb02e;
const BAD: u32 = 0xff4f5e;
const DISTRICT: u32 = 0x00782a;

pub const max_rooms = 3;

pub const State = struct {
    /// Local wall-clock seconds since the epoch (server time + offset).
    local_s: i64,
    /// Which metric each room card shows.
    page: [max_rooms]usize = .{ 0, 0, 0 },
    /// With more rooms than max_rooms, the group of cards on show
    /// (REQ-HOUSE-037). The pager under the cards shows it.
    group: usize = 0,
    /// Which page the District box shows, modulo districtPages
    /// (REQ-HOUSE-011).
    district: usize = 0,
    /// Server time now (Unix seconds), for the age of each source.
    server_now: i64 = 0,
    /// Auto mode: the pages turn by themselves. Off at the start, so the
    /// screen stays where a person leaves it (REQ-HOUSE-013).
    auto: bool = false,
    /// Seconds since the last good fetch; null before the first.
    data_age_s: ?i64 = null,
    /// The image version (semver, for example "v0.1.0"), shown under the
    /// status in the header. Empty: no version line (REQ-HOUSE-018).
    version: []const u8 = "",
    /// The tablet id, shown small at the bottom right. Empty: not shown.
    /// The flag show-id sets it (REQ-HOUSE-031).
    tablet_id: []const u8 = "",
    /// The range of the cards with a range switch: 0 = 48h, 1 = 7d,
    /// 2 = 30d (REQ-HOUSE-053).
    range: u8 = 0,
    /// The part (1 to 0) of the 5 minutes before the range goes back to
    /// 48h: the bar under the segment on show. Null: no bar.
    range_left: ?f32 = null,
};

pub const range_names = [_][]const u8{ "48h", "7d", "30d" };
/// The touch target of each segment of the range switch, at least.
pub const range_hit_px: i32 = 44;

/// The version text for the header, from the first line of
/// /etc/netthings-version ("netthings v0.1.0 <build time> kernel <release>").
/// The second word when it is a semver ("v" and a digit), else "".
pub fn versionFrom(file: []const u8) []const u8 {
    var it = std.mem.tokenizeAny(u8, file, " \t\r\n");
    _ = it.next() orelse return "";
    const w = it.next() orelse return "";
    if (w.len >= 2 and w[0] == 'v' and std.ascii.isDigit(w[1])) return w[0..@min(w.len, max_version)];
    return "";
}

/// The version line has room for this many characters (t16, between the
/// auto button and the cog).
pub const max_version = 7;

test "versionFrom" {
    try std.testing.expectEqualStrings("v0.1.0", versionFrom("netthings v0.1.0 2026-12-04T18:00Z kernel 6.12.118-bootmap\n"));
    try std.testing.expectEqualStrings("v0.10.0", versionFrom("netthings v0.10.0 x"));
    try std.testing.expectEqualStrings("v0.2.0-", versionFrom("netthings v0.2.0-rc1 x"));
    try std.testing.expectEqualStrings("", versionFrom("netthings 2026-12-04T18:00Z kernel 6.12.118-bootmap"));
    try std.testing.expectEqualStrings("", versionFrom(""));
}

// How old each source can get before its section shows as stale (seconds).
const stale_room: i64 = 15 * 60;
const stale_weather: i64 = 30 * 60;
const stale_departures: i64 = 3 * 60;
const stale_tube: i64 = 3 * 60;
const stale_line: i64 = 10 * 60;

fn isStale(now: i64, ts: ?i64, limit: i64) bool {
    const t = ts orelse return true;
    return now - t > limit;
}

/// "last updated 2026-05-02 10:21", in local time.
fn lastUpdated(buf: []u8, ts: ?i64, tz_min: i32) []const u8 {
    const t = ts orelse return "no data yet";
    const es: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@max(t + @as(i64, tz_min) * 60, 0)) };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    return std.fmt.bufPrint(buf, "last updated {d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{ yd.year, md.month.numeric(), md.day_index + 1, ds.getHoursIntoDay(), ds.getMinutesIntoHour() }) catch "";
}

/// When a room reading was taken (Unix seconds).
fn readingTime(dash: *const model.Dashboard, m: model.Metric) ?i64 {
    return if (m.age_s) |a| dash.now - a else null;
}

/// The order of the reading kinds in auto mode: each kind once, in the
/// order the rooms list them.
fn kinds(d: *const model.Dashboard, out: *[12][]const u8) usize {
    var n: usize = 0;
    for (d.rooms) |r| for (r.metrics) |m| {
        for (out[0..n]) |k| {
            if (std.mem.eql(u8, k, m.metric)) break;
        } else if (n < out.len) {
            out[n] = m.metric;
            n += 1;
        }
    };
    return n;
}

/// Auto mode: every room shows kind number `step`. A room without that kind
/// shows its first reading (temperature). With more than one group of
/// cards, each step shows the next group, and the kind changes after the
/// last group (autoGroup).
pub fn autoPages(d: *const model.Dashboard, step: usize, page: *[max_rooms]usize) void {
    var ks: [12][]const u8 = undefined;
    const nk = kinds(d, &ks);
    if (nk == 0) return;
    const ng = groups(d.rooms.len);
    const want = ks[(step / ng) % nk];
    const shown = shownRooms(d.rooms, step % ng);
    for (page, 0..) |*p, i| {
        p.* = 0;
        if (i >= shown.len) continue;
        for (shown[i].metrics, 0..) |m, j| if (std.mem.eql(u8, m.metric, want)) {
            p.* = j;
        };
    }
}

/// The group of cards on show at auto step `step`.
pub fn autoGroup(n_rooms: usize, step: usize) usize {
    return step % groups(n_rooms);
}

/// The groups of cards: max_rooms cards in a row, so that each card
/// stays readable.
pub fn groups(n_rooms: usize) usize {
    return @max(1, (n_rooms + max_rooms - 1) / max_rooms);
}

/// The rooms of group `g` (modulo the number of groups).
pub fn shownRooms(rooms: []const model.Room, g: usize) []const model.Room {
    const k = g % groups(rooms.len);
    const a = @min(k * max_rooms, rooms.len);
    return rooms[a..@min(a + max_rooms, rooms.len)];
}

/// The pager under the cards (only with more than one group). A tap
/// shows the next group. The tap area is the strip and the gap under it.
const pager_h: i32 = 18;
pub fn pagerRect() [4]i32 {
    return .{ 4, 46 + card_h - pager_h, W - 8, pager_h + 6 };
}

fn pager(c: Canvas, n_groups: usize, g: usize) void {
    const r = pagerRect();
    const dot: i32 = 8;
    const pitch: i32 = 20;
    const total = @as(i32, @intCast(n_groups)) * pitch - (pitch - dot);
    const x0 = r[0] + @divTrunc(r[2] - total, 2);
    for (0..n_groups) |k| {
        const x = x0 + @as(i32, @intCast(k)) * pitch;
        if (k == g % n_groups) c.fill(x, r[1] + 5, dot, dot, TEXT) else c.outline(x, r[1] + 5, dot, dot, DIM);
    }
}

const marker_x: i32 = 666;
const button_w: i32 = 36;
/// The cog: a 20 x 20 icon at the right end of the header.
const cog_x: i32 = W - 28;
const cog_y: i32 = 13;

/// The auto button in the header. A tap on it turns auto mode on or off
/// (REQ-HOUSE-013).
pub fn hitAutoButton(x: i32, y: i32) bool {
    return x >= marker_x - 10 and y < 46 and !hitCog(x, y);
}

/// The cog (far top right). A tap on it opens the settings (REQ-HOUSE-018).
pub fn hitCog(x: i32, y: i32) bool {
    return x >= cog_x - 8 and y < 46;
}

/// The rectangle of card slot `i` with `n` rooms in all, for touch hit
/// tests. With more than max_rooms rooms, the cards are a little shorter,
/// for the pager under them.
pub fn cardRect(i: usize, n: usize) [4]i32 {
    const gap: i32 = 6;
    const nn: i32 = @intCast(std.math.clamp(n, 1, max_rooms));
    const w = @divTrunc(W - 8 - gap * (nn - 1), nn);
    const x = 4 + @as(i32, @intCast(i)) * (w + gap);
    return .{ x, 46, w, if (n > max_rooms) card_h - pager_h else card_h };
}

/// The District box rectangle, for touch hit tests (REQ-HOUSE-011). With
/// no rooms, the transit row takes the whole height.
pub fn districtRect(n_rooms: usize) [4]i32 {
    const ty: i32 = if (n_rooms == 0) 46 else transit_y;
    return .{ district_x, ty, W - 4 - district_x, H - 4 - ty };
}

/// The pages of the District box: the line status first, then one page for
/// each direction (REQ-HOUSE-011).
pub fn districtPages(d: *const model.Dashboard) usize {
    const t = d.transit.tube orelse return 1;
    return 1 + @min(t.dirs.len, 2);
}

/// The room cards sit above the transit row, which starts at `transit_y`.
const card_h: i32 = 250;
const transit_y: i32 = 46 + card_h + 6;

pub fn draw(c: Canvas, d: ?*const model.Dashboard, st: State) void {
    c.clear(BG);
    header(c, d, st);
    defer tabletId(c, st.tablet_id);
    const dash = d orelse {
        _ = c.text(fonts.t24, 20, 200, "Waiting for data...", 1, DIM);
        return;
    };
    const n = dash.rooms.len;
    const shown = shownRooms(dash.rooms, st.group);
    const ranges = groupRanges(dash, shown, st.page, st.server_now - dash.now);
    for (shown, 0..) |room, i| {
        const r = cardRect(i, n);
        roomCard(c, r, room, st.page[i] % @max(room.metrics.len, 1), dash, st, ranges[i]);
    }
    if (groups(n) > 1) pager(c, groups(n), st.group);
    // No rooms (the public view): the transit boxes take the whole height.
    const ty: i32 = if (n == 0) 46 else transit_y;
    const th: i32 = H - 4 - ty;
    trains(c, dash, st, ty, th);
    district(c, dash, st, ty, th);
}

/// The tablet id at the bottom right, on a black box (the flag show-id,
/// REQ-HOUSE-031).
fn tabletId(c: Canvas, id: []const u8) void {
    if (id.len == 0) return;
    const tw = cv.textWidth(fonts.t16, id, 1);
    c.fill(W - tw - 8, H - 20, tw + 8, 20, BG);
    _ = c.text(fonts.t16, W - tw - 4, H - 18, id, 1, STALE);
}

test "the tablet id shows at the bottom right only with the flag" {
    var px: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &px, .width = W, .height = H, .stride = W };
    const lit = struct {
        fn count(p: []const u32) usize {
            var n: usize = 0;
            for (H - 20..H) |y| for (W - 60..W) |x| {
                if (p[y * W + x] == STALE) n += 1;
            };
            return n;
        }
    };
    draw(c, null, .{ .local_s = 0 });
    try std.testing.expectEqual(@as(usize, 0), lit.count(&px));
    draw(c, null, .{ .local_s = 0, .tablet_id = "aaaa" });
    try std.testing.expect(lit.count(&px) > 0);
}

/// The data status at the top right, in its state colour: "live", the age
/// of old data ("14m old", "3h old", "2d old"), or "offline". It must fit
/// between the auto button and the cog (status_w), so the button does not
/// move (REQ-HOUSE-018).
const status_w: i32 = cog_x - 8 - (marker_x + button_w) - 4;
const Status = struct { text: []const u8, color: u32 };
fn statusText(buf: []u8, data_age_s: ?i64) Status {
    const a = data_age_s orelse return .{ .text = "offline", .color = BAD };
    if (a < 90) return .{ .text = "live", .color = GOOD };
    const m = @divTrunc(a, 60);
    const t = if (m < 60)
        std.fmt.bufPrint(buf, "{d}m old", .{m})
    else if (m < 24 * 60)
        std.fmt.bufPrint(buf, "{d}h old", .{@divTrunc(m, 60)})
    else if (m < 100 * 24 * 60)
        std.fmt.bufPrint(buf, "{d}d old", .{@divTrunc(m, 24 * 60)})
    else
        std.fmt.bufPrint(buf, "old", .{});
    return .{ .text = t catch "old", .color = WARN };
}

test "the status fits between the auto button and the cog" {
    var buf: [16]u8 = undefined;
    try std.testing.expectEqualStrings("live", statusText(&buf, 89).text);
    try std.testing.expectEqualStrings("14m old", statusText(&buf, 14 * 60 + 5).text);
    try std.testing.expectEqualStrings("3h old", statusText(&buf, 3 * 3600 + 5).text);
    try std.testing.expectEqualStrings("2d old", statusText(&buf, 2 * 86400 + 5).text);
    try std.testing.expectEqualStrings("offline", statusText(&buf, null).text);
    var a: i64 = 0;
    while (a < 400 * 86400) : (a += if (a < 7200) 1 else 61) {
        try std.testing.expect(cv.textWidth(fonts.t16, statusText(&buf, a).text, 1) <= status_w);
    }
    try std.testing.expect(cv.textWidth(fonts.t16, statusText(&buf, null).text, 1) <= status_w);
}

fn header(c: Canvas, d: ?*const model.Dashboard, st: State) void {
    var buf: [32]u8 = undefined;
    const day_s: u64 = @intCast(@mod(st.local_s, 86400));
    const hm = std.fmt.bufPrint(&buf, "{d:0>2}:{d:0>2}", .{ @divTrunc(day_s, 3600), @divTrunc(@mod(day_s, 3600), 60) }) catch "";
    const wt = c.text(fonts.t32, 10, 6, hm, 1, TEXT);
    if (d) |dash| {
        _ = c.text(fonts.t24, 10 + wt + 14, 12, dash.date, 1, DIM);
        if (dash.weather) |w| weatherStrip(c, w, dash, st);
    }

    var b2: [16]u8 = undefined;
    const status = statusText(&b2, st.data_age_s);
    // The auto button, an icon only: a play mark while the pages turn, pause
    // bars while they stay (REQ-HOUSE-013). The tap area (hitAutoButton) is
    // larger than the drawing.
    if (st.auto) {
        c.outline(marker_x, 9, button_w, 28, GOOD);
        var r: i32 = 0;
        while (r < 16) : (r += 1) c.fill(marker_x + 14, 15 + r, 1 + @min(r, 15 - r), 1, GOOD);
    } else {
        c.outline(marker_x, 9, button_w, 28, EDGE);
        c.fill(marker_x + 12, 15, 4, 16, DIM);
        c.fill(marker_x + 19, 15, 4, 16, DIM);
    }
    // The status, and the image version under it, between the auto button
    // and the cog (REQ-HOUSE-018).
    const right = cog_x - 8;
    const sw = cv.textWidth(fonts.t16, status.text, 1);
    const sy: i32 = if (st.version.len > 0) 5 else 14;
    _ = c.text(fonts.t16, right - sw, sy, status.text, 1, status.color);
    if (st.version.len > 0) {
        const v = st.version[0..@min(st.version.len, max_version)];
        _ = c.text(fonts.t16, right - cv.textWidth(fonts.t16, v, 1), 24, v, 1, STALE);
    }
    cog(c, cog_x, cog_y, DIM);
}

/// A cog, 20 x 20: a ring with 8 teeth and a hole.
fn cog(c: Canvas, x: i32, y: i32, color: u32) void {
    var py: i32 = 0;
    while (py < 20) : (py += 1) {
        var px: i32 = 0;
        while (px < 20) : (px += 1) {
            const dx: f32 = @as(f32, @floatFromInt(px)) - 9.5;
            const dy: f32 = @as(f32, @floatFromInt(py)) - 9.5;
            const r = @sqrt(dx * dx + dy * dy);
            const a = std.math.atan2(dy, dx) + std.math.pi; // 0 .. 2 pi
            const sector = @mod(a, std.math.pi / 4.0) - std.math.pi / 8.0; // -pi/8 .. pi/8
            const tooth = @abs(sector) < 0.2;
            if ((r >= 3.2 and r <= 7.0) or (tooth and r > 7.0 and r <= 9.8)) c.fill(x + px, y + py, 1, 1, color);
        }
    }
}

/// The weather icon and its tint for a WMO weather code.
fn sky(code: i32, day: bool) struct { icons.Icon, u32 } {
    return switch (code) {
        0, 1 => if (day) .{ icons.clear_day, 0xffc83d } else .{ icons.clear_night, 0xe8e3c0 },
        2 => if (day) .{ icons.partly_day, 0xffd27a } else .{ icons.partly_night, 0xd8d4c0 },
        3 => .{ icons.overcast, 0xc8d0d8 },
        45, 48 => .{ icons.fog, 0xa8b0b8 },
        51, 53, 55, 56, 57 => .{ icons.drizzle, 0x7cc4ff },
        61, 63, 80, 81 => .{ icons.rain, 0x4fa3ff },
        65, 82 => .{ icons.heavy_rain, 0x2f7bff },
        66, 67 => .{ icons.sleet, 0xb0d8ff },
        71, 73, 75, 77, 85, 86 => .{ icons.snow, 0xffffff },
        95, 96, 99 => .{ icons.thunder, 0xffd400 },
        else => .{ icons.overcast, 0xc8d0d8 },
    };
}

fn icon(c: Canvas, ic: icons.Icon, x: i32, y: i32, color: u32) void {
    c.mask(x, y, ic.w, ic.h, ic.a, color);
}

/// Outside: condition icon, temperature, feels / high / low, rain and wind,
/// then sunrise over sunset.
fn weatherStrip(c: Canvas, w: model.Weather, dash: *const model.Dashboard, st: State) void {
    const old = isStale(st.server_now, w.updated, stale_weather);
    const ic, const sky_tint = sky(w.code, w.is_day);
    const tint = if (old) STALE else sky_tint;
    const x0: i32 = 250;
    icon(c, ic, x0 + @divTrunc(40 - @as(i32, ic.w), 2), 3 + @divTrunc(40 - @as(i32, ic.h), 2), tint);
    var tb: [16]u8 = undefined;
    const ts = std.fmt.bufPrint(&tb, "{d:.0}°", .{w.temp}) catch "";
    const tw = c.text(fonts.t32, x0 + 48, 6, ts, 1, if (old) STALE else TEXT);
    const dx = x0 + 48 + tw + 12;
    var b1: [48]u8 = undefined;
    var b2: [48]u8 = undefined;
    const l1 = std.fmt.bufPrint(&b1, "feels {d:.0}°  {d:.0}° ↑ {d:.0}° ↓", .{ w.feels, w.hi, w.lo }) catch "";
    const l2 = std.fmt.bufPrint(&b2, "rain {d}%  wind {d} km/h", .{ w.rain_pct, w.wind_kmh }) catch "";
    _ = c.text(fonts.t16, dx, 5, l1, 1, if (old) STALE else DIM);
    if (old) {
        var ub: [48]u8 = undefined;
        _ = c.text(fonts.t16, dx, 24, lastUpdated(&ub, w.updated, dash.tz_offset_min), 1, WARN);
    } else _ = c.text(fonts.t16, dx, 24, l2, 1, if (w.rain_pct >= 50) 0x7cc4ff else DIM);
    const sx: i32 = 598;
    icon(c, icons.sunrise, sx, 4 + 15 - @as(i32, icons.sunrise.h), if (old) STALE else 0xff9e3d);
    _ = c.text(fonts.t16, sx + 26, 5, w.sunrise, 1, if (old) STALE else TEXT);
    icon(c, icons.sunset, sx, 24 + 16 - @as(i32, icons.sunset.h), if (old) STALE else 0xff7a45);
    _ = c.text(fonts.t16, sx + 26, 24, w.sunset, 1, if (old) STALE else TEXT);
}

fn metricColor(m: []const u8) u32 {
    const eql = std.mem.eql;
    if (eql(u8, m, "temp")) return 0xff9e3d;
    if (eql(u8, m, "humidity")) return 0x4fb3ff;
    if (eql(u8, m, "co2")) return 0xa78bfa;
    if (eql(u8, m, "voc")) return 0x2dd4bf;
    if (eql(u8, m, "pm25")) return 0xf472b6;
    if (eql(u8, m, "pm10")) return 0xd6b98c;
    // The Energy tile (REQ-HOUSE-049).
    if (eql(u8, m, "energy")) return 0xf5c542;
    if (eql(u8, m, "cost")) return 0x8bd450;
    return TEXT;
}

/// 0 good, 1 fair, 2 poor; null for metrics with no air-quality scale.
fn level(m: []const u8, v: f64) ?u2 {
    const eql = std.mem.eql;
    const lim: [2]f64 = if (eql(u8, m, "co2")) .{ 1000, 1500 } else if (eql(u8, m, "voc")) .{ 150, 250 } else if (eql(u8, m, "pm25")) .{ 12, 35 } else if (eql(u8, m, "pm10")) .{ 25, 50 } else return null;
    return if (v < lim[0]) 0 else if (v < lim[1]) 1 else 2;
}

fn fmtValue(buf: []u8, v: ?f64, decimals: u8) []const u8 {
    return fmtPrefixed(buf, v, decimals, "");
}

/// A value with its prefix ("£1.23"). A value of 100 or more has no
/// decimals, so that it fits in the card.
fn fmtPrefixed(buf: []u8, v: ?f64, decimals: u8, prefix: []const u8) []const u8 {
    const x = v orelse return "--";
    const d: u8 = if (@abs(x) >= 100) 0 else decimals;
    return (switch (d) {
        0 => std.fmt.bufPrint(buf, "{s}{d:.0}", .{ prefix, x }),
        1 => std.fmt.bufPrint(buf, "{s}{d:.1}", .{ prefix, x }),
        else => std.fmt.bufPrint(buf, "{s}{d:.2}", .{ prefix, x }),
    }) catch "?";
}

fn roomCard(c: Canvas, r: [4]i32, room: model.Room, page: usize, dash: *const model.Dashboard, st: State, range: ?[2]f64) void {
    const hours = dash.history_hours;
    const x = r[0];
    const y = r[1];
    const w = r[2];
    const h = r[3];
    c.fill(x, y, w, h, CARD);
    c.outline(x, y, w, h, EDGE);
    if (room.metrics.len == 0) {
        _ = c.text(fonts.t16, x + 10, y + 8, room.name, 1, TEXT);
        return;
    }
    const m = room.metrics[page];
    const limit = room.stale_s orelse stale_room;
    const m_old = isStale(st.server_now, readingTime(dash, m), limit);
    const dim: u32 = if (m_old) STALE else DIM;
    _ = c.text(fonts.t16, x + 10, y + 8, room.name, 1, if (m_old) STALE else TEXT);
    // A stale reading is grey everywhere: number, dots, outline and graph.
    const col = if (m_old) STALE else metricColor(m.metric);

    // Page dots, top right.
    for (room.metrics, 0..) |_, i| {
        const dx = x + w - 12 - @as(i32, @intCast(room.metrics.len - 1 - i)) * 9;
        if (i == page) c.fill(dx, y + 12, 5, 5, col) else c.outline(dx, y + 12, 5, 5, dim);
    }

    // The big reading.
    var vb: [32]u8 = undefined;
    const vs = fmtPrefixed(&vb, m.now, m.decimals, m.prefix);
    const stale = isStale(st.server_now, readingTime(dash, m), limit);
    const vcol = if (stale) STALE else col;
    const vw = c.text(fonts.t32, x + 10, y + 20, vs, 2, vcol);
    if (!stale) if (m.now) |v| if (level(m.metric, v)) |l| {
        const word = ([_][]const u8{ "good", "fair", "poor" })[l];
        const lc = ([_]u32{ GOOD, WARN, BAD })[l];
        const bw = cv.textWidth(fonts.t16, word, 1);
        c.fill(x + w - 10 - bw - 14, y + 86, 8, 8, lc);
        _ = c.text(fonts.t16, x + w - 10 - bw, y + 82, word, 1, lc);
    };
    _ = c.text(fonts.t24, x + 10 + vw + 6, y + 20 + 36, m.unit, 1, vcol);
    // The aside (REQ-HOUSE-049): beside the number when it fits, else on
    // its own line under the tray (below).
    const aside_w = cv.textWidth(fonts.t16, m.aside, 1);
    const aside_beside = x + 10 + vw + 6 + aside_w <= x + w - 8;
    if (aside_beside) _ = c.text(fonts.t16, x + 10 + vw + 6, y + 60, m.aside, 1, DIM);
    // The label beside the value. When it does not fit beside the value
    // of each page of the card ("Today so far" on a narrow Energy card),
    // it goes on the name row, at the left of the page dots, on each page.
    // So it does not move when the page turns.
    // With the range switch on the name row, a label that does not fit
    // beside the value goes under the tray (below).
    const label_under = room.ranges and !labelBeside(room, x, w);
    if (labelBeside(room, x, w)) {
        // A little lower under the range switch and its bar.
        _ = c.text(fonts.t16, x + 10 + vw + 6, y + (if (room.ranges) @as(i32, 30) else 24), m.label, 1, dim);
    } else if (label_under) {
        // Below.
    } else {
        const dots_x = x + w - 12 - @as(i32, @intCast(room.metrics.len - 1)) * 9;
        _ = c.text(fonts.t16, dots_x - 8 - cv.textWidth(fonts.t16, m.label, 1), y + 8, m.label, 1, dim);
    }

    // Min and max over the window, with the band of 30d (REQ-HOUSE-055).
    var lo: f64 = std.math.floatMax(f64);
    var hi: f64 = -std.math.floatMax(f64);
    for ([_][]const ?f64{ m.series, m.band_lo, m.band_hi }) |ser| for (ser) |p| if (p) |v| {
        lo = @min(lo, v);
        hi = @max(hi, v);
    };
    var mb: [64]u8 = undefined;
    var b1: [16]u8 = undefined;
    var b2: [16]u8 = undefined;
    if (stale) {
        var ub: [48]u8 = undefined;
        _ = c.text(fonts.t16, x + 10, y + 82, lastUpdated(&ub, readingTime(dash, m), dash.tz_offset_min), 1, WARN);
    } else if (m.note.len > 0 or m.graph_unit.len > 0) {
        // The unit of the graph at the left, "Updated 14:30" at the right
        // (the Energy tile, REQ-HOUSE-049). When both do not fit, the
        // short note ("14:30").
        const uw = c.text(fonts.t16, x + 10, y + 82, m.graph_unit, 1, DIM);
        const space = w - 20 - uw - (if (uw > 0) @as(i32, 12) else 0);
        const note = if (cv.textWidth(fonts.t16, m.note, 1) > space and m.note_short.len > 0) m.note_short else m.note;
        _ = c.text(fonts.t16, x + w - 10 - cv.textWidth(fonts.t16, note, 1), y + 82, note, 1, DIM);
    } else if (lo <= hi) {
        // The window length is on the x axis under the graph.
        const mm = std.fmt.bufPrint(&mb, "{s} ▼  {s} ▲", .{ fmtValue(&b1, lo, m.decimals), fmtValue(&b2, hi, m.decimals) }) catch "";
        _ = c.text(fonts.t16, x + 10, y + 82, mm, 1, DIM);
    }

    // The graph: a gutter on the left for the y labels, a row under it for
    // the x labels, then the tray.
    const tray_y = y + h - 58;
    const gy = y + 101;
    const gh = tray_y - 18 - gy;
    graph(c, x + 8, gy, w - 16, gh, m, range, col, dim, hours, st.server_now - dash.now);

    {
        const rows: i32 = @intCast((room.metrics.len + 1) / 2);
        var ly = tray_y + rows * 19 + 1;
        if (label_under) {
            _ = c.text(fonts.t16, x + 10, ly, m.label, 1, dim);
            ly += 18;
        }
        if (!aside_beside) _ = c.text(fonts.t16, x + 10, ly, m.aside, 1, DIM);
    }

    // The tray: every metric of the room in a fixed slot, two per row. The
    // metric on show gets an outline, so nothing moves when the page turns.
    const cw = @divTrunc(w - 16, 2);
    for (room.metrics, 0..) |o, i| {
        const col_i: i32 = @intCast(i % 2);
        const row_i: i32 = @intCast(i / 2);
        const ox = x + 8 + col_i * cw;
        const oy = tray_y + row_i * 19;
        var ob: [48]u8 = undefined;
        var nb: [16]u8 = undefined;
        // A metric with a tray label (the Energy tile) also shows its unit
        // there, when it fits in the slot: "Usage 4.6 kWh".
        const short = std.fmt.bufPrint(&ob, "{s} {s}", .{ if (o.tray_label.len > 0) o.tray_label else o.label, fmtPrefixed(&nb, o.now, o.decimals, o.prefix) }) catch "";
        var ub: [48]u8 = undefined;
        const long = if (o.tray_label.len > 0 and o.unit.len > 0 and o.now != null)
            std.fmt.bufPrint(&ub, "{s} {s}", .{ short, o.unit }) catch short
        else
            short;
        var vb2: [48]u8 = undefined;
        const bare = if (o.unit.len > 0) std.fmt.bufPrint(&vb2, "{s} {s}", .{ fmtPrefixed(&nb, o.now, o.decimals, o.prefix), o.unit }) catch "" else fmtPrefixed(&nb, o.now, o.decimals, o.prefix);
        // When a tray text with a tray label does not fit, each one shows
        // the value and unit only ("10.1 kWh", "£2.47"): never a value
        // without its unit.
        const s = if (o.tray_label.len > 0 and !trayFits(room, cw - 4 - 17)) bare else long;
        // The dot and outline say which metric; only a fair or poor air
        // reading changes the text color (amber, red).
        const lv: ?u2 = if (o.now) |v| level(o.metric, v) else null;
        const o_old = isStale(st.server_now, readingTime(dash, o), limit);
        const tc: u32 = if (o_old or o.now == null) STALE else if (lv) |l| (if (l == 2) BAD else if (l == 1) WARN else TEXT) else TEXT;
        const oc = if (o_old) STALE else metricColor(o.metric);
        if (i == page) c.outline(ox, oy - 1, cw - 4, 19, oc);
        c.fill(ox + 5, oy + 6, 6, 6, oc);
        _ = c.text(fonts.t16, ox + 15, oy + 1, s, 1, tc);
    }
    if (room.ranges) rangeSwitch(c, x, y, w, room, st, col);
}

// ---- the range switch (REQ-HOUSE-053) -----------------------------------------

const SEG_EDGE: u32 = 0x3a444e;

/// The left x and the width of each drawn segment of the range switch of
/// a card at (x, w). It sits at the top right, at the left of the page
/// dots.
fn rangeSegments(room: model.Room, x: i32, w: i32) [3][2]i32 {
    var out: [3][2]i32 = undefined;
    var total: i32 = 0;
    for (range_names, 0..) |name, i| {
        out[i][1] = cv.textWidth(fonts.t16, name, 1) + 12;
        total += out[i][1];
    }
    const dots_x = x + w - 12 - @as(i32, @intCast(room.metrics.len -| 1)) * 9;
    var cx = dots_x - 10 - total;
    for (&out) |*o| {
        o[0] = cx;
        cx += o[1];
    }
    return out;
}

/// The segment (0: 48h, 1: 7d, 2: 30d) at the tap (tx, ty) on the card
/// at `r`, or null. Each segment has a target of at least range_hit_px
/// by range_hit_px, also when it is drawn smaller. A tap there does not
/// change the metric.
pub fn rangeHit(room: model.Room, r: [4]i32, tx: i32, ty: i32) ?u8 {
    if (!room.ranges) return null;
    if (ty < r[1] or ty >= r[1] + range_hit_px) return null;
    const seg = rangeSegments(room, r[0], r[2]);
    // Three targets of equal width around the middle of the switch.
    const mid = @divTrunc(seg[0][0] + seg[2][0] + seg[2][1], 2);
    const zw = @max(range_hit_px, @divTrunc(seg[2][0] + seg[2][1] - seg[0][0] + 2, 3));
    const left = mid - @divTrunc(3 * zw, 2);
    if (tx < left or tx >= left + 3 * zw or tx >= r[0] + r[2]) return null;
    return @intCast(@divTrunc(tx - left, zw));
}

/// The range switch "48h | 7d | 30d". The segment on show is filled with
/// the metric color. Under it, a bar shrinks over the 5 minutes before
/// the range goes back to 48h.
fn rangeSwitch(c: Canvas, x: i32, y: i32, w: i32, room: model.Room, st: State, col: u32) void {
    const seg = rangeSegments(room, x, w);
    const sy = y + 4;
    const hh = 20;
    for (range_names, 0..) |name, i| {
        const sx = seg[i][0];
        const sw = seg[i][1];
        if (i == st.range) {
            c.fill(sx, sy, sw, hh, col);
            _ = c.text(fonts.t16, sx + 6, sy + 2, name, 1, 0x07090b);
            if (st.range_left) |f| if (i != 0) {
                c.fill(sx, sy + hh + 2, @intFromFloat(@as(f32, @floatFromInt(sw)) * std.math.clamp(f, 0, 1)), 2, col);
            };
        } else _ = c.text(fonts.t16, sx + 6, sy + 2, name, 1, DIM);
        if (i + 1 < range_names.len and i != st.range and i + 1 != st.range) c.fill(sx + sw, sy + 4, 1, hh - 8, SEG_EDGE);
    }
    c.outline(seg[0][0], sy, seg[2][0] + seg[2][1] - seg[0][0], hh, SEG_EDGE);
}

/// The y axis of a graph: round bounds and a round step (1, 2 or 5 x 10^k).
const Axis = struct {
    lo: f64,
    hi: f64,
    step: f64,
    /// Decimals of the labels: 1 when the step is less than 1, 2 when it
    /// is less than 0.1.
    decimals: u8,

    /// At most `max_steps` steps from `lo` to `hi`. The bounds are on the
    /// steps, so the top and bottom lines of the plot have labels.
    fn init(lo: f64, hi: f64, max_steps: f64) Axis {
        const span = @max(hi - lo, 1e-9);
        var step = std.math.pow(f64, 10, @floor(std.math.log10(span / max_steps)));
        var guard: usize = 0;
        while (guard < 8) : (guard += 1) {
            const steps = @ceil(hi / step - 1e-9) - @floor(lo / step + 1e-9);
            if (steps <= max_steps) break;
            const mant = step / std.math.pow(f64, 10, @floor(std.math.log10(step) + 1e-9));
            step *= if (mant < 1.5) 2 else if (mant < 3) 2.5 else 2; // 1, 2, 5, 10
        }
        return .{
            .lo = @floor(lo / step + 1e-9) * step,
            .hi = @ceil(hi / step - 1e-9) * step,
            .step = step,
            .decimals = if (step < 0.1) 2 else if (step < 1) 1 else 0,
        };
    }

    fn label(a: Axis, buf: []u8, v: f64) []const u8 {
        // No "-0" from rounding error.
        const lv = if (@abs(v) < a.step * 1e-6) 0 else v;
        return (switch (a.decimals) {
            0 => std.fmt.bufPrint(buf, "{d:.0}", .{lv}),
            1 => std.fmt.bufPrint(buf, "{d:.1}", .{lv}),
            else => std.fmt.bufPrint(buf, "{d:.2}", .{lv}),
        }) catch "";
    }

    /// The width of the widest label, in t16 pixels.
    fn labelWidth(a: Axis) i32 {
        var wmax: i32 = 0;
        var v = a.lo;
        while (v <= a.hi + a.step * 1e-6) : (v += a.step) {
            var lb: [16]u8 = undefined;
            wmax = @max(wmax, cv.textWidth(fonts.t16, a.label(&lb, v), 1));
        }
        return wmax;
    }
};

/// The gap between the y labels and the plot.
const label_gap: i32 = 4;
/// The smallest space between two y labels, in pixels.
const tick_px: i32 = 24;

/// How many buckets the graph of a series moves left: `late_s` is how long
/// ago the server made the series.
fn seriesShift(n: usize, hours: i32, late_s: i64) usize {
    const bucket_s: i64 = if (n > 0) @divTrunc(@as(i64, hours) * 3600, @as(i64, @intCast(n))) else 1;
    return @intCast(@max(@divTrunc(late_s, @max(bucket_s, 1)), 0));
}

/// seriesShift for the graph of metric `m`. A range of 7d or 30d (its own
/// x labels) has points of `slot_s`.
fn metricShift(m: model.Metric, hours: i32, late_s: i64) usize {
    if (m.x_labels.len == 3) return @intCast(@max(@divTrunc(late_s, @max(m.slot_s, 1)), 0));
    return seriesShift(m.series.len, hours, late_s);
}

/// The lowest and highest value that the graph of the series shows (after
/// the shift), or null when the graph has no line (no data, or fewer than 2
/// points).
fn seriesRange(m: model.Metric, hours: i32, late_s: i64) ?[2]f64 {
    const n = m.series.len;
    if (n < 2) return null;
    const shift = metricShift(m, hours, late_s);
    var lo: f64 = std.math.floatMax(f64);
    var hi: f64 = -std.math.floatMax(f64);
    // The band of 30d is in the range too (REQ-HOUSE-055).
    for ([_][]const ?f64{ m.series, m.band_lo, m.band_hi }) |ser| {
        if (ser.len != n) continue;
        for (ser[@min(shift, n)..]) |p| if (p) |v| {
            lo = @min(lo, v);
            hi = @max(hi, v);
        };
    }
    return if (lo <= hi) .{ lo, hi } else null;
}

/// The data range of the graph of each room card on the screen
/// (REQ-HOUSE-045). The cards that show the same metric at the same time
/// share one range: the lowest and highest value of all of them. So the
/// graphs of two rooms are easy to compare. A card alone on its metric
/// keeps its own range. A card with no data has no range (null) and does
/// not change the range of the other cards. `page` is the metric of each
/// card, as in State.
pub fn graphRanges(dash: *const model.Dashboard, page: [max_rooms]usize, late_s: i64) [max_rooms]?[2]f64 {
    return groupRanges(dash, dash.rooms[0..@min(dash.rooms.len, max_rooms)], page, late_s);
}

/// graphRanges for the cards on show: one group of at most max_rooms
/// rooms (REQ-HOUSE-037).
pub fn groupRanges(dash: *const model.Dashboard, rooms: []const model.Room, page: [max_rooms]usize, late_s: i64) [max_rooms]?[2]f64 {
    const n = @min(rooms.len, max_rooms);
    var own: [max_rooms]?[2]f64 = @splat(null);
    var metric: [max_rooms]?[]const u8 = @splat(null);
    var own_axis: [max_rooms]bool = @splat(false);
    for (rooms[0..n], 0..) |room, i| {
        own_axis[i] = room.own_axis;
        if (room.metrics.len == 0) continue;
        const m = room.metrics[page[i] % room.metrics.len];
        metric[i] = m.metric;
        own[i] = seriesRange(m, dash.history_hours, late_s);
    }
    var out = own;
    for (0..n) |i| {
        var r = own[i] orelse continue;
        // A card with its own axis (the Energy tile) shares with no card
        // (REQ-HOUSE-049).
        if (own_axis[i]) continue;
        for (0..n) |j| {
            if (own_axis[j]) continue;
            const b = own[j] orelse continue;
            if (!std.mem.eql(u8, metric[i].?, metric[j].?)) continue;
            r = .{ @min(r[0], b[0]), @max(r[1], b[1]) };
        }
        out[i] = r;
    }
    return out;
}

test "rangeHit: each segment of the range switch has a target of 44 by 44 px, and other taps are not on it (REQ-HOUSE-053)" {
    const ms = [_]model.Metric{ .{ .metric = "cost", .label = "x", .unit = "", .decimals = 2, .now = null, .series = &.{} }, .{ .metric = "energy", .label = "y", .unit = "kWh", .decimals = 1, .now = null, .series = &.{} } };
    const room: model.Room = .{ .id = "energy-electricity", .name = "Electricity", .metrics = &ms, .ranges = true };
    for ([_]usize{ 1, 3 }) |n| {
        const r = cardRect(n - 1, n);
        const seg = rangeSegments(room, r[0], r[2]);
        // The middle of each drawn segment hits it, also near the top edge
        // of the card and 43 px down.
        for (0..3) |i| {
            const mx = seg[i][0] + @divTrunc(seg[i][1], 2);
            try std.testing.expectEqual(@as(?u8, @intCast(i)), rangeHit(room, r, mx, r[1]));
            try std.testing.expectEqual(@as(?u8, @intCast(i)), rangeHit(room, r, mx, r[1] + range_hit_px - 1));
            try std.testing.expectEqual(@as(?u8, null), rangeHit(room, r, mx, r[1] + range_hit_px));
        }
        // Each target is 44 px wide: 7d is 28 px wide as drawn.
        const mid = seg[1][0] + @divTrunc(seg[1][1], 2);
        try std.testing.expectEqual(@as(?u8, 1), rangeHit(room, r, mid - 21, r[1] + 10));
        try std.testing.expectEqual(@as(?u8, 1), rangeHit(room, r, mid + 21, r[1] + 10));
        // The name, at the left, is not on the switch.
        try std.testing.expectEqual(@as(?u8, null), rangeHit(room, r, r[0] + 20, r[1] + 10));
    }
    // A card with no switch.
    var plain = room;
    plain.ranges = false;
    try std.testing.expectEqual(@as(?u8, null), rangeHit(plain, cardRect(0, 1), 700, 50));
}

test "graphRanges: two cards with one metric share the range of both" {
    const a = [_]?f64{ 18, 19, 20 };
    const b = [_]?f64{ 21, null, 25 };
    const rooms = [_]model.Room{
        .{ .id = "a", .name = "A", .metrics = &.{.{ .metric = "temp", .label = "Temp", .unit = "C", .series = &a }} },
        .{ .id = "b", .name = "B", .metrics = &.{.{ .metric = "temp", .label = "Temp", .unit = "C", .series = &b }} },
    };
    const d: model.Dashboard = .{ .now = 0, .rooms = &rooms };
    const r = graphRanges(&d, .{ 0, 0, 0 }, 0);
    try std.testing.expectEqual([2]f64{ 18, 25 }, r[0].?);
    try std.testing.expectEqual([2]f64{ 18, 25 }, r[1].?);
    try std.testing.expectEqual(@as(?[2]f64, null), r[2]);
}

test "graphRanges: a card alone on its metric keeps its own range" {
    const t1 = [_]?f64{ 18, 20 };
    const t2 = [_]?f64{ 22, 23 };
    const h = [_]?f64{ 40, 60 };
    const ms1 = [_]model.Metric{
        .{ .metric = "temp", .label = "Temp", .unit = "C", .series = &t1 },
        .{ .metric = "humidity", .label = "Humidity", .unit = "%", .series = &h },
    };
    const rooms = [_]model.Room{
        .{ .id = "a", .name = "A", .metrics = &ms1 },
        .{ .id = "b", .name = "B", .metrics = &.{.{ .metric = "temp", .label = "Temp", .unit = "C", .series = &t2 }} },
    };
    const d: model.Dashboard = .{ .now = 0, .rooms = &rooms };
    // Card A shows humidity, card B temperature: nothing to share.
    const r = graphRanges(&d, .{ 1, 0, 0 }, 0);
    try std.testing.expectEqual([2]f64{ 40, 60 }, r[0].?);
    try std.testing.expectEqual([2]f64{ 22, 23 }, r[1].?);
    // The next page: both show temperature, so they share.
    const r2 = graphRanges(&d, .{ 0, 0, 0 }, 0);
    try std.testing.expectEqual([2]f64{ 18, 23 }, r2[0].?);
    try std.testing.expectEqual([2]f64{ 18, 23 }, r2[1].?);
}

test "graphRanges: a card with no data has no range and does not change the others" {
    const a = [_]?f64{ 18, 20 };
    const b = [_]?f64{ 24, 26 };
    const none = [_]?f64{ null, null, null };
    const rooms = [_]model.Room{
        .{ .id = "a", .name = "A", .metrics = &.{.{ .metric = "temp", .label = "Temp", .unit = "C", .series = &a }} },
        .{ .id = "n", .name = "N", .metrics = &.{.{ .metric = "temp", .label = "Temp", .unit = "C", .series = &none }} },
        .{ .id = "b", .name = "B", .metrics = &.{.{ .metric = "temp", .label = "Temp", .unit = "C", .series = &b }} },
    };
    const d: model.Dashboard = .{ .now = 0, .rooms = &rooms };
    const r = graphRanges(&d, .{ 0, 0, 0 }, 0);
    try std.testing.expectEqual([2]f64{ 18, 26 }, r[0].?);
    try std.testing.expectEqual(@as(?[2]f64, null), r[1]);
    try std.testing.expectEqual([2]f64{ 18, 26 }, r[2].?);
    // A room with no metrics has no range.
    const rooms2 = [_]model.Room{
        .{ .id = "a", .name = "A", .metrics = &.{.{ .metric = "temp", .label = "Temp", .unit = "C", .series = &a }} },
        .{ .id = "e", .name = "E", .metrics = &.{} },
    };
    const d2: model.Dashboard = .{ .now = 0, .rooms = &rooms2 };
    const r3 = graphRanges(&d2, .{ 0, 0, 0 }, 0);
    try std.testing.expectEqual([2]f64{ 18, 20 }, r3[0].?);
    try std.testing.expectEqual(@as(?[2]f64, null), r3[1]);
}

test "graphRanges: an Energy card keeps its own range, next to a card with the same metric (REQ-HOUSE-049)" {
    const a = [_]?f64{ 0.1, 0.4 };
    const b = [_]?f64{ 1.5, 3.0 };
    const t = [_]?f64{ 18, 20 };
    const rooms = [_]model.Room{
        .{ .id = "e", .name = "Electricity", .own_axis = true, .metrics = &.{.{ .metric = "energy", .label = "Today", .unit = "kWh", .series = &a }} },
        .{ .id = "g", .name = "Gas", .own_axis = true, .metrics = &.{.{ .metric = "energy", .label = "Today", .unit = "kWh", .series = &b }} },
        .{ .id = "k", .name = "Kitchen", .metrics = &.{.{ .metric = "temp", .label = "Temp", .unit = "C", .series = &t }} },
    };
    const d: model.Dashboard = .{ .now = 0, .rooms = &rooms };
    const r = graphRanges(&d, .{ 0, 0, 0 }, 0);
    try std.testing.expectEqual([2]f64{ 0.1, 0.4 }, r[0].?);
    try std.testing.expectEqual([2]f64{ 1.5, 3.0 }, r[1].?);
    try std.testing.expectEqual([2]f64{ 18, 20 }, r[2].?);
    var buf: [16]u8 = undefined;
    try std.testing.expectEqualStrings("£1.23", fmtPrefixed(&buf, 1.234, 2, "£"));
    try std.testing.expectEqualStrings("£123", fmtPrefixed(&buf, 123.4, 2, "£"));
    try std.testing.expectEqualStrings("12.3", fmtPrefixed(&buf, 12.34, 1, ""));
    try std.testing.expectEqualStrings("0.05", Axis.init(0, 0.3, 8).label(&buf, 0.05));
}

test "graphRanges: only the points that the graph shows count" {
    // 48 h in 4 points: 12 h each. 12 h late: the first point is off the
    // graph.
    const a = [_]?f64{ 5, 18, 19, 20 };
    const rooms = [_]model.Room{
        .{ .id = "a", .name = "A", .metrics = &.{.{ .metric = "temp", .label = "Temp", .unit = "C", .series = &a }} },
    };
    const d: model.Dashboard = .{ .now = 0, .rooms = &rooms };
    try std.testing.expectEqual([2]f64{ 5, 20 }, graphRanges(&d, .{ 0, 0, 0 }, 0)[0].?);
    try std.testing.expectEqual([2]f64{ 18, 20 }, graphRanges(&d, .{ 0, 0, 0 }, 12 * 3600)[0].?);
}

/// A line graph of the series, oldest on the left, in the area (x0, y, w0,
/// h). `range` is the data range of the y axis (graphRanges), before the
/// minimum span and the margin. The y labels are in a gutter on the left, as wide as the widest
/// label. "-48h", "-24h" and "now" are under the plot. `late_s` is how long
/// ago the series was made (the panel may not reach the server): the graph
/// moves left by that much, so it always ends at now. Every time with no
/// data (a gap, or the end after the last reading) gets a hatch. `dim` is
/// the label colour (DIM, or STALE).
fn graph(c: Canvas, x0: i32, y: i32, w0: i32, h: i32, m: model.Metric, range: ?[2]f64, col: u32, dim: u32, hours: i32, late_s: i64) void {
    const n = m.series.len;
    const shift = metricShift(m, hours, late_s);
    const at = struct {
        fn f(series: []const ?f64, sh: usize, i: usize) ?f64 {
            const k = i + sh;
            return if (k < series.len) series[k] else null;
        }
    }.f;

    var axis: ?Axis = null;
    if (range) |rg| {
        var lo = rg[0];
        var hi = rg[1];
        // A minimum span, so a flat reading does not fill the graph with
        // noise.
        const min_span: f64 = m.min_span orelse if (m.decimals > 0) 2.0 else @max(10.0, hi * 0.1);
        // Bars start at 0.
        if (m.bars) {
            lo = @min(lo, 0);
            hi = @max(hi, lo + min_span);
        }
        if (hi - lo < min_span) {
            const mid = (hi + lo) / 2;
            lo = mid - min_span / 2;
            hi = mid + min_span / 2;
        }
        // A small margin, so the line does not sit on the edge of the plot.
        const pad = (hi - lo) * 0.04;
        axis = Axis.init(if (m.bars) lo else lo - pad, hi + pad, @floatFromInt(@max(@divTrunc(h, tick_px), 2)));
    }
    const gutter = if (axis) |a| a.labelWidth() + label_gap else 0;
    const x = x0 + gutter;
    const w = w0 - gutter;

    c.fill(x, y, w, h, 0x07090b);
    xLabels(c, x, y + h + 1, w, hours, dim, m);

    if (m.bars) return bars(c, x, y, w, h, m, shift, axis, col, dim, hours);
    if (m.band_lo.len == n and m.band_hi.len == n and n >= 1) return dayColumns(c, x, y, w, h, m, shift, axis, col, dim);

    // The hatch: each column with no line. A gap is hatched from the last
    // point before it to the first point after it.
    if (n >= 2) {
        var cx: i32 = 0;
        while (cx < w) : (cx += 1) {
            const j: usize = @intCast(@divTrunc(@as(i64, cx) * @as(i64, @intCast(n - 1)), w - 1));
            const xj: i32 = @intCast(@divTrunc(@as(i64, @intCast(j)) * (w - 1), @as(i64, @intCast(n - 1))));
            const here = at(m.series, shift, j) != null;
            const next = j + 1 < n and at(m.series, shift, j + 1) != null;
            const gap = !(here and (next or cx == xj));
            if (gap) {
                var cy: i32 = 0;
                while (cy < h) : (cy += 1) if (@mod(cx + cy, 6) == 0) c.put(x + cx, y + cy, HATCH);
            }
        }
    }

    const long = m.x_labels.len == 3;
    // Vertical guides every 12 h. 7d has a day line at each UK midnight
    // in their place (REQ-HOUSE-055). Point i is at the start of its slot.
    if (hours > 0 and !long) {
        var t: i32 = 12;
        while (t < hours) : (t += 12) c.vdotted(x + @divTrunc(w * t, hours), y, h, 2, GRID);
    }
    if (long and n >= 2) if (m.end_s) |end| {
        const left = end - @as(i64, @intCast(n)) * m.slot_s + @as(i64, @intCast(shift)) * m.slot_s;
        const last = left + @as(i64, @intCast(n - 1)) * m.slot_s;
        for (m.marks) |t| {
            if (t <= left or t >= last) continue;
            c.vdotted(x + @as(i32, @intCast(@divTrunc((t - left) * (w - 1), last - left))), y, h, 3, DAYLINE);
        }
    };

    const a = axis orelse {
        // No data: a dotted mid line and no y labels.
        c.dotted(x, y + @divTrunc(h, 2), w, 2, GRID);
        c.outline(x, y, w, h, EDGE);
        return;
    };
    const ys = struct {
        fn f(v: f64, top: i32, hh: i32, ax: Axis) i32 {
            return top + hh - 1 - @as(i32, @intFromFloat(@round((v - ax.lo) / (ax.hi - ax.lo) * @as(f64, @floatFromInt(hh - 1)))));
        }
    }.f;

    yTicks(c, x, y, w, h, a, dim);

    const fill_col = cv.mix(0x07090b, col, 56);
    var px: ?[2]i32 = null;
    for (0..n) |i| {
        const sx = x + @as(i32, @intCast(@divTrunc(@as(i64, @intCast(i)) * (w - 1), @as(i64, @intCast(n - 1)))));
        const v = at(m.series, shift, i) orelse {
            px = null;
            continue;
        };
        const sy = ys(v, y, h, a);
        if (px) |q| {
            // Fill under the segment, column by column.
            var cx = q[0];
            while (cx <= sx) : (cx += 1) {
                const ty = if (sx == q[0]) sy else q[1] + @divTrunc((sy - q[1]) * (cx - q[0]), sx - q[0]);
                c.fill(cx, ty + 1, 1, y + h - ty - 1, fill_col);
            }
            c.line(q[0], q[1], sx, sy, col);
        } else c.put(sx, sy, col);
        px = .{ sx, sy };
    }
    c.outline(x, y, w, h, EDGE);
    // The marker at the last reading.
    var k = n;
    while (k > 0) {
        k -= 1;
        if (at(m.series, shift, k)) |v| {
            const sx = x + @as(i32, @intCast(@divTrunc(@as(i64, @intCast(k)) * (w - 1), @as(i64, @intCast(n - 1)))));
            const sy = ys(v, y, h, a);
            c.fill(sx - 2, sy - 2, 5, 5, col);
            break;
        }
    }
}

/// The left x of slot `i` of `n` in a plot at (x, w): the bars of the
/// Energy card and the day columns of 30d use the same slots.
fn slotX(i: usize, x: i32, w: i32, n: usize) i32 {
    return x + @as(i32, @intCast(@divTrunc(@as(i64, @intCast(i)) * w, @as(i64, @intCast(n)))));
}

/// The 30d graph of a sensor card (REQ-HOUSE-055): one column for each
/// UK day, in the slots of the Energy card's day bars. A day with a value
/// is a flat band from its minimum to its maximum, with its mean as a
/// short flat line. A day with no value is hatched over its full width.
/// The "now" marker is at the right edge of the last day with a value
/// (today), at the value now.
fn dayColumns(c: Canvas, x: i32, y: i32, w: i32, h: i32, m: model.Metric, shift: usize, axis: ?Axis, col: u32, dim: u32) void {
    const n = m.series.len;
    const at = struct {
        fn f(series: []const ?f64, sh: usize, i: usize) ?f64 {
            const k = i + sh;
            return if (k < series.len) series[k] else null;
        }
    }.f;
    for (0..n) |i| {
        if (at(m.series, shift, i) != null and at(m.band_lo, shift, i) != null and at(m.band_hi, shift, i) != null) continue;
        const bx = slotX(i, x, w, n);
        const bw = slotX(i + 1, x, w, n) - bx;
        var cx: i32 = 0;
        while (cx < bw) : (cx += 1) {
            var cy: i32 = 0;
            while (cy < h) : (cy += 1) if (@mod(bx + cx + cy, 6) == 0) c.put(bx + cx, y + cy, HATCH);
        }
    }
    const a = axis orelse {
        c.dotted(x, y + @divTrunc(h, 2), w, 2, GRID);
        c.outline(x, y, w, h, EDGE);
        return;
    };
    yTicks(c, x, y, w, h, a, dim);
    const ys = struct {
        fn f(v: f64, top: i32, hh: i32, ax: Axis) i32 {
            return top + hh - 1 - @as(i32, @intFromFloat(@round((std.math.clamp(v, ax.lo, ax.hi) - ax.lo) / (ax.hi - ax.lo) * @as(f64, @floatFromInt(hh - 1)))));
        }
    }.f;
    const band_col = cv.mix(0x07090b, col, 80);
    var last: ?[2]i32 = null;
    for (0..n) |i| {
        const mean = at(m.series, shift, i) orelse continue;
        const lo = at(m.band_lo, shift, i) orelse continue;
        const hi = at(m.band_hi, shift, i) orelse continue;
        const bx = slotX(i, x, w, n);
        const bw0 = slotX(i + 1, x, w, n) - bx;
        // A gap of 1 px between columns that are wide enough, as the bars.
        const bw = if (bw0 >= 3) bw0 - 1 else @max(bw0, 1);
        const top = ys(hi, y, h, a);
        c.fill(bx, top, bw, ys(lo, y, h, a) - top + 1, band_col);
        const my = ys(mean, y, h, a);
        c.fill(bx, @min(my, y + h - 2), bw, 2, col);
        last = .{ bx + bw - 1, if (i + 1 == n) ys(m.now orelse mean, y, h, a) else my };
    }
    c.outline(x, y, w, h, EDGE);
    if (last) |p| c.fill(p[0] - 2, p[1] - 2, 5, 5, col);
}

test "30d: a day with no value is hatched over exactly its own slot, and the days touch (REQ-HOUSE-055)" {
    const W0 = 300;
    const H0 = 100;
    var px: [W0 * H0]u32 = undefined;
    const c: Canvas = .{ .pixels = &px, .width = W0, .height = H0, .stride = W0 };
    var mean: [30]?f64 = undefined;
    var lo: [30]?f64 = undefined;
    var hi: [30]?f64 = undefined;
    for (0..30) |i| {
        mean[i] = 20;
        lo[i] = 18;
        hi[i] = 22;
    }
    const gap = 10;
    mean[gap] = null;
    lo[gap] = null;
    hi[gap] = null;
    const m: model.Metric = .{ .metric = "temp", .label = "Temp", .unit = "C", .decimals = 1, .now = 20, .series = &mean, .band_lo = &lo, .band_hi = &hi, .slot_s = 86400, .x_labels = &model.month_x_labels };
    @memset(&px, 0);
    const x0: i32 = 10;
    const w: i32 = 280;
    dayColumns(c, x0, 0, w, H0, m, 0, Axis.init(17, 23, 4), 0xff8800, DIM);
    const band_col = cv.mix(0x07090b, 0xff8800, 80);
    const s0 = slotX(gap, x0, w, 30);
    const s1 = slotX(gap + 1, x0, w, 30);
    // Each column of the missing day has the hatch, and no band.
    var cx = s0;
    while (cx < s1) : (cx += 1) {
        var hatch = false;
        var bandp = false;
        for (1..H0 - 1) |cy| {
            const p = px[@as(usize, @intCast(cy)) * W0 + @as(usize, @intCast(cx))];
            hatch = hatch or p == HATCH;
            bandp = bandp or p == band_col;
        }
        try std.testing.expect(hatch and !bandp);
    }
    // The days before and after it: band, no hatch, up to the slot edge
    // (the last column of a day is its gap of 1 px).
    for ([_][2]i32{ .{ slotX(gap - 1, x0, w, 30), s0 - 1 }, .{ s1, slotX(gap + 2, x0, w, 30) - 1 } }) |span| {
        var k = span[0];
        while (k < span[1]) : (k += 1) {
            var hatch = false;
            var bandp = false;
            for (1..H0 - 1) |cy| {
                const p = px[@as(usize, @intCast(cy)) * W0 + @as(usize, @intCast(k))];
                hatch = hatch or p == HATCH;
                bandp = bandp or p == band_col;
            }
            try std.testing.expect(bandp and !hatch);
        }
    }
}

test "7d: a gap is hatched from the last point before it to the first point after it" {
    // The full width: a point each 4.5 px.
    const W0 = 760;
    const H0 = 60;
    var px: [W0 * H0]u32 = undefined;
    const c: Canvas = .{ .pixels = &px, .width = W0, .height = H0, .stride = W0 };
    var ser: [168]?f64 = undefined;
    for (&ser, 0..) |*p, i| p.* = 20 + @as(f64, @floatFromInt(i % 5)) / 10;
    for (50..60) |i| ser[i] = null;
    const m: model.Metric = .{ .metric = "temp", .label = "Temp", .unit = "C", .decimals = 1, .now = 20, .series = &ser, .slot_s = 3600, .x_labels = &model.week_x_labels };
    @memset(&px, 0);
    graph(c, 0, 0, W0, H0 - 18, m, .{ 19, 21 }, 0xff8800, DIM, 48, 0);
    // Find the plot: the hatch must start right after point 49 and stop at
    // point 60, with the fill on both sides.
    var first: ?usize = null;
    var last: usize = 0;
    for (0..W0) |cx| {
        var hatch = false;
        for (1..H0 - 19) |cy| hatch = hatch or px[cy * W0 + cx] == HATCH;
        if (hatch) {
            if (first == null) first = cx;
            last = cx;
        }
    }
    const fill_col = cv.mix(0x07090b, 0xff8800, 56);
    // Next to the hatch on both sides: the fill under the line, no black
    // column.
    for ([_]usize{ first.? - 1, last + 1 }) |cx| {
        var fill = false;
        for (1..H0 - 19) |cy| fill = fill or px[cy * W0 + cx] == fill_col or px[cy * W0 + cx] == 0xff8800;
        try std.testing.expect(fill);
    }
}

/// True when each tray text with a tray label ("Usage 10.1 kWh") fits in
/// `room_px`.
fn trayFits(room: model.Room, room_px: i32) bool {
    for (room.metrics) |o| {
        if (o.tray_label.len == 0) continue;
        var nb: [16]u8 = undefined;
        var ob: [48]u8 = undefined;
        const v = fmtPrefixed(&nb, o.now, o.decimals, o.prefix);
        const t = if (o.unit.len > 0 and o.now != null)
            std.fmt.bufPrint(&ob, "{s} {s} {s}", .{ o.tray_label, v, o.unit }) catch ""
        else
            std.fmt.bufPrint(&ob, "{s} {s}", .{ o.tray_label, v }) catch "";
        if (cv.textWidth(fonts.t16, t, 1) > room_px) return false;
    }
    return true;
}

/// True when the label of each page of the card fits beside its value.
fn labelBeside(room: model.Room, x: i32, w: i32) bool {
    for (room.metrics) |o| {
        var b: [32]u8 = undefined;
        const vw = cv.textWidth(fonts.t32, fmtPrefixed(&b, o.now, o.decimals, o.prefix), 2);
        if (x + 10 + vw + 6 + cv.textWidth(fonts.t16, o.label, 1) > x + w - 4) return false;
    }
    return true;
}

/// The bars of a graph (`Metric.bars`): one bar for each point, from 0,
/// in the area (x, y, w, h). A missing point gets the hatch, not a bar.
/// A faint dotted line at each time of `m.marks` (each UK midnight of the
/// Energy tile, REQ-HOUSE-049). The newest bar gets the marker.
fn bars(c: Canvas, x: i32, y: i32, w: i32, h: i32, m: model.Metric, shift: usize, axis: ?Axis, col: u32, dim: u32, hours: i32) void {
    const n = m.series.len;
    const slot = slotX;
    const at = struct {
        fn f(series: []const ?f64, sh: usize, i: usize) ?f64 {
            const k = i + sh;
            return if (k < series.len) series[k] else null;
        }
    }.f;
    if (n == 0) return;
    for (0..n) |i| {
        if (at(m.series, shift, i) != null) continue;
        const bx = slot(i, x, w, n);
        const bw = slot(i + 1, x, w, n) - bx;
        var cx: i32 = 0;
        while (cx < bw) : (cx += 1) {
            var cy: i32 = 0;
            while (cy < h) : (cy += 1) if (@mod(bx + cx + cy, 6) == 0) c.put(bx + cx, y + cy, HATCH);
        }
    }
    // The marks: a time maps to its place in the window of the bars.
    if (m.end_s) |end| {
        const span: i64 = @as(i64, @intCast(n)) * m.slot_s;
        const left = end - span + @as(i64, @intCast(shift)) * m.slot_s;
        var b1: [16]u8 = undefined;
        var b2: [16]u8 = undefined;
        const xl = xLabelText(m, hours, &b1, &b2);
        for (m.marks) |t| {
            if (t <= left or t >= left + span) continue;
            if (m.marks_faint) {
                // A day line of 7d: faint, no label.
                c.vdotted(x + @as(i32, @intCast(@divTrunc((t - left) * w, span))), y, h, 3, DAYLINE);
                continue;
            }
            // Brighter than the grid, with "00:00" under the axis when
            // it does not touch the labels there.
            const mx = x + @as(i32, @intCast(@divTrunc((t - left) * w, span)));
            c.vdotted(mx, y, h, 3, MIDNIGHT);
            c.fill(mx, y + h, 1, 3, dim);
            const tw = cv.textWidth(fonts.t16, "00:00", 1);
            const lx = mx - @divTrunc(tw, 2);
            const left_w = cv.textWidth(fonts.t16, xl[0], 1);
            const mid_w = cv.textWidth(fonts.t16, xl[1], 1);
            const mid_x = x + @divTrunc(w - mid_w, 2);
            const now_x = x + w - cv.textWidth(fonts.t16, xl[2], 1);
            const gap = 6;
            const clear = lx >= x + left_w + gap and lx + tw + gap <= now_x and (lx + tw + gap <= mid_x or lx >= mid_x + mid_w + gap);
            if (clear) _ = c.text(fonts.t16, lx, y + h + 1, "00:00", 1, dim);
        }
    }
    const a = axis orelse {
        c.dotted(x, y + @divTrunc(h, 2), w, 2, GRID);
        c.outline(x, y, w, h, EDGE);
        return;
    };
    yTicks(c, x, y, w, h, a, dim);
    const ys = struct {
        fn f(v: f64, top: i32, hh: i32, ax: Axis) i32 {
            return top + hh - 1 - @as(i32, @intFromFloat(@round((std.math.clamp(v, ax.lo, ax.hi) - ax.lo) / (ax.hi - ax.lo) * @as(f64, @floatFromInt(hh - 1)))));
        }
    }.f;
    const base = ys(@max(a.lo, 0), y, h, a);
    var last: ?[2]i32 = null;
    for (0..n) |i| {
        const v = at(m.series, shift, i) orelse continue;
        const bx = slot(i, x, w, n);
        const bw0 = slot(i + 1, x, w, n) - bx;
        // A gap of 1 px between bars that are wide enough.
        const bw = if (bw0 >= 3) bw0 - 1 else @max(bw0, 1);
        const top = ys(v, y, h, a);
        c.fill(bx, top, bw, @max(base - top + 1, 1), col);
        last = .{ bx + @divTrunc(bw, 2), top };
    }
    c.outline(x, y, w, h, EDGE);
    if (last) |p| c.fill(p[0] - 2, p[1] - 2, 5, 5, col);
}

/// The x axis under a graph: "-48h" at the left, "-24h" in the middle and
/// "now" at the right, from the dashboard's history length.
fn xLabels(c: Canvas, x: i32, y: i32, w: i32, hours: i32, dim: u32, m: model.Metric) void {
    var b1: [16]u8 = undefined;
    var b2: [16]u8 = undefined;
    const l = xLabelText(m, hours, &b1, &b2);
    _ = c.text(fonts.t16, x, y, l[0], 1, dim);
    _ = c.text(fonts.t16, x + w - cv.textWidth(fonts.t16, l[2], 1), y, l[2], 1, dim);
    _ = c.text(fonts.t16, x + @divTrunc(w - cv.textWidth(fonts.t16, l[1], 1), 2), y, l[1], 1, dim);
}

/// The x labels: the metric's own (7d, 30d), or "-48h", "-24h", "now".
fn xLabelText(m: model.Metric, hours: i32, b1: *[16]u8, b2: *[16]u8) [3][]const u8 {
    if (m.x_labels.len == 3) return .{ m.x_labels[0], m.x_labels[1], m.x_labels[2] };
    const left = std.fmt.bufPrint(b1, "-{d}h", .{hours}) catch "";
    const mid = if (@mod(hours, 2) == 0 and hours > 0) std.fmt.bufPrint(b2, "-{d}h", .{@divTrunc(hours, 2)}) catch "" else "";
    return .{ left, mid, "now" };
}

/// A dotted grid line and a label at each step of the axis. The labels are
/// right-aligned against the plot and centred on their lines. The top and
/// bottom labels stay inside the height of the plot.
fn yTicks(c: Canvas, x: i32, y: i32, w: i32, h: i32, a: Axis, dim: u32) void {
    const px_per = @as(f64, @floatFromInt(h - 1)) / (a.hi - a.lo);
    var v = a.lo;
    while (v <= a.hi + a.step * 1e-6) : (v += a.step) {
        const ty = y + h - 1 - @as(i32, @intFromFloat(@round((v - a.lo) * px_per)));
        if (ty > y and ty < y + h - 1) c.dotted(x, ty, w, 2, GRID);
        var lb: [16]u8 = undefined;
        const s = a.label(&lb, v);
        const lw = cv.textWidth(fonts.t16, s, 1);
        const ly = std.math.clamp(ty - 7, y, y + h - 14);
        _ = c.text(fonts.t16, x - label_gap - lw, ly, s, 1, dim);
    }
}

fn trains(c: Canvas, dash: *const model.Dashboard, st: State, y: i32, h: i32) void {
    const t = dash.transit;
    const old = isStale(st.server_now, t.departures_updated, stale_departures);
    const x: i32 = 4;
    const w: i32 = trains_w;
    c.fill(x, y, w, h, CARD);
    c.outline(x, y, w, h, EDGE);
    const dim: u32 = if (old) STALE else DIM;
    // The heading is t24, to read from across the room. Stale: the "last
    // updated" line (t16) is at the right, so the station name gets the
    // space that remains.
    var ub: [48]u8 = undefined;
    const us = if (old) lastUpdated(&ub, t.departures_updated, dash.tz_offset_min) else "";
    const us_w = cv.textWidth(fonts.t16, us, 1);
    const title_w = w - 20 - (if (old) us_w + 12 else 0);
    const fit: usize = @intCast(@max(@divTrunc(title_w, fonts.t24.w) - 12, 1));
    var hb: [64]u8 = undefined;
    var sb: [40]u8 = undefined;
    const title = std.fmt.bufPrint(&hb, "Trains from {s}", .{clip(&sb, t.station, @min(fit, sb.len))}) catch "Trains";
    _ = c.text(fonts.t24, x + 10, y + 3, title, 1, dim);
    if (old) _ = c.text(fonts.t16, x + w - 10 - us_w, y + 8, us, 1, WARN);
    const fg: u32 = if (old) STALE else TEXT;
    // Departed trains go, by the panel's clock: stale data can be hours old.
    // Stale: the booked times only (the expected times and statuses are out
    // of date), under a line that says so.
    const now_min: i32 = @intCast(@divTrunc(@mod(st.local_s, 86400), 60));
    if (old) _ = c.text(fonts.t16, x + 10, y + 29, "Showing timetabled departures", 1, STALE);
    const top: i32 = if (old) y + 47 else y + 29;
    // 5 rows under the room cards (4 when stale), and more in the public
    // view. The house config asks for 4 departures.
    const max_rows: i32 = @divTrunc(y + h - 4 - top, row_h);
    var row: i32 = 0;
    for (t.departures) |dep| {
        if (row >= max_rows) break;
        const due = (if (old) hhmm(dep.sched) else hhmm(if (dep.exp.len > 0) dep.exp else dep.sched) orelse hhmm(dep.sched)) orelse continue;
        var ahead = due - now_min;
        if (ahead < -720) ahead += 1440;
        if (ahead > 720) ahead -= 1440;
        if (ahead < 0) continue;
        const ry = top + row * row_h;
        row += 1;
        // The time is t28, a little larger than the t24 destination and
        // status. All text in the row is on one baseline (base_*).
        _ = c.text(fonts.t28, x + 10, ry, dep.sched, 1, fg);
        var db: [24]u8 = undefined;
        const dest = clip(&db, dep.dest, 19);
        _ = c.text(fonts.t24, x + 90, ry + base_28 - base_24, dest, 1, fg);
        if (dep.plat.len > 0) {
            var pb: [8]u8 = undefined;
            _ = c.text(fonts.t16, x + 334, ry + base_28 - base_16, std.fmt.bufPrint(&pb, "P{s}", .{dep.plat}) catch "", 1, dim);
        }
        if (!old) {
            const sc: u32 = if (std.mem.eql(u8, dep.status, "On time")) GOOD else if (std.mem.eql(u8, dep.status, "Cancelled")) BAD else WARN;
            _ = c.text(fonts.t24, x + 380, ry + base_28 - base_24, dep.status, 1, sc);
        }
    }
    if (row == 0) _ = c.text(fonts.t24, x + 10, top + 12, "No departures", 1, dim);
}

/// The height of a row with a t28 train time: a departure row, or a row of
/// a District direction page.
const row_h: i32 = 28;
/// The baseline of each font: the row of the bottom of a capital letter,
/// from the top of the glyph. Text of two sizes in one row uses these to
/// sit on one baseline.
const base_16: i32 = 11;
const base_20: i32 = 15;
const base_24: i32 = 18;
const base_28: i32 = 21;

test "the baseline of each font is the bottom of its capital H" {
    const Case = struct { font: cv.Font, base: i32 };
    for ([_]Case{
        .{ .font = fonts.t16, .base = base_16 },
        .{ .font = fonts.t20, .base = base_20 },
        .{ .font = fonts.t24, .base = base_24 },
        .{ .font = fonts.t28, .base = base_28 },
    }) |k| {
        var px: [32 * 32]u32 = @splat(0);
        const c: Canvas = .{ .pixels = &px, .width = 32, .height = 32, .stride = 32 };
        _ = c.text(k.font, 0, 0, "H", 1, 1);
        var bottom: i32 = -1;
        for (0..32) |y| for (0..32) |x| {
            if (px[y * 32 + x] == 1) bottom = @intCast(y);
        };
        try std.testing.expectEqual(k.base, bottom);
    }
}

/// "17:42" -> minutes into the day.
fn hhmm(s: []const u8) ?i32 {
    if (s.len != 5 or s[2] != ':') return null;
    const hh = std.fmt.parseInt(i32, s[0..2], 10) catch return null;
    const mm = std.fmt.parseInt(i32, s[3..5], 10) catch return null;
    return hh * 60 + mm;
}

const trains_w: i32 = 500;
const district_x: i32 = 4 + trains_w + 6;

/// The District box. It has pages, like a room card (REQ-HOUSE-011):
///
///   0      the status, the full reason (paged every 4 s when it is too
///          long for the space), then one line per direction at the bottom
///   1, 2   one direction: the next trains, with the clock time of each
///
/// Dots in the title bar show the page. A tap shows the next page.
fn district(c: Canvas, dash: *const model.Dashboard, st: State, y: i32, h: i32) void {
    const tube = dash.transit.tube;
    const line_old = isStale(st.server_now, dash.transit.line_updated, stale_line);
    const tube_old = isStale(st.server_now, dash.transit.tube_updated, stale_tube);
    const x: i32 = district_x;
    const w: i32 = W - 4 - x;
    const pages = districtPages(dash);
    const pg = st.district % pages;
    // A direction page shows the tube data only, so only the tube data can
    // make it stale.
    const old = if (pg == 0) line_old or tube_old else tube_old;
    c.fill(x, y, w, h, CARD);
    c.outline(x, y, w, h, EDGE);
    c.fill(x, y, w, bar_h, if (old) STALE_BG else DISTRICT);
    // The line name in t24, to read from across the room, then the station
    // in t16, cut to end before the page dots.
    const tc: u32 = if (old) STALE else 0xffffff;
    const lw = c.text(fonts.t24, x + 8, y + 2, "District", 1, tc);
    if (tube) |t| {
        const sx = x + 8 + lw + 8;
        const dots_x = x + w - 12 - @as(i32, @intCast(pages - 1)) * 9;
        const fit = @divTrunc(dots_x - 8 - sx, fonts.t16.w);
        var sb: [40]u8 = undefined;
        if (fit >= 4) _ = c.text(fonts.t16, sx, y + 8, clip(&sb, t.station, @min(@as(usize, @intCast(fit)), sb.len)), 1, tc);
    }

    // Page dots, top right, as on a room card.
    if (pages > 1) for (0..pages) |i| {
        const dx = x + w - 12 - @as(i32, @intCast(pages - 1 - i)) * 9;
        if (i == pg) c.fill(dx, y + 12, 5, 5, if (old) STALE else 0xffffff) else c.outline(dx, y + 12, 5, 5, if (old) STALE else DOT_OFF);
    };

    if (pg == 0) districtStatus(c, dash, st, x, y, w, h) else districtDir(c, dash, st, tube.?.dirs[pg - 1], x, y, w, h);
}

/// The height of the District title bar: room for the t24 line name.
const bar_h: i32 = 28;
/// A direction line on District page 0: a t24 label, and a gap for the
/// dotted line above it.
const dir_h: i32 = 27;

/// An empty page dot on the District green.
const DOT_OFF: u32 = 0x8fc7a0;

/// District page 0: the status, the reason, one line per direction.
fn districtStatus(c: Canvas, dash: *const model.Dashboard, st: State, x: i32, y: i32, w: i32, h: i32) void {
    const line = dash.transit.line;
    const tube = dash.transit.tube;
    const now_s = st.local_s;
    const line_old = isStale(st.server_now, dash.transit.line_updated, stale_line);
    const tube_old = isStale(st.server_now, dash.transit.tube_updated, stale_tube);
    const old = line_old or tube_old;
    // The older of the two sources.
    const since: ?i64 = if (line_old and tube_old)
        (if (dash.transit.line_updated) |a| (if (dash.transit.tube_updated) |b| @min(a, b) else null) else null)
    else if (line_old) dash.transit.line_updated else if (tube_old) dash.transit.tube_updated else null;
    const dim: u32 = if (old) STALE else DIM;

    const dirs: []const model.TubeDir = if (tube) |t| t.dirs[0..@min(t.dirs.len, 2)] else &.{};
    const dirs_y = y + h - 2 - @as(i32, @intCast(dirs.len)) * dir_h;
    const ry: i32 = y + bar_h + 5;
    const per: usize = @intCast(@divTrunc(w - 16, 8));
    if (line) |l| {
        // TfL severity 10 = Good Service.
        const sc: u32 = if (old) STALE else if (l.severity == 10) GOOD else if (l.severity >= 6) WARN else BAD;
        c.fill(x + 8, ry + 5, 6, 6, sc);
        _ = c.text(fonts.t16, x + 20, ry, l.status, 1, sc);
        if (old) {
            var ub: [48]u8 = undefined;
            _ = c.text(fonts.t16, x + 8, ry + 20, lastUpdated(&ub, since, dash.tz_offset_min), 1, WARN);
            if (tube_old) _ = c.text(fonts.t16, x + 8, ry + 38, "Showing timetabled departures", 1, STALE);
        } else if (l.reason) |raw| if (l.severity != 10) {
            const reason = stripLinePrefix(raw, l.name);
            const fit: usize = @intCast(@max(@divTrunc(dirs_y - (ry + 20), 18), 1));
            const total = countLines(reason, per);
            const pages = (total + fit - 1) / fit;
            const pg: usize = if (pages > 1) @intCast(@mod(@divTrunc(now_s, 4), @as(i64, @intCast(pages)))) else 0;
            if (pages > 1) {
                var pb: [16]u8 = undefined;
                const ps = std.fmt.bufPrint(&pb, "{d}/{d}", .{ pg + 1, pages }) catch "";
                _ = c.text(fonts.t16, x + w - 8 - cv.textWidth(fonts.t16, ps, 1), ry, ps, 1, dim);
            }
            _ = wrapped(c, x + 8, ry + 20, per, reason, pg * fit, fit);
        };
    } else {
        _ = c.text(fonts.t16, x + 8, ry, "No status", 1, dim);
    }

    for (dirs, 0..) |d, i| {
        const dy = dirs_y + @as(i32, @intCast(i)) * dir_h;
        c.dotted(x + 8, dy - 2, w - 16, 2, GRID);
        // The direction label in t24, to read from across the room. The
        // times stay t16, on the same baseline, as the platform does in a
        // departure row.
        // Right-aligned: "4  7  14 min". The minutes are t20, a little
        // larger than "min" (t16), on the baseline of the label. Live times
        // have a small green dot at the top right. Timetable times have
        // none.
        const base = dy + 1 + base_24;
        var tr: [3]Train = undefined;
        const nt = nextTrains(d, st.server_now, tube_old, false, &tr);
        var tx = x + w - 8;
        if (nt == 0) {
            tx -= 16;
            _ = c.text(fonts.t16, tx, base - base_16, "--", 1, dim);
        } else {
            tx -= 24;
            _ = c.text(fonts.t16, tx, base - base_16, "min", 1, dim);
            tx -= 8;
            var k = nt;
            while (k > 0) {
                k -= 1;
                var nb: [8]u8 = undefined;
                const ns = minutes(&nb, tr[k].at, st.server_now);
                const nw = cv.textWidth(fonts.t20, ns, 1);
                tx -= nw + 4;
                _ = c.text(fonts.t20, tx, base - base_20, ns, 1, if (old) STALE else TEXT);
                if (tr[k].live and !old) c.fill(tx + nw, base - 13, 3, 3, GOOD);
                tx -= 10;
            }
        }
        // The direction label in t24, to read from across the room. It is
        // cut to end before the times (the arrow is 3 bytes).
        var lb: [64]u8 = undefined;
        var cb: [24]u8 = undefined;
        const fit = @divTrunc(tx - 4 - (x + 8), fonts.t24.w) + 2;
        _ = c.text(fonts.t24, x + 8, dy + 1, clip(&cb, dirLabel(&lb, d), @intCast(std.math.clamp(fit, 3, 20))), 1, dim);
    }
}

/// District pages 1 and 2: one direction, a train on each row. A row has
/// the clock time, "live" or "timetable", and the minutes until the train.
/// Stale: the timetable only, in grey, under the "last updated" line.
fn districtDir(c: Canvas, dash: *const model.Dashboard, st: State, d: model.TubeDir, x: i32, y: i32, w: i32, h: i32) void {
    const old = isStale(st.server_now, dash.transit.tube_updated, stale_tube);
    const dim: u32 = if (old) STALE else DIM;
    const fg: u32 = if (old) STALE else TEXT;
    var lb: [64]u8 = undefined;
    var cb: [40]u8 = undefined;
    // The direction label in t24, to read from across the room. 22
    // characters fill the box (the arrow is 3 bytes).
    _ = c.text(fonts.t24, x + 8, y + bar_h + 1, clip(&cb, dirLabel(&lb, d), 24), 1, fg);
    // 4 rows under the room cards (3 when stale).
    var top = y + bar_h + 26;
    if (old) {
        var ub: [48]u8 = undefined;
        _ = c.text(fonts.t16, x + 8, top - 2, lastUpdated(&ub, dash.transit.tube_updated, dash.tz_offset_min), 1, WARN);
        top += 16;
    }
    var tr: [16]Train = undefined;
    const max_rows: usize = @intCast(std.math.clamp(@divTrunc(y + h - 4 - top, row_h), 0, tr.len));
    const nt = nextTrains(d, st.server_now, old, true, tr[0..max_rows]);
    if (nt == 0) {
        _ = c.text(fonts.t24, x + 8, top, "No trains", 1, dim);
        return;
    }
    for (tr[0..nt], 0..) |t, i| {
        const ry = top + @as(i32, @intCast(i)) * row_h;
        if (i > 0) c.dotted(x + 8, ry - 2, w - 16, 2, GRID);
        // The clock time, in local time.
        const ls: u64 = @intCast(@mod(t.at + @as(i64, dash.tz_offset_min) * 60, 86400));
        var hb: [8]u8 = undefined;
        const hm = std.fmt.bufPrint(&hb, "{d:0>2}:{d:0>2}", .{ @divTrunc(ls, 3600), @divTrunc(@mod(ls, 3600), 60) }) catch "";
        // The clock time and the minutes are t28, a little larger than
        // before, on one baseline with "live" or "timetable" (t16).
        _ = c.text(fonts.t28, x + 8, ry, hm, 1, fg);
        _ = c.text(fonts.t16, x + 86, ry + base_28 - base_16, if (t.live) "live" else "timetable", 1, if (t.live and !old) GOOD else dim);
        var nb: [8]u8 = undefined;
        const ns = minutes(&nb, t.at, st.server_now);
        var mb: [16]u8 = undefined;
        const ms = if (std.mem.eql(u8, ns, "due")) ns else std.fmt.bufPrint(&mb, "{s} min", .{ns}) catch ns;
        _ = c.text(fonts.t28, x + w - 8 - cv.textWidth(fonts.t28, ms, 1), ry, ms, 1, fg);
    }
}

const Train = struct { at: i64, live: bool };

/// "→ Upminster": the direction, not a destination. Trains in one direction
/// go to different places, and TfL destinations are often wrong or blank.
fn dirLabel(buf: []u8, d: model.TubeDir) []const u8 {
    const arrow: []const u8 = if (std.mem.startsWith(u8, d.name, "East") or std.mem.startsWith(u8, d.name, "North")) "→" else "←";
    return std.fmt.bufPrint(buf, "{s} {s}", .{ arrow, if (d.label.len > 0) d.label else d.name }) catch "";
}

/// The next trains of a direction, up to out.len. Fresh: the live and
/// timetable trains from the server. With `fill`, timetable times after the
/// last of them fill the rest. Stale: the live predictions are out of date,
/// so the timetable only.
fn nextTrains(d: model.TubeDir, now: i64, old: bool, fill: bool, out: []Train) usize {
    var n: usize = 0;
    var last: i64 = 0;
    if (!old) for (d.trains) |tr| {
        if (n == out.len) return n;
        if (tr.at < now - 30) continue;
        out[n] = .{ .at = tr.at, .live = tr.live };
        last = tr.at;
        n += 1;
    };
    if (!old and !fill) return n;
    for (d.schedule) |at| {
        if (n == out.len) break;
        if (at < now or at <= last + 60) continue;
        out[n] = .{ .at = at, .live = false };
        n += 1;
    }
    return n;
}

/// Whole minutes until `at`, counted down by the panel's clock, or "due".
fn minutes(buf: []u8, at: i64, now: i64) []const u8 {
    const m = @divFloor(@max(at - now, 0), 60);
    return if (m <= 0) "due" else std.fmt.bufPrint(buf, "{d}", .{m}) catch "?";
}

/// "District Line: Minor delays ..." -> "Minor delays ...": the box title
/// already names the line.
fn stripLinePrefix(s: []const u8, name: []const u8) []const u8 {
    var r = std.mem.trim(u8, s, " ");
    if (std.mem.startsWith(u8, r, name)) {
        r = r[name.len..];
        if (std.mem.startsWith(u8, r, " Line")) r = r[5..];
        if (std.mem.startsWith(u8, r, " line")) r = r[5..];
        if (std.mem.startsWith(u8, r, ":")) r = r[1..];
    }
    return std.mem.trim(u8, r, " ");
}

/// The next line of word-wrapped text: how many bytes it uses.
fn nextCut(rest: []const u8, per: usize) usize {
    var cut: usize = @min(rest.len, per);
    if (cut < rest.len) {
        if (std.mem.lastIndexOfScalar(u8, rest[0..cut], ' ')) |sp| cut = sp;
    }
    return cut;
}

fn countLines(s: []const u8, per: usize) usize {
    var rest = std.mem.trim(u8, s, " ");
    var n: usize = 0;
    while (rest.len > 0) : (n += 1) rest = std.mem.trimStart(u8, rest[nextCut(rest, per)..], " ");
    return n;
}

/// Word-wrapped t16 text: skips `skip` lines, draws up to `max`. Returns the
/// y below it.
fn wrapped(c: Canvas, x: i32, y: i32, per: usize, s: []const u8, skip: usize, max: usize) i32 {
    var rest = std.mem.trim(u8, s, " ");
    var yy = y;
    var n: usize = 0;
    while (rest.len > 0 and n < skip + max) : (n += 1) {
        const cut = nextCut(rest, per);
        if (n >= skip) {
            _ = c.text(fonts.t16, x, yy, rest[0..cut], 1, DIM);
            yy += 18;
        }
        rest = std.mem.trimStart(u8, rest[cut..], " ");
    }
    return yy;
}

fn clip(buf: []u8, s: []const u8, n: usize) []const u8 {
    if (s.len <= n) return s;
    const k = @min(n - 1, buf.len - 3);
    @memcpy(buf[0..k], s[0..k]);
    buf[k] = '.';
    return buf[0 .. k + 1];
}

test "more rooms than fit: groups of 3 cards, a pager, and auto mode shows each group" {
    const m: model.Metric = .{ .metric = "temp", .label = "Temp", .unit = "C" };
    const h: model.Metric = .{ .metric = "humidity", .label = "Humidity", .unit = "%" };
    var rooms: [7]model.Room = undefined;
    for (&rooms) |*r| r.* = .{ .id = "x", .name = "x", .metrics = &.{ m, h } };
    try std.testing.expectEqual(@as(usize, 1), groups(0));
    try std.testing.expectEqual(@as(usize, 1), groups(3));
    try std.testing.expectEqual(@as(usize, 3), groups(7));
    try std.testing.expectEqual(@as(usize, 3), shownRooms(&rooms, 0).len);
    try std.testing.expectEqual(@as(usize, 1), shownRooms(&rooms, 2).len);
    try std.testing.expectEqual(@as(usize, 3), shownRooms(&rooms, 3).len);
    // The last group keeps the width of a full row, and the pager is
    // between the cards and the transit row.
    try std.testing.expectEqual(cardRect(0, 3)[2], cardRect(0, 7)[2]);
    const pr = pagerRect();
    try std.testing.expect(cardRect(0, 7)[1] + cardRect(0, 7)[3] <= pr[1]);
    try std.testing.expect(pr[1] + pr[3] <= transit_y);
    // Auto mode: each group in turn, then the next kind.
    const d: model.Dashboard = .{ .now = 0, .rooms = &rooms };
    var page: [max_rooms]usize = @splat(0);
    autoPages(&d, 1, &page);
    try std.testing.expectEqual(@as(usize, 1), autoGroup(rooms.len, 1));
    try std.testing.expectEqual(@as(usize, 0), page[0]);
    autoPages(&d, 3, &page);
    try std.testing.expectEqual(@as(usize, 0), autoGroup(rooms.len, 3));
    try std.testing.expectEqual(@as(usize, 1), page[0]);
    var px: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &px, .width = W, .height = H, .stride = W };
    draw(c, &d, .{ .local_s = 0, .group = 2 });
}
