//! bootmapd-nt: stage 3 of bootmap on the NetThings tablet.
//!
//! The tablet has no systemd and no DRM output, so this is a small edition
//! of utils/bootmap/src/daemon/main.zig. The /proc/bootmap parts are copies
//! of that file (same names). What is different:
//!
//! - The boxes of the last stage are the steps of /init, from a plan file
//!   (/tmp/bootmap-steps, lines "<expected us> <group> <name>").
//! - /init reports each step on a FIFO (/tmp/bootmap.fifo), one line each:
//!   "start <name>", "end <name>", "fail <name>", and "done" at the end.
//! - The picture goes to /dev/fb0 (simplefb, XRGB8888), from a back buffer.
//!
//! When "done" comes and every box is full, the daemon writes the measured
//! times to /tmp/bootmap-steps.measured and exits. The picture stays on the
//! screen until the panel draws over it.

const std = @import("std");
const linux = std.os.linux;
const bootmap = @import("bootmap");

const Plan = bootmap.plan.Plan;
const Rect = bootmap.plan.Rect;
const never: u64 = std.math.maxInt(u64);

const plan_path = "/tmp/bootmap-steps";
const fifo_path = "/tmp/bootmap.fifo";
const measured_path = "/tmp/bootmap-steps.measured";

var kmsg: i32 = -1;

fn log(comptime fmt: []const u8, args: anytype) void {
    var buf: [512]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "<5>bootmapd-nt: " ++ fmt ++ "\n", args) catch return;
    if (kmsg < 0) {
        const rc = linux.open("/dev/kmsg", .{ .ACCMODE = .WRONLY, .CLOEXEC = true }, 0);
        kmsg = if (linux.errno(rc) == .SUCCESS) @intCast(rc) else 2;
    }
    _ = linux.write(kmsg, s.ptr, s.len);
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn nowUs() u64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * 1_000_000 + @as(u64, @intCast(ts.nsec)) / 1000;
}

fn sleepMs(ms: u64) void {
    const t: linux.timespec = .{ .sec = @intCast(ms / 1000), .nsec = @intCast((ms % 1000) * 1_000_000) };
    _ = linux.nanosleep(&t, null);
}

fn readFile(alloc: std.mem.Allocator, path: [*:0]const u8) ![]u8 {
    const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return error.Open;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    var out: std.ArrayList(u8) = .empty;
    var buf: [65536]u8 = undefined;
    while (true) {
        const n = linux.read(fd, &buf, buf.len);
        if (linux.errno(n) != .SUCCESS) return error.Read;
        if (n == 0) break;
        try out.appendSlice(alloc, buf[0..n]);
    }
    return out.items;
}


/// One line of /proc/bootmap.
const KNode = struct { depth: u8, stage: u8, rect: Rect, state: u8, start_us: u64, end_us: u64, ic: i32, expected_us: u64, name: []const u8 };

/// /proc/bootmap, version 2: names_hash and nic identify the kernel build
/// (the EFI variable of initcall times is for this build only).
const ProcMap = struct { width: i32, height: i32, names_hash: u32, nic: u32, nodes: []KNode };

fn parseProcMap(alloc: std.mem.Allocator, text: []const u8) !ProcMap {
    var lines = std.mem.splitScalar(u8, text, '\n');
    var head = std.mem.tokenizeScalar(u8, lines.next() orelse return error.Empty, ' ');
    if (!std.mem.eql(u8, head.next() orelse "", "bootmap")) return error.BadHeader;
    if (!std.mem.eql(u8, head.next() orelse "", "2")) return error.BadVersion;
    const w = try std.fmt.parseInt(i32, head.next() orelse return error.BadHeader, 10);
    const h = try std.fmt.parseInt(i32, head.next() orelse return error.BadHeader, 10);
    _ = head.next(); // the node count
    const names_hash = try std.fmt.parseInt(u32, head.next() orelse return error.BadHeader, 16);
    const nic = try std.fmt.parseInt(u32, head.next() orelse return error.BadHeader, 10);
    var nodes: std.ArrayList(KNode) = .empty;
    while (lines.next()) |line| {
        var t = std.mem.tokenizeScalar(u8, line, ' ');
        var f: [12][]const u8 = undefined;
        var n: usize = 0;
        while (n < 12) : (n += 1) f[n] = t.next() orelse break;
        if (n < 12) continue;
        const name = t.rest();
        try nodes.append(alloc, .{
            .depth = try std.fmt.parseInt(u8, f[1], 10),
            .stage = try std.fmt.parseInt(u8, f[2], 10),
            .rect = .{
                .x = try std.fmt.parseInt(i32, f[3], 10),
                .y = try std.fmt.parseInt(i32, f[4], 10),
                .w = try std.fmt.parseInt(i32, f[5], 10),
                .h = try std.fmt.parseInt(i32, f[6], 10),
            },
            .state = try std.fmt.parseInt(u8, f[7], 10),
            .start_us = try std.fmt.parseInt(u64, f[8], 10),
            .end_us = try std.fmt.parseInt(u64, f[9], 10),
            .ic = try std.fmt.parseInt(i32, f[10], 10),
            .expected_us = try std.fmt.parseInt(u64, f[11], 10),
            .name = try alloc.dupe(u8, name),
        });
    }
    return .{ .width = w, .height = h, .names_hash = names_hash, .nic = nic, .nodes = nodes.items };
}

