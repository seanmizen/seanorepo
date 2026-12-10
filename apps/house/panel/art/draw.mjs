// Write the 4 SVG frames of the sensor guide: where the pairing button
// (SW1) of the Shelly H&T Gen3 is. Flat "how-to manual" cartoon style:
// flat fills, one dark outline colour, a small palette.
//
//   node art/draw.mjs          (from apps/house/panel)
//
// Then `node tools/svg2zig.mjs` makes the pixel data for the panel.
// The art is original: no photo, no logo, no brand mark.

import { writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));

export const SIZE = 320;

// The palette. Keep it small: tools/svg2zig.mjs makes an indexed palette.
const C = {
  bg: '#dbe5ee',
  ink: '#2a2e35',
  case: '#f7f2e8',
  side: '#ddd3c2',
  cavity: '#e6ddcc',
  lcd: '#d9dcd5',
  lcdInk: '#3a3e44',
  logo: '#cbc4b7',
  copper: '#c98140',
  black: '#2b2d32',
  metal: '#aab0b7',
  board: '#2f8f4e',
  btn: '#c9cdd2',
  red: '#e2312b',
  white: '#ffffff',
};

const f = (n) => Number(n.toFixed(2));
const pts = (a) => a.map(([x, y]) => `${f(x)},${f(y)}`).join(' ');

// A rounded rectangle as a path, so <use> copies can extrude it.
const rrect = (x, y, w, h, r) =>
  `M${x + r},${y}h${w - 2 * r}a${r},${r} 0 0 1 ${r},${r}v${h - 2 * r}a${r},${r} 0 0 1 -${r},${r}h-${w - 2 * r}a${r},${r} 0 0 1 -${r},-${r}v-${h - 2 * r}a${r},${r} 0 0 1 ${r},-${r}z`;

// ---- the e-ink display: 7-segment digits ------------------------------------

const SEGS = {
  0: 'abcdef',
  1: 'bc',
  2: 'abged',
  3: 'abgcd',
  4: 'fgbc',
  7: 'abc',
  C: 'afed',
};

// One segment: a long hexagon from (x0, y0) to (x1, y1), t thick.
function seg(x0, y0, x1, y1, t) {
  const h = t / 2;
  if (y0 === y1)
    return [
      [x0, y0],
      [x0 + h, y0 - h],
      [x1 - h, y0 - h],
      [x1, y0],
      [x1 - h, y0 + h],
      [x0 + h, y0 + h],
    ];
  return [
    [x0, y0],
    [x0 + h, y0 + h],
    [x0 + h, y1 - h],
    [x0, y1],
    [x0 - h, y1 - h],
    [x0 - h, y0 + h],
  ];
}

// A digit in a w x h box at (x, y), segments t thick.
function digit(ch, x, y, w, h, t, fill) {
  const g = t * 0.25; // the gap between two segments
  const xl = x + t / 2;
  const xr = x + w - t / 2;
  const yt = y + t / 2;
  const ym = y + h / 2;
  const yb = y + h - t / 2;
  const s = {
    a: seg(xl + g, yt, xr - g, yt, t),
    b: seg(xr, yt + g, xr, ym - g, t),
    c: seg(xr, ym + g, xr, yb - g, t),
    d: seg(xl + g, yb, xr - g, yb, t),
    e: seg(xl, ym + g, xl, yb - g, t),
    f: seg(xl, yt + g, xl, ym - g, t),
    g: seg(xl + g, ym, xr - g, ym, t),
  };
  return [...SEGS[ch]]
    .map((k) => `<polygon points="${pts(s[k])}" fill="${fill}"/>`)
    .join('');
}

