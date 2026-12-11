//! The full write of the year file, off the main loop (REQ-HOUSE-054).
//!
//! - `writeDurable`: write a file so that a power cut keeps the old file
//!   or the new file, never a part of the new one: a temp file, fsync, a
//!   rename over the file, then fsync of the directory.
//! - `Rewrite`: a full write of the year from a copy (`Year.snapshot`), on
//!   a thread of its own. So a write of 2.6 MB does not stop the drawing.
//!
//! Linux only (the tablet and the PC). The tests use a real directory in
//! /tmp.

const std = @import("std");
const linux = std.os.linux;
const sy = @import("sensor_year.zig");

/// Write `data` to `path` through `<path>.tmp`. True when the new file is
/// in place. False: the old file (if any) did not change.
pub fn writeDurable(path: [:0]const u8, data: []const u8) bool {
    var tb: [256]u8 = undefined;
    const tmp = std.fmt.bufPrintSentinel(&tb, "{s}.tmp", .{path}, 0) catch return false;
    const rc = linux.open(tmp.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, 0o600);
    if (linux.errno(rc) != .SUCCESS) return false;
    const fd: i32 = @intCast(rc);
    var done: usize = 0;
    var ok = true;
    while (done < data.len) {
        const r = linux.write(fd, data[done..].ptr, data.len - done);
        if (linux.errno(r) != .SUCCESS or r == 0) {
            ok = false;
            break;
        }
        done += r;
    }
    // The data is on the flash before the rename makes it the file.
    if (ok and linux.errno(linux.fsync(fd)) != .SUCCESS) ok = false;
    _ = linux.close(fd);
    if (!ok or linux.errno(linux.rename(tmp.ptr, path.ptr)) != .SUCCESS) {
        _ = linux.unlink(tmp.ptr);
        return false;
    }
    // The rename is on the flash.
    syncDir(path);
    return true;
}

