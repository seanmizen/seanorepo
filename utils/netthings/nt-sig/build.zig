const std = @import("std");

/// nt-sig. `zig build` makes the tablet program: 32-bit ARM, static, no
/// libc. `zig build test` runs the tests on this machine.
/// `-Dtarget=native` makes a program for this machine (the PC test of
/// nt-update uses it).
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{ .default_target = .{
        .cpu_arch = .arm,
        .os_tag = .linux,
        .abi = .musleabihf,
        .cpu_model = .{ .explicit = &std.Target.arm.cpu.cortex_a7 },
    } });
    const exe = b.addExecutable(.{
        .name = "nt-sig",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = .ReleaseSafe,
            .strip = true,
        }),
    });
    b.installArtifact(exe);

    const t = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = b.graph.host,
    }) });
    b.step("test", "Run the tests").dependOn(&b.addRunArtifact(t).step);
}