// The display: battery icon, "23.3 °C", the Bluetooth mark and "47%".
// A 170 x 150 box at (x, y).
function display(x, y) {
  const ink = C.lcdInk;
  let s = `<rect x="${x}" y="${y}" width="170" height="150" rx="5" fill="${C.lcd}" stroke="${C.ink}" stroke-width="4"/>`;
  // The battery icon, top right.
  s += `<rect x="${x + 132}" y="${y + 13}" width="24" height="12" rx="1.5" fill="none" stroke="${ink}" stroke-width="2"/>`;
  s += `<rect x="${x + 156}" y="${y + 16}" width="3" height="6" fill="${ink}"/>`;
  for (let i = 0; i < 4; i++)
    s += `<rect x="${x + 135 + i * 5}" y="${y + 16}" width="3.5" height="6" fill="${ink}"/>`;
  // "23.3" and "°C".
  const dw = 30;
  const dh = 56;
  const dt = 6;
  const dy = y + 38;
  s += digit(2, x + 12, dy, dw, dh, dt, ink);
  s += digit(3, x + 48, dy, dw, dh, dt, ink);
  s += `<rect x="${x + 82}" y="${dy + dh - 6}" width="6" height="6" fill="${ink}"/>`;
  s += digit(3, x + 92, dy, dw, dh, dt, ink);
  s += `<circle cx="${x + 132}" cy="${dy + 6}" r="3" fill="none" stroke="${ink}" stroke-width="2"/>`;
  s += digit('C', x + 138, dy + 4, 16, 26, 3.5, ink);
  // The Bluetooth mark, bottom left.
  const bx = x + 26;
  const by = y + 124;
  s += `<polyline points="${pts([
    [bx - 5, by - 5],
    [bx + 5, by + 5],
    [bx, by + 10],
    [bx, by - 10],
    [bx + 5, by - 5],
    [bx - 5, by + 5],
  ])}" fill="none" stroke="${ink}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>`;
  // "47%", bottom right.
  const sy = y + 108;
  s += digit(4, x + 92, sy, 16, 30, 3.5, ink);
  s += digit(7, x + 112, sy, 16, 30, 3.5, ink);
  s += `<circle cx="${x + 137}" cy="${sy + 6}" r="3" fill="none" stroke="${ink}" stroke-width="2"/>`;
  s += `<circle cx="${x + 151}" cy="${sy + 24}" r="3" fill="none" stroke="${ink}" stroke-width="2"/>`;
  s += `<line x1="${x + 152}" y1="${sy + 2}" x2="${x + 136}" y2="${sy + 28}" stroke="${ink}" stroke-width="2.5" stroke-linecap="round"/>`;
  return s;
}

// ---- the inside: 4 AA batteries and the small board -------------------------

// One AA battery, 34 x 172 at (x, y). The + end (copper) is at the top
// when `up`.
function battery(x, y, up) {
  const w = 34;
  const h = 172;
  const cu = 64; // the copper part
  let s = '';
  // The + nub and the - plate.
  const ny = up ? y - 5 : y + h - 1;
  s += `<rect x="${x + 11}" y="${ny}" width="12" height="6" rx="2" fill="${C.metal}" stroke="${C.ink}" stroke-width="2.5"/>`;
  s += `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="7" fill="${C.black}"/>`;
  const cy = up ? y : y + h - cu;
  s += `<path d="${up ? `M${x},${cy + cu}V${cy + 7}a7,7 0 0 1 7,-7h${w - 14}a7,7 0 0 1 7,7V${cy + cu}z` : `M${x},${cy}V${cy + cu - 7}a7,7 0 0 0 7,7h${w - 14}a7,7 0 0 0 7,-7V${cy}z`}" fill="${C.copper}"/>`;
  // The + mark on the copper part.
  const py = up ? y + 22 : y + h - 22;
  s += `<path d="M${x + 12},${py}h10M${x + 17},${py - 5}v10" stroke="${C.ink}" stroke-width="2.5" stroke-linecap="round"/>`;
  s += `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="7" fill="none" stroke="${C.ink}" stroke-width="3"/>`;
  return s;
}

// "SW1" in small stroke letters, 6 x 9 each, at (x, y): the top left.
function sw1(x, y, color) {
  const d = [
    // S
    `M${x + 6},${y + 1}Q${x + 4},${y} ${x + 3},${y}Q${x},${y} ${x},${y + 2.2}Q${x},${y + 4.5} ${x + 3},${y + 4.5}Q${x + 6},${y + 4.5} ${x + 6},${y + 6.8}Q${x + 6},${y + 9} ${x + 3},${y + 9}Q${x + 1.5},${y + 9} ${x},${y + 8}`,
    // W
    `M${x + 8},${y}L${x + 9.5},${y + 9}L${x + 11},${y + 3}L${x + 12.5},${y + 9}L${x + 14},${y}`,
    // 1
    `M${x + 16.5},${y + 2}L${x + 18.5},${y}V${y + 9}`,
  ].join('');
  return `<path d="${d}" fill="none" stroke="${color}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>`;
}

