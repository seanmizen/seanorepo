import { useSyncExternalStore } from 'react';

/**
 * The habits that the user took off the log page for a screenshot
 * (REQ-HABITS-043), as "username/slug". Only in memory: a new start of the
 * app shows all the habits, so no habit is forgotten.
 */
let hidden: ReadonlySet<string> = new Set();
const listeners = new Set<() => void>();
const set = (next: ReadonlySet<string>) => {
  hidden = next;
  for (const f of listeners) f();
};

export const hideHabit = (key: string) => set(new Set(hidden).add(key));
export const showHabits = () => set(new Set());

export const useHidden = () =>
  useSyncExternalStore(
    (f) => {
      listeners.add(f);
      return () => listeners.delete(f);
    },
    () => hidden,
  );
