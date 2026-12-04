const std = @import("std");

/// mdnsd-nt for the tablet: 32-bit ARM, static, no libc (REQ-NETTHINGS-005).
/// `zig build test` runs the tests on the host.
pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .arm, .os_tag = .linux, .abi = .musleabihf, .cpu_model = .{ .explicit = &std.Target.arm.cpu.cortex_a7 } });
    const exe = b.addExecutable(.{
        .name = "mdnsd-nt",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = .ReleaseSafe,
            .strip = true,
        }),
    });
    b.installArtifact(exe);

    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = b.graph.host,
    }) });
    b.step("test", "Run the tests on the host").dependOn(&b.addRunArtifact(tests).step);
}
