//! The local web page of the tablet (REQ-HOUSE-040, REQ-HOUSE-041): a small
//! HTTP server on port 80, for a phone or laptop on the same Wi-Fi.
//!
//!   GET /                    the page (web_page.html): the live view, the
//!                            downloads, and why the browser says "Not secure"
//!   GET /house-panel.wasm    the view (wasm.zig), gzip, embedded in the binary
//!   GET /api/view            the dashboard that the panel draws now, as
//!                            JSON: the server's dashboard with the cards
//!                            of the tablet's own sensors and the Energy
//!                            cards first, as on the screen. Its age in
//!                            seconds is in X-Data-Age. It has no Bright
//!                            email and no password (REQ-HOUSE-051).
//!   GET /sensors.csv         all the readings of all sensors
//!   GET /sensors/<id>.csv    all the readings of one sensor, as the file
//!                            "<label>.csv"
//!
//! The server runs on its own thread (`Server.start`), and serves one
//! connection at a time. The panel's main loop does not call it, so the
//! server never stops the drawing, and a slow phone never stops the panel.
//! The main loop also blocks for seconds in each fetch, so a server in the
//! main loop would not answer during a fetch. The thread shares two things
//! with the panel: the last dashboard JSON (`ViewShare`) and a copy of the
//! sensor store (`sensors.Share`), each behind a lock that each side holds
//! only for a copy.
//!
//! Each connection is non-blocking, with a time limit for each wait
//! (`idle_ms`) and for the full connection (`conn_ms`), so a client that
//! stops cannot hold the server. Writes use MSG_NOSIGNAL: a client that
//! goes away cannot stop the panel with SIGPIPE.
//!
//! More routes: give `Site.routes` (for example the sensor store's route
//! that receives the readings of the sensors). The server checks them
//! before its own routes. A route gets the request with its body (at most
//! `max_body` bytes).
//!
//! Nothing here sends data to the house server (REQ-HOUSE-043).

const std = @import("std");
const linux = std.os.linux;
const hist = @import("history.zig");
const model = @import("model.zig");
const sensors = @import("sensors.zig");
const energy = @import("energy.zig");

const Writer = std.Io.Writer;

pub const default_port = 80;
pub const max_head = 8192;
pub const max_body = 16384;
const idle_ms = 5000;
const conn_ms = 120_000;

/// The page. The server puts the download list at the marker.
pub const page = @embedFile("web_page.html");
const downloads_marker = "<!--DOWNLOADS-->";

// ---- the request and the response --------------------------------------------------

pub const Request = struct {
    method: []const u8,
    /// The path, with no query.
    path: []const u8,
    query: []const u8 = "",
    /// The header lines, after the request line.
    headers: []const u8 = "",
    body: []const u8 = "",

    /// The value of the header `name` (any case), or null.
    pub fn header(r: *const Request, name: []const u8) ?[]const u8 {
        var it = std.mem.splitSequence(u8, r.headers, "\r\n");
        while (it.next()) |line| {
            const c = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..c], " "), name)) return std.mem.trim(u8, line[c + 1 ..], " \t");
        }
        return null;
    }

    /// The Content-Length, 0 when there is none, null when it is not a number.
    pub fn contentLength(r: *const Request) ?usize {
        const v = r.header("content-length") orelse return 0;
        return std.fmt.parseInt(usize, v, 10) catch null;
    }
};

/// Parse the request line and the headers. `head` ends at the blank line
/// (without "\r\n\r\n"). Null when it is not HTTP.
pub fn parseHead(head: []const u8) ?Request {
    const eol = std.mem.indexOf(u8, head, "\r\n") orelse head.len;
    var it = std.mem.splitScalar(u8, head[0..eol], ' ');
    const method = it.next() orelse return null;
    const target = it.next() orelse return null;
    const version = it.next() orelse return null;
    if (it.next() != null or method.len == 0 or !std.mem.startsWith(u8, version, "HTTP/1.")) return null;
    if (target.len == 0 or target[0] != '/') return null;
    const q = std.mem.indexOfScalar(u8, target, '?');
    return .{
        .method = method,
        .path = target[0 .. q orelse target.len],
        .query = if (q) |k| target[k + 1 ..] else "",
        .headers = if (eol + 2 <= head.len) head[eol + 2 ..] else "",
    };
}

pub const Response = struct {
    w: *Writer,
    /// A HEAD request: the headers only.
    head_only: bool = false,
    status: u16 = 0,
    discard: std.Io.Writer.Discarding = .init(&.{}),

    /// Write the status line and the headers. `extra` is more header
    /// lines, each with "\r\n". With no `length`, the body ends when the
    /// connection closes.
    pub fn start(res: *Response, status: u16, content_type: []const u8, length: ?usize, extra: []const u8) Writer.Error!void {
        res.status = status;
        try res.w.print("HTTP/1.1 {d} {s}\r\nContent-Type: {s}\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n", .{ status, reason(status), content_type });
        if (length) |n| try res.w.print("Content-Length: {d}\r\n", .{n});
        try res.w.writeAll(extra);
        try res.w.writeAll("\r\n");
    }

    /// Where the body goes. For HEAD, nowhere.
    pub fn body(res: *Response) *Writer {
        return if (res.head_only) &res.discard.writer else res.w;
    }

    /// A full response with a short body.
    pub fn send(res: *Response, status: u16, content_type: []const u8, data: []const u8) Writer.Error!void {
        try res.start(status, content_type, data.len, "");
        try res.body().writeAll(data);
    }
};

