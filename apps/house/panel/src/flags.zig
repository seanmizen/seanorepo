//! The flags of this tablet (REQ-HOUSE-031). Sean sets them for each
//! tablet id on the devices page. house-be gives them with
//! `GET /api/house/netthings/config?id=<id>`:
//!
//!   {"id":"aaaa","flags":["show-id"]}
//!
//! A flag only turns on code that is in this image already. A flag that
//! this image does not know does nothing.
//!
//! To add a flag:
//! 1. Add a field to `Flags`, and its name to `parse`.
//! 2. Add it to KNOWN_FLAGS in `house-be/src/tablets.ts`, so the devices
//!    page shows what it does.
//! 3. Use it in main.zig or view.zig.
//!
//! This file has no I/O: main.zig fetches the JSON and keeps the last good
//! copy in /cfg.

const std = @import("std");

pub const Flags = struct {
    /// Show the tablet id small at the bottom right (the demo flag).
    show_id: bool = false,
};

/// The longest config JSON that the panel reads or keeps.
pub const max_json = 2048;

/// The flags in `json`, or null when it is not a config of the tablet `id`.
pub fn parse(json: []const u8, id: []const u8) ?Flags {
    if (json.len > max_json) return null;
    var buf: [8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    const Doc = struct { id: []const u8 = "", flags: []const []const u8 = &.{} };
    const doc = std.json.parseFromSliceLeaky(Doc, fba.allocator(), json, .{ .ignore_unknown_fields = true }) catch return null;
    if (!std.mem.eql(u8, doc.id, id)) return null;
    var f: Flags = .{};
    for (doc.flags) |name| {
        if (std.mem.eql(u8, name, "show-id")) f.show_id = true;
    }
    return f;
}

/// The tablet id from the host name: "netthings-aaaa" gives "aaaa"
/// (`utils/netthings/initramfs/init` sets the name). Null for another name.
pub fn idFromName(name: []const u8) ?[]const u8 {
    const prefix = "netthings-";
    if (name.len != prefix.len + 4 or !std.mem.startsWith(u8, name, prefix)) return null;
    const id = name[prefix.len..];
    for (id) |c| switch (c) {
        '0'...'9', 'a'...'f' => {},
        else => return null,
    };
    return id;
}

test "parse: the known flags, and an unknown flag does nothing" {
    const f = parse("{\"id\":\"aaaa\",\"flags\":[\"beta\",\"show-id\"]}", "aaaa").?;
    try std.testing.expect(f.show_id);
    const none = parse("{\"id\":\"aaaa\",\"flags\":[\"beta\"]}", "aaaa").?;
    try std.testing.expect(!none.show_id);
    const empty = parse("{\"id\":\"aaaa\",\"flags\":[]}", "aaaa").?;
    try std.testing.expect(!empty.show_id);
}

test "parse: a bad or other copy is not a good copy" {
    try std.testing.expect(parse("", "aaaa") == null);
    try std.testing.expect(parse("{\"id\":\"aaaa\",\"flags\":", "aaaa") == null);
    try std.testing.expect(parse("{\"id\":\"aaaa\",\"flags\":\"show-id\"}", "aaaa") == null);
    try std.testing.expect(parse("{\"error\":\"x\"}", "aaaa") == null);
    // The cache of another tablet (a /cfg copied from another tablet).
    try std.testing.expect(parse("{\"id\":\"bbbb\",\"flags\":[\"show-id\"]}", "aaaa") == null);
    var big: [max_json + 1]u8 = @splat(' ');
    try std.testing.expect(parse(&big, "aaaa") == null);
}

test "idFromName" {
    try std.testing.expectEqualStrings("aaaa", idFromName("netthings-aaaa").?);
    try std.testing.expectEqualStrings("0f9e", idFromName("netthings-0f9e").?);
    try std.testing.expect(idFromName("netthings") == null);
    try std.testing.expect(idFromName("netthings-AAAA") == null);
    try std.testing.expect(idFromName("netthings-aaaaa") == null);
    try std.testing.expect(idFromName("other-aaaa") == null);
}
