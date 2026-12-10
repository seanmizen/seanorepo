//! mdnsd-nt: a small mDNS responder for the NetThings tablet
//! (REQ-NETTHINGS-005, REQ-NETTHINGS-020). The initramfs has no avahi, so this program is
//! static, has no libc, and uses no allocator.
//!
//! What it does (RFC 6762, RFC 6763, only the parts that a kiosk needs):
//!
//! - It answers A questions for `<name>.local` and for each extra name
//!   (`-a wall-tablet`) with the IPv4 address of one interface (default
//!   wlan0). It reads the address again each second, so it sees a new DHCP
//!   lease or a Wi-Fi change.
//! - It announces services (`-s _ssh._tcp=22`). A service is on the first
//!   name, or on the name after `@` (`-s _http._tcp=80@wall-tablet`). The
//!   instance name is the name, so `ssh root@<name>.local` and a service
//!   browser agree. With `-S` in place of `-s`, it announces the service
//!   only while a TCP socket listens on its port.
//! - Before it uses a name, it probes three times. If a different device
//!   has the name, it uses `<name>-2`, then `<name>-3`, and so on. Each
//!   name probes by itself. It writes the names that passed their probes
//!   to /tmp/mdns-names, one line each: `<name> <name in use>`.
//!
//! Usage:
//!   mdnsd-nt [-i wlan0] [-n name] [-a name]... [-s|-S _svc._tcp=PORT[@name]]...
//!   mdnsd-nt -q <name>.local        print the address of a name, then exit
//!   mdnsd-nt -b _ssh._tcp           list the instances of a service, then exit

const std = @import("std");
const linux = std.os.linux;
const dns = @import("dns.zig");

const mdns_port: u16 = 5353;
const mdns_group = [4]u8{ 224, 0, 0, 251 };
const ttl_host: u32 = 120;
const ttl_other: u32 = 4500;
const max_services = 4;
const max_hosts = 3;
const names_path = "/tmp/mdns-names";
const names_tmp = "/tmp/mdns-names.new";

fn log(comptime fmt: []const u8, args: anytype) void {
    if (@import("builtin").is_test) return;
    var buf: [512]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "mdnsd-nt: " ++ fmt ++ "\n", args) catch return;
    _ = linux.write(2, s.ptr, s.len);
}

fn out(comptime fmt: []const u8, args: anytype) void {
    var buf: [512]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, fmt ++ "\n", args) catch return;
    _ = linux.write(1, s.ptr, s.len);
}

fn nowMs() u64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * 1000 + @as(u64, @intCast(ts.nsec)) / 1_000_000;
}

fn ok(rc: usize) bool {
    return linux.errno(rc) == .SUCCESS;
}

const MreqN = extern struct {
    multiaddr: [4]u8,
    address: [4]u8,
    ifindex: i32,
};

fn sockaddrIn(ip: [4]u8, port: u16) linux.sockaddr.in {
    return .{ .port = std.mem.nativeToBig(u16, port), .addr = @bitCast(ip) };
}

fn setInt(fd: i32, level: i32, opt: u32, v: i32) void {
    _ = linux.setsockopt(fd, level, opt, std.mem.asBytes(&v), @sizeOf(i32));
}

fn ifreqFor(ifname: []const u8) linux.ifreq {
    var r = std.mem.zeroes(linux.ifreq);
    const n = @min(ifname.len, r.ifrn.name.len - 1);
    @memcpy(r.ifrn.name[0..n], ifname[0..n]);
    return r;
}

/// The IPv4 address of the interface, or null when it has none.
fn ifAddr(fd: i32, ifname: []const u8) ?[4]u8 {
    var r = ifreqFor(ifname);
    if (!ok(linux.ioctl(fd, linux.SIOCGIFADDR, @intFromPtr(&r)))) return null;
    const sin: *const linux.sockaddr.in = @ptrCast(@alignCast(&r.ifru.addr));
    return @bitCast(sin.addr);
}

fn ifIndex(fd: i32, ifname: []const u8) i32 {
    var r = ifreqFor(ifname);
    if (!ok(linux.ioctl(fd, linux.SIOCGIFINDEX, @intFromPtr(&r)))) return 0;
    return r.ifru.ivalue;
}

/// One name: `<base>.local`, or `<base>-N.local` after a conflict. Each name
/// probes by itself, so a conflict on one name does not stop the others.
const Host = struct {
    base: []const u8,
    suffix: u32 = 0,
    buf: [80]u8 = undefined,
    len: usize = 0,
    label_len: usize = 0,
    state: enum { no_address, probing, announcing, running } = .no_address,
    step: u8 = 0,
    next_ms: u64 = 0,
    conflicts: u32 = 0,

    /// "<label>.local"
    fn name(h: *const Host) []const u8 {
        return h.buf[0..h.len];
    }

    /// "<base>" or "<base>-N"
    fn label(h: *const Host) []const u8 {
        return h.buf[0..h.label_len];
    }

    fn won(h: *const Host) bool {
        return h.state == .announcing or h.state == .running;
    }

    fn setName(h: *Host) void {
        const s = if (h.suffix == 0)
            std.fmt.bufPrint(&h.buf, "{s}.local", .{h.base})
        else
            std.fmt.bufPrint(&h.buf, "{s}-{d}.local", .{ h.base, h.suffix });
        h.len = if (s) |t| t.len else |_| 0;
        h.label_len = h.len -| ".local".len;
    }
};