fn reason(status: u16) []const u8 {
    return switch (status) {
        200 => "OK",
        204 => "No Content",
        400 => "Bad Request",
        404 => "Not Found",
        405 => "Method Not Allowed",
        413 => "Content Too Large",
        503 => "Service Unavailable",
        else => "Unknown",
    };
}

// ---- the routes ---------------------------------------------------------------------

/// A route that a part of the panel adds (for example the sensor store).
pub const Route = struct {
    method: []const u8,
    /// The path, or a prefix of paths when it ends with "/".
    path: []const u8,
    ctx: *anyopaque,
    handle: *const fn (ctx: *anyopaque, req: *const Request, res: *Response) Writer.Error!void,

    fn matches(r: *const Route, req: *const Request) bool {
        if (!std.mem.eql(u8, r.method, req.method)) return false;
        if (std.mem.endsWith(u8, r.path, "/")) return std.mem.startsWith(u8, req.path, r.path);
        return std.mem.eql(u8, r.path, req.path);
    }
};

/// What the server serves. `handle` has no socket I/O, so the tests call it.
pub const Site = struct {
    history: hist.History,
    view: *ViewShare,
    /// The gzip of house-panel.wasm.
    wasm_gz: []const u8,
    routes: []const Route = &.{},
    /// The copy of the sensor store, for the sensor cards in the view.
    /// Null: the view is the server's dashboard only.
    store: ?*sensors.Share = null,
    /// The readings of the Energy tile (REQ-HOUSE-049). They have no
    /// email and no password (REQ-HOUSE-051). Null: no Energy cards.
    energy: ?*energy.Share = null,
    /// Monotonic seconds, for the age of the view.
    now_s: *const fn () i64 = monoS,
    /// Unix seconds, for the sensor cards.
    wall_s: *const fn () i64 = wallS,

    pub fn handle(site: *Site, req: *const Request, res: *Response) Writer.Error!void {
        for (site.routes) |*r| if (r.matches(req)) return r.handle(r.ctx, req, res);

        const get = std.mem.eql(u8, req.method, "GET");
        res.head_only = std.mem.eql(u8, req.method, "HEAD");
        const p = req.path;
        const known = std.mem.eql(u8, p, "/") or std.mem.eql(u8, p, "/house-panel.wasm") or
            std.mem.eql(u8, p, "/api/view") or std.mem.eql(u8, p, "/sensors.csv") or sensorPath(p) != null;
        if (!known) return res.send(404, "text/plain; charset=utf-8", "Not found\n");
        if (!get and !res.head_only) return res.send(405, "text/plain; charset=utf-8", "Use GET\n");

        if (std.mem.eql(u8, p, "/")) return site.sendPage(res);
        if (std.mem.eql(u8, p, "/house-panel.wasm")) {
            // Each browser accepts gzip. The wasm is about a third of its
            // size with it, in the binary and on the network.
            try res.start(200, "application/wasm", site.wasm_gz.len, "Content-Encoding: gzip\r\n");
            return res.body().writeAll(site.wasm_gz);
        }
        if (std.mem.eql(u8, p, "/api/view")) return site.sendView(res);
        if (std.mem.eql(u8, p, "/sensors.csv")) {
            try res.start(200, "text/csv; charset=utf-8", null, "Content-Disposition: attachment; filename=\"sensors.csv\"\r\n");
            return hist.writeCsv(site.history, res.body(), null);
        }
        const id = sensorPath(p).?;
        if (!site.history.has(id)) return res.send(404, "text/plain; charset=utf-8", "No sensor with this name\n");
        var hb: [160]u8 = undefined;
        var fb: [hist.max_name + 4]u8 = undefined;
        const extra = std.fmt.bufPrint(&hb, "Content-Disposition: attachment; filename=\"{s}\"\r\n", .{site.fileName(id, &fb)}) catch unreachable;
        try res.start(200, "text/csv; charset=utf-8", null, extra);
        return hist.writeCsv(site.history, res.body(), id);
    }

    fn sendPage(site: *Site, res: *Response) Writer.Error!void {
        const k = std.mem.indexOf(u8, page, downloads_marker).?;
        try res.start(200, "text/html; charset=utf-8", null, "");
        const w = res.body();
        try w.writeAll(page[0..k]);
        try writeDownloads(site.history, w);
        try w.writeAll(page[k + downloads_marker.len ..]);
    }

    /// The file name of the sensor `id`: "<label>.csv".
    fn fileName(site: *Site, id: []const u8, buf: *[hist.max_name + 4]u8) []const u8 {
        var x: hist.Sensor = .{};
        for (0..site.history.count()) |i| {
            if (site.history.sensor(i, &x) and std.mem.eql(u8, x.id(), id)) return csvName(&x, buf);
        }
        return csvName(&hist.Sensor.init(id, ""), buf);
    }

    fn sendView(site: *Site, res: *Response) Writer.Error!void {
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var buf: std.ArrayList(u8) = .empty;
        const at = site.view.copy(a, &buf);
        const json = site.withSensors(a, if (at != null) buf.items else null) orelse buf.items;
        if (at == null and json.len == 0)
            return res.send(503, "application/json", "{\"error\":\"The tablet has no data yet.\"}\n");
        // With only the sensor cards, the data is new now.
        const age: i64 = if (at) |t| @max(0, site.now_s() - t) else 0;
        var hb: [64]u8 = undefined;
        const extra = std.fmt.bufPrint(&hb, "X-Data-Age: {d}\r\n", .{age}) catch unreachable;
        try res.start(200, "application/json", json.len, extra);
        try res.body().writeAll(json);
    }

    /// The view JSON with the sensor cards and the Energy cards first, as
    /// the panel draws it (`sensors.Cards.merge`). Null when there are no
    /// such cards (the server JSON goes out as it is), or when there is no
    /// memory. `server`: the server's dashboard JSON, or null when there
    /// is none.
    fn withSensors(site: *Site, a: std.mem.Allocator, server: ?[]const u8) ?[]const u8 {
        const store = a.create(sensors.Store) catch return null;
        store.* = .{};
        if (site.store) |sh| sh.copy(store);
        const edata = a.create(energy.Data) catch return null;
        edata.* = .{};
        if (site.energy) |e| _ = e.copy(edata);
        const ecards = a.create(energy.Cards) catch return null;
        const cards = a.create(sensors.Cards) catch return null;
        cards.* = .{};
        const rooms = a.alloc(model.Room, sensors.max_cards) catch return null;
        // A server JSON that does not parse does not draw on the page
        // either: show the sensor cards only.
        const d: ?model.Dashboard = if (server) |j|
            std.json.parseFromSliceLeaky(model.Dashboard, a, j, .{ .ignore_unknown_fields = true, .allocate = .alloc_always }) catch null
        else
            null;
        const wall = site.wall_s();
        const dash_now = if (d) |x| x.now else wall;
        const extra = ecards.build(edata, wall, dash_now, if (d) |x| x.history_hours else energy.history_hours);
        if (store.n == 0 and extra.len == 0) return null;
        var out: model.Dashboard = undefined;
        const merged = cards.merge(store, if (d) |*x| x else null, &out, rooms, wall, @intCast(@divTrunc(hist.ukOffsetS(wall), 60)), extra) orelse return null;
        return std.json.Stringify.valueAlloc(a, merged.*, .{}) catch null;
    }
};

