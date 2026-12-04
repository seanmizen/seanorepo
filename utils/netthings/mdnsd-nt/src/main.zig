//! mdnsd-nt: a small mDNS responder for the NetThings tablet
//! (REQ-NETTHINGS-005). The initramfs has no avahi, so this program is
//! static, has no libc, and uses no allocator.
//!
//! What it does (RFC 6762, RFC 6763, only the parts that a kiosk needs):
//!
//! - It answers A questions for `<name>.local` with the IPv4 address of one
//!   interface (default wlan0). It reads the address again each second, so
//!   a new DHCP lease or a Wi-Fi change is seen.
//! - It announces services (`-s _ssh._tcp=22`). The instance name is the
//!   host name, so `ssh root@<name>.local` and a service browser agree.
//! - Before it uses a name, it probes three times. If a different device
//!   has the name, it uses `<name>-2`, then `<name>-3`, and so on. It
//!   writes the name in use to /tmp/mdns-name.
//!
//! Usage:
//!   mdnsd-nt [-i wlan0] [-n name] [-s _ssh._tcp=22]...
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
const name_path = "/tmp/mdns-name";

fn log(comptime fmt: []const u8, args: anytype) void {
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

const Service = struct {
    type_buf: [64]u8 = undefined,
    type_len: usize = 0,
    port: u16 = 0,

    fn typeName(s: *const Service) []const u8 {
        return s.type_buf[0..s.type_len];
    }
};

const Responder = struct {
    fd: i32,
    ifname: []const u8,
    base: []const u8,
    services: []const Service,

    suffix: u32 = 0,
    host_buf: [80]u8 = undefined,
    host: []const u8 = "", // "<name>.local"
    label: []const u8 = "", // "<name>"
    ip: ?[4]u8 = null,
    ifindex: i32 = 0,

    state: enum { no_address, probing, announcing, running } = .no_address,
    step: u8 = 0,
    next_ms: u64 = 0,
    conflicts: u32 = 0,

    fn setName(r: *Responder) void {
        const s = if (r.suffix == 0)
            std.fmt.bufPrint(&r.host_buf, "{s}.local", .{r.base})
        else
            std.fmt.bufPrint(&r.host_buf, "{s}-{d}.local", .{ r.base, r.suffix });
        r.host = s catch r.host_buf[0..0];
        r.label = r.host[0 .. r.host.len - ".local".len];
        const rc = linux.open(name_path, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, 0o644);
        if (ok(rc)) {
            _ = linux.write(@intCast(rc), r.label.ptr, r.label.len);
            _ = linux.write(@intCast(rc), "\n", 1);
            _ = linux.close(@intCast(rc));
        }
    }

    fn instance(r: *const Responder, svc: *const Service, buf: []u8) []const u8 {
        return std.fmt.bufPrint(buf, "{s}.{s}.local", .{ r.label, svc.typeName() }) catch "";
    }

    fn startProbe(r: *Responder, delay_ms: u64) void {
        r.state = .probing;
        r.step = 0;
        r.next_ms = nowMs() + delay_ms;
    }

    fn conflict(r: *Responder, why: []const u8) void {
        r.conflicts += 1;
        r.suffix = if (r.suffix == 0) 2 else r.suffix + 1;
        log("{s}: another device uses this name ({s}). Try {s}-{d}", .{ r.label, why, r.base, r.suffix });
        r.setName();
        // RFC 6762 8.1: after 15 conflicts, wait 5 s before each probe.
        r.startProbe(if (r.conflicts > 15) 5000 else 0);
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
            log("{s} has {d}.{d}.{d}.{d}: probe {s}", .{ r.ifname, a[0], a[1], a[2], a[3], r.host });
            // RFC 6762 8.1: wait a random 0 to 250 ms before the first probe.
            var rnd: [1]u8 = undefined;
            _ = linux.getrandom(&rnd, 1, 0);
            r.startProbe(rnd[0]);
        } else {
            log("{s} has no IPv4 address: wait", .{r.ifname});
            r.state = .no_address;
        }
    }

    fn sendTo(r: *Responder, msg: []const u8, ip: [4]u8, port: u16) void {
        const sa = sockaddrIn(ip, port);
        _ = linux.sendto(r.fd, msg.ptr, msg.len, 0, @ptrCast(&sa), @sizeOf(linux.sockaddr.in));
    }

    fn sendProbe(r: *Responder) void {
        var buf: [1024]u8 = undefined;
        var w = dns.Writer.init(&buf, 0, 0);
        var ib: [128]u8 = undefined;
        w.question(r.host, dns.T.ANY, dns.class_in) catch return;
        for (r.services) |*s| w.question(r.instance(s, &ib), dns.T.ANY, dns.class_in) catch return;
        w.a(.authority, r.host, dns.class_in, ttl_host, r.ip.?) catch return;
        for (r.services) |*s| w.srv(.authority, r.instance(s, &ib), dns.class_in, ttl_host, s.port, r.host) catch return;
        r.sendTo(w.finish(), mdns_group, mdns_port);
    }

    /// All records, as an unsolicited response (RFC 6762 8.3).
    fn sendAnnounce(r: *Responder) void {
        var buf: [1024]u8 = undefined;
        var w = dns.Writer.init(&buf, 0, 0x8400);
        var ib: [128]u8 = undefined;
        const flush = dns.class_in | dns.cache_flush;
        w.a(.answer, r.host, flush, ttl_host, r.ip.?) catch return;
        for (r.services) |*s| {
            var tb: [80]u8 = undefined;
            const tn = std.fmt.bufPrint(&tb, "{s}.local", .{s.typeName()}) catch return;
            const inst = r.instance(s, &ib);
            w.ptr(.answer, "_services._dns-sd._udp.local", dns.class_in, ttl_other, tn) catch return;
            w.ptr(.answer, tn, dns.class_in, ttl_other, inst) catch return;
            w.srv(.answer, inst, flush, ttl_host, s.port, r.host) catch return;
            w.txtEmpty(.answer, inst, flush, ttl_other) catch return;
        }
        r.sendTo(w.finish(), mdns_group, mdns_port);
    }

    fn tick(r: *Responder) void {
        if (r.ip == null or nowMs() < r.next_ms) return;
        switch (r.state) {
            .no_address, .running => {},
            .probing => {
                if (r.step < 3) {
                    r.sendProbe();
                    r.step += 1;
                    r.next_ms = nowMs() + 250;
                } else {
                    log("name {s} is ours: announce", .{r.host});
                    r.state = .announcing;
                    r.step = 0;
                    r.next_ms = nowMs();
                }
            },
            .announcing => {
                r.sendAnnounce();
                r.step += 1;
                r.next_ms = nowMs() + 1000;
                if (r.step >= 2) r.state = .running;
            },
        }
    }

    fn ours(r: *const Responder, name: *const dns.Name) bool {
        if (name.eql(r.host)) return true;
        var ib: [128]u8 = undefined;
        for (r.services) |*s| if (name.eql(r.instance(s, &ib))) return true;
        return false;
    }

    fn receive(r: *Responder, msg: []const u8, from: linux.sockaddr.in) void {
        const h = dns.readHeader(msg) catch return;
        var p: usize = 12;
        var q: dns.Question = .{};
        if (h.isResponse()) {
            // A response that gives our name a different value is a
            // conflict (RFC 6762 9). Our own packets do not come back
            // (IP_MULTICAST_LOOP is 0).
            var i: u32 = 0;
            while (i < h.qd) : (i += 1) p = dns.readQuestion(msg, p, &q) catch return;
            var rec: dns.Record = .{};
            i = 0;
            while (i < @as(u32, h.an) + h.ns + h.ar) : (i += 1) {
                p = dns.readRecord(msg, p, &rec) catch return;
                if (r.state == .no_address or !r.ours(&rec.name)) continue;
                if (rec.type == dns.T.A and r.ip != null and std.mem.eql(u8, rec.data, &r.ip.?)) continue;
                if (rec.type == dns.T.A or rec.type == dns.T.SRV) return r.conflict("a response");
            }
            return;
        }
        if (r.state == .no_address) return;
        const legacy = std.mem.bigToNative(u16, from.port) != mdns_port;
        var buf: [1024]u8 = undefined;
        var w = dns.Writer.init(&buf, if (legacy) h.id else 0, 0x8400);
        // Legacy (one-shot) questions get a unicast reply that repeats the
        // questions, with short TTLs and no cache-flush bit (RFC 6762 6.7).
        const flush: u16 = if (legacy) dns.class_in else dns.class_in | dns.cache_flush;
        const th: u32 = if (legacy) 10 else ttl_host;
        const to: u32 = if (legacy) 10 else ttl_other;
        var want_a = false;
        var want: [max_services]struct { srv: bool = false, txt: bool = false } = .{ .{}, .{}, .{}, .{} };
        var probe_names: u32 = 0;
        var i: u32 = 0;
        var ib: [128]u8 = undefined;
        var tb: [80]u8 = undefined;
        while (i < h.qd) : (i += 1) {
            p = dns.readQuestion(msg, p, &q) catch return;
            const t = q.type;
            if (r.ours(&q.name)) probe_names += 1;
            if (legacy) w.question(q.name.slice(), t, q.class & 0x7fff) catch return;
            if (q.name.eql(r.host) and (t == dns.T.A or t == dns.T.ANY)) want_a = true;
            for (r.services, 0..) |*s, k| {
                const tn = std.fmt.bufPrint(&tb, "{s}.local", .{s.typeName()}) catch return;
                const inst = r.instance(s, &ib);
                if (q.name.eql("_services._dns-sd._udp.local") and (t == dns.T.PTR or t == dns.T.ANY))
                    w.ptr(.answer, "_services._dns-sd._udp.local", dns.class_in, to, tn) catch return;
                if (q.name.eql(tn) and (t == dns.T.PTR or t == dns.T.ANY)) {
                    w.ptr(.answer, tn, dns.class_in, to, inst) catch return;
                    want[k] = .{ .srv = true, .txt = true };
                }
                if (q.name.eql(inst) and (t == dns.T.SRV or t == dns.T.ANY)) want[k].srv = true;
                if (q.name.eql(inst) and (t == dns.T.TXT or t == dns.T.ANY)) want[k].txt = true;
            }
        }
        // A probe from another device for our name, while we probe too: the
        // device with the larger address keeps the name (RFC 6762 8.2).
        if (probe_names > 0 and h.ns > 0) {
            var rec: dns.Record = .{};
            i = 0;
            while (i < @as(u32, h.an) + h.ns) : (i += 1) {
                p = dns.readRecord(msg, p, &rec) catch break;
                if (i < h.an or rec.type != dns.T.A or !rec.name.eql(r.host)) continue;
                if (rec.data.len == 4 and std.mem.order(u8, rec.data, &r.ip.?) == .gt) {
                    if (r.state == .probing) return r.conflict("a probe from a larger address");
                }
            }
        }
        if (r.state != .running) return;
        for (r.services, 0..) |*s, k| {
            const inst = r.instance(s, &ib);
            if (want[k].srv) {
                w.srv(.answer, inst, flush, th, s.port, r.host) catch return;
                want_a = true;
            }
            if (want[k].txt) w.txtEmpty(.answer, inst, flush, to) catch return;
        }
        if (want_a) w.a(.answer, r.host, flush, th, r.ip.?) catch return;
        if (w.counts[1] == 0) return;
        const reply = w.finish();
        if (legacy) r.sendTo(reply, @bitCast(from.addr), std.mem.bigToNative(u16, from.port)) else r.sendTo(reply, mdns_group, mdns_port);
    }
};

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
    log("usage: mdnsd-nt [-i IFACE] [-n NAME] [-s _svc._tcp=PORT]... | -q NAME.local | -b _svc._tcp", .{});
    linux.exit(2);
}

