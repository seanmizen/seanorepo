//! `gzip IN OUT`: write the gzip of IN to OUT, with the deflate of the Zig
//! standard library. build.zig runs it on house-panel.wasm, so the tablet
//! binary embeds the wasm at about a third of its size (REQ-HOUSE-040).

const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len != 3) return error.Usage;
    const cwd = std.Io.Dir.cwd();
    const data = try cwd.readFileAlloc(io, args[1], a, .limited(64 << 20));

    var out: std.Io.Writer.Allocating = try .initCapacity(a, data.len + 1024);
    const window = try a.alloc(u8, std.compress.flate.max_window_len);
    var c = try std.compress.flate.Compress.init(&out.writer, window, .gzip, .best);
    try c.writer.writeAll(data);
    try c.finish();
    try cwd.writeFile(io, .{ .sub_path = args[2], .data = out.written() });
}