// The inside of the case, seen from the back: a 240 x 240 case at (x, y).
// SW1 is at (x + 203, y + 118). Returns the SVG.
export const SW1 = { x: 203, y: 116 };
function inside(x, y, opts = {}) {
  let s = '';
  s += `<path d="${rrect(x, y, 240, 240, 30)}" fill="${C.case}" stroke="${C.ink}" stroke-width="5"/>`;
  // The battery bay.
  s += `<rect x="${x + 18}" y="${y + 22}" width="166" height="196" rx="5" fill="${C.cavity}" stroke="${C.ink}" stroke-width="3.5"/>`;
  for (let i = 0; i < 4; i++)
    s += battery(x + 24 + i * 39, y + 34, i % 2 === 1);
  // The bay of the board: right of the batteries.
  s += `<rect x="${x + 188}" y="${y + 92}" width="34" height="126" rx="4" fill="${C.cavity}" stroke="${C.ink}" stroke-width="3"/>`;
  s += `<rect x="${x + 191}" y="${y + 96}" width="28" height="118" rx="3" fill="${C.board}" stroke="${C.ink}" stroke-width="2.5"/>`;
  // SW1: a small square tactile button with a round top.
  const bx = x + SW1.x;
  const by = y + SW1.y;
  s += `<rect x="${bx - 9}" y="${by - 9}" width="18" height="18" rx="2" fill="${C.btn}" stroke="${C.ink}" stroke-width="2.5"/>`;
  s += `<circle cx="${bx}" cy="${by}" r="5" fill="${C.ink}"/>`;
  if (opts.label) s += sw1(bx - 9, by + 14, C.white);
  // A screw, then the USB-C socket (J1).
  s += `<circle cx="${bx}" cy="${by + 40}" r="4" fill="${C.metal}" stroke="${C.ink}" stroke-width="2"/>`;
  s += `<rect x="${bx - 7}" y="${by + 54}" width="14" height="32" rx="7" fill="${C.metal}" stroke="${C.ink}" stroke-width="2.5"/>`;
  s += `<rect x="${bx - 2.5}" y="${by + 60}" width="5" height="20" rx="2.5" fill="${C.ink}"/>`;
  return s;
}

// ---- the case from outside -----------------------------------------------------

// The front of the case: a 240 x 240 case at (x, y).
function front(x, y) {
  let s = `<path d="${rrect(x, y, 240, 240, 34)}" fill="${C.case}" stroke="${C.ink}" stroke-width="5"/>`;
  s += display(x + 35, y + 30);
  s += `<circle cx="${x + 120}" cy="${y + 210}" r="6" fill="${C.logo}" stroke="${C.ink}" stroke-width="2"/>`;
  return s;
}

// A box with depth: copies of the case outline along (dx, dy). The first
// layer is a thick outline, the second the side colour, so the edge of the
// box has one clean outline. `face` draws on top.
function box(x, y, w, h, r, dx, dy, face, n = 24) {
  const path = rrect(x, y, w, h, r);
  let a = '';
  let b = '';
  for (let i = n; i >= 1; i--) {
    const t = `translate(${f((dx * i) / n)} ${f((dy * i) / n)})`;
    a += `<path d="${path}" transform="${t}" fill="${C.ink}" stroke="${C.ink}" stroke-width="10"/>`;
    b += `<path d="${path}" transform="${t}" fill="${C.side}"/>`;
  }
  return a + b + face;
}

// A thick arrow from (x0, y0) to (x1, y1). Straight shaft.
function arrow(x0, y0, x1, y1, fill, w = 14) {
  const len = Math.hypot(x1 - x0, y1 - y0);
  const ux = (x1 - x0) / len;
  const uy = (y1 - y0) / len;
  const nx = -uy;
  const ny = ux;
  const head = w * 2.2;
  const hw = w * 1.4;
  const bx = x1 - ux * head;
  const by = y1 - uy * head;
  const p = [
    [x0 + (nx * w) / 2, y0 + (ny * w) / 2],
    [bx + (nx * w) / 2, by + (ny * w) / 2],
    [bx + nx * hw, by + ny * hw],
    [x1, y1],
    [bx - nx * hw, by - ny * hw],
    [bx - (nx * w) / 2, by - (ny * w) / 2],
    [x0 - (nx * w) / 2, y0 - (ny * w) / 2],
  ];
  return `<polygon points="${pts(p)}" fill="${fill}" stroke="${C.ink}" stroke-width="3.5" stroke-linejoin="round"/>`;
}

