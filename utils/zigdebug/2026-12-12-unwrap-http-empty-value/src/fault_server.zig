//! A small TCP/HTTP server on 127.0.0.1, with scripted faults.
//!
//! `start` opens a listen socket on a free port and runs an accept thread.
//! Each connection gets its own thread, and that thread does what the
//! current `Scenario` says. The caller can change the scenario between
//! calls (for example: a fault, then `good` for the next call).
//!
//! The server uses Linux syscalls only (no std.Io), so that its threads do
//! not touch the Io of the client under test.
const std = @import("std");
const linux = std.os.linux;

pub const Scenario = enum(u8) {
    /// A full answer: 200, "ok".
    good,
    /// The head with Content-Length: 1000, 10 bytes of the body, then a
    /// reset (RST).
    cl_reset,
    /// The head with a chunked body, a part of the first chunk, then a
    /// reset (RST).
    chunked_reset,
    /// The head with Content-Length: 1000, 10 bytes of the body, then no
    /// more bytes. The connection stays open.
    head_stall,
    /// A full answer, one byte each second.
    drip,
    /// Accept the connection, and send nothing.
    silent,
    /// The same as `silent`. The client uses https, so its TLS handshake
    /// stops: the server sends no ServerHello.
    tls_stall,

    /// The URL of the scenario on `port`: https for `tls_stall`, else http.
    pub fn url(s: Scenario, buf: []u8, port: u16) []const u8 {
        const scheme = if (s == .tls_stall) "https" else "http";
        return std.fmt.bufPrint(buf, "{s}://127.0.0.1:{d}/api/zigdebug", .{ scheme, port }) catch unreachable;
    }

    /// True when the server stops before the end of the answer: the client
    /// needs a time limit (a cancel), or it waits for ever.
    pub fn stalls(s: Scenario) bool {
        return switch (s) {
            .head_stall, .drip, .silent, .tls_stall => true,
            .good, .cl_reset, .chunked_reset => false,
        };
    }
};

