//! XRGB8888 drawing: rectangles, 1 px lines and bitmap text. Integer math only.
//! The primitives follow utils/bootmap/src/render/canvas.zig.

const std = @import("std");
const fonts = @import("fonts.zig");

pub const Font = fonts.Font;

pub const Canvas = struct {
    pixels: []u32,
    width: i32,
    height: i32,
    stride: i32,
    /// The top left corner of the clip. `width` and `height` are its right
    /// and bottom edges. Nothing draws outside it.
    min_x: i32 = 0,
    min_y: i32 = 0,

    /// The same pixels, clipped to the rectangle (x, y, w, h). The
    /// coordinates do not change. A redraw of a small area uses it.
    pub fn clipped(c: Canvas, x: i32, y: i32, w: i32, h: i32) Canvas {
        var o = c;
        o.min_x = @max(c.min_x, x);
        o.min_y = @max(c.min_y, y);
        o.width = @min(c.width, x + w);
        o.height = @min(c.height, y + h);
        return o;
    }

    pub fn clear(c: Canvas, color: u32) void {
        c.fill(c.min_x, c.min_y, c.width - c.min_x, c.height - c.min_y, color);
    }

    pub fn fill(c: Canvas, x0: i32, y0: i32, w: i32, h: i32, color: u32) void {
        const xa = @max(x0, c.min_x);
        const ya = @max(y0, c.min_y);
        const xb = @min(x0 + w, c.width);
        const yb = @min(y0 + h, c.height);
        if (xa >= xb or ya >= yb) return;
        var y = ya;
        while (y < yb) : (y += 1) {
            const row = c.pixels[@intCast(y * c.stride + xa)..][0..@intCast(xb - xa)];
            @memset(row, color);
        }
    }

    pub fn put(c: Canvas, x: i32, y: i32, color: u32) void {
        if (x < c.min_x or y < c.min_y or x >= c.width or y >= c.height) return;
        c.pixels[@intCast(y * c.stride + x)] = color;
    }

    pub fn outline(c: Canvas, x: i32, y: i32, w: i32, h: i32, color: u32) void {
        c.fill(x, y, w, 1, color);
        c.fill(x, y + h - 1, w, 1, color);
        c.fill(x, y, 1, h, color);
        c.fill(x + w - 1, y, 1, h, color);
    }

    /// A 1 px line (Bresenham).
    pub fn line(c: Canvas, x0: i32, y0: i32, x1: i32, y1: i32, color: u32) void {
        var x = x0;
        var y = y0;
        const dx: i32 = @intCast(@abs(x1 - x0));
        const dy: i32 = -@as(i32, @intCast(@abs(y1 - y0)));
        const sx: i32 = if (x0 < x1) 1 else -1;
        const sy: i32 = if (y0 < y1) 1 else -1;
        var err = dx + dy;
        while (true) {
            c.put(x, y, color);
            if (x == x1 and y == y1) break;
            const e2 = 2 * err;
            if (e2 >= dy) {
                err += dy;
                x += sx;
            }
            if (e2 <= dx) {
                err += dx;
                y += sy;
            }
        }
    }

    /// A horizontal line with one pixel on, `gap` off.
    pub fn dotted(c: Canvas, x: i32, y: i32, w: i32, gap: i32, color: u32) void {
        var i: i32 = 0;
        while (i < w) : (i += gap + 1) c.put(x + i, y, color);
    }

    pub fn vdotted(c: Canvas, x: i32, y: i32, h: i32, gap: i32, color: u32) void {
        var i: i32 = 0;
        while (i < h) : (i += gap + 1) c.put(x, y + i, color);
    }

    /// Text in `font`, each glyph pixel drawn as a `scale` x `scale` block.
    /// Returns the width drawn.
    /// Draw an alpha mask (one byte per pixel, 255 = solid) in one color.
    pub fn mask(c: Canvas, x0: i32, y0: i32, w: i32, h: i32, a: []const u8, color: u32) void {
        var y: i32 = 0;
        while (y < h) : (y += 1) {
            var x: i32 = 0;
            while (x < w) : (x += 1) {
                const t: u32 = a[@intCast(y * w + x)];
                if (t == 0) continue;
                const px = x0 + x;
                const py = y0 + y;
                if (px < c.min_x or py < c.min_y or px >= c.width or py >= c.height) continue;
                const idx: usize = @intCast(py * c.stride + px);
                c.pixels[idx] = mix(c.pixels[idx], color, if (t == 255) 256 else t);
            }
        }
    }

    pub fn text(c: Canvas, font: Font, x: i32, y: i32, s: []const u8, scale: i32, color: u32) i32 {
        var cx = x;
        var it = std.unicode.Utf8View.initUnchecked(s).iterator();
        while (it.nextCodepoint()) |cp| {
            if (glyph(font, cp)) |g| {
                var gy: i32 = 0;
                while (gy < font.h) : (gy += 1) {
                    const bits = font.rows[g * font.h + @as(usize, @intCast(gy))];
                    var gx: i32 = 0;
                    while (gx < font.w) : (gx += 1) {
                        if ((bits >> @intCast(font.w - 1 - gx)) & 1 == 1)
                            c.fill(cx + gx * scale, y + gy * scale, scale, scale, color);
                    }
                }
            }
            cx += font.w * scale;
        }
        return cx - x;
    }
};

fn glyph(font: Font, cp: u21) ?usize {
    for (font.cps, 0..) |c, i| if (c == cp) return i;
    return null;
}

pub fn textWidth(font: Font, s: []const u8, scale: i32) i32 {
    const n: i32 = @intCast(std.unicode.utf8CountCodepoints(s) catch s.len);
    return n * font.w * scale;
}

/// Mix two colours: `t` in 0..256.
pub fn mix(a: u32, b: u32, t: u32) u32 {
    var out: u32 = 0;
    inline for (.{ 16, 8, 0 }) |sh| {
        const ca = (a >> sh) & 0xff;
        const cb = (b >> sh) & 0xff;
        out |= ((ca * (256 - t) + cb * t) >> 8) << sh;
    }
    return out;
}
