/**
 * Loads the panel view (panel/src/wasm.zig, built to house-panel.wasm).
 * The tablet draws with the same view.zig, so the web page shows the same
 * pixels as the tablet.
 */

type Exports = {
  memory: WebAssembly.Memory;
  width: () => number;
  height: () => number;
  pixelsPtr: () => number;
  alloc: (len: number) => number;
  free: (ptr: number, len: number) => void;
  setData: (ptr: number, len: number) => number;
  dataNow: () => number;
  tzOffsetMin: () => number;
  roomCount: () => number;
  autoPages: (step: number) => void;
  autoPage: (i: number) => number;
  cardAt: (x: number, y: number) => number;
  districtAt: (x: number, y: number) => number;
  hitAutoButton: (x: number, y: number) => number;
  draw: (
    localS: number,
    serverNow: number,
    dataAgeS: number,
    p0: number,
    p1: number,
    p2: number,
    district: number,
    auto: number,
  ) => void;
};

type DrawState = {
  /** Local wall-clock seconds (server time + the time-zone offset). */
  localS: number;
  serverNow: number;
  /** Seconds since the last good fetch. Null: offline. */
  dataAgeS: number | null;
  page: [number, number, number];
  /** The page of the District box (REQ-HOUSE-011). */
  district: number;
  /** Auto mode: the pages turn by themselves (REQ-HOUSE-013). */
  auto: boolean;
};

type Panel = {
  width: number;
  height: number;
  /** Returns false when the JSON does not parse. The old data stays. */
  setData: (json: string) => boolean;
  dataNow: () => number;
  tzOffsetMin: () => number;
  roomCount: () => number;
  autoPages: (step: number) => [number, number, number];
  cardAt: (x: number, y: number) => number;
  /** True when (x, y) is in the District box. */
  districtAt: (x: number, y: number) => boolean;
  /** True when (x, y) is on the auto button (REQ-HOUSE-013). */
  hitAutoButton: (x: number, y: number) => boolean;
  /** Draws one frame into `image` (RGBA, width x height). */
  draw: (st: DrawState, image: ImageData) => void;
};

const loadPanel = async (url = '/house-panel.wasm'): Promise<Panel> => {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
  const { instance } = await WebAssembly.instantiate(
    await res.arrayBuffer(),
    {},
  );
  const x = instance.exports as unknown as Exports;
  const width = x.width();
  const height = x.height();

  return {
    width,
    height,
    setData: (json) => {
      const bytes = new TextEncoder().encode(json);
      const ptr = x.alloc(bytes.length);
      if (!ptr) return false;
      new Uint8Array(x.memory.buffer, ptr, bytes.length).set(bytes);
      const ok = x.setData(ptr, bytes.length) === 1;
      x.free(ptr, bytes.length);
      return ok;
    },
    dataNow: () => x.dataNow(),
    tzOffsetMin: () => x.tzOffsetMin(),
    roomCount: () => x.roomCount(),
    autoPages: (step) => {
      x.autoPages(step);
      return [x.autoPage(0), x.autoPage(1), x.autoPage(2)];
    },
    cardAt: (px, py) => x.cardAt(px, py),
    districtAt: (px, py) => x.districtAt(px, py) === 1,
    hitAutoButton: (px, py) => x.hitAutoButton(px, py) === 1,
    draw: (st, image) => {
      x.draw(
        st.localS,
        st.serverNow,
        st.dataAgeS ?? -1,
        st.page[0],
        st.page[1],
        st.page[2],
        st.district,
        st.auto ? 1 : 0,
      );
      // The memory can grow, so make the view again after each draw.
      const px = new Uint32Array(
        x.memory.buffer,
        x.pixelsPtr(),
        width * height,
      );
      const out = image.data;
      for (let i = 0; i < px.length; i++) {
        const p = px[i];
        const o = i * 4;
        out[o] = (p >>> 16) & 0xff;
        out[o + 1] = (p >>> 8) & 0xff;
        out[o + 2] = p & 0xff;
        out[o + 3] = 0xff;
      }
    },
  };
};

export { loadPanel };
export type { DrawState, Panel };
