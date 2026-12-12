//! The scenarios against the panel's own fetch (apps/house/panel/src/netcall.zig).
//!
//! For each scenario, `netcall.fetchWithin` with a limit of 1 s returns an
//! error (error.ReadFailed or error.Timeout) in less than 3 s. Then the
//! server answers well, and the next call with the same client gives
//! status 200.
const std = @import("std");
const testing = std.testing;
const netcall = @import("netcall");
const fault = @import("fault_server.zig");
const Client = std.http.Client;

const limit: std.Io.Duration = .fromSeconds(1);
const max_ms = 3000;

fn get(client: *Client, scenario: fault.Scenario, port: u16) netcall.Error!Client.FetchResult {
    var ub: [64]u8 = undefined;
    var body: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&body);
    return netcall.fetchWithin(client, .{ .location = .{ .url = scenario.url(&ub, port) }, .response_writer = &w }, limit);
}

fn check(scenario: fault.Scenario) !void {
    var server: fault.Server = .{};
    try server.start(scenario);
    defer server.end();
    var client: Client = .{ .allocator = testing.allocator, .io = testing.io };
    defer client.deinit();

    const t0 = fault.monoMs();
    const r = get(&client, scenario, server.port);
    const ms = fault.monoMs() - t0;
    if (r) |ok| {
        std.debug.print("{s}: status {d}, not an error\n", .{ @tagName(scenario), @backingInt(ok.status) });
        return error.NotAnError;
    } else |err| switch (err) {
        error.ReadFailed, error.Timeout => {},
        else => {
            std.debug.print("{s}: error.{s}\n", .{ @tagName(scenario), @errorName(err) });
            return error.WrongError;
        },
    }
    if (ms >= max_ms) {
        std.debug.print("{s}: {d} ms\n", .{ @tagName(scenario), ms });
        return error.TooSlow;
    }

    // The same client works when the server answers well. The server
    // has no TLS, so the next call uses http.
    server.set(.good);
    const ok = try get(&client, .good, server.port);
    try testing.expectEqual(std.http.Status.ok, ok.status);
}

test "head, part of a content-length body, then a reset" {
    try check(.cl_reset);
}

test "head, part of a chunked body, then a reset" {
    try check(.chunked_reset);
}

test "head, then a stall" {
    try check(.head_stall);
}

test "one byte each second" {
    try check(.drip);
}

test "accept, then no answer" {
    try check(.silent);
}

test "a TLS handshake that stalls" {
    try check(.tls_stall);
}