/// "/sensors/<id>.csv": the id, or null.
pub fn sensorPath(p: []const u8) ?[]const u8 {
    const pre = "/sensors/";
    if (!std.mem.startsWith(u8, p, pre) or !std.mem.endsWith(u8, p, ".csv")) return null;
    if (p.len < pre.len + ".csv".len) return null;
    const id = p[pre.len .. p.len - ".csv".len];
    return if (hist.validId(id)) id else null;
}

/// The file name of the readings of a sensor: its label and ".csv", for
/// example "Kitchen.csv". A label with a character that is not a letter, a
/// digit, a space or a hyphen gives the id ("a8032ab636ec.csv"), so the
/// name is safe in a header and on each phone.
pub fn csvName(s: *const hist.Sensor, buf: *[hist.max_name + 4]u8) []const u8 {
    const label = s.name();
    const ok = label.len > 0 and for (label) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', ' ', '-' => {},
        else => break false,
    } else true;
    return std.fmt.bufPrint(buf, "{s}.csv", .{if (ok) label else s.id()}) catch unreachable;
}

/// The list of downloads: one link for each sensor, and one for all.
fn writeDownloads(h: hist.History, w: *Writer) Writer.Error!void {
    const n = h.count();
    if (n == 0) {
        try w.writeAll("<p>No sensors yet. To add one, tap in to the cog settings menu on the tablet, then Sensors.</p>\n");
        return;
    }
    try w.writeAll("<ul class=\"dl\">\n");
    var s: hist.Sensor = .{};
    for (0..n) |i| {
        if (!h.sensor(i, &s)) break;
        var fb: [hist.max_name + 4]u8 = undefined;
        try w.print("<li><a href=\"/sensors/{s}.csv\" download=\"{s}\">", .{ s.id(), csvName(&s, &fb) });
        try writeEscaped(w, s.name());
        try w.writeAll("</a></li>\n");
    }
    try w.writeAll("<li><a href=\"/sensors.csv\" download><b>Download all</b></a></li>\n</ul>\n");
}

/// Text in HTML: & < > " ' as entities.
pub fn writeEscaped(w: *Writer, s: []const u8) Writer.Error!void {
    for (s) |c| switch (c) {
        '&' => try w.writeAll("&amp;"),
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        '"' => try w.writeAll("&quot;"),
        '\'' => try w.writeAll("&#39;"),
        else => try w.writeByte(c),
    };
}

// ---- the view that the panel draws now ------------------------------------------------

