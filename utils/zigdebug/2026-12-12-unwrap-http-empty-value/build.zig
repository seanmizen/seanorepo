//! `zig build test` runs all scenarios:
//! - src/test_http.zig: std's fetch (http_before.zig) and the fix
//!   (http_after.zig), each call in a child process (src/probe.zig).
//! - src/test_panel.zig: the panel's netcall.zig.
//!
//! With a foreign target (for example the tablet build,
//! `-Dtarget=arm-linux-musleabihf -Dcpu=cortex_a7 -Doptimize=ReleaseSmall`),
//! the tests run under qemu-arm when it is installed, else they skip with
//! a message.
const std = @import("std");

/// The panel's netcall.zig, from this folder.
const netcall_default = "../../../apps/house/panel/src/netcall.zig";

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const netcall_path = b.option([]const u8, "netcall", "The path of netcall.zig, from this folder") orelse netcall_default;

    const test_step = b.step("test", "Run all scenarios");

    const foreign = target.result.cpu.arch != b.graph.host.result.cpu.arch or
        target.result.os.tag != b.graph.host.result.os.tag;
    if (foreign) {
        const qemu = b.fmt("qemu-{s}", .{@tagName(target.result.cpu.arch)});
        if (b.findProgram(.{ .names = &.{qemu} }) == null) {
            std.debug.print("zigdebug: {s} is not installed. The tests for this target do not run.\n", .{qemu});
            return;
        }
    }

    // The probes: one call of fetch in one process, in Debug and in
    // ReleaseSmall.
    var probe_paths = b.addOptions();
    for ([_]struct { []const u8, std.builtin.OptimizeMode }{
        .{ "debug", .Debug },
        .{ "small", .ReleaseSmall },
    }) |p| {
        const probe = b.addExecutable(.{
            .name = b.fmt("probe-{s}", .{p[0]}),
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/probe.zig"),
                .target = target,
                .optimize = p[1],
            }),
        });
        probe.root_module.addAnonymousImport("http_before", .{ .root_source_file = b.path("src/http_before.zig") });
        probe.root_module.addAnonymousImport("http_after", .{ .root_source_file = b.path("src/http_after.zig") });
        probe_paths.addOptionPath(p[0], probe.getEmittedBin());
    }

    const test_http = b.addTest(.{
        .name = "test_http",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/test_http.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    test_http.root_module.addOptions("probe_paths", probe_paths);
    test_step.dependOn(&b.addRunArtifact(test_http).step);

    // netcall.zig comes in the panel change of REQ-HOUSE-056. Without it,
    // the panel tests do not run.
    // This check reads the file system, so the configure cache must not
    // keep its result.
    b.graph.poisonCache();
    b.root.root_dir.handle.access(b.graph.io, b.root.joinString(b.allocator, netcall_path) catch @panic("OOM"), .{}) catch {
        std.debug.print("zigdebug: {s} is not there. The panel tests do not run.\n", .{netcall_path});
        return;
    };
    const test_panel = b.addTest(.{
        .name = "test_panel",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/test_panel.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    test_panel.root_module.addAnonymousImport("netcall", .{ .root_source_file = b.path(netcall_path) });
    test_step.dependOn(&b.addRunArtifact(test_panel).step);
}
