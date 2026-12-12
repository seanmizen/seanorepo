//! A time limit for each HTTP call of the panel (REQ-HOUSE-056).
//!
//! `std.http.Client` has no time limit: a half-open TCP connection stops
//! a call for ever. The socket options SO_RCVTIMEO and SO_SNDTIMEO do not
//! work here: the client makes the socket and the TLS handshake in one
//! call, so the panel cannot set them before the first read, and the
//! std.Io read treats EAGAIN as a programmer bug (a panic in a debug
//! build).
//!
//! So `fetch` runs the fetch as a task of `std.Io` (`io.concurrent`),
//! with a timer task beside it. When the timer ends first, the call
//! cancels the fetch task. std.Io.Threaded sends a signal to the thread of
//! the task, and the blocked syscall (DNS, connect, send, receive, TLS
//! handshake) stops with error.Canceled. `fetch` then gives
//! error.Timeout. The connection closes, and the next call of the same
//! client makes a new connection.
const std = @import("std");
const Io = std.Io;
const Client = std.http.Client;

/// The time limit of one call: connect, send and receive together.
pub const limit_s: i64 = 20;

pub const Error = FetchError || Io.Cancelable || error{
    /// The call took more than the limit.
    Timeout,
    /// No thread for the call or for the timer.
    NoThread,
};

/// `client.fetch` with the time limit `limit_s`.
pub fn fetch(client: *Client, options: Client.FetchOptions) Error!Client.FetchResult {
    return fetchWithin(client, options, .fromSeconds(limit_s));
}

/// `client.fetch` with the time limit `limit`. The call returns at most
/// a short time after `limit` (the time that the fetch task needs to see
/// the cancel).
pub fn fetchWithin(client: *Client, options: Client.FetchOptions, limit: Io.Duration) Error!Client.FetchResult {
    const io = client.io;
    const U = union(enum) {
        done: FetchError!Client.FetchResult,
        timer: Io.Cancelable!void,
    };
    var buf: [2]U = undefined;
    var sel: Io.Select(U) = .init(io, &buf);
    sel.concurrent(.done, fetchOnce, .{ client, options }) catch return error.NoThread;
    sel.concurrent(.timer, Io.sleep, .{ io, limit, .awake }) catch {
        // No timer: stop the fetch now. It has no time limit.
        while (sel.cancel()) |_| {}
        return error.NoThread;
    };
    const first = sel.await() catch |err| {
        while (sel.cancel()) |_| {}
        return err;
    };
    // Stop the other task, and wait for it. A fetch task that ends
    // between the timer and the cancel gives its result: it is ignored.
    while (sel.cancel()) |_| {}
    return switch (first) {
        .done => |r| r,
        .timer => error.Timeout,
    };
}

pub const FetchError = Client.FetchError || error{ReadFailed};

/// `std.http.Client.fetch` of Zig 0.17, with one change. When the read of
/// the body fails in the connection (a cancel, a reset), std's fetch
/// returns `response.bodyErr().?`, but `bodyErr` is null for a connection
/// error: a panic in a debug build, and undefined behavior in a release
/// build. Here that case gives error.ReadFailed.
fn fetchOnce(client: *Client, options: Client.FetchOptions) FetchError!Client.FetchResult {
    const http = std.http;
    const uri = switch (options.location) {
        .url => |u| try std.Uri.parse(u),
        .uri => |u| u,
    };
    const method: http.Method = options.method orelse
        if (options.payload != null) .POST else .GET;
    const redirect_behavior: Client.Request.RedirectBehavior = options.redirect_behavior orelse
        if (options.payload == null) @fromBackingInt(@intCast(3)) else .unhandled;

    var req = try client.request(method, uri, .{
        .redirect_behavior = redirect_behavior,
        .headers = options.headers,
        .extra_headers = options.extra_headers,
        .privileged_headers = options.privileged_headers,
        .keep_alive = options.keep_alive,
    });
    defer req.deinit();

    if (options.payload) |payload| {
        req.transfer_encoding = .{ .content_length = payload.len };
        var body = try req.sendBodyUnflushed(&.{});
        try body.writer.writeAll(payload);
        try body.end();
        try req.connection.?.flush();
    } else {
        try req.sendBodiless();
    }

    const redirect_buffer: []u8 = if (redirect_behavior == .unhandled) &.{} else options.redirect_buffer orelse
        try client.allocator.alloc(u8, 8 * 1024);
    defer if (options.redirect_buffer == null) client.allocator.free(redirect_buffer);

    var response = try req.receiveHead(redirect_buffer);

    const response_writer = options.response_writer orelse {
        const reader = response.reader(&.{});
        _ = reader.discardRemaining() catch |err| switch (err) {
            error.ReadFailed => return response.bodyErr() orelse error.ReadFailed,
        };
        return .{ .status = response.head.status };
    };

    const decompress_buffer: []u8 = switch (response.head.content_encoding) {
        .identity => &.{},
        .zstd => options.decompress_buffer orelse try client.allocator.alloc(u8, std.compress.zstd.default_window_len),
        .deflate, .gzip => options.decompress_buffer orelse try client.allocator.alloc(u8, std.compress.flate.max_window_len),
        .compress => return error.UnsupportedCompressionMethod,
    };
    defer if (options.decompress_buffer == null) client.allocator.free(decompress_buffer);

    var transfer_buffer: [64]u8 = undefined;
    var decompress: http.Decompress = undefined;
    const reader = response.readerDecompressing(&transfer_buffer, &decompress, decompress_buffer);

    _ = reader.streamRemaining(response_writer) catch |err| switch (err) {
        error.ReadFailed => return response.bodyErr() orelse error.ReadFailed,
        else => |e| return e,
    };

    return .{ .status = response.head.status };
}

