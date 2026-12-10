//! A small QR code encoder (ISO/IEC 18004): byte mode, error correction
//! level M, versions 1 to 5 (21 to 37 modules). That is enough for a short
//! URL: version 2 holds 26 bytes, version 5 holds 84 bytes.
//!
//! The "Open on your phone" screen (phone.zig) shows the address of the
//! tablet as a QR code (REQ-HOUSE-042). This file has no I/O and no
//! allocation.
//!
//! The steps: the data bits, the Reed-Solomon error correction codewords,
//! the function patterns (finders, timing, alignment, format), the data in
//! the zigzag order, then the mask with the lowest penalty.

const std = @import("std");

pub const max_version = 5;
pub const max_size = 17 + 4 * max_version;

/// The codewords of level M for each version (index 0 is version 1). All
/// the blocks of a version have the same size up to version 5.
const Layout = struct { total: u16, blocks: u8, ec_per_block: u8 };
const layouts = [max_version]Layout{
    .{ .total = 26, .blocks = 1, .ec_per_block = 10 },
    .{ .total = 44, .blocks = 1, .ec_per_block = 16 },
    .{ .total = 70, .blocks = 1, .ec_per_block = 26 },
    .{ .total = 100, .blocks = 2, .ec_per_block = 18 },
    .{ .total = 134, .blocks = 2, .ec_per_block = 24 },
};

fn dataCodewords(v: u8) usize {
    const l = layouts[v - 1];
    return l.total - @as(usize, l.blocks) * l.ec_per_block;
}

/// The most bytes that version `v` holds: 4 bits of mode, 8 bits of
/// length, then the bytes.
pub fn capacity(v: u8) usize {
    return dataCodewords(v) - 2;
}

pub const Qr = struct {
    version: u8,
    size: u8,
    mask: u3,
    dark: [max_size][max_size]bool = @splat(@splat(false)),

    /// True when the module at column x, row y is dark.
    pub fn get(q: *const Qr, x: usize, y: usize) bool {
        return q.dark[y][x];
    }
};

pub const Error = error{TooLong};

/// Encode `data` in the smallest version that holds it. `mask` forces a
/// mask pattern (for the tests). Null picks the mask with the lowest
/// penalty, as the standard says.
pub fn encode(data: []const u8, mask: ?u3) Error!Qr {
    var v: u8 = 1;
    while (capacity(v) < data.len) : (v += 1) if (v == max_version) return error.TooLong;

    // The data codewords.
    var cw: [134]u8 = @splat(0);
    const dc = dataCodewords(v);
    var bits: BitBuf = .{ .buf = cw[0..dc] };
    bits.put(0b0100, 4); // byte mode
    bits.put(@intCast(data.len), 8);
    for (data) |b| bits.put(b, 8);
    // The terminator (at most 4 zero bits), then to a byte boundary.
    bits.n = @min(bits.n + 4, dc * 8);
    bits.n = (bits.n + 7) / 8 * 8;
    var k = bits.n / 8;
    var pad: u8 = 0xEC;
    while (k < dc) : (k += 1) {
        cw[k] = pad;
        pad ^= 0xEC ^ 0x11;
    }

    // The error correction of each block, then interleave the blocks.
    const l = layouts[v - 1];
    const per_block = dc / l.blocks;
    var ec: [2][26]u8 = undefined;
    for (0..l.blocks) |b| rsRemainder(cw[b * per_block ..][0..per_block], ec[b][0..l.ec_per_block]);
    var all: [134]u8 = undefined;
    var n: usize = 0;
    for (0..per_block) |i| for (0..l.blocks) |b| {
        all[n] = cw[b * per_block + i];
        n += 1;
    };
    for (0..l.ec_per_block) |i| for (0..l.blocks) |b| {
        all[n] = ec[b][i];
        n += 1;
    };
    std.debug.assert(n == l.total);

    var q: Qr = .{ .version = v, .size = @intCast(17 + 4 * @as(usize, v)), .mask = 0 };
    var func: [max_size][max_size]bool = @splat(@splat(false));
    drawFunction(&q, &func);
    placeData(&q, &func, all[0..n]);

    if (mask) |m| {
        applyMask(&q, &func, m);
        drawFormat(&q, &func, m);
        q.mask = m;
        return q;
    }
    var best: u32 = std.math.maxInt(u32);
    var best_m: u3 = 0;
    for (0..8) |mi| {
        const m: u3 = @intCast(mi);
        applyMask(&q, &func, m);
        drawFormat(&q, &func, m);
        const p = penalty(&q);
        if (p < best) {
            best = p;
            best_m = m;
        }
        applyMask(&q, &func, m); // the mask is an XOR: this takes it away
    }
    applyMask(&q, &func, best_m);
    drawFormat(&q, &func, best_m);
    q.mask = best_m;
    return q;
}