/// The last dashboard JSON of the panel. The panel's thread puts it, the
/// server's thread copies it. Each side holds the lock only for a copy.
pub const ViewShare = struct {
    lock: std.atomic.Mutex = .unlocked,
    json: []u8 = &.{},
    /// Monotonic seconds when the panel fetched it.
    at_s: i64 = 0,
    has: bool = false,

    fn acquire(v: *ViewShare) void {
        while (!v.lock.tryLock()) _ = linux.sched_yield();
    }

    /// Keep a copy of `json`, fetched at `at_s`. On no memory, the old copy
    /// stays.
    pub fn put(v: *ViewShare, json: []const u8, at_s: i64) void {
        const a = std.heap.page_allocator;
        const copy_ = a.dupe(u8, json) catch return;
        v.acquire();
        const old = v.json;
        v.json = copy_;
        v.at_s = at_s;
        v.has = true;
        v.lock.unlock();
        if (old.len > 0) a.free(old);
    }

    /// Copy the JSON into `out`. Returns the time of the fetch, or null
    /// when there is no JSON yet.
    pub fn copy(v: *ViewShare, a: std.mem.Allocator, out: *std.ArrayList(u8)) ?i64 {
        v.acquire();
        defer v.lock.unlock();
        if (!v.has) return null;
        out.clearRetainingCapacity();
        out.appendSlice(a, v.json) catch return null;
        return v.at_s;
    }
};

fn monoS() i64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @intCast(ts.sec);
}

fn wallS() i64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.REALTIME, &ts);
    return @intCast(ts.sec);
}

fn monoMs() i64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, @intCast(ts.sec)) * 1000 + @divTrunc(@as(i64, @intCast(ts.nsec)), 1_000_000);
}

// ---- the socket -------------------------------------------------------------------

pub const Server = struct {
    fd: i32,
    site: *Site,
    /// The request head and body of the connection now.
    buf: [max_head + max_body]u8 = undefined,
    out: [4096]u8 = undefined,

    /// Listen on 0.0.0.0:`port`.
    pub fn listen(port: u16) !i32 {
        const rc = linux.socket(linux.AF.INET, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0);
        if (linux.errno(rc) != .SUCCESS) return error.Socket;
        const fd: i32 = @intCast(rc);
        errdefer _ = linux.close(fd);
        const one: c_int = 1;
        _ = linux.setsockopt(fd, linux.SOL.SOCKET, linux.SO.REUSEADDR, std.mem.asBytes(&one), @sizeOf(c_int));
        const addr: linux.sockaddr.in = .{ .port = std.mem.nativeToBig(u16, port), .addr = 0 };
        if (linux.errno(linux.bind(fd, @ptrCast(&addr), @sizeOf(linux.sockaddr.in))) != .SUCCESS) return error.Bind;
        if (linux.errno(linux.listen(fd, 8)) != .SUCCESS) return error.Listen;
        return fd;
    }

    /// Serve on a new thread. `s` must stay in place.
    pub fn start(s: *Server) !void {
        const t = try std.Thread.spawn(.{ .stack_size = 256 * 1024 }, run, .{s});
        t.detach();
    }

    pub fn run(s: *Server) void {
        while (true) {
            const rc = linux.accept4(s.fd, null, null, linux.SOCK.CLOEXEC | linux.SOCK.NONBLOCK);
            switch (linux.errno(rc)) {
                .SUCCESS => {},
                .INTR, .AGAIN, .CONNABORTED => continue,
                else => {
                    // For example no more file handles: wait, then try again.
                    const t: linux.timespec = .{ .sec = 1, .nsec = 0 };
                    _ = linux.nanosleep(&t, null);
                    continue;
                },
            }
            const fd: i32 = @intCast(rc);
            s.serve(fd);
            _ = linux.close(fd);
        }
    }

    fn serve(s: *Server, fd: i32) void {
        const deadline = monoMs() + conn_ms;
        var conn: Conn = .{ .fd = fd, .deadline = deadline, .writer = .{ .vtable = &.{ .drain = Conn.drain }, .buffer = &s.out } };
        // Read up to the end of the head.
        var n: usize = 0;
        const head_end = while (true) {
            if (std.mem.indexOf(u8, s.buf[0..n], "\r\n\r\n")) |k| break k;
            if (n == max_head) return sendError(&conn, 400);
            const got = conn.recv(s.buf[n..max_head]) orelse return;
            n += got;
        };
        var req = parseHead(s.buf[0..head_end]) orelse return sendError(&conn, 400);
        const len = req.contentLength() orelse return sendError(&conn, 400);
        if (len > max_body) return sendError(&conn, 413);
        const body_start = head_end + 4;
        while (n < body_start + len) {
            const got = conn.recv(s.buf[n .. body_start + len]) orelse return;
            n += got;
        }
        req.body = s.buf[body_start .. body_start + len];
        var res: Response = .{ .w = &conn.writer };
        s.site.handle(&req, &res) catch return;
        conn.writer.flush() catch {};
    }

    fn sendError(conn: *Conn, status: u16) void {
        var res: Response = .{ .w = &conn.writer };
        res.send(status, "text/plain; charset=utf-8", "Bad request\n") catch return;
        conn.writer.flush() catch {};
    }
};

