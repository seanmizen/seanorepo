//! house-panel: fetch the dashboard JSON and draw it on /dev/fb0.
//!
//!   house-panel [--url URL] [--fb /dev/fb0]     run on the panel
//!   house-panel --png out.png [--url URL]       draw one frame to a PNG
//!               [--page N] [--district N] [--manual S]
//!
//! A tap on a room card shows that card's next metric, and a tap on the
//! District box shows its next page. The cards and the District box also
//! turn to their next page every `rotate_s` seconds (REQ-HOUSE-011,
//! REQ-HOUSE-012).

const std = @import("std");
const linux = std.os.linux;
const cv = @import("canvas.zig");
const model = @import("model.zig");
const view = @import("view.zig");
const png = @import("png.zig");

const fetch_every_s = 30;
const rotate_s = 12;
const manual_s = 60;

const Data = struct {
    arena: std.heap.ArenaAllocator,
    dash: model.Dashboard,
    /// Monotonic seconds when it was fetched.
    at: i64,
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var url: []const u8 = "http://10.0.2.2:4111/api/house/dashboard";
    var fb_path: [:0]const u8 = "/dev/fb0";
    var png_out: ?[]const u8 = null;
    var png_page: usize = 0;
    var png_district: usize = 0;
    var png_manual: ?i64 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (i + 1 < args.len and std.mem.eql(u8, a, "--url")) {
            i += 1;
            url = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--fb")) {
            i += 1;
            fb_path = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--png")) {
            i += 1;
            png_out = args[i];
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--page")) {
            i += 1;
            png_page = std.fmt.parseInt(usize, args[i], 10) catch 0;
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--district")) {
            i += 1;
            png_district = std.fmt.parseInt(usize, args[i], 10) catch 0;
        } else if (i + 1 < args.len and std.mem.eql(u8, a, "--manual")) {
            i += 1;
            png_manual = std.fmt.parseInt(i64, args[i], 10) catch 60;
        }
    }

    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();

    if (png_out) |out| {
        var data = try fetch(gpa, &client, url);
        defer data.arena.deinit();
        var pixels: [view.W * view.H]u32 = undefined;
        const c: cv.Canvas = .{ .pixels = &pixels, .width = view.W, .height = view.H, .stride = view.W };
        const local = data.dash.now + @as(i64, data.dash.tz_offset_min) * 60;
        view.draw(c, &data.dash, .{ .local_s = local, .server_now = data.dash.now, .data_age_s = 0, .page = .{ png_page, png_page, png_page }, .district = png_district, .manual_left = png_manual });
        var aw: std.Io.Writer.Allocating = .init(gpa);
        defer aw.deinit();
        try png.write(&aw.writer, &pixels, view.W, view.H, view.W);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out, .data = aw.written() });
        return;
    }

    try runPanel(gpa, &client, url, fb_path);
}

fn fetch(gpa: std.mem.Allocator, client: *std.http.Client, url: []const u8) !Data {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(a);
    const res = try client.fetch(.{ .location = .{ .url = url }, .response_writer = &aw.writer });
    if (res.status != .ok) return error.HttpStatus;
    const dash = try std.json.parseFromSliceLeaky(model.Dashboard, a, aw.written(), .{ .ignore_unknown_fields = true });
    return .{ .arena = arena, .dash = dash, .at = nowS() };
}

fn nowS() i64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @intCast(ts.sec);
}

fn sleepMs(ms: u64) void {
    const t: linux.timespec = .{ .sec = @intCast(ms / 1000), .nsec = @intCast((ms % 1000) * 1_000_000) };
    _ = linux.nanosleep(&t, null);
}

// ---- framebuffer ------------------------------------------------------------

const VarInfo = extern struct {
    xres: u32,
    yres: u32,
    xres_virtual: u32,
    yres_virtual: u32,
    xoffset: u32,
    yoffset: u32,
    bits_per_pixel: u32,
    rest: [33]u32,
};

const FixInfo = extern struct {
    id: [16]u8,
    smem_start: c_ulong,
    smem_len: u32,
    type: u32,
    type_aux: u32,
    visual: u32,
    xpanstep: u16,
    ypanstep: u16,
    ywrapstep: u16,
    line_length: u32,
    mmio_start: c_ulong,
    mmio_len: u32,
    accel: u32,
    capabilities: u16,
    reserved: [2]u16,
};