const Service = struct {
    type_buf: [64]u8 = undefined,
    type_len: usize = 0,
    port: u16 = 0,
    /// The index of the name that has this service.
    host: usize = 0,
    /// `-S`: announce the service only while a TCP socket listens on its
    /// port.
    when_listening: bool = false,
    active: bool = true,

    fn typeName(s: *const Service) []const u8 {
        return s.type_buf[0..s.type_len];
    }
};

/// The tests read the sent messages here, not from a socket.
const Capture = struct {
    buf: [1024]u8 = undefined,
    len: usize = 0,
    count: usize = 0,

    fn last(c: *const Capture) []const u8 {
        return c.buf[0..c.len];
    }
};

const Responder = struct {
    fd: i32,
    ifname: []const u8,
    hosts: []Host,
    services: []Service,
    ip: ?[4]u8 = null,
    ifindex: i32 = 0,
    write_names: bool = true,
    capture: ?*Capture = null,

    fn instance(r: *const Responder, svc: *const Service, buf: []u8) []const u8 {
        return std.fmt.bufPrint(buf, "{s}.{s}.local", .{ r.hosts[svc.host].label(), svc.typeName() }) catch "";
    }

    /// The names that passed their probes: one line each, "<base> <label>".
    fn namesText(r: *const Responder, buf: []u8) []const u8 {
        var n: usize = 0;
        for (r.hosts) |*h| {
            if (!h.won()) continue;
            const s = std.fmt.bufPrint(buf[n..], "{s} {s}\n", .{ h.base, h.label() }) catch break;
            n += s.len;
        }
        return buf[0..n];
    }

    /// Write the names in use to /tmp/mdns-names, for the panel. A rename
    /// makes the change in one step.
    fn writeNames(r: *const Responder) void {
        if (!r.write_names) return;
        var buf: [512]u8 = undefined;
        const text = r.namesText(&buf);
        const rc = linux.open(names_tmp, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, 0o644);
        if (!ok(rc)) return;
        _ = linux.write(@intCast(rc), text.ptr, text.len);
        _ = linux.close(@intCast(rc));
        _ = linux.rename(names_tmp, names_path);
    }

    fn startProbe(r: *Responder, h: *Host, delay_ms: u64) void {
        _ = r;
        h.state = .probing;
        h.step = 0;
        h.next_ms = nowMs() + delay_ms;
    }

    fn conflict(r: *Responder, h: *Host, why: []const u8) void {
        h.conflicts += 1;
        const old = h.suffix;
        h.suffix = if (old == 0) 2 else old + 1;
        log("{s}: another device uses this name ({s}). Try {s}-{d}", .{ h.label(), why, h.base, h.suffix });
        h.setName();
        r.writeNames();
        // RFC 6762 8.1: after 15 conflicts, wait 5 s before each probe.
        r.startProbe(h, if (h.conflicts > 15) 5000 else 0);
    }

    /// Read the address again. Join the group and probe when it changes.
    fn checkAddress(r: *Responder) void {
        const ip = ifAddr(r.fd, r.ifname);
        if (std.meta.eql(ip, r.ip)) return;
        r.ip = ip;
        if (ip) |a| {
            r.ifindex = ifIndex(r.fd, r.ifname);
            const m: MreqN = .{ .multiaddr = mdns_group, .address = a, .ifindex = r.ifindex };
            // EADDRINUSE: this socket is a member already. That is correct.
            _ = linux.setsockopt(r.fd, linux.IPPROTO.IP, linux.IP.ADD_MEMBERSHIP, std.mem.asBytes(&m), @sizeOf(MreqN));
            _ = linux.setsockopt(r.fd, linux.IPPROTO.IP, linux.IP.MULTICAST_IF, std.mem.asBytes(&m), @sizeOf(MreqN));
            log("{s} has {d}.{d}.{d}.{d}: probe the names", .{ r.ifname, a[0], a[1], a[2], a[3] });
            // RFC 6762 8.1: wait a random 0 to 250 ms before the first probe.
            var rnd: [1]u8 = undefined;
            _ = linux.getrandom(&rnd, 1, 0);
            for (r.hosts) |*h| r.startProbe(h, rnd[0]);
        } else {
            log("{s} has no IPv4 address: wait", .{r.ifname});
            for (r.hosts) |*h| h.state = .no_address;
        }
        r.writeNames();
    }

    /// Start or stop each `-S` service when a TCP socket starts or stops
    /// listening on its port.
    fn checkServices(r: *Responder) void {
        for (r.services) |*s| {
            if (!s.when_listening) continue;
            const now = listening(s.port);
            if (now == s.active) continue;
            s.active = now;
            const h = &r.hosts[s.host];
            log("{s} on port {d}: {s}", .{ s.typeName(), s.port, if (now) "announce" else "stop" });
            if (h.state != .running) continue;
            if (now) {
                h.state = .announcing;
                h.step = 0;
                h.next_ms = nowMs();
            } else r.sendGoodbye(s);
        }
    }

    fn sendTo(r: *Responder, msg: []const u8, ip: [4]u8, port: u16) void {
        if (r.capture) |c| {
            @memcpy(c.buf[0..msg.len], msg);
            c.len = msg.len;
            c.count += 1;
            return;
        }
        const sa = sockaddrIn(ip, port);
        _ = linux.sendto(r.fd, msg.ptr, msg.len, 0, @ptrCast(&sa), @sizeOf(linux.sockaddr.in));
    }

    /// The probe of one name: its A record and the SRV records of its
    /// services, also of the services that are not active now.
    fn sendProbe(r: *Responder, hi: usize) void {
        const h = &r.hosts[hi];
        var buf: [1024]u8 = undefined;
        var w = dns.Writer.init(&buf, 0, 0);
        var ib: [128]u8 = undefined;
        w.question(h.name(), dns.T.ANY, dns.class_in) catch return;
        for (r.services) |*s| if (s.host == hi) w.question(r.instance(s, &ib), dns.T.ANY, dns.class_in) catch return;
        w.a(.authority, h.name(), dns.class_in, ttl_host, r.ip.?) catch return;
        for (r.services) |*s| if (s.host == hi) w.srv(.authority, r.instance(s, &ib), dns.class_in, ttl_host, s.port, h.name()) catch return;
        r.sendTo(w.finish(), mdns_group, mdns_port);
    }

    /// All records of one name, as an unsolicited response (RFC 6762 8.3).
    fn sendAnnounce(r: *Responder, hi: usize) void {
        const h = &r.hosts[hi];
        var buf: [1024]u8 = undefined;
        var w = dns.Writer.init(&buf, 0, 0x8400);
        var ib: [128]u8 = undefined;
        const flush = dns.class_in | dns.cache_flush;
        w.a(.answer, h.name(), flush, ttl_host, r.ip.?) catch return;
        for (r.services) |*s| {
            if (s.host != hi or !s.active) continue;
            var tb: [80]u8 = undefined;
            const tn = std.fmt.bufPrint(&tb, "{s}.local", .{s.typeName()}) catch return;
            const inst = r.instance(s, &ib);
            w.ptr(.answer, "_services._dns-sd._udp.local", dns.class_in, ttl_other, tn) catch return;
            w.ptr(.answer, tn, dns.class_in, ttl_other, inst) catch return;
            w.srv(.answer, inst, flush, ttl_host, s.port, h.name()) catch return;
            w.txtEmpty(.answer, inst, flush, ttl_other) catch return;
        }
        r.sendTo(w.finish(), mdns_group, mdns_port);
    }

    /// A PTR record with TTL 0: the service stops (RFC 6762 10.1).
    fn sendGoodbye(r: *Responder, s: *const Service) void {
        var buf: [512]u8 = undefined;
        var w = dns.Writer.init(&buf, 0, 0x8400);
        var ib: [128]u8 = undefined;
        var tb: [80]u8 = undefined;
        const tn = std.fmt.bufPrint(&tb, "{s}.local", .{s.typeName()}) catch return;
        w.ptr(.answer, tn, dns.class_in, 0, r.instance(s, &ib)) catch return;
        r.sendTo(w.finish(), mdns_group, mdns_port);
    }

    fn tick(r: *Responder) void {
        if (r.ip == null) return;
        const now = nowMs();
        for (r.hosts, 0..) |*h, hi| {
            if (now < h.next_ms) continue;
            switch (h.state) {
                .no_address, .running => {},
                .probing => {
                    if (h.step < 3) {
                        r.sendProbe(hi);
                        h.step += 1;
                        h.next_ms = now + 250;
                    } else {
                        log("name {s} is ours: announce", .{h.name()});
                        h.state = .announcing;
                        h.step = 0;
                        h.next_ms = now;
                        r.writeNames();
                    }
                },
                .announcing => {
                    r.sendAnnounce(hi);
                    h.step += 1;
                    h.next_ms = now + 1000;
                    if (h.step >= 2) h.state = .running;
                },
            }
        }
    }

    /// The milliseconds until the next probe or announcement (at most 1 s).
    fn waitMs(r: *const Responder) u64 {
        const now = nowMs();
        var wait: u64 = 1000;
        for (r.hosts) |*h| {
            if (h.state != .probing and h.state != .announcing) continue;
            wait = @min(wait, if (h.next_ms > now) h.next_ms - now else 0);
        }
        return wait;
    }

    /// The index of the name that owns this record name: the host name, or
    /// the instance name of one of its services.
    fn owner(r: *const Responder, n: *const dns.Name) ?usize {
        var ib: [128]u8 = undefined;
        for (r.hosts, 0..) |*h, hi| if (n.eql(h.name())) return hi;
        for (r.services) |*s| if (n.eql(r.instance(s, &ib))) return s.host;
        return null;
    }

    fn receive(r: *Responder, msg: []const u8, from: linux.sockaddr.in) void {
        const h = dns.readHeader(msg) catch return;
        var p: usize = 12;
        var q: dns.Question = .{};
        var hit: [max_hosts]bool = @splat(false);
        if (h.isResponse()) {
            // A response that gives one of our names a different value is a
            // conflict for that name (RFC 6762 9). Our own packets do not
            // come back (IP_MULTICAST_LOOP is 0).
            var i: u32 = 0;
            while (i < h.qd) : (i += 1) p = dns.readQuestion(msg, p, &q) catch return;
            var rec: dns.Record = .{};
            i = 0;
            while (i < @as(u32, h.an) + h.ns + h.ar) : (i += 1) {
                p = dns.readRecord(msg, p, &rec) catch break;
                const hi = r.owner(&rec.name) orelse continue;
                if (r.hosts[hi].state == .no_address) continue;
                if (rec.type == dns.T.A and r.ip != null and std.mem.eql(u8, rec.data, &r.ip.?)) continue;
                if (rec.type == dns.T.A or rec.type == dns.T.SRV) hit[hi] = true;
            }
            // One conflict for each name, also when the response has an A
            // and an SRV record for it.
            for (r.hosts, 0..) |*host, hi| if (hit[hi]) r.conflict(host, "a response");
            return;
        }
        if (r.ip == null) return;
        const legacy = std.mem.bigToNative(u16, from.port) != mdns_port;
        // First read all questions, then write the answers: in a legacy
        // reply the questions come before the answers.
        var want_a: [max_hosts]bool = @splat(false);
        var want: [max_services]struct { types: bool = false, ptr: bool = false, srv: bool = false, txt: bool = false } = @splat(.{});
        var buf: [1024]u8 = undefined;
        var w = dns.Writer.init(&buf, if (legacy) h.id else 0, 0x8400);
        var ib: [128]u8 = undefined;
        var tb: [80]u8 = undefined;
        var i: u32 = 0;
        while (i < h.qd) : (i += 1) {
            p = dns.readQuestion(msg, p, &q) catch return;
            const t = q.type;
            if (legacy) w.question(q.name.slice(), t, q.class & 0x7fff) catch return;
            for (r.hosts, 0..) |*host, hi| {
                if (q.name.eql(host.name()) and (t == dns.T.A or t == dns.T.ANY)) want_a[hi] = true;
            }
            for (r.services, 0..) |*s, k| {
                const tn = std.fmt.bufPrint(&tb, "{s}.local", .{s.typeName()}) catch return;
                const inst = r.instance(s, &ib);
                if (q.name.eql("_services._dns-sd._udp.local") and (t == dns.T.PTR or t == dns.T.ANY)) want[k].types = true;
                if (q.name.eql(tn) and (t == dns.T.PTR or t == dns.T.ANY)) want[k] = .{ .types = want[k].types, .ptr = true, .srv = true, .txt = true };
                if (q.name.eql(inst) and (t == dns.T.SRV or t == dns.T.ANY)) want[k].srv = true;
                if (q.name.eql(inst) and (t == dns.T.TXT or t == dns.T.ANY)) want[k].txt = true;
            }
        }
        // A probe from another device for a name that we probe too: the
        // device with the larger address keeps the name (RFC 6762 8.2).
        if (h.ns > 0) {
            var rec: dns.Record = .{};
            i = 0;
            while (i < @as(u32, h.an) + h.ns) : (i += 1) {
                p = dns.readRecord(msg, p, &rec) catch break;
                if (i < h.an or rec.type != dns.T.A or rec.data.len != 4) continue;
                for (r.hosts) |*host| {
                    if (host.state != .probing or !rec.name.eql(host.name())) continue;
                    if (std.mem.order(u8, rec.data, &r.ip.?) == .gt) r.conflict(host, "a probe from a larger address");
                }
            }
        }
        // Answer only for the names that passed their probes.
        const flush: u16 = if (legacy) dns.class_in else dns.class_in | dns.cache_flush;
        const th: u32 = if (legacy) 10 else ttl_host;
        const to: u32 = if (legacy) 10 else ttl_other;
        for (r.services, 0..) |*s, k| {
            const host = &r.hosts[s.host];
            if (!s.active or host.state != .running) continue;
            const tn = std.fmt.bufPrint(&tb, "{s}.local", .{s.typeName()}) catch return;
            const inst = r.instance(s, &ib);
            if (want[k].types) w.ptr(.answer, "_services._dns-sd._udp.local", dns.class_in, to, tn) catch return;
            if (want[k].ptr) w.ptr(.answer, tn, dns.class_in, to, inst) catch return;
            if (want[k].srv) {
                w.srv(.answer, inst, flush, th, s.port, host.name()) catch return;
                want_a[s.host] = true;
            }
            if (want[k].txt) w.txtEmpty(.answer, inst, flush, to) catch return;
        }
        for (r.hosts, 0..) |*host, hi| {
            if (want_a[hi] and host.state == .running) w.a(.answer, host.name(), flush, th, r.ip.?) catch return;
        }
        if (w.counts[1] == 0) return;
        const reply = w.finish();
        if (legacy) r.sendTo(reply, @bitCast(from.addr), std.mem.bigToNative(u16, from.port)) else r.sendTo(reply, mdns_group, mdns_port);
    }
};