/// A non-blocking connection, with a time limit on each wait.
const Conn = struct {
    fd: i32,
    deadline: i64,
    writer: Writer,

    fn wait(c: *Conn, events: i16) bool {
        const left = c.deadline - monoMs();
        if (left <= 0) return false;
        var pfd = [1]linux.pollfd{.{ .fd = c.fd, .events = events }};
        const rc = linux.poll(&pfd, 1, @intCast(@min(left, idle_ms)));
        return linux.errno(rc) == .SUCCESS and rc == 1 and pfd[0].revents & events != 0;
    }

    /// Some bytes, or null at the end, on an error, or after the time limit.
    fn recv(c: *Conn, buf: []u8) ?usize {
        while (true) {
            const rc = linux.recvfrom(c.fd, buf.ptr, buf.len, 0, null, null);
            switch (linux.errno(rc)) {
                .SUCCESS => return if (rc == 0) null else rc,
                .INTR => continue,
                .AGAIN => if (!c.wait(linux.POLL.IN)) return null,
                else => return null,
            }
        }
    }

    fn sendAll(c: *Conn, data: []const u8) bool {
        var off: usize = 0;
        while (off < data.len) {
            const rc = linux.sendto(c.fd, data[off..].ptr, data.len - off, linux.MSG.NOSIGNAL, null, 0);
            switch (linux.errno(rc)) {
                .SUCCESS => off += rc,
                .INTR => {},
                .AGAIN => if (!c.wait(linux.POLL.OUT)) return false,
                else => return false,
            }
        }
        return true;
    }

    fn drain(w: *Writer, data: []const []const u8, splat: usize) Writer.Error!usize {
        const c: *Conn = @alignCast(@fieldParentPtr("writer", w));
        if (!c.sendAll(w.buffered())) return error.WriteFailed;
        w.end = 0;
        var n: usize = 0;
        for (data[0 .. data.len - 1]) |d| {
            if (!c.sendAll(d)) return error.WriteFailed;
            n += d.len;
        }
        const last = data[data.len - 1];
        for (0..splat) |_| {
            if (!c.sendAll(last)) return error.WriteFailed;
            n += last.len;
        }
        return n;
    }
};

// ---- tests ----------------------------------------------------------------------

const TestSite = struct {
    fake: hist.Fake = .{ .n = 3 },
    view: ViewShare = .{},
    site: Site = undefined,

    fn init(t: *TestSite) void {
        t.site = .{ .history = t.fake.history(), .view = &t.view, .wasm_gz = "\x1f\x8bWASM", .now_s = struct {
            fn f() i64 {
                return 1000;
            }
        }.f };
    }

    fn get(t: *TestSite, a: std.mem.Allocator, method: []const u8, path: []const u8) ![]u8 {
        var aw: std.Io.Writer.Allocating = .init(a);
        errdefer aw.deinit();
        const req: Request = .{ .method = method, .path = path };
        var res: Response = .{ .w = &aw.writer };
        try t.site.handle(&req, &res);
        return aw.toOwnedSlice();
    }
};

fn expectHas(hay: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, hay, needle) == null) {
        std.debug.print("not found: {s}\nin: {s}\n", .{ needle, hay });
        return error.TestUnexpectedResult;
    }
}

test "web: parse a request" {
    const r = parseHead("GET /sensors/bedroom.csv?x=1 HTTP/1.1\r\nHost: wall-tablet.local\r\nContent-Length: 12").?;
    try std.testing.expectEqualStrings("GET", r.method);
    try std.testing.expectEqualStrings("/sensors/bedroom.csv", r.path);
    try std.testing.expectEqualStrings("x=1", r.query);
    try std.testing.expectEqualStrings("wall-tablet.local", r.header("host").?);
    try std.testing.expectEqual(12, r.contentLength().?);
    try std.testing.expect(parseHead("hello") == null);
    try std.testing.expect(parseHead("GET nothing HTTP/1.1") == null);
    try std.testing.expect(parseHead("GET / SPDY") == null);
}

test "web: the page has the view, the downloads and the sentence about Not secure" {
    var t: TestSite = .{};
    t.init();
    const out = try t.get(std.testing.allocator, "GET", "/");
    defer std.testing.allocator.free(out);
    try expectHas(out, "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n");
    try expectHas(out, "<canvas");
    try expectHas(out, "<a href=\"/sensors/living-room.csv\" download=\"Living room.csv\">Living room</a>");
    try expectHas(out, "<a href=\"/sensors/bedroom.csv\" download=\"Bedroom.csv\">Bedroom</a>");
    try expectHas(out, "<a href=\"/sensors.csv\" download><b>Download all</b></a>");
    try expectHas(out, "<title>Your wall tablet</title>");
    try expectHas(out, "Download your readings (CSV)");
    try expectHas(out, "Your browser may say \"Not secure\". That is normal for this page. This website only exists on your Wi-Fi. Your temperature readings stay on the tablet and are never sent anywhere. The tablet only goes online to get train times, the weather and software updates. If you add a Bright account, the tablet also gets your energy usage from Bright.");
    // Plain words only (Sean's request).
    try std.testing.expect(std.mem.indexOf(u8, out, "UTC") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "home network") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, downloads_marker) == null);
    // The page asks only the tablet: no address of another server.
    try std.testing.expect(std.mem.indexOf(u8, out, "https://") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "seanmizen") == null);
}