// A curved arrow along an arc around (cx, cy), from angle a0 to a1
// (degrees, 0 = right, clockwise as y goes down).
function arcArrow(cx, cy, rx, ry, a0, a1, fill, w = 12) {
  const n = 24;
  const head = 0.82; // the shaft ends here, the head is the rest
  const at = (t) => {
    const a = ((a0 + (a1 - a0) * t) * Math.PI) / 180;
    return [cx + rx * Math.cos(a), cy + ry * Math.sin(a)];
  };
  const normal = (t) => {
    const [xa, ya] = at(Math.max(0, t - 0.01));
    const [xb, yb] = at(Math.min(1, t + 0.01));
    const l = Math.hypot(xb - xa, yb - ya);
    return [-(yb - ya) / l, (xb - xa) / l];
  };
  const outer = [];
  const inner = [];
  for (let i = 0; i <= n; i++) {
    const t = (head * i) / n;
    const [x, y] = at(t);
    const [nx, ny] = normal(t);
    outer.push([x + (nx * w) / 2, y + (ny * w) / 2]);
    inner.push([x - (nx * w) / 2, y - (ny * w) / 2]);
  }
  const [hx, hy] = at(head);
  const [nx, ny] = normal(head);
  const tip = at(1);
  const p = [
    ...outer,
    [hx + nx * w * 1.3, hy + ny * w * 1.3],
    tip,
    [hx - nx * w * 1.3, hy - ny * w * 1.3],
    ...inner.reverse(),
  ];
  return `<polygon points="${pts(p)}" fill="${fill}" stroke="${C.ink}" stroke-width="3.5" stroke-linejoin="round"/>`;
}

// ---- the frames ----------------------------------------------------------------

const svg = (body) =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="${SIZE}" height="${SIZE}" viewBox="0 0 ${SIZE} ${SIZE}">\n<rect width="${SIZE}" height="${SIZE}" fill="${C.bg}"/>\n${body}\n</svg>\n`;

// 1. The front.
const frame1 = svg(front(40, 40));

// 2. Turned: the side shows. The front is narrower, and the depth goes
// back to the right.
const frame2 = svg(
  `<g transform="translate(60 36) scale(0.72 0.84)">${box(0, 0, 240, 240, 34, 42, -12, front(0, 0))}</g>` +
    arcArrow(160, 248, 112, 44, 162, 18, C.white, 12),
);

// 3. The back cover off: the batteries show. The cover lifts away to the
// top left.
const frame3 = svg(
  `<g transform="translate(100 82) scale(0.8 0.84)">${box(0, 0, 240, 240, 30, -40, -12, inside(0, 0))}</g>` +
    `<g transform="translate(12 14) rotate(-14 45 45) scale(0.36)">${box(0, 0, 240, 240, 30, 24, 22, `<path d="${rrect(0, 0, 240, 240, 30)}" fill="${C.case}" stroke="${C.ink}" stroke-width="10"/>`, 10)}</g>` +
    arrow(156, 156, 110, 116, C.white, 11),
);

// 4. The inside, straight on: SW1 has a red circle and a red arrow.
const ox = 24;
const oy = 46;
const sx = ox + SW1.x;
const sy = oy + SW1.y;
const frame4 = svg(
  inside(ox, oy, { label: true }) +
    `<circle cx="${sx}" cy="${sy + 4}" r="24" fill="none" stroke="${C.ink}" stroke-width="11"/>` +
    `<circle cx="${sx}" cy="${sy + 4}" r="24" fill="none" stroke="${C.red}" stroke-width="6"/>` +
    arrow(SIZE - 14, 14, sx + 17, sy - 20, C.red, 16),
);

const frames = [frame1, frame2, frame3, frame4];
frames.forEach((s, i) => {
  writeFileSync(join(here, `sensor-guide-${i + 1}.svg`), s);
});
console.log(`wrote ${frames.length} frames to ${here}`);