const BitBuf = struct {
    buf: []u8,
    n: usize = 0,

    fn put(b: *BitBuf, value: u32, count: u5) void {
        var i: u5 = count;
        while (i > 0) {
            i -= 1;
            if ((value >> i) & 1 != 0) b.buf[b.n / 8] |= @as(u8, 0x80) >> @intCast(b.n % 8);
            b.n += 1;
        }
    }
};

// ---- Reed-Solomon over GF(256), polynomial 0x11D ---------------------------------

fn gfMul(a: u8, b: u8) u8 {
    var x: u16 = a;
    var y: u8 = b;
    var r: u8 = 0;
    while (y != 0) : (y >>= 1) {
        if (y & 1 != 0) r ^= @truncate(x);
        x <<= 1;
        if (x & 0x100 != 0) x ^= 0x11D;
    }
    return r;
}

/// The error correction codewords of `data`: the remainder of data * x^n
/// divided by the generator polynomial (x - a^0)(x - a^1)...(x - a^(n-1)).
fn rsRemainder(data: []const u8, out: []u8) void {
    const n = out.len;
    // The generator, highest power first, without the leading 1.
    var gen: [32]u8 = @splat(0);
    gen[n - 1] = 1;
    var root: u8 = 1;
    for (0..n) |_| {
        for (0..n) |j| {
            gen[j] = gfMul(gen[j], root);
            if (j + 1 < n) gen[j] ^= gen[j + 1];
        }
        root = gfMul(root, 2);
    }
    @memset(out, 0);
    for (data) |b| {
        const f = b ^ out[0];
        std.mem.copyForwards(u8, out[0 .. n - 1], out[1..n]);
        out[n - 1] = 0;
        for (0..n) |j| out[j] ^= gfMul(gen[j], f);
    }
}

// ---- the matrix -------------------------------------------------------------------

fn set(q: *Qr, func: *[max_size][max_size]bool, x: usize, y: usize, dark: bool) void {
    q.dark[y][x] = dark;
    func[y][x] = true;
}

fn drawFunction(q: *Qr, func: *[max_size][max_size]bool) void {
    const s = q.size;
    // The timing patterns.
    for (0..s) |i| {
        set(q, func, 6, i, i % 2 == 0);
        set(q, func, i, 6, i % 2 == 0);
    }
    // The three finders, with their light separators.
    finder(q, func, 3, 3);
    finder(q, func, s - 4, 3);
    finder(q, func, 3, s - 4);
    // Up to version 6 there is one alignment pattern, at the bottom right.
    if (q.version >= 2) {
        const c = s - 7;
        var dy: i32 = -2;
        while (dy <= 2) : (dy += 1) {
            var dx: i32 = -2;
            while (dx <= 2) : (dx += 1) {
                const d = @max(@abs(dx), @abs(dy));
                set(q, func, @intCast(@as(i32, @intCast(c)) + dx), @intCast(@as(i32, @intCast(c)) + dy), d != 1);
            }
        }
    }
    // Keep the format areas (drawFormat writes them after the mask).
    drawFormat(q, func, 0);
}

fn finder(q: *Qr, func: *[max_size][max_size]bool, cx: usize, cy: usize) void {
    var dy: i32 = -4;
    while (dy <= 4) : (dy += 1) {
        var dx: i32 = -4;
        while (dx <= 4) : (dx += 1) {
            const x = @as(i32, @intCast(cx)) + dx;
            const y = @as(i32, @intCast(cy)) + dy;
            if (x < 0 or y < 0 or x >= q.size or y >= q.size) continue;
            const d = @max(@abs(dx), @abs(dy));
            set(q, func, @intCast(x), @intCast(y), d != 2 and d != 4);
        }
    }
}

/// The 15 format bits: level M (00) and the mask, with their BCH code.
pub fn formatBits(mask: u3) u15 {
    const data: u32 = mask; // level M is 0b00
    var rem = data;
    for (0..10) |_| rem = (rem << 1) ^ ((rem >> 9) * 0x537);
    return @intCast(((data << 10) | rem) ^ 0x5412);
}