const Fb = struct {
    mem: []u32,
    width: i32,
    height: i32,
    stride: i32,
};

fn openFb(path: [:0]const u8) !Fb {
    const rc = linux.open(path, .{ .ACCMODE = .RDWR, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return error.OpenFb;
    const fd: i32 = @intCast(rc);
    var vi: VarInfo = undefined;
    var fi: FixInfo = undefined;
    if (linux.errno(linux.ioctl(fd, 0x4600, @intFromPtr(&vi))) != .SUCCESS) return error.FbVar;
    if (linux.errno(linux.ioctl(fd, 0x4602, @intFromPtr(&fi))) != .SUCCESS) return error.FbFix;
    if (vi.bits_per_pixel != 32) return error.FbDepth;
    const size = @as(usize, fi.line_length) * vi.yres;
    const addr = linux.mmap(null, size, .{ .READ = true, .WRITE = true }, .{ .TYPE = .SHARED }, fd, 0);
    if (linux.errno(addr) != .SUCCESS) return error.FbMap;
    const ptr: [*]u32 = @ptrFromInt(addr);
    return .{ .mem = ptr[0 .. size / 4], .width = @intCast(vi.xres), .height = @intCast(vi.yres), .stride = @intCast(fi.line_length / 4) };
}

// ---- touch --------------------------------------------------------------------

const InputEvent = extern struct { sec: c_long, usec: c_long, type: u16, code: u16, value: i32 };
const AbsInfo = extern struct { value: i32, minimum: i32, maximum: i32, fuzz: i32, flat: i32, resolution: i32 };

const Pointer = struct {
    fd: i32,
    min: [2]i32 = .{ 0, 0 },
    max: [2]i32 = .{ 0, 0 },
    pos: [2]i32 = .{ 0, 0 },
};

fn openPointers(out: []Pointer) usize {
    var n: usize = 0;
    var path_buf: [32]u8 = undefined;
    for (0..16) |k| {
        if (n == out.len) break;
        const path = std.fmt.bufPrintSentinel(&path_buf, "/dev/input/event{d}", .{k}, 0) catch continue;
        const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .NONBLOCK = true, .CLOEXEC = true }, 0);
        if (linux.errno(rc) != .SUCCESS) continue;
        const fd: i32 = @intCast(rc);
        var p: Pointer = .{ .fd = fd };
        var ok = true;
        // EVIOCGABS(ABS_X) and EVIOCGABS(ABS_Y).
        for (0..2) |ax| {
            var ai: AbsInfo = undefined;
            if (linux.errno(linux.ioctl(fd, 0x80184540 + @as(u32, @intCast(ax)), @intFromPtr(&ai))) != .SUCCESS or ai.maximum <= ai.minimum) {
                ok = false;
                break;
            }
            p.min[ax] = ai.minimum;
            p.max[ax] = ai.maximum;
        }
        if (!ok) {
            _ = linux.close(fd);
            continue;
        }
        out[n] = p;
        n += 1;
    }
    return n;
}

/// Read pending events; returns a tap position in screen pixels, if any.
fn pollTap(p: *Pointer, w: i32, h: i32) ?[2]i32 {
    var tap: ?[2]i32 = null;
    var ev: [16]InputEvent = undefined;
    while (true) {
        const rc = linux.read(p.fd, @ptrCast(&ev), @sizeOf(@TypeOf(ev)));
        if (linux.errno(rc) != .SUCCESS or rc == 0) break;
        for (ev[0 .. rc / @sizeOf(InputEvent)]) |e| {
            if (e.type == 3 and (e.code == 0 or e.code == 0x35)) p.pos[0] = e.value;
            if (e.type == 3 and (e.code == 1 or e.code == 0x36)) p.pos[1] = e.value;
            // BTN_TOUCH or BTN_LEFT released.
            if (e.type == 1 and (e.code == 0x14a or e.code == 0x110) and e.value == 0) {
                tap = .{
                    @divTrunc((p.pos[0] - p.min[0]) * w, p.max[0] - p.min[0] + 1),
                    @divTrunc((p.pos[1] - p.min[1]) * h, p.max[1] - p.min[1] + 1),
                };
            }
        }
    }
    return tap;
}

