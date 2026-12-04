//! DNS message parts for mdnsd-nt: read names (with compression), and write
//! records (without compression). No allocation: the caller gives buffers.

const std = @import("std");

pub const T = struct {
    pub const A: u16 = 1;
    pub const PTR: u16 = 12;
    pub const TXT: u16 = 16;
    pub const SRV: u16 = 33;
    pub const ANY: u16 = 255;
};

pub const class_in: u16 = 1;
/// The cache-flush bit (RFC 6762 10.2). Only on unique records.
pub const cache_flush: u16 = 0x8000;
/// The "unicast response" bit of a question (RFC 6762 5.4).
pub const qu_bit: u16 = 0x8000;

pub const Error = error{ Short, BadName, Full };

pub const Header = struct {
    id: u16,
    flags: u16,
    qd: u16,
    an: u16,
    ns: u16,
    ar: u16,

    pub fn isResponse(h: Header) bool {
        return h.flags & 0x8000 != 0;
    }
};

pub fn readHeader(msg: []const u8) Error!Header {
    if (msg.len < 12) return error.Short;
    return .{
        .id = be16(msg, 0),
        .flags = be16(msg, 2),
        .qd = be16(msg, 4),
        .an = be16(msg, 6),
        .ns = be16(msg, 8),
        .ar = be16(msg, 10),
    };
}

pub fn be16(b: []const u8, i: usize) u16 {
    return @as(u16, b[i]) << 8 | b[i + 1];
}

/// A name in dotted text form, lowercase, without the last dot.
pub const Name = struct {
    buf: [256]u8 = undefined,
    len: usize = 0,

    pub fn slice(n: *const Name) []const u8 {
        return n.buf[0..n.len];
    }

    pub fn eql(n: *const Name, text: []const u8) bool {
        return std.ascii.eqlIgnoreCase(n.slice(), text);
    }
};

/// Read the name at `pos`. Return the position after it (after the first
/// pointer, if the name has one).
pub fn readName(msg: []const u8, pos: usize, out: *Name) Error!usize {
    out.len = 0;
    var p = pos;
    var end: ?usize = null;
    var jumps: u8 = 0;
    while (true) {
        if (p >= msg.len) return error.Short;
        const l = msg[p];
        if (l == 0) {
            return end orelse p + 1;
        } else if (l & 0xc0 == 0xc0) {
            if (p + 1 >= msg.len) return error.Short;
            if (end == null) end = p + 2;
            jumps += 1;
            if (jumps > 16) return error.BadName;
            p = (@as(usize, l & 0x3f) << 8) | msg[p + 1];
        } else if (l & 0xc0 != 0) {
            return error.BadName;
        } else {
            if (p + 1 + l > msg.len) return error.Short;
            if (out.len + l + 1 > out.buf.len) return error.BadName;
            if (out.len > 0) {
                out.buf[out.len] = '.';
                out.len += 1;
            }
            for (msg[p + 1 .. p + 1 + l]) |c| {
                out.buf[out.len] = std.ascii.toLower(c);
                out.len += 1;
            }
            p += 1 + l;
        }
    }
}

/// A resource record as it is in a message. `data` points into the message.
pub const Record = struct {
    name: Name = .{},
    type: u16 = 0,
    class: u16 = 0,
    data: []const u8 = &.{},
};

pub fn readRecord(msg: []const u8, pos: usize, r: *Record) Error!usize {
    var p = try readName(msg, pos, &r.name);
    if (p + 10 > msg.len) return error.Short;
    r.type = be16(msg, p);
    r.class = be16(msg, p + 2);
    const dl = be16(msg, p + 8);
    p += 10;
    if (p + dl > msg.len) return error.Short;
    r.data = msg[p .. p + dl];
    return p + dl;
}

pub const Question = struct {
    name: Name = .{},
    type: u16 = 0,
    class: u16 = 0,
};

pub fn readQuestion(msg: []const u8, pos: usize, q: *Question) Error!usize {
    const p = try readName(msg, pos, &q.name);
    if (p + 4 > msg.len) return error.Short;
    q.type = be16(msg, p);
    q.class = be16(msg, p + 2);
    return p + 4;
}