fn drawFormat(q: *Qr, func: *[max_size][max_size]bool, mask: u3) void {
    const bits = formatBits(mask);
    const s = q.size;
    const bit = struct {
        fn f(b: u15, i: usize) bool {
            return (b >> @intCast(i)) & 1 != 0;
        }
    }.f;
    // The copy next to the top-left finder.
    for (0..6) |i| set(q, func, 8, i, bit(bits, i));
    set(q, func, 8, 7, bit(bits, 6));
    set(q, func, 8, 8, bit(bits, 7));
    set(q, func, 7, 8, bit(bits, 8));
    for (9..15) |i| set(q, func, 14 - i, 8, bit(bits, i));
    // The copy next to the other two finders.
    for (0..8) |i| set(q, func, s - 1 - i, 8, bit(bits, i));
    for (8..15) |i| set(q, func, 8, s - 15 + i, bit(bits, i));
    // The dark module.
    set(q, func, 8, s - 8, true);
}

/// The codewords in the zigzag order: two columns at a time from the
/// right, up then down, past the vertical timing pattern.
fn placeData(q: *Qr, func: *const [max_size][max_size]bool, data: []const u8) void {
    const s: usize = q.size;
    var i: usize = 0;
    var right: usize = s - 1;
    while (right >= 1) {
        if (right == 6) right = 5;
        for (0..s) |vert| {
            for (0..2) |j| {
                const x = right - j;
                const upward = ((right + 1) & 2) == 0;
                const y = if (upward) s - 1 - vert else vert;
                if (!func[y][x] and i < data.len * 8) {
                    q.dark[y][x] = (data[i / 8] >> @intCast(7 - i % 8)) & 1 != 0;
                    i += 1;
                }
            }
        }
        if (right < 2) break;
        right -= 2;
    }
}

fn maskAt(m: u3, x: usize, y: usize) bool {
    return switch (m) {
        0 => (x + y) % 2 == 0,
        1 => y % 2 == 0,
        2 => x % 3 == 0,
        3 => (x + y) % 3 == 0,
        4 => (x / 3 + y / 2) % 2 == 0,
        5 => x * y % 2 + x * y % 3 == 0,
        6 => (x * y % 2 + x * y % 3) % 2 == 0,
        7 => ((x + y) % 2 + x * y % 3) % 2 == 0,
    };
}

fn applyMask(q: *Qr, func: *const [max_size][max_size]bool, m: u3) void {
    for (0..q.size) |y| for (0..q.size) |x| {
        if (!func[y][x] and maskAt(m, x, y)) q.dark[y][x] = !q.dark[y][x];
    };
}

/// The penalty of the four rules of the standard: runs of 5 or more, 2x2
/// blocks, finder-like patterns (1:1:3:1:1 with 4 light modules at one
/// side), and the balance of dark and light. The same count as Nayuki's
/// qrcodegen, so both pick the same mask.
fn penalty(q: *const Qr) u32 {
    const s: u32 = q.size;
    var p: u32 = 0;
    for (0..2) |dir| {
        for (0..s) |a| {
            var color = false;
            var run: u32 = 0;
            var hist: [7]u32 = @splat(0);
            for (0..s) |b| {
                const d = if (dir == 0) q.dark[a][b] else q.dark[b][a];
                if (d == color) {
                    run += 1;
                    if (run == 5) p += 3 else if (run > 5) p += 1;
                } else {
                    addHistory(&hist, run, s);
                    if (!color) p += 40 * finderCount(&hist);
                    color = d;
                    run = 1;
                }
            }
            // The end of the line: the light border after it.
            if (color) {
                addHistory(&hist, run, s);
                run = 0;
            }
            addHistory(&hist, run + s, s);
            p += 40 * finderCount(&hist);
        }
    }
    for (0..s - 1) |y| for (0..s - 1) |x| {
        const d = q.dark[y][x];
        if (d == q.dark[y][x + 1] and d == q.dark[y + 1][x] and d == q.dark[y + 1][x + 1]) p += 3;
    };
    var dark: u32 = 0;
    for (0..s) |y| for (0..s) |x| {
        if (q.dark[y][x]) dark += 1;
    };
    const total: u32 = s * s;
    const diff = @abs(@as(i32, @intCast(dark * 20)) - @as(i32, @intCast(total * 10)));
    p += ((diff + total - 1) / total - 1) * 10;
    return p;
}