test "web: with no sensors the page says so in plain words" {
    var t: TestSite = .{};
    t.init();
    t.site.history = hist.empty;
    const out = try t.get(std.testing.allocator, "GET", "/");
    defer std.testing.allocator.free(out);
    try expectHas(out, "No sensors yet. To add one, tap in to the cog settings menu on the tablet, then Sensors.");
    try std.testing.expect(std.mem.indexOf(u8, out, "Download all") == null);
}

test "web: the CSV routes" {
    var t: TestSite = .{};
    t.init();
    const a = std.testing.allocator;
    const one = try t.get(a, "GET", "/sensors/bedroom.csv");
    defer a.free(one);
    try expectHas(one, "Content-Type: text/csv; charset=utf-8\r\n");
    try expectHas(one, "Content-Disposition: attachment; filename=\"Bedroom.csv\"\r\n");
    try expectHas(one, "\r\n\r\ntime,temperature_c,humidity_pct\r\n2026-12-01 00:00,17.0,40.0\r\n");
    const all = try t.get(a, "GET", "/sensors.csv");
    defer a.free(all);
    try expectHas(all, "\r\n\r\nsensor,time,temperature_c,humidity_pct\r\nliving-room,2026-12-01 00:00,19.0,40.0\r\n");
    try expectHas(all, "bedroom,2026-12-01 00:20,17.2,42.0\r\n");
    const none = try t.get(a, "GET", "/sensors/garage.csv");
    defer a.free(none);
    try expectHas(none, "HTTP/1.1 404 Not Found\r\n");
    const bad = try t.get(a, "GET", "/sensors/..%2Fetc.csv");
    defer a.free(bad);
    try expectHas(bad, "HTTP/1.1 404 Not Found\r\n");
}

test "web: the view is the JSON of the panel, with its age" {
    var t: TestSite = .{};
    t.init();
    const a = std.testing.allocator;
    const before = try t.get(a, "GET", "/api/view");
    defer a.free(before);
    try expectHas(before, "HTTP/1.1 503 Service Unavailable\r\n");
    t.view.put("{\"now\":1796083200}", 990);
    defer std.heap.page_allocator.free(t.view.json);
    const after = try t.get(a, "GET", "/api/view");
    defer a.free(after);
    try expectHas(after, "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n");
    try expectHas(after, "X-Data-Age: 10\r\n");
    try std.testing.expect(std.mem.endsWith(u8, after, "\r\n\r\n{\"now\":1796083200}"));
}

test "web: the file name is the sensor label, else the id" {
    var b: [hist.max_name + 4]u8 = undefined;
    try std.testing.expectEqualStrings("Kitchen.csv", csvName(&hist.Sensor.init("a8032ab636ec", "Kitchen"), &b));
    try std.testing.expectEqualStrings("Bedroom 2.csv", csvName(&hist.Sensor.init("a8032ab636ec", "Bedroom 2"), &b));
    try std.testing.expectEqualStrings("Mum-and-Dad.csv", csvName(&hist.Sensor.init("a8032ab636ec", "Mum-and-Dad"), &b));
    try std.testing.expectEqualStrings("a8032ab636ec.csv", csvName(&hist.Sensor.init("a8032ab636ec", "Kids' room"), &b));
    try std.testing.expectEqualStrings("a8032ab636ec.csv", csvName(&hist.Sensor.init("a8032ab636ec", "a/b"), &b));
    try std.testing.expectEqualStrings("a8032ab636ec.csv", csvName(&hist.Sensor.init("a8032ab636ec", "Caf\xc3\xa9"), &b));
    try std.testing.expectEqualStrings("a8032ab636ec.csv", csvName(&hist.Sensor.init("a8032ab636ec", "\"x\""), &b));
    // No label: the id.
    try std.testing.expectEqualStrings("a8032ab636ec.csv", csvName(&hist.Sensor.init("a8032ab636ec", ""), &b));
}

/// A store with one sensor, "Kitchen", with readings each 15 minutes up
/// to `now`.
fn testStore(s: *sensors.Store, now: i64) void {
    s.* = .{};
    const id = sensors.parseId("a8032ab636ec").?;
    _ = s.add(id, "Kitchen", "10.0.0.5");
    var k: i64 = 8;
    while (k >= 0) : (k -= 1) s.record(0, .{ .t = 21.5, .h = 48 }, now - k * sensors.bucket_s, "10.0.0.9");
}

fn wallTest() i64 {
    return 1_796_985_900; // 2026-12-11 10:45 UTC
}

