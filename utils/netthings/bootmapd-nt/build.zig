const std = @import("std");

/// bootmapd-nt for the tablet: 32-bit ARM, static, no libc. The bootmap
/// module is the repo's utils/bootmap/src/root.zig, used as it is.
pub fn build(b: *std.Build) void {
    const repo = b.option([]const u8, "bootmap", "utils/bootmap of the seanorepo") orelse "../../bootmap";
    const target = b.resolveTargetQuery(.{ .cpu_arch = .arm, .os_tag = .linux, .abi = .musleabihf, .cpu_model = .{ .explicit = &std.Target.arm.cpu.cortex_a7 } });
    const core = b.createModule(.{
        .root_source_file = .{ .cwd_relative = b.pathJoin(&.{ repo, "src", "root.zig" }) },
        .target = target,
        .optimize = .ReleaseSafe,
    });
    const exe = b.addExecutable(.{
        .name = "bootmapd-nt",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = .ReleaseSafe,
            .strip = true,
            .imports = &.{.{ .name = "bootmap", .module = core }},
        }),
    });
    b.installArtifact(exe);
}