pub fn main(init: std.process.Init.Minimal) void {
    var ifname: []const u8 = "wlan0";
    var hn_buf: [64]u8 = undefined;
    var base: []const u8 = readHostname(&hn_buf);
    var services: [max_services]Service = undefined;
    var ns: usize = 0;

    var it = init.args.iterate();
    _ = it.next();
    while (it.next()) |arg| {
        const val = it.next() orelse usage();
        if (std.mem.eql(u8, arg, "-i")) {
            ifname = val;
        } else if (std.mem.eql(u8, arg, "-n")) {
            base = val;
        } else if (std.mem.eql(u8, arg, "-q")) {
            return client(val, dns.T.A);
        } else if (std.mem.eql(u8, arg, "-b")) {
            var b: [80]u8 = undefined;
            return client(std.fmt.bufPrint(&b, "{s}.local", .{val}) catch usage(), dns.T.PTR);
        } else if (std.mem.eql(u8, arg, "-s")) {
            const eq = std.mem.indexOfScalar(u8, val, '=') orelse usage();
            if (ns == max_services or eq > 60) usage();
            var s: Service = .{};
            @memcpy(s.type_buf[0..eq], val[0..eq]);
            s.type_len = eq;
            s.port = std.fmt.parseInt(u16, val[eq + 1 ..], 10) catch usage();
            services[ns] = s;
            ns += 1;
        } else usage();
    }

    var r: Responder = .{
        .fd = openSocket(mdns_port),
        .ifname = ifname,
        .base = base,
        .services = services[0..ns],
    };
    r.setName();
    log("start: name {s}, interface {s}, {d} service(s)", .{ r.host, ifname, ns });
    var last_check: u64 = 0;
    var buf: [1500]u8 = undefined;
    while (true) {
        const now = nowMs();
        if (now >= last_check + 1000) {
            last_check = now;
            r.checkAddress();
        }
        r.tick();
        var wait: u64 = 1000;
        if (r.state == .probing or r.state == .announcing) wait = if (r.next_ms > now) r.next_ms - now else 0;
        if (waitReadable(r.fd, @intCast(@min(wait, 1000)))) {
            var from: linux.sockaddr.in = undefined;
            if (recvOne(r.fd, &buf, &from)) |m| r.receive(m, from);
        }
    }
}

test {
    _ = dns;
}