/// True when a line of /proc/net/tcp or /proc/net/tcp6 text shows a socket
/// that listens (state 0A) on the port. The header line does not match.
fn tcpListens(text: []const u8, port: u16) bool {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var t = std.mem.tokenizeScalar(u8, line, ' ');
        _ = t.next() orelse continue; // "0:"
        const local = t.next() orelse continue;
        _ = t.next() orelse continue; // the remote address
        const st = t.next() orelse continue;
        if (!std.mem.eql(u8, st, "0A")) continue;
        const colon = std.mem.lastIndexOfScalar(u8, local, ':') orelse continue;
        const p = std.fmt.parseInt(u16, local[colon + 1 ..], 16) catch continue;
        if (p == port) return true;
    }
    return false;
}

var proc_buf: [4096]u8 = undefined;

/// True when a TCP socket (IPv4 or IPv6) listens on the port.
fn listening(port: u16) bool {
    for ([_][*:0]const u8{ "/proc/net/tcp", "/proc/net/tcp6" }) |path| {
        const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
        if (!ok(rc)) continue;
        const fd: i32 = @intCast(rc);
        defer _ = linux.close(fd);
        // Read the file in parts. A part ends at its last full line. The
        // rest of the line goes to the start of the next part.
        var have: usize = 0;
        while (true) {
            const n = linux.read(fd, proc_buf[have..].ptr, proc_buf.len - have);
            if (!ok(n) or n == 0) {
                if (tcpListens(proc_buf[0..have], port)) return true;
                break;
            }
            have += n;
            const nl = std.mem.lastIndexOfScalar(u8, proc_buf[0..have], '\n') orelse {
                if (have == proc_buf.len) have = 0;
                continue;
            };
            if (tcpListens(proc_buf[0..nl], port)) return true;
            const rest = have - nl - 1;
            std.mem.copyForwards(u8, proc_buf[0..rest], proc_buf[nl + 1 .. have]);
            have = rest;
        }
    }
    return false;
}