test "web: the view has the tablet's own sensor cards, as on the screen" {
    const a = std.testing.allocator;
    const sh = try a.create(sensors.Share);
    defer a.destroy(sh);
    sh.* = .{};
    const store = try a.create(sensors.Store);
    defer a.destroy(store);
    testStore(store, wallTest() - 60);
    sh.put(store);
    var t: TestSite = .{};
    t.init();
    t.site.store = sh;
    t.site.wall_s = wallTest;

    // No server data yet: the sensor cards only, new now, in UK time.
    const only = try t.get(a, "GET", "/api/view");
    defer a.free(only);
    try expectHas(only, "HTTP/1.1 200 OK\r\n");
    try expectHas(only, "X-Data-Age: 0\r\n");
    const k0 = std.mem.indexOf(u8, only, "\r\n\r\n").? + 4;
    {
        const d = try std.json.parseFromSlice(model.Dashboard, a, only[k0..], .{ .ignore_unknown_fields = true });
        defer d.deinit();
        try std.testing.expectEqual(wallTest(), d.value.now);
        try std.testing.expectEqual(0, d.value.tz_offset_min);
        try std.testing.expectEqual(1, d.value.rooms.len);
        try std.testing.expectEqualStrings("Kitchen", d.value.rooms[0].name);
    }

    // The server dashboard of a tablet with no token: no rooms. The page
    // gets the sensor card, with the same metrics, series and age as the
    // card on the screen (sensors.Cards).
    t.view.put("{\"now\":1796985880,\"tz_offset_min\":0,\"history_hours\":48,\"rooms\":[],\"weather\":{\"temp\":7.5},\"extra\":1}", 990);
    defer std.heap.page_allocator.free(t.view.json);
    const out = try t.get(a, "GET", "/api/view");
    defer a.free(out);
    try expectHas(out, "X-Data-Age: 10\r\n");
    const k = std.mem.indexOf(u8, out, "\r\n\r\n").? + 4;
    const d = try std.json.parseFromSlice(model.Dashboard, a, out[k..], .{ .ignore_unknown_fields = true });
    defer d.deinit();
    try std.testing.expectEqual(1_796_985_880, d.value.now);
    try std.testing.expectEqual(7.5, d.value.weather.?.temp);
    try std.testing.expectEqual(1, d.value.rooms.len);
    var cards: sensors.Cards = .{};
    var want: model.Dashboard = .{ .now = 1_796_985_880 };
    want.rooms = cards.build(store, wallTest(), want.now, want.history_hours);
    const got = d.value.rooms[0];
    const exp = want.rooms[0];
    try std.testing.expectEqualStrings(exp.id, got.id);
    try std.testing.expectEqualStrings("Kitchen", got.name);
    try std.testing.expectEqual(exp.stale_s, got.stale_s);
    try std.testing.expectEqual(2, got.metrics.len);
    for (exp.metrics, got.metrics) |e, g| {
        try std.testing.expectEqualStrings(e.metric, g.metric);
        try std.testing.expectEqualStrings(e.label, g.label);
        try std.testing.expectEqualStrings(e.unit, g.unit);
        try std.testing.expectEqual(e.decimals, g.decimals);
        try std.testing.expectEqual(e.now, g.now);
        try std.testing.expectEqual(e.age_s, g.age_s);
        try std.testing.expectEqual(e.series.len, g.series.len);
        for (e.series, g.series) |ev, gv| try std.testing.expectEqual(ev, gv);
    }
    try std.testing.expectEqual(@as(?f64, 21.5), got.metrics[0].now);
    try std.testing.expectEqual(@as(?i64, 40), got.metrics[0].age_s);
    try std.testing.expectEqual(192, got.metrics[0].series.len);
}

test "web: a server room stays, after the sensor cards" {
    const a = std.testing.allocator;
    const sh = try a.create(sensors.Share);
    defer a.destroy(sh);
    sh.* = .{};
    const store = try a.create(sensors.Store);
    defer a.destroy(store);
    testStore(store, wallTest() - 60);
    sh.put(store);
    var t: TestSite = .{};
    t.init();
    t.site.store = sh;
    t.site.wall_s = wallTest;
    t.view.put("{\"now\":1796985880,\"rooms\":[{\"id\":\"lounge\",\"name\":\"Lounge\",\"metrics\":[{\"metric\":\"temp\",\"label\":\"Temp\",\"unit\":\"C\",\"now\":20.0,\"series\":[19.5,null,20.0]}]}]}", 990);
    defer std.heap.page_allocator.free(t.view.json);
    const out = try t.get(a, "GET", "/api/view");
    defer a.free(out);
    const k = std.mem.indexOf(u8, out, "\r\n\r\n").? + 4;
    const d = try std.json.parseFromSlice(model.Dashboard, a, out[k..], .{ .ignore_unknown_fields = true });
    defer d.deinit();
    try std.testing.expectEqual(2, d.value.rooms.len);
    try std.testing.expectEqualStrings("Kitchen", d.value.rooms[0].name);
    try std.testing.expectEqualStrings("Lounge", d.value.rooms[1].name);
    const s = d.value.rooms[1].metrics[0].series;
    try std.testing.expectEqual(3, s.len);
    try std.testing.expectEqual(@as(?f64, null), s[1]);

    // With no sensors, the server JSON goes out as it is.
    store.* = .{};
    sh.put(store);
    const raw = try t.get(a, "GET", "/api/view");
    defer a.free(raw);
    try std.testing.expect(std.mem.endsWith(u8, raw, t.view.json));
}

