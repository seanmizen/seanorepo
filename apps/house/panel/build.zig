const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // The tablet: draws on /dev/fb0, or one frame to a PNG (--png).
    const exe = b.addExecutable(.{
        .name = "house-panel",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run house-panel").dependOn(&run.step);

    // The web page: the same view in WebAssembly (src/wasm.zig).
    // `zig build wasm` writes zig-out/web/house-panel.wasm.
    const wasm = b.addExecutable(.{
        .name = "house-panel",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/wasm.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
            .optimize = if (optimize == .debug) .small else optimize,
        }),
    });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    const install_wasm = b.addInstallArtifact(wasm, .{ .dest_dir = .{ .override = .{ .custom = "web" } } });
    b.step("wasm", "Build the view for the web page").dependOn(&install_wasm.step);
}