fn openSocket(port: u16) i32 {
    const rc = linux.socket(linux.AF.INET, linux.SOCK.DGRAM | linux.SOCK.CLOEXEC, 0);
    if (!ok(rc)) {
        log("cannot make a UDP socket", .{});
        linux.exit(1);
    }
    const fd: i32 = @intCast(rc);
    setInt(fd, linux.SOL.SOCKET, linux.SO.REUSEADDR, 1);
    setInt(fd, linux.IPPROTO.IP, linux.IP.MULTICAST_TTL, 255);
    setInt(fd, linux.IPPROTO.IP, linux.IP.MULTICAST_LOOP, 0);
    const sa = sockaddrIn(.{ 0, 0, 0, 0 }, port);
    if (!ok(linux.bind(fd, @ptrCast(&sa), @sizeOf(linux.sockaddr.in)))) {
        log("cannot bind UDP port {d}", .{port});
        linux.exit(1);
    }
    return fd;
}

fn recvOne(fd: i32, buf: []u8, from: *linux.sockaddr.in) ?[]const u8 {
    var alen: linux.socklen_t = @sizeOf(linux.sockaddr.in);
    const n = linux.recvfrom(fd, buf.ptr, buf.len, 0, @ptrCast(from), &alen);
    if (!ok(n)) return null;
    return buf[0..n];
}