fn styleFromCmdline(alloc: std.mem.Allocator) bootmap.style.Style {
    var st: bootmap.style.Style = .{};
    const cmd = readFile(alloc, "/proc/cmdline") catch return st;
    var it = std.mem.tokenizeAny(u8, cmd, " \n");
    while (it.next()) |tok| {
        if (!std.mem.startsWith(u8, tok, "bootmap.")) continue;
        // stages and daemon are for the kernel and the units.
        st.set(tok) catch {};
    }
    return st;
}


/// Tell the kernel that the daemon has the screen: it stops drawing.
fn handoff() void {
    const rc = linux.open("/proc/bootmap", .{ .ACCMODE = .WRONLY, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return;
    const fd: i32 = @intCast(rc);
    _ = linux.write(fd, "handoff", 7);
    _ = linux.close(fd);
}

/// A kernel-area node of /proc/bootmap as a plan node, with its title
/// strip and group place, so canvas draws it as the replay does.
const KArea = struct { nodes: []bootmap.plan.Node, gidx: []u16 };

fn kernelArea(alloc: std.mem.Allocator, pm: ProcMap, st: bootmap.style.Style) !KArea {
    const n = pm.nodes.len;
    const nodes = try alloc.alloc(bootmap.plan.Node, n);
    const gidx = try alloc.alloc(u16, n);
    const kids = try alloc.alloc(u32, n);
    @memset(kids, 0);
    var last: [4]usize = @splat(0);
    var groups_in_stage: u16 = 0;
    for (pm.nodes, 0..) |kn, i| {
        const d = @min(kn.depth, 3);
        last[d] = i;
        if (d > 0) kids[last[d - 1]] += 1;
        if (d == 1) groups_in_stage = 0;
        gidx[i] = if (d == 2) blk: {
            groups_in_stage += 1;
            break :blk groups_in_stage - 1;
        } else if (d == 3) gidx[last[2]] else 0;
    }
    const hh = st.headerH();
    for (pm.nodes, 0..) |kn, i| {
        var nd: bootmap.plan.Node = .{ .name = kn.name, .depth = kn.depth, .parent = 0, .stage = kn.stage, .rect = kn.rect, .first_us = 0, .expected_us = kn.expected_us };
        const titled = kn.depth == 1 or (kn.depth == 2 and kids[i] > 1);
        const inner = kn.rect.inset(@as(i32, st.pads[@min(kn.depth, 2)]));
        if (titled and hh > 0 and inner.h > hh) nd.header = .{ .x = inner.x, .y = inner.y, .w = inner.w, .h = hh };
        nodes[i] = nd;
    }
    return .{ .nodes = nodes, .gidx = gidx };
}

/// Redraw the kernel boxes that are still filling. The daemon can take the
/// screen while the last initcall boxes still animate (fill_ms after their
/// end). The kernel stops drawing at the handoff, so the daemon finishes
/// them. Without this, they stay half full.
fn animateKernelArea(canvas: bootmap.canvas.Canvas, ka: *const KArea, pm: ProcMap, st: bootmap.style.Style, t: u64) void {
    const pal = bootmap.color.palettes[@min(st.palette, bootmap.color.palettes.len - 1)];
    const fill_us = @as(u64, st.fill_ms) * 1000;
    for (pm.nodes, 0..) |kn, i| {
        if (kn.depth != 3 or kn.stage != bootmap.plan.kernel_stage) continue;
        var nd = ka.nodes[i];
        if (nd.start_us == never or nd.end_us == never) continue;
        // One more frame after the end of the animation, to draw it full.
        if (t > nd.end_us +| fill_us +| 100_000) continue;
        nd.color = bootmap.canvas.leafColor(nd, ka.gidx[i], pal, st, t, t, 1);
        bootmap.canvas.drawLeaf(canvas, nd, if (t < nd.end_us) .active else .done, st, t);
    }
}

fn drawKernelArea(canvas: bootmap.canvas.Canvas, ka: *const KArea, pm: ProcMap, st: bootmap.style.Style, t: u64) void {
    const pal = bootmap.color.palettes[@min(st.palette, bootmap.color.palettes.len - 1)];
    for (pm.nodes, 0..) |kn, i| {
        if (kn.depth != 3) continue;
        var nd = ka.nodes[i];
        nd.color = bootmap.canvas.leafColor(nd, ka.gidx[i], pal, st, t, t, 1);
        const state: bootmap.plan.State = if (nd.start_us == never) .pending else if (t < nd.end_us) .active else .done;
        bootmap.canvas.drawLeaf(canvas, nd, state, st, t);
    }
    if (st.labels == .none) return;
    for (ka.nodes) |nd| if (nd.depth == 1 or nd.depth == 2) bootmap.canvas.drawHeader(canvas, nd, st, t);
}

// ---- fb0 -------------------------------------------------------------------

const Fb = struct {
    map: []u32,
    back: []u32,
    width: i32,
    height: i32,
    stride: i32,

    fn open(alloc: std.mem.Allocator) !Fb {
        const size = try readFile(alloc, "/sys/class/graphics/fb0/virtual_size");
        var it = std.mem.tokenizeAny(u8, size, ",\n ");
        const w = try std.fmt.parseInt(i32, it.next() orelse return error.Size, 10);
        const h = try std.fmt.parseInt(i32, it.next() orelse return error.Size, 10);
        const stride_b = try std.fmt.parseInt(i32, std.mem.trim(u8, try readFile(alloc, "/sys/class/graphics/fb0/stride"), " \n"), 10);
        const bpp = try std.fmt.parseInt(u32, std.mem.trim(u8, try readFile(alloc, "/sys/class/graphics/fb0/bits_per_pixel"), " \n"), 10);
        if (bpp != 32) return error.NotXrgb8888;
        const rc = linux.open("/dev/fb0", .{ .ACCMODE = .RDWR, .CLOEXEC = true }, 0);
        if (linux.errno(rc) != .SUCCESS) return error.Open;
        const fd: i32 = @intCast(rc);
        defer _ = linux.close(fd);
        const len: usize = @intCast(stride_b * h);
        const addr = linux.mmap(null, len, .{ .READ = true, .WRITE = true }, .{ .TYPE = .SHARED }, fd, 0);
        if (linux.errno(addr) != .SUCCESS) return error.Mmap;
        const words = len / 4;
        const map = @as([*]u32, @ptrFromInt(addr))[0..words];
        const back = try alloc.alloc(u32, words);
        @memcpy(back, map); // the kernel's picture, so the first frame matches it
        return .{ .map = map, .back = back, .width = w, .height = h, .stride = @divExact(stride_b, 4) };
    }

    fn present(fb: *const Fb) void {
        @memcpy(fb.map, fb.back);
    }
};

fn waitForFb() bool {
    var i: u32 = 0;
    while (i < 200) : (i += 1) {
        if (linux.errno(linux.access("/sys/class/graphics/fb0/stride", linux.F_OK)) == .SUCCESS) return true;
        sleepMs(50);
    }
    return false;
}

// ---- the steps of /init ------------------------------------------------------

const Steps = struct {
    plan: Plan,
    leaf_of: std.StringHashMapUnmanaged(u32) = .empty,
    measured: []bool,
};

fn loadPlanBoxes(alloc: std.mem.Allocator) ![]bootmap.trace.Box {
    const text = try readFile(alloc, plan_path);
    var boxes: std.ArrayList(bootmap.trace.Box) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var t: u64 = 0;
    while (lines.next()) |line| {
        var tk = std.mem.tokenizeScalar(u8, line, ' ');
        const us = std.fmt.parseInt(u64, tk.next() orelse continue, 10) catch continue;
        const group = tk.next() orelse continue;
        const name = tk.next() orelse continue;
        const path = try alloc.alloc([]const u8, 3);
        path[0] = "systemd"; // the stage of the userspace boxes (plan.stage_order)
        path[1] = try alloc.dupe(u8, group);
        path[2] = try alloc.dupe(u8, name);
        const d = @max(us, 1000);
        try boxes.append(alloc, .{ .path = path, .start_us = t, .end_us = t + d });
        t += d;
    }
    return boxes.items;
}

fn buildSteps(alloc: std.mem.Allocator, boxes: []bootmap.trace.Box, area: Rect, st: bootmap.style.Style) !Steps {
    var plan = try bootmap.plan.fromTrace(alloc, .{ .version = 1, .end_us = 0, .boxes = boxes }, st.other);
    try plan.layout(area, .{ 0, st.pads[1], st.pads[2] }, st.headerH(), st.order);
    var s: Steps = .{ .plan = plan, .measured = try alloc.alloc(bool, plan.nodes.len) };
    @memset(s.measured, false);
    for (s.plan.nodes, 0..) |*nd, i| {
        if (nd.depth == 1) nd.name = "init";
        if (nd.depth != 3) continue;
        nd.expected_us = nd.end_us - nd.start_us;
        nd.start_us = never;
        nd.end_us = never;
        try s.leaf_of.put(alloc, nd.name, @intCast(i));
    }
    for (s.plan.nodes) |*nd| if (nd.depth < 3) {
        nd.first_us = never;
    };
    return s;
}

fn markStart(s: *Steps, i: u32, now: u64) void {
    const nd = &s.plan.nodes[i];
    if (nd.start_us != never) return;
    nd.start_us = now;
    s.measured[i] = true;
    var p = nd.parent;
    while (true) {
        s.plan.nodes[p].first_us = @min(s.plan.nodes[p].first_us, now);
        if (p == 0) break;
        p = s.plan.nodes[p].parent;
    }
}

fn markEnd(s: *Steps, i: u32, now: u64, failed: bool) void {
    const nd = &s.plan.nodes[i];
    if (nd.start_us == never) {
        markStart(s, i, now);
        s.measured[i] = false;
    }
    if (nd.end_us != never) return;
    nd.end_us = @max(now, nd.start_us);
    nd.failed = failed;
}

/// One line from /init. Returns true for "done".
fn onLine(s: *Steps, line: []const u8, now: u64) bool {
    var tk = std.mem.tokenizeScalar(u8, line, ' ');
    const verb = tk.next() orelse return false;
    if (eql(verb, "done")) return true;
    const name = tk.next() orelse return false;
    const i = s.leaf_of.get(name) orelse {
        log("no box for step {s}", .{name});
        return false;
    };
    if (eql(verb, "start")) markStart(s, i, now) else if (eql(verb, "end")) markEnd(s, i, now, false) else if (eql(verb, "fail")) markEnd(s, i, now, true);
    return false;
}

fn saveMeasured(alloc: std.mem.Allocator, s: *const Steps) void {
    var out: std.ArrayList(u8) = .empty;
    for (s.plan.nodes, 0..) |nd, i| {
        if (nd.depth != 3 or !s.measured[i] or nd.end_us == never) continue;
        const group = s.plan.nodes[nd.parent].name;
        var buf: [256]u8 = undefined;
        const l = std.fmt.bufPrint(&buf, "{d} {s} {s}\n", .{ nd.end_us - nd.start_us, group, nd.name }) catch continue;
        out.appendSlice(alloc, l) catch return;
    }
    const rc = linux.open(measured_path, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, 0o644);
    if (linux.errno(rc) != .SUCCESS) return;
    _ = linux.write(@intCast(rc), out.items.ptr, out.items.len);
    _ = linux.close(@intCast(rc));
}

pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    const st = styleFromCmdline(alloc);

    const proc_text = readFile(alloc, "/proc/bootmap") catch {
        log("no /proc/bootmap: this kernel has no bootmap. Exit.", .{});
        return;
    };
    const pm = try parseProcMap(alloc, proc_text);
    var area: ?Rect = null;
    for (pm.nodes) |n| if (n.depth == 1 and n.stage == 4) {
        area = n.rect;
    };
    if (area == null) {
        log("the last stage has weight 0 (bootmap.stages). Exit.", .{});
        return;
    }

    // The steps come from the start: open the FIFO before waiting for fb0.
    // O_RDWR: the open does not wait for a writer, and the reads do not see
    // an end when one writer closes.
    const frc = linux.open(fifo_path, .{ .ACCMODE = .RDWR, .NONBLOCK = true, .CLOEXEC = true }, 0);
    if (linux.errno(frc) != .SUCCESS) {
        log("cannot open {s}. Exit.", .{fifo_path});
        return;
    }
    const fifo: i32 = @intCast(frc);

    if (!waitForFb()) {
        log("no /dev/fb0 after 10 s. Exit.", .{});
        return;
    }
    const fb = Fb.open(alloc) catch |err| {
        log("fb0: {s}. Exit.", .{@errorName(err)});
        return;
    };
    if (fb.width != pm.width or fb.height != pm.height)
        log("fb0 is {d} x {d}, the kernel picture is {d} x {d}", .{ fb.width, fb.height, pm.width, pm.height });
    const canvas: bootmap.canvas.Canvas = .{ .pixels = fb.back, .width = fb.width, .height = fb.height, .stride = fb.stride };
    const t_start = nowUs();

    // 1. The kernel's part, as bootmapd draws it. The initrd box ends now:
    //    on the tablet, the steps of /init are the rest of the boot.
    canvas.clear(bootmap.palette.surface);
    const ka = try kernelArea(alloc, pm, st);
    const pal = bootmap.color.palettes[@min(st.palette, bootmap.color.palettes.len - 1)];
    for (pm.nodes, 0..) |kn, i| {
        const nd = &ka.nodes[i];
        if (kn.depth == 1 and kn.stage == 4) nd.name = "init";
        if (kn.depth == 1 and kn.stage < bootmap.plan.kernel_stage and kn.rect.w > 0) {
            canvas.fill(kn.rect.x, kn.rect.y, kn.rect.w, kn.rect.h, pal.stops[kn.stage % pal.stops.len]);
            continue;
        }
        if (kn.depth != 3) continue;
        nd.start_us = if (kn.state == 0) never else kn.start_us;
        nd.end_us = if (kn.state == 1) t_start else kn.end_us;
    }
    drawKernelArea(canvas, &ka, pm, st, t_start);

    // 2. The steps.
    var s: ?Steps = null;
    if (loadPlanBoxes(alloc)) |boxes| {
        if (boxes.len > 0) s = try buildSteps(alloc, boxes, area.?, st);
    } else |err| log("no plan ({s}): {s}", .{ plan_path, @errorName(err) });
    if (s) |*x| bootmap.canvas.drawPlan(canvas, &x.plan, st, t_start);
    handoff();
    fb.present();
    log("on the screen, {d} steps", .{if (s) |x| x.leaf_of.count() else 0});

    var done = false;
    var done_at: u64 = 0;
    var pending: std.ArrayList(u8) = .empty;
    var buf: [4096]u8 = undefined;
    while (true) {
        const now = nowUs();
        while (true) {
            const n = linux.read(fifo, &buf, buf.len);
            if (linux.errno(n) != .SUCCESS or n == 0) break;
            try pending.appendSlice(alloc, buf[0..n]);
        }
        while (std.mem.indexOfScalar(u8, pending.items, '\n')) |nl| {
            const line = pending.items[0..nl];
            if (s) |*x| {
                if (onLine(x, line, now) and !done) {
                    done = true;
                    done_at = now;
                }
            } else if (eql(std.mem.trim(u8, line, " "), "done")) {
                done = true;
                done_at = now;
            }
            const rest = pending.items[nl + 1 ..];
            std.mem.copyForwards(u8, pending.items[0..rest.len], rest);
            pending.items.len = rest.len;
        }
        if (done) if (s) |*x| {
            // A step that never reported: full now, not measured.
            for (x.plan.nodes, 0..) |nd, i| if (nd.depth == 3 and nd.end_us == never) markEnd(x, @intCast(i), now, false);
        };

        if (s) |*x| bootmap.canvas.drawPlan(canvas, &x.plan, st, now);
        animateKernelArea(canvas, &ka, pm, st, now);
        fb.present();

        if (done) {
            var drawn = true;
            if (s) |x| for (x.plan.nodes) |nd| {
                if (nd.depth == 3 and nd.end_us != never and now < nd.end_us + @as(u64, st.fill_ms) * 1000) drawn = false;
            };
            if (drawn or now - done_at > 3_000_000) break;
        }
        if (now - t_start > 300_000_000) {
            log("five minutes, and no done. Stop.", .{});
            break;
        }
        sleepMs(33);
    }
    if (s) |*x| saveMeasured(alloc, x);
    log("every box is full, after {d} ms", .{(nowUs() - t_start) / 1000});
}
