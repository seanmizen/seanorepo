import { useEffect, useRef, useState } from 'react';
import { loadPanel, type Panel } from './wasm';

/** The tablet's timings (panel/src/main.zig). */
const FETCH_EVERY_S = 30;
const ROTATE_S = 12;

type Props = {
  /** The JSON route, and the headers for it. */
  source: () => { url: string; headers: Record<string, string> };
  /** Called on 401 or 403. */
  onRefused?: (status: number) => void;
};

const params = new URLSearchParams(window.location.search);
/**
 * ?freeze: draw one frame, with the server time of the data and no clock.
 * ?page=N: the metric of each card in that frame. ?district=N: the page of
 * the District box. Same as `house-panel --png out.png --page N
 * --district N`, for a pixel compare.
 */
const FREEZE = params.has('freeze');
const FREEZE_PAGE = Number(params.get('page') ?? 0) || 0;
const FREEZE_DISTRICT = Number(params.get('district') ?? 0) || 0;
/** ?auto: the frame shows the auto button on. Same as `--auto`. */
const FREEZE_AUTO = params.has('auto');

/** The largest scale that fits, whole device pixels when it can. */
const fitScale = (w: number, h: number) => {
  const dpr = window.devicePixelRatio || 1;
  const s = Math.min(
    (window.innerWidth * dpr) / w,
    (window.innerHeight * dpr) / h,
  );
  return (s >= 1 ? Math.floor(s) : s) / dpr;
};

const nowS = () => Date.now() / 1000;

const PanelView = ({ source, onRefused }: Props) => {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const [error, setError] = useState<string | null>(null);
  const [scale, setScale] = useState(1);
  const sourceRef = useRef(source);
  sourceRef.current = source;
  const refusedRef = useRef(onRefused);
  refusedRef.current = onRefused;

  useEffect(() => {
    let panel: Panel | null = null;
    let stopped = false;
    let timer: ReturnType<typeof setInterval> | undefined;
    // The same state as the tablet's main loop (panel/src/main.zig).
    let fetchedAt: number | null = null;
    let lastTry = -1000;
    let step = 0;
    let lastRotate = nowS();
    // Off at the start: the screen stays where a person leaves it
    // (REQ-HOUSE-013).
    let auto = false;
    let page: [number, number, number] = [0, 0, 0];
    // In auto mode, the District box turns with the cards (REQ-HOUSE-012).
    let district = 0;
    let image: ImageData | null = null;

    const resize = () => {
      if (panel) setScale(fitScale(panel.width, panel.height));
    };

    const fetchData = async () => {
      const p = panel;
      if (!p) return;
      try {
        const { url, headers } = sourceRef.current();
        const res = await fetch(url, { headers, cache: 'no-store' });
        if (res.status === 401 || res.status === 403) {
          refusedRef.current?.(res.status);
          return;
        }
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        if (p.setData(await res.text())) fetchedAt = nowS();
      } catch (e) {
        console.warn(`house: fetch failed: ${e}`);
      }
    };

    const paint = () => {
      const p = panel;
      const ctx = canvasRef.current?.getContext('2d');
      if (!p || !ctx) return;
      image ??= ctx.createImageData(p.width, p.height);
      const now = nowS();
      const hasData = fetchedAt !== null;
      const age = hasData ? now - (fetchedAt as number) : 0;
      const serverNow = Math.floor(p.dataNow() + (FREEZE ? 0 : age));
      p.draw(
        {
          localS: serverNow + p.tzOffsetMin() * 60,
          serverNow,
          dataAgeS: hasData ? (FREEZE ? 0 : Math.floor(age)) : null,
          page: FREEZE ? [FREEZE_PAGE, FREEZE_PAGE, FREEZE_PAGE] : page,
          district: FREEZE ? FREEZE_DISTRICT : district,
          auto: FREEZE ? FREEZE_AUTO : auto,
        },
        image,
      );
      ctx.putImageData(image, 0, 0);
    };

    const tick = async () => {
      const now = nowS();
      if (!FREEZE && now - lastTry >= FETCH_EVERY_S) {
        lastTry = now;
        await fetchData();
      }
      if (auto && now - lastRotate >= ROTATE_S) {
        lastRotate = now;
        step++;
      }
      if (auto) {
        if (panel) page = panel.autoPages(step);
        district = step;
      }
      paint();
    };

    const onTap = (e: PointerEvent) => {
      const c = canvasRef.current;
      if (!panel || !c || FREEZE) return;
      const r = c.getBoundingClientRect();
      const x = Math.floor(((e.clientX - r.left) * panel.width) / r.width);
      const y = Math.floor(((e.clientY - r.top) * panel.height) / r.height);
      if (panel.hitAutoButton(x, y)) {
        // The auto button turns auto mode on or off. Auto mode starts from
        // the first kind of reading (REQ-HOUSE-013).
        auto = !auto;
        step = 0;
        lastRotate = nowS();
      } else {
        // A tap on a box turns that box only, and stops auto mode.
        const k = panel.cardAt(x, y);
        if (k >= 0) {
          page[k]++;
          auto = false;
        }
        if (panel.districtAt(x, y)) {
          district++;
          auto = false;
        }
      }
      void tick();
    };

    (async () => {
      try {
        panel = await loadPanel();
      } catch (e) {
        setError(`The panel did not load: ${e}`);
        return;
      }
      if (stopped) return;
      resize();
      if (FREEZE) {
        await fetchData();
        paint();
        document.body.dataset.ready = '1';
        return;
      }
      await tick();
      timer = setInterval(() => void tick(), 1000);
    })();

    window.addEventListener('resize', resize);
    const c = canvasRef.current;
    c?.addEventListener('pointerup', onTap);
    return () => {
      stopped = true;
      if (timer) clearInterval(timer);
      window.removeEventListener('resize', resize);
      c?.removeEventListener('pointerup', onTap);
    };
  }, []);

  if (error) return <p className="error">{error}</p>;
  return (
    <canvas
      ref={canvasRef}
      className="panel"
      width={800}
      height={480}
      style={{ width: 800 * scale, height: 480 * scale }}
    />
  );
};

export { PanelView };