fn waitReadable(fd: i32, ms: i32) bool {
    var pfd = [1]linux.pollfd{.{ .fd = fd, .events = linux.POLL.IN, .revents = 0 }};
    const rc = linux.poll(&pfd, 1, ms);
    return ok(rc) and rc > 0;
}

/// One-shot client: send one question to the group from a normal port, and
/// print the answers that come in 2 s.
fn client(question: []const u8, qtype: u16) void {
    const fd = openSocket(0);
    var buf: [1500]u8 = undefined;
    var w = dns.Writer.init(&buf, 0x4e54, 0);
    w.question(question, qtype, dns.class_in) catch return;
    const msg = w.finish();
    const sa = sockaddrIn(mdns_group, mdns_port);
    _ = linux.sendto(fd, msg.ptr, msg.len, 0, @ptrCast(&sa), @sizeOf(linux.sockaddr.in));
    const end = nowMs() + 2000;
    var found = false;
    while (nowMs() < end) {
        if (!waitReadable(fd, @intCast(end - nowMs()))) continue;
        var from: linux.sockaddr.in = undefined;
        const m = recvOne(fd, &buf, &from) orelse continue;
        const h = dns.readHeader(m) catch continue;
        if (!h.isResponse()) continue;
        var p: usize = 12;
        var q: dns.Question = .{};
        var i: u32 = 0;
        while (i < h.qd) : (i += 1) p = dns.readQuestion(m, p, &q) catch break;
        var rec: dns.Record = .{};
        i = 0;
        while (i < @as(u32, h.an) + h.ns + h.ar) : (i += 1) {
            p = dns.readRecord(m, p, &rec) catch break;
            const d = rec.data;
            const at = p - d.len;
            switch (rec.type) {
                dns.T.A => if (d.len == 4) out("A {s} {d}.{d}.{d}.{d}", .{ rec.name.slice(), d[0], d[1], d[2], d[3] }),
                dns.T.PTR => {
                    var t: dns.Name = .{};
                    _ = dns.readName(m, at, &t) catch continue;
                    out("PTR {s} {s}", .{ rec.name.slice(), t.slice() });
                },
                dns.T.SRV => if (d.len > 6) {
                    var t: dns.Name = .{};
                    _ = dns.readName(m, at + 6, &t) catch continue;
                    out("SRV {s} {s}:{d}", .{ rec.name.slice(), t.slice(), dns.be16(d, 4) });
                },
                else => continue,
            }
            found = true;
        }
    }
    if (!found) {
        log("no answer for {s}", .{question});
        linux.exit(1);
    }
}

