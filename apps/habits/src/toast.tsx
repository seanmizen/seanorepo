import { useSyncExternalStore } from 'react';

/** A short message above the tabs. It goes away on its own. */
let shown: { text: string; id: number } | null = null;
let timer = 0;
const listeners = new Set<() => void>();
const set = (next: typeof shown) => {
  shown = next;
  for (const f of listeners) f();
};

export const toast = (text: string) => {
  window.clearTimeout(timer);
  set({ text, id: (shown?.id ?? 0) + 1 });
  // A long message needs more time to read.
  timer = window.setTimeout(() => set(null), Math.max(2000, text.length * 70));
};

export const Toast = () => {
  const now = useSyncExternalStore(
    (f) => {
      listeners.add(f);
      return () => listeners.delete(f);
    },
    () => shown,
  );
  return (
    <div className="toast-place" role="status">
      {now && (
        <span className="toast" key={now.id}>
          {now.text}
        </span>
      )}
    </div>
  );
};

/** The word for this device in the text of the page. */
export const deviceName = () => {
  const ua = navigator.userAgent;
  if (/iPhone|Android.*Mobile/.test(ua)) return 'phone';
  // An iPad says that it is a Mac.
  if (
    /iPad|Android/.test(ua) ||
    (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)
  )
    return 'tablet';
  return 'computer';
};