/// fsync the directory of `path`.
fn syncDir(path: []const u8) void {
    var db: [256]u8 = undefined;
    const slash = std.mem.lastIndexOfScalar(u8, path, '/');
    const dir: [:0]const u8 = if (slash) |k|
        (std.fmt.bufPrintSentinel(&db, "{s}", .{if (k == 0) "/" else path[0..k]}, 0) catch return)
    else
        ".";
    const rc = linux.open(dir.ptr, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return;
    const fd: i32 = @intCast(rc);
    _ = linux.fsync(fd);
    _ = linux.close(fd);
}

/// The full year file from `snap`, written with writeDurable. The bytes
/// written, or null.
pub fn writeYear(snap: *const sy.Year, path: [:0]const u8) ?usize {
    const buf = std.heap.page_allocator.alloc(u8, sy.Year.fileMax(snap.n)) catch return null;
    defer std.heap.page_allocator.free(buf);
    var w: std.Io.Writer = .fixed(buf);
    snap.writeFile(&w) catch return null;
    if (!writeDurable(path, w.buffered())) return null;
    return w.buffered().len;
}

/// A full write of the year on its own thread. The main loop starts it
/// (`start`), and checks it each loop (`poll`). While it runs, the main
/// loop adds no record to the file: the rename would lose it. The hours
/// stay in RAM and go in the next append.
pub const Rewrite = struct {
    snap: *sy.Year,
    path: [:0]const u8,
    /// 0: it runs. 1: done. 2: failed.
    state: std.atomic.Value(u8) = .init(0),
    bytes: usize = 0,

    /// Copy `y` and start the write. Null when there is no memory or no
    /// thread: the caller tries again later.
    pub fn start(y: *sy.Year, path: [:0]const u8) ?*Rewrite {
        const a = std.heap.page_allocator;
        const rw = a.create(Rewrite) catch return null;
        const snap = a.create(sy.Year) catch {
            a.destroy(rw);
            return null;
        };
        y.snapshot(snap);
        rw.* = .{ .snap = snap, .path = path };
        const th = std.Thread.spawn(.{}, run, .{rw}) catch {
            a.destroy(snap);
            a.destroy(rw);
            return null;
        };
        th.detach();
        return rw;
    }

    fn run(rw: *Rewrite) void {
        if (writeYear(rw.snap, rw.path)) |n| {
            rw.bytes = n;
            rw.state.store(1, .release);
        } else rw.state.store(2, .release);
    }

    /// Null while it runs. Else true when the file is written, and the
    /// memory is free.
    pub fn poll(rw: *Rewrite) ?bool {
        const st = rw.state.load(.acquire);
        if (st == 0) return null;
        const a = std.heap.page_allocator;
        a.destroy(rw.snap);
        a.destroy(rw);
        return st == 1;
    }
};

// ---- tests ----------------------------------------------------------------------

const testing = std.testing;

/// A new directory in /tmp for one test.
fn testDir(buf: *[64]u8, name: []const u8) ![:0]const u8 {
    const d = try std.fmt.bufPrintSentinel(buf, "/tmp/house-panel-test-{d}-{s}", .{ linux.getpid(), name }, 0);
    _ = linux.mkdir(d.ptr, 0o700);
    return d;
}

fn readAll(path: [:0]const u8, buf: []u8) ?[]const u8 {
    const rc = linux.open(path.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return null;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    var n: usize = 0;
    while (n < buf.len) {
        const r = linux.read(fd, buf[n..].ptr, buf.len - n);
        if (linux.errno(r) != .SUCCESS or r == 0) break;
        n += r;
    }
    return buf[0..n];
}

test "durable: the temp file and the rename replace the file, and a failed write keeps the old file" {
    var db: [64]u8 = undefined;
    const dir = try testDir(&db, "durable");
    var pb: [128]u8 = undefined;
    const path = try std.fmt.bufPrintSentinel(&pb, "{s}/sensor-year.bin", .{dir}, 0);
    var tb: [128]u8 = undefined;
    const tmp = try std.fmt.bufPrintSentinel(&tb, "{s}.tmp", .{path}, 0);
    defer {
        _ = linux.unlink(path.ptr);
        _ = linux.unlink(tmp.ptr);
        _ = linux.rmdir(dir.ptr);
    }
    var rb: [64]u8 = undefined;
    try testing.expect(writeDurable(path, "old contents"));
    try testing.expectEqualStrings("old contents", readAll(path, &rb).?);
    // A temp file of an earlier write that stopped: the next write
    // replaces it.
    try testing.expect(writeDurable(tmp, "stale part"));
    try testing.expect(writeDurable(path, "new"));
    try testing.expectEqualStrings("new", readAll(path, &rb).?);
    try testing.expect(readAll(tmp, &rb) == null);
    // The temp file cannot be made (a directory has its name): the old
    // file stays.
    try testing.expectEqual(linux.E.SUCCESS, linux.errno(linux.mkdir(tmp.ptr, 0o700)));
    try testing.expect(!writeDurable(path, "lost"));
    try testing.expectEqualStrings("new", readAll(path, &rb).?);
    _ = linux.rmdir(tmp.ptr);
    // No directory: false.
    try testing.expect(!writeDurable("/tmp/house-panel-no-such-dir/x.bin", "x"));
}

test "durable: a full write of the year on its thread, from a copy, loads again" {
    var db: [64]u8 = undefined;
    const dir = try testDir(&db, "rewrite");
    var pb: [128]u8 = undefined;
    const path = try std.fmt.bufPrintSentinel(&pb, "{s}/sensor-year.bin", .{dir}, 0);
    defer {
        _ = linux.unlink(path.ptr);
        _ = linux.rmdir(dir.ptr);
    }
    const sensors = @import("sensors.zig");
    var s: sensors.Store = .{};
    const id = sensors.parseId("0000000000a1").?;
    _ = s.add(id, "Kitchen", "");
    const y = try testing.allocator.create(sy.Year);
    defer testing.allocator.destroy(y);
    y.* = .{};
    const h0: i64 = 500_000;
    // Made-up values.
    for (0..100) |k| y.put(id, h0 + @as(i64, @intCast(k)), .{ .t = .{ .mean = @intCast(k) } });
    const rw = Rewrite.start(y, path).?;
    // The main loop changes the year while the thread writes: the file
    // has the copy.
    y.put(id, h0 + 100, .{ .t = .{ .mean = 999 } });
    // At most 10 s.
    var spins: usize = 0;
    const ok = while (spins < 10_000) : (spins += 1) {
        if (rw.poll()) |r| break r;
        const ts: linux.timespec = .{ .sec = 0, .nsec = 1_000_000 };
        _ = linux.nanosleep(&ts, null);
    } else false;
    try testing.expect(ok);
    const buf = try testing.allocator.alloc(u8, sy.Year.fileMax(1));
    defer testing.allocator.free(buf);
    const data = readAll(path, buf).?;
    try testing.expectEqual(sy.file_magic.len + 100 * sy.recordLen(1), data.len);
    const back = try testing.allocator.create(sy.Year);
    defer testing.allocator.destroy(back);
    back.* = .{};
    back.load(data, s.list());
    try testing.expect(!back.untidy);
    try testing.expectEqual(@as(i16, 99), back.get(0, h0 + 99).t.mean);
    try testing.expect(!back.get(0, h0 + 100).has());
}