fn readHostname(buf: []u8) []const u8 {
    const rc = linux.open("/proc/sys/kernel/hostname", .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (!ok(rc)) return "netthings";
    defer _ = linux.close(@intCast(rc));
    const n = linux.read(@intCast(rc), buf.ptr, buf.len);
    if (!ok(n)) return "netthings";
    const s = std.mem.trim(u8, buf[0..n], " \n");
    return if (s.len == 0 or std.mem.eql(u8, s, "(none)")) "netthings" else s;
}

fn usage() noreturn {
    log("usage: mdnsd-nt [-i IFACE] [-n NAME] [-a NAME]... [-s|-S _svc._tcp=PORT[@NAME]]... | -q NAME.local | -b _svc._tcp", .{});
    linux.exit(2);
}

/// A name must fit in one DNS label with a "-NNN" suffix, and have no dot.
fn checkBase(n: []const u8) []const u8 {
    if (n.len == 0 or n.len > 50 or std.mem.indexOfScalar(u8, n, '.') != null) usage();
    return n;
}

pub fn main(init: std.process.Init.Minimal) void {
    var ifname: []const u8 = "wlan0";
    var hn_buf: [64]u8 = undefined;
    var base: []const u8 = readHostname(&hn_buf);
    var hosts: [max_hosts]Host = undefined;
    var nh: usize = 1;
    var services: [max_services]Service = undefined;
    var on_name: [max_services]?[]const u8 = undefined;
    var ns: usize = 0;

    var it = init.args.iterate();
    _ = it.next();
    while (it.next()) |arg| {
        const val = it.next() orelse usage();
        if (std.mem.eql(u8, arg, "-i")) {
            ifname = val;
        } else if (std.mem.eql(u8, arg, "-n")) {
            base = checkBase(val);
        } else if (std.mem.eql(u8, arg, "-a")) {
            if (nh == max_hosts) usage();
            hosts[nh] = .{ .base = checkBase(val) };
            nh += 1;
        } else if (std.mem.eql(u8, arg, "-q")) {
            return client(val, dns.T.A);
        } else if (std.mem.eql(u8, arg, "-b")) {
            var b: [80]u8 = undefined;
            return client(std.fmt.bufPrint(&b, "{s}.local", .{val}) catch usage(), dns.T.PTR);
        } else if (std.mem.eql(u8, arg, "-s") or std.mem.eql(u8, arg, "-S")) {
            const eq = std.mem.indexOfScalar(u8, val, '=') orelse usage();
            if (ns == max_services or eq > 60) usage();
            const at = std.mem.indexOfScalarPos(u8, val, eq, '@');
            var s: Service = .{ .when_listening = arg[1] == 'S', .active = arg[1] == 's' };
            @memcpy(s.type_buf[0..eq], val[0..eq]);
            s.type_len = eq;
            s.port = std.fmt.parseInt(u16, val[eq + 1 .. at orelse val.len], 10) catch usage();
            on_name[ns] = if (at) |a| val[a + 1 ..] else null;
            services[ns] = s;
            ns += 1;
        } else usage();
    }
    hosts[0] = .{ .base = checkBase(base) };
    for (services[0..ns], on_name[0..ns]) |*s, want| {
        const n = want orelse continue;
        s.host = for (hosts[0..nh], 0..) |*h, hi| {
            if (std.mem.eql(u8, h.base, n)) break hi;
        } else usage();
    }
    for (hosts[0..nh]) |*h| h.setName();

    var r: Responder = .{
        .fd = openSocket(mdns_port),
        .ifname = ifname,
        .hosts = hosts[0..nh],
        .services = services[0..ns],
    };
    r.writeNames();
    for (r.hosts) |*h| log("start: name {s}", .{h.name()});
    log("start: interface {s}, {d} service(s)", .{ ifname, ns });
    var last_check: u64 = 0;
    var buf: [1500]u8 = undefined;
    while (true) {
        const now = nowMs();
        if (now >= last_check + 1000) {
            last_check = now;
            r.checkAddress();
            r.checkServices();
        }
        r.tick();
        if (waitReadable(r.fd, @intCast(r.waitMs()))) {
            var from: linux.sockaddr.in = undefined;
            if (recvOne(r.fd, &buf, &from)) |m| r.receive(m, from);
        }
    }
}

test {
    _ = dns;
}

const testing = std.testing;
const our_ip = [4]u8{ 192, 0, 2, 10 };

/// A responder with the tablet's two names (both in use) and its two
/// services: `_ssh._tcp` on the tablet name, `_http._tcp` on wall-tablet.
const TestTablet = struct {
    hosts: [2]Host = .{ .{ .base = "netthings-aaaa" }, .{ .base = "wall-tablet" } },
    services: [2]Service = undefined,
    cap: Capture = .{},

    fn responder(t: *TestTablet) Responder {
        t.services[0] = testService("_ssh._tcp", 22, 0);
        t.services[1] = testService("_http._tcp", 80, 1);
        for (&t.hosts) |*h| {
            h.setName();
            h.state = .running;
        }
        return .{ .fd = -1, .ifname = "wlan0", .hosts = &t.hosts, .services = &t.services, .ip = our_ip, .write_names = false, .capture = &t.cap };
    }
};

fn testService(t: []const u8, port: u16, host: usize) Service {
    var s: Service = .{ .port = port, .host = host };
    @memcpy(s.type_buf[0..t.len], t);
    s.type_len = t.len;
    return s;
}

fn peer(ip: [4]u8, port: u16) linux.sockaddr.in {
    return sockaddrIn(ip, port);
}

/// True when the message has a record with this name and type.
fn hasRecord(msg: []const u8, name: []const u8, t: u16) !bool {
    const h = try dns.readHeader(msg);
    var p: usize = 12;
    var q: dns.Question = .{};
    var i: u32 = 0;
    while (i < h.qd) : (i += 1) p = try dns.readQuestion(msg, p, &q);
    var rec: dns.Record = .{};
    i = 0;
    while (i < @as(u32, h.an) + h.ns + h.ar) : (i += 1) {
        p = try dns.readRecord(msg, p, &rec);
        if (rec.type == t and rec.name.eql(name)) return true;
    }
    return false;
}

/// A response from another device: an A record for the name.
fn otherResponse(buf: []u8, name: []const u8, ip: [4]u8) []const u8 {
    var w = dns.Writer.init(buf, 0, 0x8400);
    w.a(.answer, name, dns.class_in | dns.cache_flush, 120, ip) catch unreachable;
    return w.finish();
}

test "the tablet answers for its name and for wall-tablet (REQ-NETTHINGS-005)" {
    var t: TestTablet = .{};
    var r = t.responder();
    var buf: [512]u8 = undefined;
    var w = dns.Writer.init(&buf, 0, 0);
    try w.question("netthings-aaaa.local", dns.T.A, dns.class_in);
    try w.question("Wall-Tablet.local", dns.T.A, dns.class_in);
    r.receive(w.finish(), peer(.{ 192, 0, 2, 50 }, mdns_port));
    try testing.expectEqual(@as(usize, 1), t.cap.count);
    try testing.expect(try hasRecord(t.cap.last(), "netthings-aaaa.local", dns.T.A));
    try testing.expect(try hasRecord(t.cap.last(), "wall-tablet.local", dns.T.A));
    var nb: [128]u8 = undefined;
    try testing.expectEqualStrings("netthings-aaaa netthings-aaaa\nwall-tablet wall-tablet\n", r.namesText(&nb));
}

test "a second tablet takes wall-tablet-2 and keeps its own name (REQ-NETTHINGS-020)" {
    var t: TestTablet = .{};
    var r = t.responder();
    // The other tablet announces wall-tablet.local with an A and an SRV
    // record: that is one conflict, not two.
    var buf: [512]u8 = undefined;
    var w = dns.Writer.init(&buf, 0, 0x8400);
    try w.a(.answer, "wall-tablet.local", dns.class_in | dns.cache_flush, 120, .{ 192, 0, 2, 20 });
    try w.srv(.answer, "wall-tablet._http._tcp.local", dns.class_in | dns.cache_flush, 120, 80, "wall-tablet.local");
    r.receive(w.finish(), peer(.{ 192, 0, 2, 20 }, mdns_port));
    try testing.expectEqualStrings("wall-tablet-2.local", t.hosts[1].name());
    try testing.expect(t.hosts[1].state == .probing);
    try testing.expectEqualStrings("netthings-aaaa.local", t.hosts[0].name());
    try testing.expect(t.hosts[0].state == .running);
    // Until wall-tablet-2 passes its probes, the names file has only the
    // tablet name.
    var nb: [128]u8 = undefined;
    try testing.expectEqualStrings("netthings-aaaa netthings-aaaa\n", r.namesText(&nb));
    t.hosts[1].state = .running;
    try testing.expectEqualStrings("netthings-aaaa netthings-aaaa\nwall-tablet wall-tablet-2\n", r.namesText(&nb));
    // The service instance follows the name.
    var ib: [128]u8 = undefined;
    try testing.expectEqualStrings("wall-tablet-2._http._tcp.local", r.instance(&t.services[1], &ib));
}

test "a third tablet takes wall-tablet-3 (REQ-NETTHINGS-020)" {
    var t: TestTablet = .{};
    var r = t.responder();
    var buf: [512]u8 = undefined;
    r.receive(otherResponse(&buf, "wall-tablet.local", .{ 192, 0, 2, 20 }), peer(.{ 192, 0, 2, 20 }, mdns_port));
    r.receive(otherResponse(&buf, "wall-tablet-2.local", .{ 192, 0, 2, 30 }), peer(.{ 192, 0, 2, 30 }, mdns_port));
    try testing.expectEqualStrings("wall-tablet-3.local", t.hosts[1].name());
    try testing.expectEqual(@as(u32, 2), t.hosts[1].conflicts);
    try testing.expectEqualStrings("netthings-aaaa.local", t.hosts[0].name());
}

test "a response with our own address is not a conflict" {
    var t: TestTablet = .{};
    var r = t.responder();
    var buf: [512]u8 = undefined;
    r.receive(otherResponse(&buf, "wall-tablet.local", our_ip), peer(.{ 192, 0, 2, 20 }, mdns_port));
    try testing.expectEqualStrings("wall-tablet.local", t.hosts[1].name());
    try testing.expectEqual(@as(u32, 0), t.hosts[1].conflicts);
}

test "two tablets probe wall-tablet at the same time: the larger address keeps it (REQ-NETTHINGS-020)" {
    var t: TestTablet = .{};
    var r = t.responder();
    t.hosts[1].state = .probing;
    var buf: [512]u8 = undefined;
    // A probe from a smaller address: this tablet keeps the name.
    var w = dns.Writer.init(&buf, 0, 0);
    try w.question("wall-tablet.local", dns.T.ANY, dns.class_in);
    try w.a(.authority, "wall-tablet.local", dns.class_in, 120, .{ 192, 0, 2, 1 });
    r.receive(w.finish(), peer(.{ 192, 0, 2, 1 }, mdns_port));
    try testing.expectEqualStrings("wall-tablet.local", t.hosts[1].name());
    // A probe from a larger address: this tablet takes wall-tablet-2.
    w = dns.Writer.init(&buf, 0, 0);
    try w.question("wall-tablet.local", dns.T.ANY, dns.class_in);
    try w.a(.authority, "wall-tablet.local", dns.class_in, 120, .{ 192, 0, 2, 200 });
    r.receive(w.finish(), peer(.{ 192, 0, 2, 200 }, mdns_port));
    try testing.expectEqualStrings("wall-tablet-2.local", t.hosts[1].name());
    try testing.expect(t.hosts[0].state == .running);
}

test "a name that is not in use yet gets no answer" {
    var t: TestTablet = .{};
    var r = t.responder();
    t.hosts[1].state = .probing;
    var buf: [512]u8 = undefined;
    var w = dns.Writer.init(&buf, 0, 0);
    try w.question("wall-tablet.local", dns.T.A, dns.class_in);
    r.receive(w.finish(), peer(.{ 192, 0, 2, 50 }, mdns_port));
    try testing.expectEqual(@as(usize, 0), t.cap.count);
}

test "the tablet announces _http._tcp only while port 80 listens (REQ-NETTHINGS-005)" {
    var t: TestTablet = .{};
    var r = t.responder();
    t.services[1].when_listening = true;
    t.services[1].active = false;
    var buf: [512]u8 = undefined;
    var w = dns.Writer.init(&buf, 0, 0);
    try w.question("_http._tcp.local", dns.T.PTR, dns.class_in);
    const q = w.finish();
    r.receive(q, peer(.{ 192, 0, 2, 50 }, mdns_port));
    try testing.expectEqual(@as(usize, 0), t.cap.count);
    t.services[1].active = true;
    r.receive(q, peer(.{ 192, 0, 2, 50 }, mdns_port));
    try testing.expectEqual(@as(usize, 1), t.cap.count);
    try testing.expect(try hasRecord(t.cap.last(), "_http._tcp.local", dns.T.PTR));
    try testing.expect(try hasRecord(t.cap.last(), "wall-tablet._http._tcp.local", dns.T.SRV));
    try testing.expect(try hasRecord(t.cap.last(), "wall-tablet.local", dns.T.A));
    try testing.expect(!try hasRecord(t.cap.last(), "netthings-aaaa.local", dns.T.A));
}

test "a legacy question gets a unicast reply with the questions first" {
    var t: TestTablet = .{};
    var r = t.responder();
    var buf: [512]u8 = undefined;
    var w = dns.Writer.init(&buf, 0x1234, 0);
    try w.question("_ssh._tcp.local", dns.T.PTR, dns.class_in);
    try w.question("wall-tablet.local", dns.T.A, dns.class_in);
    r.receive(w.finish(), peer(.{ 192, 0, 2, 50 }, 40000));
    const reply = t.cap.last();
    const h = try dns.readHeader(reply);
    try testing.expectEqual(@as(u16, 0x1234), h.id);
    try testing.expectEqual(@as(u16, 2), h.qd);
    try testing.expect(try hasRecord(reply, "_ssh._tcp.local", dns.T.PTR));
    try testing.expect(try hasRecord(reply, "netthings-aaaa._ssh._tcp.local", dns.T.SRV));
    try testing.expect(try hasRecord(reply, "wall-tablet.local", dns.T.A));
}

test "tcpListens finds a socket that listens on the port" {
    const text =
        \\  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
        \\   0: 00000000:0016 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 1 1 0 100 0 0 10 0
        \\   1: 0A00020A:0050 0A000214:C350 01 00000000:00000000 00:00000000 00000000     0        0 2 1 0 20 4 30 10 -1
    ;
    try testing.expect(tcpListens(text, 22));
    // Port 80 has only a connection, not a listening socket.
    try testing.expect(!tcpListens(text, 80));
    const text6 = "   0: 00000000000000000000000000000000:0050 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 3 1 0 100 0 0 10 0\n";
    try testing.expect(tcpListens(text6, 80));
}
