import { useCallback, useEffect, useRef, useState } from 'react';
import { type Entry, emptyEntry } from '../habits-be/src/habit';
import { ApiError, fetchLog, saveEntry } from './api';
import type { Entries } from './day';

export type SaveState = 'saved' | 'saving' | 'error';

/** How long to wait after the last tap before the save. */
const SAVE_DELAY_MS = 500;
/** How long to wait before a failed save goes again. */
const RETRY_MS = 5000;

/**
 * The days that the page has loaded, and the save of each change. A change
 * shows at once, and goes to the backend after SAVE_DELAY_MS
 * (REQ-HABITS-003). Each save is for one habit on one day. A save that fails
 * goes again until it works. A day that is not in `days` has not loaded, and
 * the user cannot change it yet: a save would replace its entry.
 */
export const useDays = () => {
  const [days, setDays] = useState<Record<string, Entries>>({});
  const daysRef = useRef(days);
  const [saveState, setSaveState] = useState<SaveState>('saved');
  const [loadError, setLoadError] = useState(false);
  /** `date/slug` -> its timer. */
  const waiting = useRef(new Map<string, ReturnType<typeof setTimeout>>());
  const asked = useRef<Set<string>>(new Set());

  const commit = useCallback((next: Record<string, Entries>) => {
    daysRef.current = next;
    setDays(next);
  }, []);

  const load = useCallback(
    async (from: string, to: string, dates: string[]) => {
      const key = `${from}/${to}`;
      if (asked.current.has(key)) return;
      asked.current.add(key);
      try {
        const rows = new Map(
          (await fetchLog(from, to)).map((r) => [r.date, r.entries]),
        );
        setLoadError(false);
        const next = { ...daysRef.current };
        for (const date of dates) {
          const entries = { ...rows.get(date) };
          // An entry with a save on the way keeps the value on the screen.
          for (const [slug, e] of Object.entries(next[date] ?? {}))
            if (waiting.current.has(`${date}/${slug}`)) entries[slug] = e;
          next[date] = entries;
        }
        commit(next);
      } catch {
        asked.current.delete(key);
        setLoadError(true);
      }
    },
    [commit],
  );

  const save = useCallback(async (key: string) => {
    const [date, slug] = key.split('/');
    const entry = daysRef.current[date]?.[slug] ?? emptyEntry();
    const timer = waiting.current.get(key);
    clearTimeout(timer);
    try {
      await saveEntry(date, slug, entry);
    } catch (e) {
      // A newer change has its own timer.
      if (waiting.current.get(key) !== timer) return;
      setSaveState('error');
      const refused = e instanceof ApiError && e.status < 500;
      if (refused) waiting.current.delete(key);
      else
        waiting.current.set(
          key,
          setTimeout(() => save(key), RETRY_MS),
        );
      return;
    }
    if (waiting.current.get(key) === timer) waiting.current.delete(key);
    if (waiting.current.size === 0) setSaveState('saved');
  }, []);

  const update = useCallback(
    (date: string, slug: string, change: (e: Entry) => Entry) => {
      const entries = daysRef.current[date];
      if (!entries) return;
      const entry = change(entries[slug] ?? emptyEntry());
      commit({ ...daysRef.current, [date]: { ...entries, [slug]: entry } });
      setSaveState('saving');
      const key = `${date}/${slug}`;
      clearTimeout(waiting.current.get(key));
      waiting.current.set(
        key,
        setTimeout(() => save(key), SAVE_DELAY_MS),
      );
    },
    [commit, save],
  );

  // The phone can stop the page when the user leaves it, so save now.
  useEffect(() => {
    const onHide = () => {
      if (document.visibilityState !== 'hidden') return;
      for (const key of [...waiting.current.keys()]) save(key);
    };
    document.addEventListener('visibilitychange', onHide);
    return () => document.removeEventListener('visibilitychange', onHide);
  }, [save]);

  return { days, load, update, saveState, loadError };
};
