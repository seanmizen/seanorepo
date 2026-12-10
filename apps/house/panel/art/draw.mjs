// Write the SVG frames of the sensor guide: where the black pairing
// button of the Shelly H&T Gen3 is (REQ-HOUSE-032), and the result
// picture (the display after the press). Flat "how-to manual" cartoon
// style: flat fills, one dark outline colour, a small palette. The art
// has no text labels.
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
  board: '#fbfbf8',
  btnTop: '#4a4e57',
  handle: '#f0b429',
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
  S: 'afgcd',
  E: 'afged',
  t: 'fged',
  A: 'abcefg',
  P: 'abefg',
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
// A 170 x 150 box at (x, y). With `set`, it shows "SEt" and "AP" as the
// real sensor does after a press of its button, with no °C and no %.
function display(x, y, set = false) {
  const ink = C.lcdInk;
  let s = `<rect x="${x}" y="${y}" width="170" height="150" rx="5" fill="${C.lcd}" stroke="${C.ink}" stroke-width="4"/>`;
  // The battery icon, top right.
  s += `<rect x="${x + 132}" y="${y + 13}" width="24" height="12" rx="1.5" fill="none" stroke="${ink}" stroke-width="2"/>`;
  s += `<rect x="${x + 156}" y="${y + 16}" width="3" height="6" fill="${ink}"/>`;
  for (let i = 0; i < 4; i++)
    s += `<rect x="${x + 135 + i * 5}" y="${y + 16}" width="3.5" height="6" fill="${ink}"/>`;
  const dw = 30;
  const dh = 56;
  const dt = 6;
  const dy = y + 38;
  if (set) {
    s += digit('S', x + 22, dy, dw + 6, dh, dt, ink);
    s += digit('E', x + 66, dy, dw + 6, dh, dt, ink);
    s += digit('t', x + 110, dy, dw + 6, dh, dt, ink);
  }
  // "23.3" and "°C".
  if (!set) s += digit(2, x + 12, dy, dw, dh, dt, ink);
  if (!set) s += digit(3, x + 48, dy, dw, dh, dt, ink);
  if (!set)
    s += `<rect x="${x + 82}" y="${dy + dh - 6}" width="6" height="6" fill="${ink}"/>`;
  if (!set) s += digit(3, x + 92, dy, dw, dh, dt, ink);
  if (!set)
    s += `<circle cx="${x + 132}" cy="${dy + 6}" r="3" fill="none" stroke="${ink}" stroke-width="2"/>`;
  if (!set) s += digit('C', x + 138, dy + 4, 16, 26, 3.5, ink);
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
  // "47%" or "AP", bottom right.
  const sy = y + 108;
  if (set) {
    s += digit('A', x + 112, sy, 16, 30, 3.5, ink);
    s += digit('P', x + 134, sy, 16, 30, 3.5, ink);
    return s;
  }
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

// The inside of the case, seen from the back: a 240 x 240 case at (x, y).
// The board is white, as on the real sensor. The pairing button is the
// small black button at BUTTON, near the top of the board.
export const BUTTON = { x: 205, y: 118 };
function inside(x, y) {
  let s = '';
  s += `<path d="${rrect(x, y, 240, 240, 34)}" fill="${C.case}" stroke="${C.ink}" stroke-width="5"/>`;
  // The battery bay.
  s += `<rect x="${x + 18}" y="${y + 22}" width="166" height="196" rx="5" fill="${C.cavity}" stroke="${C.ink}" stroke-width="3.5"/>`;
  for (let i = 0; i < 4; i++)
    s += battery(x + 24 + i * 39, y + 34, i % 2 === 1);
  // The white board: right of the batteries.
  s += `<rect x="${x + 190}" y="${y + 94}" width="30" height="124" rx="4" fill="${C.board}" stroke="${C.ink}" stroke-width="3"/>`;
  // The button: a black square with a round top.
  const bx = x + BUTTON.x;
  const by = y + BUTTON.y;
  s += `<rect x="${bx - 10}" y="${by - 10}" width="20" height="20" rx="3" fill="${C.black}" stroke="${C.ink}" stroke-width="2.5"/>`;
  s += `<circle cx="${bx}" cy="${by}" r="5.5" fill="${C.btnTop}"/>`;
  // A screw, then the charging socket. No labels.
  s += `<circle cx="${bx}" cy="${by + 32}" r="4" fill="${C.metal}" stroke="${C.ink}" stroke-width="2"/>`;
  s += `<rect x="${bx - 7}" y="${by + 48}" width="14" height="32" rx="7" fill="${C.metal}" stroke="${C.ink}" stroke-width="2.5"/>`;
  s += `<rect x="${bx - 2.5}" y="${by + 54}" width="5" height="20" rx="2.5" fill="${C.ink}"/>`;
  return s;
}

// ---- the case from outside -----------------------------------------------------

// The front of the case: a 240 x 240 case at (x, y).
function front(x, y, set = false) {
  let s = `<path d="${rrect(x, y, 240, 240, 34)}" fill="${C.case}" stroke="${C.ink}" stroke-width="5"/>`;
  s += display(x + 35, y + 30, set);
  s += `<circle cx="${x + 120}" cy="${y + 210}" r="6" fill="${C.logo}" stroke="${C.ink}" stroke-width="2"/>`;
  return s;
}

// The back of the case, closed: a 240 x 240 case at (x, y). The back
// cover is the whole back of the case, so the back is plain. The slot to
// open it is at the middle of the bottom edge.
function back(x, y) {
  let s = `<path d="${rrect(x, y, 240, 240, 34)}" fill="${C.case}" stroke="${C.ink}" stroke-width="5"/>`;
  s += `<rect x="${x + 100}" y="${y + 228}" width="40" height="14" rx="4" fill="${C.ink}"/>`;
  return s;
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

// ---- 3D: the case in a simple view, for the turn and the cover ------------------
//
// The case is 240 x 240 x DEPTH. Model axes: x to the right, y down, z to
// the front (the display). The back cover is the back COVER of the depth.
// The view turns the case by `yaw` about its vertical axis and looks at it
// from a little below (PITCH), so the cover is seen to lift from the
// bottom. The view is orthographic, so each flat
// face maps to the screen by an affine transform: the face art (front,
// back, inside) draws with an SVG matrix.

const DEPTH = 76;
const COVER = 18;
const PITCH = (-15 * Math.PI) / 180;

function view(yawDeg, s, cx, cy) {
  const y = (yawDeg * Math.PI) / 180;
  const cy_ = Math.cos(y);
  const sy_ = Math.sin(y);
  const cp = Math.cos(PITCH);
  const sp = Math.sin(PITCH);
  // The linear part of the projection.
  const lin = ([x, yy, z]) => [
    s * (cy_ * x + sy_ * z),
    s * (-sy_ * sp * x + cp * yy + cy_ * sp * z),
  ];
  return {
    lin,
    p: (v) => {
      const [a, b] = lin(v);
      return [cx + a, cy + b];
    },
    // The part of a vector toward the eye: > 0 faces the eye.
    depth: ([x, yy, z]) => (-sy_ * x + cy_ * z) * cp - yy * sp,
  };
}

const add = (a, b, k = 1) => [
  a[0] + b[0] * k,
  a[1] + b[1] * k,
  a[2] + b[2] * k,
];

// The outline of the 240 x 240 face (radius 34) as points (u, v).
function outline() {
  const r = 34;
  const out = [];
  const corners = [
    [240 - r, r, -90],
    [240 - r, 240 - r, 0],
    [r, 240 - r, 90],
    [r, r, 180],
  ];
  for (const [cx, cy, a0] of corners)
    for (let i = 0; i <= 6; i++) {
      const a = ((a0 + i * 15) * Math.PI) / 180;
      out.push([cx + r * Math.cos(a), cy + r * Math.sin(a)]);
    }
  return out;
}
const OUTLINE = outline();

function hull(points) {
  const p = [...points].sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  const cross = (o, a, b) =>
    (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
  const lower = [];
  for (const q of p) {
    while (lower.length >= 2 && cross(lower.at(-2), lower.at(-1), q) <= 0)
      lower.pop();
    lower.push(q);
  }
  const upper = [];
  for (const q of p.reverse()) {
    while (upper.length >= 2 && cross(upper.at(-2), upper.at(-1), q) <= 0)
      upper.pop();
    upper.push(q);
  }
  return lower.slice(0, -1).concat(upper.slice(0, -1));
}

// A slab: the face (u, v) in 0..240 is at O + u U + v V, and the slab
// goes from there along N for `t`. `art0` draws the face at 0 (seen from
// the -N side), `art1` the face at t. Only the face toward the eye draws.
function slab(vw, { O, U, V, N, t }, art0, art1) {
  const at = (w, [u, v]) => vw.p(add(add(add(O, N, w), U, u), V, v));
  const near = vw.depth(N) > 0 ? t : 0;
  const far = t - near;
  const nearPts = OUTLINE.map((q) => at(near, q));
  const farPts = OUTLINE.map((q) => at(far, q));
  let s = `<polygon points="${pts(hull([...nearPts, ...farPts]))}" fill="${C.side}" stroke="${C.ink}" stroke-width="3.5" stroke-linejoin="round"/>`;
  const [a, b] = vw.lin(U);
  const [c, d] = vw.lin(V);
  const [e, g] = at(near, [0, 0]);
  const art = near === t ? art1 : art0;
  s += `<g transform="matrix(${[a, b, c, d, e, g].map(f).join(' ')})">${art(0, 0)}</g>`;
  s += `<polygon points="${pts(nearPts)}" fill="none" stroke="${C.ink}" stroke-width="3.5" stroke-linejoin="round"/>`;
  return s;
}

// Turn a vector about the x axis by `deg`: + moves +y toward -z.
function turnX(v, deg) {
  const a = (deg * Math.PI) / 180;
  return [
    v[0],
    v[1] * Math.cos(a) + v[2] * Math.sin(a),
    -v[1] * Math.sin(a) + v[2] * Math.cos(a),
  ];
}

const H = DEPTH / 2;
// The whole closed case: the front at z = +H, the back at z = -H.
const closedCase = {
  O: [-120, -120, H],
  U: [1, 0, 0],
  V: [0, 1, 0],
  N: [0, 0, -1],
  t: DEPTH,
};
// The case with the cover off: the open back at z = -H + COVER. Seen
// from the back, so u goes along -x.
const openCase = {
  O: [120, -120, -H + COVER],
  U: [-1, 0, 0],
  V: [0, 1, 0],
  N: [0, 0, 1],
  t: DEPTH - COVER,
};
// The back cover, opened by `deg` about its top edge (the bottom comes
// out first), then moved by `move`.
function cover(deg, move = [0, 0, 0]) {
  const pivot = [0, -120, -H];
  const rel = [120, 0, COVER];
  const O = add(add(pivot, turnX(rel, deg)), move);
  return {
    O,
    U: [-1, 0, 0],
    V: turnX([0, 1, 0], deg),
    N: turnX([0, 0, -1], deg),
    t: COVER,
  };
}

const plainFront = (x, y) => front(x, y);
const inner = (x, y) => inside(x, y);

// A flat-head screwdriver, no hand. Its flat tip is at (x, y) on the
// screen, and the handle goes away from the tip at `deg` (0 = right,
// 90 = down).
function screwdriver([x, y], deg) {
  const g = (body) =>
    `<g transform="translate(${f(x)} ${f(y)}) rotate(${f(deg)}) scale(0.8)">${body}</g>`;
  let s = '';
  // The flat blade: wide and thin at the tip, then the round shaft.
  s += `<polygon points="${pts([
    [0, -5],
    [16, -3.5],
    [16, 3.5],
    [0, 5],
  ])}" fill="${C.metal}" stroke="${C.ink}" stroke-width="3" stroke-linejoin="round"/>`;
  s += `<rect x="15" y="-3.5" width="74" height="7" fill="${C.metal}" stroke="${C.ink}" stroke-width="3"/>`;
  // The handle, with 2 grooves.
  s += `<rect x="86" y="-12" width="76" height="24" rx="10" fill="${C.handle}" stroke="${C.ink}" stroke-width="3.5"/>`;
  s += `<path d="M104,-5h40M104,5h40" stroke="${C.ink}" stroke-width="2.5" stroke-linecap="round"/>`;
  return g(s);
}

// ---- the frames ----------------------------------------------------------------

const svg = (body, size = SIZE) =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 ${size} ${size}">\n<rect width="${size}" height="${size}" fill="${C.bg}"/>\n${body}\n</svg>\n`;

// One camera for all the frames: the same angle, scale and position. The
// case turns inside the view. BACK_YAW is the case seen from the back, a
// little turned, so the side shows, the cover can lift, and the button
// on the board is easy to see.
const S3 = 0.84;
const CX = 160;
const CY = 140;
const BACK_YAW = 196;
const backView = view(BACK_YAW, S3, CX, CY);

// Frames 1 to 5: the case turns over, about its vertical axis, from the
// front to the back. A white arrow under the case shows the way.
const turnArrow = arcArrow(160, 270, 122, 30, 165, 15, C.white, 12);
const turn = (yaw, arrowOn) =>
  svg(
    slab(view(yaw, S3, CX, CY), closedCase, plainFront, back) +
      (arrowOn ? turnArrow : ''),
  );

// The slot of a cover on the screen: the middle of its bottom edge, on
// the outer face.
const slotOf = (cv) =>
  backView.p(add(add(add(cv.O, cv.N, cv.t * 0.6), cv.U, 120), cv.V, 236));

// The screwdriver comes from the right, a little below.
const TOOL_DEG = 30;

// A frame of the cover: open by `deg` about its top edge, then moved by
// `move`. `tool` is null (no tool), or the gap in pixels between the tip
// and the slot along the tool (0 = the tip is in the slot), and `toolTurn`
// tilts the tool as it levers.
function coverFrame(deg, move, tool, toolTurn = 0) {
  const cv = cover(deg, move);
  let s =
    deg === 0 && !move
      ? slab(backView, closedCase, plainFront, back)
      : slab(backView, openCase, inner, plainFront) +
        slab(backView, cv, back, back);
  if (tool !== null) {
    const [x, y] = slotOf(cv);
    const a = ((TOOL_DEG + toolTurn) * Math.PI) / 180;
    s += screwdriver(
      [x + Math.cos(a) * tool, y + Math.sin(a) * tool],
      TOOL_DEG + toolTurn,
    );
  }
  return svg(s);
}

// The last frame: the same view, the cover gone, a red circle and a red
// arrow on the button.
function pressFrame() {
  const [bx, by] = backView.p(
    add(add(openCase.O, openCase.U, BUTTON.x), openCase.V, BUTTON.y),
  );
  return svg(
    slab(backView, openCase, inner, plainFront) +
      `<circle cx="${f(bx)}" cy="${f(by)}" r="22" fill="none" stroke="${C.ink}" stroke-width="12"/>` +
      `<circle cx="${f(bx)}" cy="${f(by)}" r="22" fill="none" stroke="${C.red}" stroke-width="7"/>` +
      arrow(SIZE - 12, 12, bx + 14, by - 20, C.red, 15),
  );
}

const frames = [
  turn(0, true),
  turn(50, true),
  turn(95, true),
  turn(145, true),
  turn(BACK_YAW, false),
  coverFrame(0, undefined, 32),
  coverFrame(0, undefined, 0),
  coverFrame(12, undefined, 0, 8),
  coverFrame(30, undefined, 0, 16),
  coverFrame(48, [-70, -40, -80], null),
  pressFrame(),
];

// The result: the front of the sensor after the press, with "SEt" and
// "AP". Its own picture, next to the animation.
export const RESULT = 240;
const result = svg(
  `<g transform="translate(10 10) scale(${(RESULT - 20) / 240})">${front(0, 0, true)}</g>`,
  RESULT,
);

frames.forEach((s, i) => {
  writeFileSync(join(here, `sensor-guide-${i + 1}.svg`), s);
});
writeFileSync(join(here, 'sensor-result.svg'), result);
console.log(`wrote ${frames.length} frames and the result to ${here}`);
