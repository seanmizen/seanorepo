//! The scenarios against `fetch` of http_before.zig (std 0.17.0) and of
//! http_after.zig (the fix).
//!
//! Each call runs in a child process (the probe), because the panic of
//! http_before.zig stops its process. The test reads the exit and the
//! output of the probe. build.zig gives the paths of 2 probes: one built
//! in Debug, one built in ReleaseSmall (the tablet build).
const std = @import("std");
const testing = std.testing;
const opts = @import("probe_paths");

const null_panic = "attempt to use null value";

/// The scenarios where the connection fails in the body. The reset ones
/// fail with ConnectionResetByPeer, and head_stall fails with Canceled
/// (the time limit of the caller).
const body_faults = [_][]const u8{ "cl_reset", "chunked_reset", "head_stall" };

/// The scenarios where the connection fails before the body.
const early_faults = [_][]const u8{ "drip", "silent", "tls_stall" };

const Outcome = struct {
    term: std.process.Child.Term,
    stdout: []u8,
    stderr: []u8,

    fn deinit(o: Outcome) void {
        testing.allocator.free(o.stdout);
        testing.allocator.free(o.stderr);
    }

    fn panicked(o: Outcome) bool {
        return std.mem.indexOf(u8, o.stderr, "panic") != null;
    }

    fn isError(o: Outcome) bool {
        return o.term == .exited and o.term.exited == 0 and std.mem.startsWith(u8, o.stdout, "result: error.");
    }
};

fn probe(path: []const u8, variant: []const u8, scenario: []const u8) !Outcome {
    const r = try std.process.run(testing.allocator, testing.io, .{
        .argv = &.{ path, variant, scenario },
        .timeout = .{ .duration = .{ .raw = .fromSeconds(30), .clock = .awake } },
    });
    return .{ .term = r.term, .stdout = r.stdout, .stderr = r.stderr };
}

fn show(label: []const u8, scenario: []const u8, o: Outcome) void {
    std.debug.print("{s} {s}: term={any} stdout={s} stderr(first line)={s}\n", .{
        label, scenario, o.term, std.mem.trimEnd(u8, o.stdout, "\n"), firstLine(o.stderr),
    });
}

fn firstLine(s: []const u8) []const u8 {
    const end = std.mem.indexOfScalar(u8, s, '\n') orelse s.len;
    return s[0..end];
}

test "before (std 0.17.0), Debug: a connection error in the body panics with 'attempt to use null value'" {
    for (body_faults) |sc| {
        const o = try probe(opts.debug, "before", sc);
        defer o.deinit();
        if (o.term != .signal or std.mem.indexOf(u8, o.stderr, null_panic) == null) {
            show("before/Debug", sc, o);
            return error.NoPanic;
        }
        // The panic is at one of the 2 lines of fetch() with `bodyErr().?`.
        if (std.mem.indexOf(u8, o.stderr, "http_before.zig:1864") == null and
            std.mem.indexOf(u8, o.stderr, "http_before.zig:1846") == null)
        {
            show("before/Debug", sc, o);
            return error.PanicNotInFetch;
        }
    }
}

test "after (the fix), Debug: a connection error in the body is an error, not a panic" {
    for (body_faults) |sc| {
        const o = try probe(opts.debug, "after", sc);
        defer o.deinit();
        if (!o.isError() or o.panicked()) {
            show("after/Debug", sc, o);
            return error.NotAnError;
        }
    }
}

test "after (the fix), ReleaseSmall: a connection error in the body is an error, not a panic" {
    for (body_faults) |sc| {
        const o = try probe(opts.small, "after", sc);
        defer o.deinit();
        if (!o.isError() or o.panicked()) {
            show("after/ReleaseSmall", sc, o);
            return error.NotAnError;
        }
    }
}

test "before and after, Debug: a fault before the body is an error in both" {
    for (early_faults) |sc| {
        for ([_][]const u8{ "before", "after" }) |variant| {
            const o = try probe(opts.debug, variant, sc);
            defer o.deinit();
            if (!o.isError() or o.panicked()) {
                show(variant, sc, o);
                return error.NotAnError;
            }
        }
    }
}

test "before and after, Debug: a good server gives status 200" {
    for ([_][]const u8{ "before", "after" }) |variant| {
        const o = try probe(opts.debug, variant, "good");
        defer o.deinit();
        try testing.expectEqualStrings("result: status 200\n", o.stdout);
    }
}
