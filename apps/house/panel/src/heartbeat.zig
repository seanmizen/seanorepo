//! The heartbeat of the panel for the panel watchdog (REQ-HOUSE-057,
//! REQ-NETTHINGS-024).
//!
//! The panel writes one line to /tmp/panel-alive: "<pid> <counter>
//! <step>". The counter goes up by 1 each second while the main loop
//! runs, on each screen. The step tells what the panel does: the screen
//! ("draw", "menu", "pong", ...), or the network call that it waits for
//! ("fetch-dashboard", "fetch-flags", "hello").
//!
//! The line has no clock time: the tablet sets its clock at the start
//! (nt-clock), and the time can move by hours. The watchdog
//! (utils/netthings/initramfs/nt-panel) reads the line each 10 s, and
//! stops the panel when the pid and the counter do not change for 60 s.
const std = @import("std");

/// The counter goes up at most this often.
pub const every_ms: i64 = 1000;

pub const Beat = struct {
    pid: i32,
    count: u64 = 0,
    /// Monotonic ms of the next increase.
    next_ms: i64 = 0,

    /// Call it on each pass of the main loop. True when the counter went
    /// up now: then write the line.
    pub fn tick(b: *Beat, now_ms: i64) bool {
        if (now_ms < b.next_ms) return false;
        b.count += 1;
        b.next_ms = now_ms + every_ms;
        return true;
    }

    /// The line: "<pid> <counter> <step>\n". A step with other
    /// characters than [a-z0-9_-] gets "-" in their place.
    pub fn line(b: *const Beat, buf: []u8, step: []const u8) []const u8 {
        var w: std.Io.Writer = .fixed(buf);
        w.print("{d} {d} ", .{ b.pid, b.count }) catch return "";
        for (step[0..@min(step.len, 32)]) |c| w.writeByte(switch (c) {
            'a'...'z', '0'...'9', '_', '-' => c,
            else => '-',
        }) catch return "";
        w.writeByte('\n') catch return "";
        return w.buffered();
    }
};

const testing = std.testing;

test "the counter goes up at most once each second, and never goes down (REQ-HOUSE-057)" {
    var b: Beat = .{ .pid = 7 };
    try testing.expect(b.tick(5000));
    try testing.expectEqual(@as(u64, 1), b.count);
    try testing.expect(!b.tick(5000));
    try testing.expect(!b.tick(5999));
    try testing.expect(b.tick(6000));
    try testing.expectEqual(@as(u64, 2), b.count);
    // A long stop of the loop (a slow call): one increase only.
    try testing.expect(b.tick(60_000));
    try testing.expectEqual(@as(u64, 3), b.count);
}

test "the line has the pid, the counter and a safe step (REQ-HOUSE-057)" {
    var b: Beat = .{ .pid = 1234, .count = 56 };
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("1234 56 fetch-dashboard\n", b.line(&buf, "fetch-dashboard"));
    try testing.expectEqualStrings("1234 56 a-b-c\n", b.line(&buf, "a b;c"));
    b.count = 57;
    try testing.expectEqualStrings("1234 57 draw\n", b.line(&buf, "draw"));
}