// ---- tests: fake servers on 127.0.0.1 -------------------------------------------

const testing = std.testing;
const linux = std.os.linux;

const Mode = enum(u8) {
    /// Accept the connection, and send nothing.
    silent,
    /// Send the head and a part of the body, then nothing.
    half,
    /// Send a full answer.
    good,
};

const Fake = struct {
    fd: i32 = -1,
    port: u16 = 0,
    mode: std.atomic.Value(Mode) = .init(.silent),
    stop: std.atomic.Value(bool) = .init(false),
    /// The connections that stay open (silent and half).
    held: [8]i32 = @splat(-1),
    n_held: usize = 0,

    fn listen(s: *Fake, backlog: u31) !void {
        const rc = linux.socket(linux.AF.INET, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0);
        if (linux.errno(rc) != .SUCCESS) return error.Socket;
        s.fd = @intCast(rc);
        const addr: linux.sockaddr.in = .{ .port = 0, .addr = std.mem.nativeToBig(u32, 0x7f000001) };
        if (linux.errno(linux.bind(s.fd, @ptrCast(&addr), @sizeOf(linux.sockaddr.in))) != .SUCCESS) return error.Bind;
        if (linux.errno(linux.listen(s.fd, backlog)) != .SUCCESS) return error.Listen;
        var got: linux.sockaddr.in = undefined;
        var len: linux.socklen_t = @sizeOf(linux.sockaddr.in);
        _ = linux.getsockname(s.fd, @ptrCast(&got), &len);
        s.port = std.mem.bigToNative(u16, got.port);
    }

    fn run(s: *Fake) void {
        while (!s.stop.load(.acquire)) {
            const rc = linux.accept4(s.fd, null, null, linux.SOCK.CLOEXEC);
            if (linux.errno(rc) != .SUCCESS) continue;
            const fd: i32 = @intCast(rc);
            if (s.stop.load(.acquire)) {
                _ = linux.close(fd);
                break;
            }
            switch (s.mode.load(.acquire)) {
                .silent => s.hold(fd),
                .half => {
                    readHead(fd);
                    const part = "HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n{\"now\":";
                    _ = linux.write(fd, part, part.len);
                    s.hold(fd);
                },
                .good => {
                    readHead(fd);
                    const all = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok";
                    _ = linux.write(fd, all, all.len);
                    _ = linux.close(fd);
                },
            }
        }
    }

    fn hold(s: *Fake, fd: i32) void {
        if (s.n_held < s.held.len) {
            s.held[s.n_held] = fd;
            s.n_held += 1;
        } else _ = linux.close(fd);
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

    fn connectOnce(port: u16) i32 {
        return connectFlags(port, 0);
    }

    /// A connect with SOCK.NONBLOCK does not wait for the server.
    fn connectFlags(port: u16, extra: u32) i32 {
        const rc = linux.socket(linux.AF.INET, linux.SOCK.STREAM | linux.SOCK.CLOEXEC | extra, 0);
        const fd: i32 = @intCast(rc);
        const addr: linux.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, port), .addr = std.mem.nativeToBig(u32, 0x7f000001) };
        _ = linux.connect(fd, @ptrCast(&addr), @sizeOf(linux.sockaddr.in));
        return fd;
    }

    /// Stop the accept loop, and close each connection.
    fn end(s: *Fake, th: std.Thread) void {
        s.stop.store(true, .release);
        // One more connection ends the accept.
        _ = linux.close(connectOnce(s.port));
        th.join();
        for (s.held[0..s.n_held]) |fd| _ = linux.close(fd);
        _ = linux.close(s.fd);
    }
};