// ---- main loop ----------------------------------------------------------------

fn runPanel(gpa: std.mem.Allocator, client: *std.http.Client, url: []const u8, fb_path: [:0]const u8) !void {
    const fb = try openFb(fb_path);
    const back = try gpa.alloc(u32, @intCast(view.W * view.H));
    const c: cv.Canvas = .{ .pixels = back, .width = view.W, .height = view.H, .stride = view.W };

    var ptrs: [4]Pointer = undefined;
    const nptr = openPointers(&ptrs);
    std.debug.print("house-panel: fb {d}x{d}, {d} pointer(s), {s}\n", .{ fb.width, fb.height, nptr, url });

    var data: ?Data = null;
    var last_try: i64 = -1000;
    var last_drawn: i64 = -1;
    // Auto mode: every card shows the same kind of reading (temp, humidity,
    // CO2, ...) and the kind changes every rotate_s seconds. A tap anywhere
    // makes the screen manual for manual_s seconds (each tap restarts the
    // count): a tap on a card turns that card only. After the count, or a tap
    // on the manual marker, auto mode starts again from the first kind.
    // The District box turns with the cards, and a tap on it turns it only
    // (REQ-HOUSE-011, REQ-HOUSE-012).
    var step: usize = 0;
    var last_rotate = nowS();
    var manual_until: ?i64 = null;
    var page: [view.max_rooms]usize = .{ 0, 0, 0 };
    var district: usize = 0;

    while (true) {
        const now = nowS();
        var dirty = false;

        if (now - last_try >= fetch_every_s) {
            last_try = now;
            if (fetch(gpa, client, url)) |d| {
                if (data) |*old| old.arena.deinit();
                data = d;
                dirty = true;
            } else |err| std.debug.print("house-panel: fetch failed: {s}\n", .{@errorName(err)});
        }

        if (manual_until) |until| if (now >= until) {
            manual_until = null;
            step = 0;
            last_rotate = now;
            dirty = true;
        };
        if (manual_until == null and now - last_rotate >= rotate_s) {
            last_rotate = now;
            step += 1;
            dirty = true;
        }
        if (manual_until == null) {
            if (data) |*d| view.autoPages(&d.dash, step, &page);
            district = step;
        }

        for (ptrs[0..nptr]) |*p| if (pollTap(p, view.W, view.H)) |t| {
            std.debug.print("house-panel: tap {d},{d}\n", .{ t[0], t[1] });
            dirty = true;
            if (manual_until != null and view.hitManualMarker(t[0], t[1])) {
                manual_until = now; // back to auto on the next pass
                continue;
            }
            manual_until = now + manual_s;
            if (data) |d| {
                const n = @min(d.dash.rooms.len, view.max_rooms);
                for (0..n) |k| {
                    const r = view.cardRect(k, n);
                    if (t[0] >= r[0] and t[0] < r[0] + r[2] and t[1] >= r[1] and t[1] < r[1] + r[3]) page[k] += 1;
                }
                const r = view.districtRect();
                if (t[0] >= r[0] and t[0] < r[0] + r[2] and t[1] >= r[1] and t[1] < r[1] + r[3]) district += 1;
            }
        };

        if (dirty or now != last_drawn) {
            last_drawn = now;
            var st: view.State = .{ .local_s = 0, .page = page, .district = district, .manual_left = if (manual_until) |u| @max(u - now, 0) else null };
            var dp: ?*const model.Dashboard = null;
            if (data) |*d| {
                st.local_s = d.dash.now + (now - d.at) + @as(i64, d.dash.tz_offset_min) * 60;
                st.data_age_s = now - d.at;
                st.server_now = d.dash.now + (now - d.at);
                dp = &d.dash;
            }
            view.draw(c, dp, st);
            // Copy to the framebuffer, row by row (its stride may differ).
            const rows: usize = @intCast(@min(fb.height, view.H));
            const cols: usize = @intCast(@min(fb.width, view.W));
            for (0..rows) |y| @memcpy(fb.mem[y * @as(usize, @intCast(fb.stride)) ..][0..cols], back[y * view.W ..][0..cols]);
        }
        sleepMs(50);
    }
}
