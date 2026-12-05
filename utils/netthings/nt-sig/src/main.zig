//! nt-sig: check the ed25519 signature of a netthings update
//! (REQ-NETTHINGS-014). nt-update runs it on the tablet.
//!
//!   nt-sig verify KEY SIG FILE   exit 0 when SIG is a good signature of the
//!                                bytes in FILE. KEY is a file with the
//!                                public key, SIG the signature. Both are
//!                                base64 (32 and 64 bytes).
//!   nt-sig selftest              exit 0 when a known good signature passes
//!                                and a changed one fails (RFC 8032, test 1)
//!
//! Exit 1: the signature is bad. Exit 2: a usage error, or a file or a key
//! that this program cannot read.

const std = @import("std");
const linux = std.os.linux;
const Ed25519 = std.crypto.sign.Ed25519;

/// The signed statement of an update is a few lines (release.sh makes it).
const max_message = 64 * 1024;

pub const Error = error{ BadKey, BadSignature, BadEncoding };

/// Decodes base64 `text` (it ignores spaces and line ends at the ends)
/// into exactly `N` bytes.
fn decodeExact(comptime N: usize, text: []const u8) Error![N]u8 {
    const t = std.mem.trim(u8, text, " \t\r\n");
    const d = std.base64.standard.Decoder;
    const n = d.calcSizeForSlice(t) catch return error.BadEncoding;
    if (n != N) return error.BadEncoding;
    var out: [N]u8 = undefined;
    d.decode(&out, t) catch return error.BadEncoding;
    return out;
}

/// Checks the signature `sig_b64` of `msg` by the public key `key_b64`.
/// The strict check refuses a non-canonical signature and a weak key.
pub fn verify(key_b64: []const u8, sig_b64: []const u8, msg: []const u8) Error!void {
    const key_bytes = try decodeExact(Ed25519.PublicKey.encoded_length, key_b64);
    const sig_bytes = try decodeExact(Ed25519.Signature.encoded_length, sig_b64);
    const pk = Ed25519.PublicKey.fromBytes(key_bytes) catch return error.BadKey;
    const sig = Ed25519.Signature.fromBytes(sig_bytes);
    sig.verifyStrict(msg, pk) catch return error.BadSignature;
}

// RFC 8032, section 7.1, test 1: the empty message.
const rfc_key = "11qYAYKxCrfVS/7TyWQHOg7hcvPapiMlrwIaaPcHURo=";
const rfc_sig = "5VZDAMNgrHKQhuLMgG6CioSHfx645dl02HPgZSJJAVVfuIIVkKM7rMYeOXAc+bRr0lv18FlbviRlUUFDjnoQCw==";

/// A known-answer test of this build: the RFC 8032 signature passes, and
/// the same signature fails for a changed message and for a changed byte
/// of the signature.
pub fn selftest() bool {
    verify(rfc_key, rfc_sig, "") catch return false;
    if (verify(rfc_key, rfc_sig, "x")) |_| return false else |_| {}
    var bad: [rfc_sig.len]u8 = rfc_sig.*;
    bad[0] = if (bad[0] == 'A') 'B' else 'A';
    if (verify(rfc_key, &bad, "")) |_| return false else |_| {}
    return true;
}

fn say(comptime fmt: []const u8, args: anytype) void {
    var buf: [256]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "nt-sig: " ++ fmt ++ "\n", args) catch return;
    _ = linux.write(2, s.ptr, s.len);
}

/// Reads all of the file at `path` into `buf`. Null when the file cannot be
/// read, or is larger than `buf`.
fn readAll(path: [*:0]const u8, buf: []u8) ?[]const u8 {
    const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return null;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    var n: usize = 0;
    while (true) {
        if (n == buf.len) {
            // A full buffer: the file is too large, unless it ends here.
            var one: [1]u8 = undefined;
            const r = linux.read(fd, &one, 1);
            if (linux.errno(r) != .SUCCESS or r != 0) return null;
            return buf[0..n];
        }
        const r = linux.read(fd, buf[n..].ptr, buf.len - n);
        if (linux.errno(r) != .SUCCESS) return null;
        if (r == 0) return buf[0..n];
        n += r;
    }
}

pub fn main(init: std.process.Init) u8 {
    const args = init.minimal.args.toSlice(init.arena.allocator()) catch return 2;
    if (args.len == 2 and std.mem.eql(u8, args[1], "selftest")) {
        if (selftest()) return 0;
        say("selftest FAIL", .{});
        return 1;
    }
    if (args.len != 5 or !std.mem.eql(u8, args[1], "verify")) {
        say("usage: nt-sig verify KEY SIG FILE | nt-sig selftest", .{});
        return 2;
    }
    var key_buf: [256]u8 = undefined;
    const key = readAll(args[2], &key_buf) orelse {
        say("cannot read the key file {s}", .{args[2]});
        return 2;
    };
    const msg_buf = init.arena.allocator().alloc(u8, max_message) catch return 2;
    const msg = readAll(args[4], msg_buf) orelse {
        say("cannot read {s}, or it is larger than {d} bytes", .{ args[4], max_message });
        return 2;
    };
    verify(key, args[3], msg) catch |e| switch (e) {
        error.BadSignature => {
            say("bad signature", .{});
            return 1;
        },
        error.BadKey, error.BadEncoding => {
            say("the key or the signature is not valid base64 ed25519 ({s})", .{@errorName(e)});
            return 2;
        },
    };
    return 0;
}

test "nt-sig: the RFC 8032 known answer passes the selftest (REQ-NETTHINGS-014)" {
    try std.testing.expect(selftest());
}

test "nt-sig: a signature passes only for its own message and key (REQ-NETTHINGS-014)" {
    const kp = try Ed25519.KeyPair.generateDeterministic(@splat(7));
    const other = try Ed25519.KeyPair.generateDeterministic(@splat(8));
    const msg = "netthings-update 1\nversion v0.1.5\nsize 123\nsha256 00\n";
    const sig = try kp.sign(msg, null);
    var kb: [44]u8 = undefined;
    var ob: [44]u8 = undefined;
    var sb: [88]u8 = undefined;
    const enc = std.base64.standard.Encoder;
    const k = enc.encode(&kb, &kp.public_key.toBytes());
    const o = enc.encode(&ob, &other.public_key.toBytes());
    const s = enc.encode(&sb, &sig.toBytes());
    try verify(k, s, msg);
    // A line end after the base64 text, as in a file, is no problem.
    var kn: [45]u8 = undefined;
    @memcpy(kn[0..44], k);
    kn[44] = '\n';
    try verify(&kn, s, msg);
    try std.testing.expectError(error.BadSignature, verify(k, s, "netthings-update 1\nversion v9.9.9\nsize 123\nsha256 00\n"));
    try std.testing.expectError(error.BadSignature, verify(o, s, msg));
    try std.testing.expectError(error.BadEncoding, verify(k, "not base64!", msg));
    try std.testing.expectError(error.BadEncoding, verify(k[0..40], s, msg));
}