/// Writes one message. Names are not compressed: the messages are small.
pub const Writer = struct {
    buf: []u8,
    len: usize = 12,
    counts: [4]u16 = .{ 0, 0, 0, 0 },

    pub const Section = enum(u2) { question, answer, authority, additional };

    pub fn init(buf: []u8, id: u16, flags: u16) Writer {
        @memset(buf[0..12], 0);
        std.mem.writeInt(u16, buf[0..2], id, .big);
        std.mem.writeInt(u16, buf[2..4], flags, .big);
        return .{ .buf = buf };
    }

    fn put(w: *Writer, bytes: []const u8) Error!void {
        if (w.len + bytes.len > w.buf.len) return error.Full;
        @memcpy(w.buf[w.len .. w.len + bytes.len], bytes);
        w.len += bytes.len;
    }

    fn put16(w: *Writer, v: u16) Error!void {
        var b: [2]u8 = undefined;
        std.mem.writeInt(u16, &b, v, .big);
        try w.put(&b);
    }

    fn put32(w: *Writer, v: u32) Error!void {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, v, .big);
        try w.put(&b);
    }

    /// Write a dotted name. A label can contain spaces (an instance name).
    pub fn name(w: *Writer, text: []const u8) Error!void {
        var it = std.mem.splitScalar(u8, text, '.');
        while (it.next()) |label| {
            if (label.len == 0 or label.len > 63) return error.BadName;
            try w.put(&.{@intCast(label.len)});
            try w.put(label);
        }
        try w.put(&.{0});
    }

    pub fn question(w: *Writer, n: []const u8, t: u16, class: u16) Error!void {
        try w.name(n);
        try w.put16(t);
        try w.put16(class);
        w.counts[0] += 1;
    }

    fn head(w: *Writer, s: Section, n: []const u8, t: u16, class: u16, ttl: u32) Error!usize {
        try w.name(n);
        try w.put16(t);
        try w.put16(class);
        try w.put32(ttl);
        const at = w.len;
        try w.put16(0);
        w.counts[@intFromEnum(s)] += 1;
        return at;
    }

    fn done(w: *Writer, at: usize) void {
        std.mem.writeInt(u16, w.buf[at..][0..2], @intCast(w.len - at - 2), .big);
    }

    pub fn a(w: *Writer, s: Section, n: []const u8, class: u16, ttl: u32, ip: [4]u8) Error!void {
        const at = try w.head(s, n, T.A, class, ttl);
        try w.put(&ip);
        w.done(at);
    }

    pub fn ptr(w: *Writer, s: Section, n: []const u8, class: u16, ttl: u32, target: []const u8) Error!void {
        const at = try w.head(s, n, T.PTR, class, ttl);
        try w.name(target);
        w.done(at);
    }

    pub fn srv(w: *Writer, s: Section, n: []const u8, class: u16, ttl: u32, port: u16, target: []const u8) Error!void {
        const at = try w.head(s, n, T.SRV, class, ttl);
        try w.put16(0); // priority
        try w.put16(0); // weight
        try w.put16(port);
        try w.name(target);
        w.done(at);
    }

    /// An empty TXT record: one zero-length string (RFC 6763 6.1).
    pub fn txtEmpty(w: *Writer, s: Section, n: []const u8, class: u16, ttl: u32) Error!void {
        const at = try w.head(s, n, T.TXT, class, ttl);
        try w.put(&.{0});
        w.done(at);
    }

    pub fn finish(w: *Writer) []const u8 {
        for (w.counts, 0..) |c, i| std.mem.writeInt(u16, w.buf[4 + 2 * i ..][0..2], c, .big);
        return w.buf[0..w.len];
    }
};

test "write a question and read it back" {
    var buf: [512]u8 = undefined;
    var w = Writer.init(&buf, 7, 0);
    try w.question("Netthings-AAAA.local", T.A, class_in);
    try w.a(.answer, "netthings-aaaa.local", class_in | cache_flush, 120, .{ 192, 0, 2, 10 });
    const msg = w.finish();
    const h = try readHeader(msg);
    try std.testing.expectEqual(@as(u16, 1), h.qd);
    try std.testing.expectEqual(@as(u16, 1), h.an);
    var q: Question = .{};
    const p = try readQuestion(msg, 12, &q);
    try std.testing.expect(q.name.eql("netthings-aaaa.local"));
    var r: Record = .{};
    _ = try readRecord(msg, p, &r);
    try std.testing.expectEqualSlices(u8, &.{ 192, 0, 2, 10 }, r.data);
}

test "read a compressed name" {
    // 12-byte header, then "a.local" at 12, then a pointer to it at 21.
    const msg = @as([12]u8, @splat(0)) ++ [_]u8{ 1, 'a', 5, 'l', 'o', 'c', 'a', 'l', 0 } ++ [_]u8{ 2, 'x', 'y', 0xc0, 12 };
    var n: Name = .{};
    const end = try readName(&msg, 21, &n);
    try std.testing.expect(n.eql("xy.a.local"));
    try std.testing.expectEqual(@as(usize, msg.len), end);
}

test "a pointer loop is an error" {
    const msg = @as([12]u8, @splat(0)) ++ [_]u8{ 0xc0, 12 };
    var n: Name = .{};
    try std.testing.expectError(error.BadName, readName(&msg, 12, &n));
}