fn monoMs() i64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, @intCast(ts.sec)) * 1000 + @divTrunc(@as(i64, @intCast(ts.nsec)), 1_000_000);
}

/// One GET to the fake server with a limit of 1 s. The time in ms goes
/// to `ms`.
fn get(client: *Client, port: u16, ms: *i64) Error!Client.FetchResult {
    var ub: [64]u8 = undefined;
    const url = std.fmt.bufPrint(&ub, "http://127.0.0.1:{d}/api/house/dashboard", .{port}) catch unreachable;
    var body: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&body);
    const t0 = monoMs();
    defer ms.* = monoMs() - t0;
    return fetchWithin(client, .{ .location = .{ .url = url }, .response_writer = &w }, .fromSeconds(1));
}

test "a server that accepts and never answers: a timeout in the limit, and the next try works (REQ-HOUSE-056)" {
    var s: Fake = .{};
    try s.listen(8);
    const th = try std.Thread.spawn(.{}, Fake.run, .{&s});
    defer s.end(th);
    var client: Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer client.deinit();
    var ms: i64 = 0;
    // The caller (the draw loop) gets the error after about 1 s, not
    // never.
    try testing.expectError(error.Timeout, get(&client, s.port, &ms));
    try testing.expect(ms >= 900 and ms < 3000);
    // Again: the same client, the same result.
    try testing.expectError(error.Timeout, get(&client, s.port, &ms));
    try testing.expect(ms < 3000);
    // The server answers now: the same client works.
    s.mode.store(.good, .release);
    const r = try get(&client, s.port, &ms);
    try testing.expectEqual(std.http.Status.ok, r.status);
}

test "a server that sends half an answer, then stops: a timeout in the limit, and the next try works (REQ-HOUSE-056)" {
    var s: Fake = .{ .mode = .init(.half) };
    try s.listen(8);
    const th = try std.Thread.spawn(.{}, Fake.run, .{&s});
    defer s.end(th);
    var client: Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer client.deinit();
    var ms: i64 = 0;
    try testing.expectError(error.Timeout, get(&client, s.port, &ms));
    try testing.expect(ms >= 900 and ms < 3000);
    s.mode.store(.good, .release);
    const r = try get(&client, s.port, &ms);
    try testing.expectEqual(std.http.Status.ok, r.status);
}

test "a connect that never completes (a full accept queue): a timeout in the limit (REQ-HOUSE-056)" {
    // A listen socket that nobody accepts from: with a backlog of 0, the
    // kernel drops each SYN after the queue fills, and connect waits.
    var s: Fake = .{};
    try s.listen(0);
    defer _ = linux.close(s.fd);
    var fill: [4]i32 = undefined;
    for (&fill) |*f| {
        f.* = Fake.connectFlags(s.port, linux.SOCK.NONBLOCK);
    }
    defer for (fill) |f| {
        _ = linux.close(f);
    };
    var client: Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer client.deinit();
    var ms: i64 = 0;
    try testing.expectError(error.Timeout, get(&client, s.port, &ms));
    try testing.expect(ms >= 900 and ms < 3000);
}

test "a server that answers at once: the result, with no wait for the timer (REQ-HOUSE-056)" {
    var s: Fake = .{ .mode = .init(.good) };
    try s.listen(8);
    const th = try std.Thread.spawn(.{}, Fake.run, .{&s});
    defer s.end(th);
    var client: Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer client.deinit();
    var ms: i64 = 0;
    const r = try get(&client, s.port, &ms);
    try testing.expectEqual(std.http.Status.ok, r.status);
    try testing.expect(ms < 900);
}

test "a TLS server that accepts and never answers the handshake: a timeout in the limit (REQ-HOUSE-056)" {
    var s: Fake = .{};
    try s.listen(8);
    const th = try std.Thread.spawn(.{}, Fake.run, .{&s});
    defer s.end(th);
    var client: Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer client.deinit();
    var ub: [64]u8 = undefined;
    const url = try std.fmt.bufPrint(&ub, "https://127.0.0.1:{d}/api/house/dashboard", .{s.port});
    var body: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&body);
    const t0 = monoMs();
    try testing.expectError(error.Timeout, fetchWithin(&client, .{ .location = .{ .url = url }, .response_writer = &w }, .fromSeconds(1)));
    try testing.expect(monoMs() - t0 < 4000);
}