test "web: the view has the Energy card after the sensor cards, and no email or password (REQ-HOUSE-049, REQ-HOUSE-051)" {
    const a = std.testing.allocator;
    const sh = try a.create(sensors.Share);
    defer a.destroy(sh);
    sh.* = .{};
    const store = try a.create(sensors.Store);
    defer a.destroy(store);
    testStore(store, wallTest() - 60);
    sh.put(store);
    const es = try a.create(energy.Share);
    defer a.destroy(es);
    es.* = .{};
    const ed = try a.create(energy.Data);
    defer a.destroy(ed);
    energy.demoData(ed, wallTest(), false);
    es.put(ed);
    var t: TestSite = .{};
    t.init();
    t.site.store = sh;
    t.site.energy = es;
    t.site.wall_s = wallTest;
    const out = try t.get(a, "GET", "/api/view");
    defer a.free(out);
    const k = std.mem.indexOf(u8, out, "\r\n\r\n").? + 4;
    const d = try std.json.parseFromSlice(model.Dashboard, a, out[k..], .{ .ignore_unknown_fields = true });
    defer d.deinit();
    try std.testing.expectEqual(2, d.value.rooms.len);
    try std.testing.expectEqualStrings("Kitchen", d.value.rooms[0].name);
    const e = d.value.rooms[1];
    try std.testing.expectEqualStrings("Electricity", e.name);
    try std.testing.expect(e.own_axis);
    // The web page draws the same bars and unit line as the tablet.
    try std.testing.expect(e.metrics[0].bars);
    try std.testing.expectEqualStrings("Pence per half hour", e.metrics[0].graph_unit);
    try std.testing.expectEqualStrings("£", e.metrics[0].prefix);
    try std.testing.expectEqual(energy.n_slots, e.metrics[0].series.len);
    // The Energy card alone, with no sensors.
    store.* = .{};
    sh.put(store);
    const only = try t.get(a, "GET", "/api/view");
    defer a.free(only);
    try expectHas(only, "\"name\":\"Electricity\"");
    // No email, no password, no token: the share has none of them.
    try std.testing.expect(std.mem.indexOf(u8, out, "@") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "password") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "token") == null);
    // The CSV stays sensors only.
    const csv = try t.get(a, "GET", "/sensors.csv");
    defer a.free(csv);
    try std.testing.expect(std.mem.indexOf(u8, csv, "Electricity") == null);
}

test "web: the wasm is gzip, HEAD has no body, other methods and paths are refused" {
    var t: TestSite = .{};
    t.init();
    const a = std.testing.allocator;
    const wasm = try t.get(a, "GET", "/house-panel.wasm");
    defer a.free(wasm);
    try expectHas(wasm, "Content-Type: application/wasm\r\n");
    try expectHas(wasm, "Content-Encoding: gzip\r\n");
    try expectHas(wasm, "Content-Length: 6\r\n");
    try std.testing.expect(std.mem.endsWith(u8, wasm, "\x1f\x8bWASM"));
    const head = try t.get(a, "HEAD", "/sensors.csv");
    defer a.free(head);
    try std.testing.expect(std.mem.endsWith(u8, head, "\r\n\r\n"));
    const post = try t.get(a, "POST", "/");
    defer a.free(post);
    try expectHas(post, "HTTP/1.1 405 Method Not Allowed\r\n");
    const missing = try t.get(a, "GET", "/favicon.ico");
    defer a.free(missing);
    try expectHas(missing, "HTTP/1.1 404 Not Found\r\n");
}

test "web: an added route comes first and gets the body" {
    const Store = struct {
        got: [32]u8 = undefined,
        len: usize = 0,
        fn handle(ctx: *anyopaque, req: *const Request, res: *Response) Writer.Error!void {
            const s: *@This() = @ptrCast(@alignCast(ctx));
            s.len = req.body.len;
            @memcpy(s.got[0..req.body.len], req.body);
            try res.send(204, "text/plain", "");
        }
    };
    var store: Store = .{};
    var t: TestSite = .{};
    t.init();
    const routes = [_]Route{.{ .method = "POST", .path = "/api/sensors/", .ctx = &store, .handle = Store.handle }};
    t.site.routes = &routes;
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    const req: Request = .{ .method = "POST", .path = "/api/sensors/reading", .body = "{\"t\":21.5}" };
    var res: Response = .{ .w = &aw.writer };
    try t.site.handle(&req, &res);
    try expectHas(aw.written(), "HTTP/1.1 204 No Content\r\n");
    try std.testing.expectEqualStrings("{\"t\":21.5}", store.got[0..store.len]);
}

test "web: names in the page are escaped" {
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeEscaped(&aw.writer, "<b>Tom & Jo's \"room\"</b>");
    try std.testing.expectEqualStrings("&lt;b&gt;Tom &amp; Jo&#39;s &quot;room&quot;&lt;/b&gt;", aw.written());
}
