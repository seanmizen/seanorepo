//! The "Open on your phone" screen (REQ-HOUSE-042): a large QR code of the
//! direct address of the tablet's web page (`http://<address>/`), and under
//! it the `.local` name and the address, to type in a browser.
//!
//! Many Android phones do not open `.local` names, so the QR code has the
//! address. The name comes from the mDNS responder: it writes the names
//! that it uses to a file (`names_files`). With no file, the name is
//! `wall-tablet.local`.
//!
//! This file has no I/O: main.zig reads the files, and menu.zig opens the
//! screen.

const std = @import("std");
const cv = @import("canvas.zig");
const fonts = @import("fonts.zig");
const ui = @import("setup.zig");
const qr = @import("qr.zig");

const Canvas = cv.Canvas;
const Rect = ui.Rect;

const W = ui.W;
const H = ui.H;

const TEXT: u32 = 0xe8eaec;
const DIM: u32 = 0x87909a;
const WARN: u32 = 0xffb02e;

pub const default_name = "wall-tablet.local";
/// The files where the mDNS responder writes its names, one on each line,
/// with or without ".local". The first file that exists is used.
pub const names_files = [_][:0]const u8{ "/tmp/mdns-names", "/tmp/mdns-name" };

/// The `.local` name of the page, from the text of a names file: the
/// first name that starts with "wall-tablet" (the responder can add "-2"
/// when another device has the name). Else `default_name`.
pub fn localName(names: []const u8, buf: *[64]u8) []const u8 {
    var it = std.mem.tokenizeAny(u8, names, " \t\r\n");
    while (it.next()) |n| {
        if (!std.mem.startsWith(u8, n, "wall-tablet")) continue;
        if (std.mem.endsWith(u8, n, ".local")) return std.fmt.bufPrint(buf, "{s}", .{n}) catch default_name;
        return std.fmt.bufPrint(buf, "{s}.local", .{n}) catch default_name;
    }
    return default_name;
}

/// "http://<ip>/".
pub fn url(ip: []const u8, buf: *[64]u8) []const u8 {
    return std.fmt.bufPrint(buf, "http://{s}/", .{ip}) catch "";
}

// ---- layout -------------------------------------------------------------------

/// The quiet zone: 4 light modules on each side, as the standard says.
const quiet = 4;
const qr_top = ui.header_h + 10;
/// The most pixels for the code with its quiet zone: 8 px modules for a
/// version 2 code (33 modules), so the 5 lines under it fit.
const qr_max = 264;
const line1_y = qr_top + qr_max + 6;
const line2_y = line1_y + 24;
const name_y = line2_y + 26;
const addr_y = name_y + 32;
const help_y = addr_y + 32;

/// The square of the code with its quiet zone, and the pixels of one module.
pub fn qrRect(size: usize) struct { rect: Rect, px: i32 } {
    const n: i32 = @intCast(size + 2 * quiet);
    const px = @divTrunc(qr_max, n);
    const side = n * px;
    return .{ .rect = .{ .x = @divTrunc(W - side, 2), .y = qr_top + @divTrunc(qr_max - side, 2), .w = side, .h = side }, .px = px };
}

fn centered(c: Canvas, font: fonts.Font, y: i32, s: []const u8, color: u32) void {
    const w = @min(cv.textWidth(font, s, 1), W - 32);
    _ = ui.label(c, font, @divTrunc(W - w, 2), y, s, W - 32, color, false);
}

/// The screen under the header. `ip` empty: the tablet is not on Wi-Fi.
pub fn draw(c: Canvas, ip: []const u8, name: []const u8) void {
    if (ip.len == 0) {
        centered(c, fonts.t28, 180, "This tablet is not on Wi-Fi.", WARN);
        centered(c, fonts.t20, 230, "Connect it first: Settings, then Wi-Fi.", DIM);
        return;
    }
    var ub: [64]u8 = undefined;
    const u = url(ip, &ub);
    if (qr.encode(u, null)) |code| {
        const l = qrRect(code.size);
        const r = l.rect;
        c.fill(r.x, r.y, r.w, r.h, 0xffffff);
        for (0..code.size) |y| for (0..code.size) |x| {
            if (!code.get(x, y)) continue;
            const xi: i32 = @intCast(x + quiet);
            const yi: i32 = @intCast(y + quiet);
            c.fill(r.x + xi * l.px, r.y + yi * l.px, l.px, l.px, 0x000000);
        };
    } else |_| {}
    centered(c, fonts.t20, line1_y, "Point your phone's camera at this code.", TEXT);
    centered(c, fonts.t20, line2_y, "Or type this into your phone's browser:", TEXT);
    centered(c, fonts.t28, name_y, name, TEXT);
    var ab: [80]u8 = undefined;
    centered(c, fonts.t24, addr_y, std.fmt.bufPrint(&ab, "or {s}", .{ip}) catch ip, DIM);
    centered(c, fonts.t16, help_y, "Not working? Make sure you are on the Wi-Fi and your phone isn't using a VPN.", DIM);
}

// ---- tests ----------------------------------------------------------------------

test "phone: the .local name from the names file" {
    var b: [64]u8 = undefined;
    try std.testing.expectEqualStrings("wall-tablet.local", localName("", &b));
    try std.testing.expectEqualStrings("wall-tablet.local", localName("netthings-aaaa\n", &b));
    try std.testing.expectEqualStrings("wall-tablet.local", localName("netthings-aaaa\nwall-tablet\n", &b));
    try std.testing.expectEqualStrings("wall-tablet-2.local", localName("netthings-aaaa.local\nwall-tablet-2.local\n", &b));
}

test "phone: the code on the screen is the address, and it fits" {
    var pixels: [W * H]u32 = undefined;
    const c: Canvas = .{ .pixels = &pixels, .width = W, .height = H, .stride = W };
    c.clear(0);
    draw(c, "192.0.2.10", default_name);
    const code = try qr.encode("http://192.0.2.10/", null);
    const l = qrRect(code.size);
    try std.testing.expect(l.px >= 8); // large: a phone reads it from a step away
    try std.testing.expect(l.rect.y >= ui.header_h and l.rect.y + l.rect.h <= line1_y);
    try std.testing.expect(addr_y + 30 <= H);
    // The centre of each module has the colour of the code. The quiet zone is light.
    for (0..code.size + 2 * quiet) |my| for (0..code.size + 2 * quiet) |mx| {
        const px = l.rect.x + @as(i32, @intCast(mx)) * l.px + @divTrunc(l.px, 2);
        const py = l.rect.y + @as(i32, @intCast(my)) * l.px + @divTrunc(l.px, 2);
        const inside = mx >= quiet and my >= quiet and mx < code.size + quiet and my < code.size + quiet;
        const dark = inside and code.get(mx - quiet, my - quiet);
        try std.testing.expectEqual(@as(u32, if (dark) 0 else 0xffffff), pixels[@intCast(py * W + px)]);
    };
}

test "phone: the longest address fits in a version 2 code" {
    var b: [64]u8 = undefined;
    const code = try qr.encode(url("255.255.255.255", &b), null);
    try std.testing.expectEqual(2, code.version);
}