/// Push a run length. The first run gets the light border before the line.
fn addHistory(h: *[7]u32, run: u32, size: u32) void {
    const r = if (h[0] == 0) run + size else run;
    std.mem.copyBackwards(u32, h[1..7], h[0..6]);
    h[0] = r;
}

/// The finder-like patterns that end at the newest light run.
fn finderCount(h: *const [7]u32) u32 {
    const n = h[1];
    const core = n > 0 and h[2] == n and h[3] == n * 3 and h[4] == n and h[5] == n;
    return @as(u32, @intFromBool(core and h[0] >= n * 4 and h[6] >= n)) + @intFromBool(core and h[6] >= n * 4 and h[0] >= n);
}

// ---- tests ----------------------------------------------------------------------

fn expectMatrix(q: *const Qr, rows: []const []const u8) !void {
    try std.testing.expectEqual(rows.len, q.size);
    for (rows, 0..) |row, y| {
        try std.testing.expectEqual(row.len, q.size);
        for (row, 0..) |ch, x| {
            if ((ch == '#') != q.get(x, y)) {
                std.debug.print("qr: module x={d} y={d} differs\n", .{ x, y });
                return error.TestUnexpectedResult;
            }
        }
    }
}

test "qr: Reed-Solomon of the standard's example (1-M, HELLO WORLD)" {
    const data = [_]u8{ 32, 91, 11, 120, 209, 114, 220, 77, 67, 64, 236, 17, 236, 17, 236, 17 };
    var ec: [10]u8 = undefined;
    rsRemainder(&data, &ec);
    try std.testing.expectEqualSlices(u8, &.{ 196, 35, 39, 119, 235, 215, 231, 226, 93, 23 }, &ec);
}

test "qr: the format bits of level M" {
    // From the table of the standard (level M, masks 0 to 7).
    const want = [8]u15{ 0x5412, 0x5125, 0x5E7C, 0x5B4B, 0x45F9, 0x40CE, 0x4F97, 0x4AA0 };
    for (want, 0..) |w, m| try std.testing.expectEqual(w, formatBits(@intCast(m)));
}

test "qr: capacity of versions 1 to 5 at level M" {
    try std.testing.expectEqual(14, capacity(1));
    try std.testing.expectEqual(26, capacity(2));
    try std.testing.expectEqual(42, capacity(3));
    try std.testing.expectEqual(62, capacity(4));
    try std.testing.expectEqual(84, capacity(5));
    try std.testing.expectError(error.TooLong, encode(&(@as([85]u8, @splat('a'))), null));
    try std.testing.expectEqual(5, (try encode(&(@as([84]u8, @splat('a'))), null)).version);
}

