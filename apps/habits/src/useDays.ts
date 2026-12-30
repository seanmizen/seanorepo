import { useCallback, useRef, useState } from 'react';
import { fetchRange, saveDay } from './api';
import { type Day, dayStatus, emptyDay } from './day';

export type SaveState = 'saved' | 'saving' | 'error';

/** How long to wait after the last tap before the save. */
const SAVE_DELAY_MS = 500;

/**
 * The days that the page has loaded, and the save of each change. A change
 * shows at once, and goes to the backend after SAVE_DELAY_MS (REQ-HABITS-003).
 */
export const useDays = () => {
  const [days, setDays] = useState<Record<string, Day>>({});
  const daysRef = useRef(days);
  const [saveState, setSaveState] = useState<SaveState>('saved');
  const [loadError, setLoadError] = useState(false);
  const timers = useRef<Record<string, ReturnType<typeof setTimeout>>>({});
  const asked = useRef<Set<string>>(new Set());

  const commit = (next: Record<string, Day>) => {
    daysRef.current = next;
    setDays(next);
  };

  const load = useCallback(async (from: string, to: string) => {
    const key = `${from}/${to}`;
    if (asked.current.has(key)) return;
    asked.current.add(key);
    try {
      const rows = await fetchRange(from, to);
      setLoadError(false);
      const next = { ...daysRef.current };
      // A day with a save on the way keeps the value on the screen.
      for (const r of rows) if (!timers.current[r.date]) next[r.date] = r.day;
      commit(next);
    } catch {
      asked.current.delete(key);
      setLoadError(true);
    }
  }, []);

  const update = useCallback((date: string, change: (d: Day) => Day) => {
    const changed = change(daysRef.current[date] ?? emptyDay());
    // An entry clears "not done" (REQ-HABITS-010).
    const day =
      changed.notDone && dayStatus({ ...changed, notDone: false }) !== 'empty'
        ? { ...changed, notDone: false }
        : changed;
    commit({ ...daysRef.current, [date]: day });
    clearTimeout(timers.current[date]);
    setSaveState('saving');
    timers.current[date] = setTimeout(async () => {
      try {
        await saveDay(date, day);
        delete timers.current[date];
        if (Object.keys(timers.current).length === 0) setSaveState('saved');
      } catch {
        delete timers.current[date];
        setSaveState('error');
      }
    }, SAVE_DELAY_MS);
  }, []);

  return { days, load, update, saveState, loadError };
};
