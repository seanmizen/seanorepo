import { useSyncExternalStore } from 'react';

/**
 * The habits that the log page shows as "hidden habit", for a screenshot
 * (REQ-HABITS-043), as "username/slug". Only in memory: a new start of the
 * app shows all the habits, so no habit is forgotten.
 */
let hidden: ReadonlySet<string> = new Set();
const listeners = new Set<() => void>();
const set = (next: ReadonlySet<string>) => {
  hidden = next;
  for (const f of listeners) f();
};

export const toggleHidden = (key: string) => {
  const next = new Set(hidden);
  if (!next.delete(key)) next.add(key);
  set(next);
};

export const useHidden = () =>
  useSyncExternalStore(
    (f) => {
      listeners.add(f);
      return () => listeners.delete(f);
    },
    () => hidden,
  );
