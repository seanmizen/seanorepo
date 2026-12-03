//! The view for the web page (apps/house/src): the same view.zig as the
//! tablet, compiled to WebAssembly. The page sends the dashboard JSON, calls
//! draw, and copies the 800x480 XRGB8888 pixels into a canvas. So the web
//! page shows the same pixels as the tablet.

const std = @import("std");
const cv = @import("canvas.zig");
const model = @import("model.zig");
const view = @import("view.zig");

const gpa = std.heap.wasm_allocator;

var pixels: [view.W * view.H]u32 = undefined;
var arena: std.heap.ArenaAllocator = .init(gpa);
var dash: ?model.Dashboard = null;

export fn width() i32 {
    return view.W;
}

export fn height() i32 {
    return view.H;
}

/// The address of the pixels: W * H values, 0x00RRGGBB.
export fn pixelsPtr() [*]u32 {
    return &pixels;
}

/// A buffer for the page to write the JSON into. Free it with `free`.
export fn alloc(len: usize) ?[*]u8 {
    const b = gpa.alloc(u8, len) catch return null;
    return b.ptr;
}

export fn free(ptr: [*]u8, len: usize) void {
    gpa.free(ptr[0..len]);
}

/// Reads the dashboard JSON. Returns 1 when it parses, 0 when not. On 0, the
/// old data stays.
export fn setData(ptr: [*]const u8, len: usize) i32 {
    var next: std.heap.ArenaAllocator = .init(gpa);
    const a = next.allocator();
    const src = a.dupe(u8, ptr[0..len]) catch {
        next.deinit();
        return 0;
    };
    const d = std.json.parseFromSliceLeaky(model.Dashboard, a, src, .{ .ignore_unknown_fields = true }) catch {
        next.deinit();
        return 0;
    };
    arena.deinit();
    arena = next;
    dash = d;
    return 1;
}

/// The server time of the data (Unix seconds), or 0 with no data.
export fn dataNow() f64 {
    return if (dash) |d| @floatFromInt(d.now) else 0;
}

export fn tzOffsetMin() i32 {
    return if (dash) |d| d.tz_offset_min else 0;
}

export fn roomCount() i32 {
    return if (dash) |d| @intCast(@min(d.rooms.len, view.max_rooms)) else 0;
}

var auto_page: [view.max_rooms]usize = .{ 0, 0, 0 };

/// Auto mode: the metric of each card for `step`. Read it with autoPage.
export fn autoPages(step: u32) void {
    if (dash) |*d| view.autoPages(d, step, &auto_page);
}

export fn autoPage(i: u32) u32 {
    return if (i < view.max_rooms) @intCast(auto_page[i]) else 0;
}

/// The card under the screen pixel (x, y), or -1.
export fn cardAt(x: i32, y: i32) i32 {
    const d = dash orelse return -1;
    const n = @min(d.rooms.len, view.max_rooms);
    for (0..n) |k| {
        const r = view.cardRect(k, n);
        if (x >= r[0] and x < r[0] + r[2] and y >= r[1] and y < r[1] + r[3]) return @intCast(k);
    }
    return -1;
}

/// 1 when the screen pixel (x, y) is in the District box, else 0
/// (REQ-HOUSE-011).
export fn districtAt(x: i32, y: i32) i32 {
    const d = dash orelse return 0;
    const r = view.districtRect(@min(d.rooms.len, view.max_rooms));
    return @intFromBool(x >= r[0] and x < r[0] + r[2] and y >= r[1] and y < r[1] + r[3]);
}

/// 1 when the screen pixel (x, y) is on the auto button, else 0
/// (REQ-HOUSE-013).
export fn hitAutoButton(x: i32, y: i32) i32 {
    return @intFromBool(view.hitAutoButton(x, y));
}

/// Draws one frame. Times are in seconds. A negative data_age_s means null
/// (offline). `district` is the page of the District box. `auto` is 1 in
/// auto mode, else 0.
export fn draw(local_s: f64, server_now: f64, data_age_s: f64, p0: u32, p1: u32, p2: u32, district: u32, auto: u32) void {
    const c: cv.Canvas = .{ .pixels = &pixels, .width = view.W, .height = view.H, .stride = view.W };
    const st: view.State = .{
        .local_s = @intFromFloat(local_s),
        .server_now = @intFromFloat(server_now),
        .data_age_s = if (data_age_s < 0) null else @intFromFloat(data_age_s),
        .page = .{ p0, p1, p2 },
        .district = district,
        .auto = auto != 0,
    };
    view.draw(c, if (dash) |*d| d else null, st);
}
