//! One `fetch` against one fault scenario, in its own process.
//!
//! Usage: probe <before|after> <scenario>
//!
//! The probe starts the fault server, runs `fetch` of http_before.zig or
//! http_after.zig, and writes one line to stdout:
//!   result: status 200
//!   result: error.ConnectionResetByPeer
//! For a scenario that stalls, the probe cancels the fetch after 1 s (the
//! same as the time limit of the panel).
//!
//! A panic in `fetch` stops the process with SIGABRT, and the panic text
//! goes to stderr. test_http.zig runs the probe as a child process and
//! reads both.
const std = @import("std");
const fault = @import("fault_server.zig");
const Before = @import("http_before");
const After = @import("http_after");

const cancel_after: std.Io.Duration = .fromSeconds(1);

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) {
        std.debug.print("usage: probe <before|after> <scenario>\n", .{});
        std.process.exit(2);
    }
    const scenario = std.meta.stringToEnum(fault.Scenario, args[2]) orelse {
        std.debug.print("unknown scenario: {s}\n", .{args[2]});
        std.process.exit(2);
    };
    var server: fault.Server = .{};
    try server.start(scenario);
    defer server.end();

    var ub: [64]u8 = undefined;
    const url = scenario.url(&ub, server.port);
    const line = if (std.mem.eql(u8, args[1], "before"))
        try run(Before, init, url, scenario)
    else if (std.mem.eql(u8, args[1], "after"))
        try run(After, init, url, scenario)
    else {
        std.debug.print("unknown variant: {s}\n", .{args[1]});
        std.process.exit(2);
    };
    var out_buf: [128]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &out_buf);
    try out.interface.print("result: {s}\n", .{line});
    try out.interface.flush();
}

fn run(comptime Client: type, init: std.process.Init, url: []const u8, scenario: fault.Scenario) ![]const u8 {
    const io = init.io;
    var client: Client = .{ .allocator = init.gpa, .io = io };
    defer client.deinit();
    var body: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&body);
    var task = try io.concurrent(Fetch(Client).once, .{ &client, url, &w });
    const result = if (scenario.stalls()) blk: {
        io.sleep(cancel_after, .awake) catch {};
        break :blk task.cancel(io);
    } else task.await(io);
    const r = result catch |err| return std.fmt.allocPrint(init.arena.allocator(), "error.{s}", .{@errorName(err)});
    return std.fmt.allocPrint(init.arena.allocator(), "status {d}", .{@backingInt(r.status)});
}

fn Fetch(comptime Client: type) type {
    return struct {
        fn once(client: *Client, url: []const u8, w: *std.Io.Writer) Client.FetchError!Client.FetchResult {
            return client.fetch(.{ .location = .{ .url = url }, .response_writer = w });
        }
    };
}