test "qr: the same modules as a reference encoder, with the same mask" {
    // From Nayuki qrcodegen 1.8 (Python): QrCode.encode_segments([QrSegment.make_bytes(data)], Ecc.MEDIUM, 1, 40, mask, False).
    try expectMatrix(&try encode("http://192.0.2.10/", 3), &.{
        "#######.####.#....#######",
        "#.....#.##.#.#....#.....#",
        "#.###.#..#...##.#.#.###.#",
        "#.###.#.####...##.#.###.#",
        "#.###.#..#.#.###..#.###.#",
        "#.....#..#.##.#...#.....#",
        "#######.#.#.#.#.#.#######",
        "........#######..........",
        "#.##.###..##.##...#..#.##",
        "#...#......#.....#.....#.",
        "####.#####....#..#.##....",
        "##.###.##...####..#####..",
        "#..######.........###.###",
        "....#...####.#.#.##.#...#",
        ".##.###.#...#.#.###...##.",
        "#..#...###..##.......#..#",
        "...#..#...##....#########",
        "........###.##.##...#...#",
        "#######.#####...#.#.#####",
        "#.....#.#...#...#...#..##",
        "#.###.#..#.###..#####....",
        "#.###.#.#.#.#####.###.###",
        "#.###.#.######.##.#.####.",
        "#.....#.............#.#..",
        "#######.##..#.##..#######",
    });
    // Version 5: two blocks, interleaved.
    try expectMatrix(&try encode("http://wall-tablet.local/sensors/abcdef-1234567890.csv?all=1&x=y", 6), &.{
        "#######.####....##.##.##....#.#######",
        "#.....#.##.##...#.##.#####....#.....#",
        "#.###.#.####.##.#..#.#.#.#.#..#.###.#",
        "#.###.#..###.#.###..##.###.##.#.###.#",
        "#.###.#.#..##...#.##.##.###.#.#.###.#",
        "#.....#...###.###...#.###.#.#.#.....#",
        "#######.#.#.#.#.#.#.#.#.#.#.#.#######",
        "..........#.#.#.###...#..#.#.........",
        "#..######.##.#.#.....###...###..#.###",
        "######....#.#.#.#.#.....#..#...#####.",
        "#...###.###..####.###..#...#.##.....#",
        "#.#.##.##..###..#####..##.#...###.###",
        "#.##..#####....#....#..##...#.##....#",
        "#.##.#...##.####..#.##.#.#.##...##.#.",
        ".....###...#...#..###....#.#..#.###.#",
        "#.#.#..###....#.#..####.#...##.####.#",
        "....###...##..##.##..#######..#...#.#",
        "..###...#.#......#....##...#.....##..",
        "..##.####.###.#.#.##.#..##.#...###..#",
        "#####...#..#..###..##.##.##...###...#",
        ".##..#########...#.##..##..####.#....",
        "#...##.#..##.#.#####..##..##...##.##.",
        "...#.######.#..##...##.#.#.#.###.#.##",
        "#.##...#....#.....##....#......##.#..",
        "..##.####...##...#.######..##.#....##",
        "#.......#.####....##.##.#..###.###...",
        "##..#.#.#.#.####..........##.#.....##",
        "#.####.#.#..##..#.##..#.#.##..#...#.#",
        "#..#####..#....#...#..#.##..#####.###",
        "........#.#....#######...#.##...#....",
        "#######.####.#.#####...#.##.#.#.##.##",
        "#.....#.####.####....#.#.####...#....",
        "#.###.#.#...#.###.#.##.#...#######..#",
        "#.###.#.##.####.....#.##.#.##.#.....#",
        "#.###.#...###....#.....#....##..##..#",
        "#.....#....#..##.#.....#...#..###.###",
        "#######.#.#...#.#..##...#..###......#",
    });
    try expectMatrix(&try encode("hi", 2), &.{
        "#######..####.#######",
        "#.....#..##.#.#.....#",
        "#.###.#.##.##.#.###.#",
        "#.###.#.##..#.#.###.#",
        "#.###.#.#..##.#.###.#",
        "#.....#.##..#.#.....#",
        "#######.#.#.#.#######",
        "........#.###........",
        "#.#####.....#.#####..",
        ".###.#.#..#.#..#....#",
        "..##..##.#.#.#..####.",
        "###.#....#.....##.#..",
        "###.#.#....#.#..#.#.#",
        "........#..####..#..#",
        "#######...#.#.##...#.",
        "#.....#.#######..#..#",
        "#.###.#.#...#..#..#..",
        "#.###.#.###.#..#..#..",
        "#.###.#.#..#.#..###..",
        "#.....#..##....##.#..",
        "#######.#.##.#..####.",
    });
}

test "qr: the mask with the lowest penalty is the mask of the reference encoder" {
    try std.testing.expectEqual(6, (try encode("http://192.0.2.10/", null)).mask);
    try std.testing.expectEqual(2, (try encode("http://192.0.2.255/", null)).mask);
    try std.testing.expectEqual(6, (try encode("http://wall-tablet.local/sensors/abcdef-1234567890.csv?all=1&x=y", null)).mask);
    try std.testing.expectEqual(2, (try encode("hi", null)).mask);
    try expectMatrix(&try encode("http://192.0.2.10/", null), &.{
        "#######.##....#.#.#######",
        "#.....#.##..#.....#.....#",
        "#.###.#.#...#####.#.###.#",
        "#.###.#....#..#...#.###.#",
        "#.###.#.#..####...#.###.#",
        "#.....#..#...##...#.....#",
        "#######.#.#.#.#.#.#######",
        ".........##...#..........",
        "#..#############.#..#.###",
        "#.##....####..####..####.",
        ".##..####...#.##.#####..#",
        "...##...#..#..##.#..#####",
        "####..#...##.##.###.....#",
        "##..##.####.#..#...##..#.",
        "#######.##....####...####",
        "#.#.#..#..#.#####...#.#.#",
        "#.....#..####..######.##.",
        "........####...##...#..#.",
        "#######.##..###.#.#.##..#",
        "#.....#.#..#.#..#...#....",
        "#.###.#.#..#.#.#######..#",
        "#.###.#.##..##....##.#.##",
        "#.###.#...##.#..#...#.###",
        "#.....#....###...####.###",
        "#######.######.####..#..#",
    });
}