const good_answer = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok";
const cl_head = "HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n{\"now\":123";
const chunked_head = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3e8\r\n{\"now\":123";

/// The time between the part of the body and the reset. The client reads
/// the head in this time, so the reset comes in the body read.
const reset_delay_ms = 300;

const max_conns = 32;

pub const Server = struct {
    fd: i32 = -1,
    port: u16 = 0,
    scenario: std.atomic.Value(Scenario) = .init(.good),
    stop: std.atomic.Value(bool) = .init(false),
    accept_thread: ?std.Thread = null,
    /// Only the accept thread writes these, until `end` joins it.
    conns: [max_conns]std.Thread = undefined,
    n_conns: usize = 0,

    /// Listen on 127.0.0.1 on a free port, and start the accept thread.
    pub fn start(s: *Server, scenario: Scenario) !void {
        s.scenario.store(scenario, .release);
        const rc = linux.socket(linux.AF.INET, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0);
        if (linux.errno(rc) != .SUCCESS) return error.Socket;
        s.fd = @intCast(rc);
        errdefer _ = linux.close(s.fd);
        const addr: linux.sockaddr.in = .{ .port = 0, .addr = std.mem.nativeToBig(u32, 0x7f000001) };
        if (linux.errno(linux.bind(s.fd, @ptrCast(&addr), @sizeOf(linux.sockaddr.in))) != .SUCCESS) return error.Bind;
        if (linux.errno(linux.listen(s.fd, 16)) != .SUCCESS) return error.Listen;
        var got: linux.sockaddr.in = undefined;
        var len: linux.socklen_t = @sizeOf(linux.sockaddr.in);
        _ = linux.getsockname(s.fd, @ptrCast(&got), &len);
        s.port = std.mem.bigToNative(u16, got.port);
        s.accept_thread = try std.Thread.spawn(.{}, acceptLoop, .{s});
    }

    pub fn set(s: *Server, scenario: Scenario) void {
        s.scenario.store(scenario, .release);
    }

    /// Stop the accept thread and each connection thread, and close the
    /// sockets.
    pub fn end(s: *Server) void {
        s.stop.store(true, .release);
        if (s.accept_thread) |th| {
            // One more connection ends the blocked accept.
            _ = linux.close(connectOnce(s.port));
            th.join();
        }
        for (s.conns[0..s.n_conns]) |th| th.join();
        _ = linux.close(s.fd);
    }

    fn acceptLoop(s: *Server) void {
        while (!s.stop.load(.acquire)) {
            const rc = linux.accept4(s.fd, null, null, linux.SOCK.CLOEXEC);
            if (linux.errno(rc) != .SUCCESS) continue;
            const fd: i32 = @intCast(rc);
            if (s.stop.load(.acquire) or s.n_conns == max_conns) {
                _ = linux.close(fd);
                if (s.stop.load(.acquire)) break;
                continue;
            }
            const th = std.Thread.spawn(.{}, serve, .{ s, fd, s.scenario.load(.acquire) }) catch {
                _ = linux.close(fd);
                continue;
            };
            s.conns[s.n_conns] = th;
            s.n_conns += 1;
        }
    }

    fn serve(s: *Server, fd: i32, scenario: Scenario) void {
        switch (scenario) {
            .good => {
                readHead(fd);
                writeAll(fd, good_answer);
                _ = linux.close(fd);
            },
            .cl_reset, .chunked_reset => {
                readHead(fd);
                writeAll(fd, if (scenario == .cl_reset) cl_head else chunked_head);
                sleepMs(reset_delay_ms);
                reset(fd);
            },
            .head_stall => {
                readHead(fd);
                writeAll(fd, cl_head);
                s.hold(fd);
            },
            .drip => {
                readHead(fd);
                for (good_answer) |c| {
                    writeAll(fd, &.{c});
                    var waited: u32 = 0;
                    while (waited < 1000 and !s.stop.load(.acquire)) : (waited += 50) sleepMs(50);
                    if (s.stop.load(.acquire)) break;
                }
                _ = linux.close(fd);
            },
            .silent, .tls_stall => s.hold(fd),
        }
    }

    /// Keep the connection open, with no more bytes, until `end`.
    fn hold(s: *Server, fd: i32) void {
        while (!s.stop.load(.acquire)) sleepMs(50);
        _ = linux.close(fd);
    }
};

/// Close with SO_LINGER 0: the kernel sends RST, not FIN.
fn reset(fd: i32) void {
    const l: linux.linger = .{ .onoff = 1, .linger = 0 };
    _ = linux.setsockopt(fd, linux.SOL.SOCKET, linux.SO.LINGER, std.mem.asBytes(&l), @sizeOf(linux.linger));
    _ = linux.close(fd);
}

fn readHead(fd: i32) void {
    var buf: [4096]u8 = undefined;
    var n: usize = 0;
    while (n < buf.len) {
        const r = linux.read(fd, buf[n..].ptr, buf.len - n);
        if (linux.errno(r) != .SUCCESS or r == 0) return;
        n += r;
        if (std.mem.indexOf(u8, buf[0..n], "\r\n\r\n") != null) return;
    }
}

fn writeAll(fd: i32, bytes: []const u8) void {
    var i: usize = 0;
    while (i < bytes.len) {
        const r = linux.write(fd, bytes[i..].ptr, bytes.len - i);
        if (linux.errno(r) != .SUCCESS or r == 0) return;
        i += r;
    }
}

fn connectOnce(port: u16) i32 {
    const rc = linux.socket(linux.AF.INET, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0);
    const fd: i32 = @intCast(rc);
    const addr: linux.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, port), .addr = std.mem.nativeToBig(u32, 0x7f000001) };
    _ = linux.connect(fd, @ptrCast(&addr), @sizeOf(linux.sockaddr.in));
    return fd;
}

pub fn sleepMs(ms: u32) void {
    const ts: linux.timespec = .{ .sec = @intCast(ms / 1000), .nsec = @intCast(@as(u64, ms % 1000) * std.time.ns_per_ms) };
    _ = linux.nanosleep(&ts, null);
}

pub fn monoMs() i64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, @intCast(ts.sec)) * 1000 + @divTrunc(@as(i64, @intCast(ts.nsec)), 1_000_000);
}
