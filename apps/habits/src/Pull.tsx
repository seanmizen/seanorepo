import { type ReactNode, useEffect, useRef } from 'react';
import { Boxes } from './loaders';

/** The height of the rubber band, in pixels, that starts a refresh. */
const PULL_PX = 80;
/** At this height the heading is clear of the boxes, and they start to show. */
const CLEAR_PX = 28;
/** One lap of the ticks. The same as `--lap` of .pull in loaders.css. */
const LAP_MS = 900;
/** How long the four ticks stay before the page closes up. */
const DONE_MS = 350;
/** The time that .pull[data-pull="close"] needs in loaders.css. */
const CLOSE_MS = 400;

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/**
 * Pull down to refresh (REQ-HABITS-042), only in the app on an iPhone home
 * screen. A browser has its own. iOS moves the page: while the rubber band is
 * open, `scrollY` is less than 0. This code only reads it. iOS draws nothing
 * above the top edge of the page, so the boxes are fixed to the screen.
 *
 * `refresh` must not throw. False: it failed, so the ticks do not stay.
 */
export const Pull = ({
  refresh,
  children,
}: {
  refresh: () => Promise<boolean>;
  children: ReactNode;
}) => {
  const box = useRef<HTMLDivElement>(null);
  const latest = useRef(refresh);
  latest.current = refresh;

  useEffect(() => {
    const el = box.current;
    if (!el || !('standalone' in navigator && navigator.standalone)) return;
    let gone = false;
    let touching = false;
    // One refresh for each pull: the finger must go up before the next one.
    let ready = false;
    let upAt = 0;

    const show = (state: 'pull' | 'busy' | 'done' | null) => {
      if (state) el.dataset.pull = state;
      else delete el.dataset.pull;
    };
    // After the finger goes up, the page stays a little open.
    const hold = () => {
      if (el.dataset.pull === 'busy') el.dataset.held = '';
    };

    const start = async () => {
      ready = false;
      show('busy');
      const t = performance.now();
      const good = await latest.current();
      // A lap starts and ends with four ticks. Stop only there, and not
      // before the user saw one full lap with the finger up.
      do {
        const past = performance.now() - t;
        await sleep((Math.floor(past / LAP_MS) + 1) * LAP_MS - past);
        if (gone) return;
      } while (touching || performance.now() - upAt < LAP_MS);
      if (good) {
        show('done');
        await sleep(DONE_MS);
      }
      delete el.dataset.held;
      el.dataset.pull = 'close';
      await sleep(CLOSE_MS);
      if (!gone) show(null);
    };

    const onScroll = () => {
      const state = el.dataset.pull;
      // The boxes do not move with the page, so they must not cover it.
      el.toggleAttribute('data-away', window.scrollY > 8);
      if (state && state !== 'pull') return;
      const open = (-window.scrollY - CLEAR_PX) / (PULL_PX - CLEAR_PX);
      const part = Math.min(1, Math.max(0, open));
      el.style.setProperty('--pull', String(part));
      show(part > 0 ? 'pull' : null);
      if (part === 1 && touching && ready) start();
    };
    const onTouch = (e: TouchEvent) => {
      const was = touching;
      touching = e.touches.length > 0;
      if (touching && !was) ready = !el.dataset.pull;
      if (!touching) {
        upAt = performance.now();
        hold();
      }
    };

    const quiet = { passive: true };
    window.addEventListener('scroll', onScroll, quiet);
    window.addEventListener('touchstart', onTouch, quiet);
    window.addEventListener('touchend', onTouch, quiet);
    window.addEventListener('touchcancel', onTouch, quiet);
    return () => {
      gone = true;
      window.removeEventListener('scroll', onScroll);
      window.removeEventListener('touchstart', onTouch);
      window.removeEventListener('touchend', onTouch);
      window.removeEventListener('touchcancel', onTouch);
    };
  }, []);

  return (
    <div className="pull" ref={box}>
      <span className="pull-ticks" aria-hidden="true">
        <Boxes size={32} />
      </span>
      {children}
    </div>
  );
};
