import { useCallback, useEffect, useReducer, useRef, useState } from 'react';
import { type Entry, emptyEntry, isSealedSlug } from '../habits-be/src/habit';
import { ApiError, fetchLog, saveEntry } from './api';
import type { Entries } from './day';
import { readEntry, sealEntry } from './sealed';
import type { OpenVault } from './useVault';

/** refused: the habit changed on another device, and the change is lost. */
export type SaveState = 'saved' | 'saving' | 'error' | 'refused';

/** How long to wait after the last tap before the save. */
const SAVE_DELAY_MS = 500;
/** How long to wait before a failed save goes again. */
const RETRY_MS = 5000;

type Waiting = { entry: Entry; timer: ReturnType<typeof setTimeout> };
type Loaded = {
  epoch: string;
  days: Record<string, Entries>;
  damaged: Set<string>;
  asked: Set<string>;
};

/**
 * The days that the page has loaded, and the save of each change. A change
 * shows at once, and goes to the backend after SAVE_DELAY_MS
 * (REQ-HABITS-003). Each save is for one habit on one day. A save that fails
 * goes again until it works. A day that is not in `days` has not loaded, and
 * the user cannot change it yet: a save would replace its entry.
 *
 * `open` has the key for the entries of private habits (REQ-HABITS-023).
 * `habits` changes when a habit comes, goes or gets a new slug. With a new
 * vault or new habits, each day loads again.
 */
export const useDays = (
  open: OpenVault | null,
  habits: string,
  onRefused: () => void,
) => {
  const key = open?.key ?? null;
  const [refused, refuse] = useReducer((n: number) => n + 1, 0);
  const epoch = `${refused}/${open?.vault.id ?? 'locked'}/${habits}`;
  const now = useRef<Loaded | null>(null);
  if (now.current?.epoch !== epoch)
    now.current = {
      epoch,
      days: {},
      damaged: new Set(),
      asked: new Set(),
    };
  const live = now.current;
  const openRef = useRef(open);
  openRef.current = open;
  const refusals = useRef(0);
  const saves = useRef(0);
  /** `date/slug` -> its last save, and the number of that save. */
  const done = useRef(new Map<string, { n: number; entry: Entry }>());
  const [, show] = useReducer((n: number) => n + 1, 0);
  const [saveState, setSaveState] = useState<SaveState>('saved');
  const [loadError, setLoadError] = useState(false);
  /** `date/slug` -> the entry to save, and its timer. */
  const waiting = useRef(new Map<string, Waiting>());

  const load = useCallback(
    async (from: string, to: string, dates: string[]) => {
      const range = `${from}/${to}`;
      if (live.asked.has(range)) return;
      live.asked.add(range);
      const before = saves.current;
      try {
        const rows = new Map(
          (await fetchLog(from, to)).map((r) => [r.date, r]),
        );
        const next: Record<string, Entries> = {};
        const damaged = new Set<string>();
        for (const date of dates) {
          const row = rows.get(date);
          const entries = { ...row?.entries };
          if (key)
            for (const [slug, text] of Object.entries(row?.sealed ?? {})) {
              try {
                entries[slug] = await readEntry(key, slug, date, text);
              } catch {
                damaged.add(`${date}/${slug}`);
              }
            }
          next[date] = entries;
        }
        // The key or the habits changed while this loaded.
        if (now.current !== live) return;
        // An entry with a save on the way, or with a save after the question,
        // keeps the value on the screen. The answer can be older.
        const newer = [
          ...[...done.current].filter(([, d]) => d.n > before),
          ...waiting.current,
        ];
        for (const [k, w] of newer) {
          const [date, slug] = k.split('/');
          if (next[date]) next[date][slug] = w.entry;
        }
        live.days = { ...live.days, ...next };
        for (const date of dates)
          for (const k of [...live.damaged])
            if (k.startsWith(`${date}/`)) live.damaged.delete(k);
        live.damaged = new Set([...live.damaged, ...damaged]);
        setLoadError(false);
        show();
      } catch {
        live.asked.delete(range);
        setLoadError(true);
      }
    },
    [live, key],
  );

  const save = useCallback(
    async (k: string) => {
      const w = waiting.current.get(k);
      if (!w) return;
      const [date, slug] = k.split('/');
      clearTimeout(w.timer);
      try {
        if (isSealedSlug(slug)) {
          // With no key, the save waits. It never goes out as plain text.
          const { current } = openRef;
          if (!current) throw new Error('The private habits are locked.');
          await saveEntry(date, slug, {
            vault: current.vault.id,
            sealed: await sealEntry(current.key, slug, date, w.entry),
          });
        } else await saveEntry(date, slug, w.entry);
      } catch (e) {
        // A newer change has its own timer.
        if (waiting.current.get(k) !== w) return;
        if (e instanceof ApiError && e.status < 500) {
          // It cannot work later, so show what the server has.
          waiting.current.delete(k);
          refusals.current++;
          setSaveState('refused');
          refuse();
          onRefused();
        } else {
          setSaveState('error');
          w.timer = setTimeout(() => save(k), RETRY_MS);
        }
        return;
      }
      done.current.set(k, { n: ++saves.current, entry: w.entry });
      if (waiting.current.get(k) === w) waiting.current.delete(k);
      if (waiting.current.size === 0) setSaveState('saved');
    },
    [onRefused],
  );

  const update = useCallback(
    (date: string, slug: string, change: (e: Entry) => Entry) => {
      const entries = live.days[date];
      const k = `${date}/${slug}`;
      // A save would replace an entry that did not decrypt.
      if (!entries || live.damaged.has(k)) return;
      const entry = change(entries[slug] ?? emptyEntry());
      live.days = { ...live.days, [date]: { ...entries, [slug]: entry } };
      show();
      setSaveState('saving');
      clearTimeout(waiting.current.get(k)?.timer);
      waiting.current.set(k, {
        entry,
        timer: setTimeout(() => save(k), SAVE_DELAY_MS),
      });
    },
    [live, save],
  );

  const flush = useCallback(async () => {
    const before = refusals.current;
    await Promise.all([...waiting.current.keys()].map(save));
    return waiting.current.size === 0 && refusals.current === before;
  }, [save]);

  // Another user signed in: a save would go to the wrong account.
  useEffect(
    () => () => {
      for (const w of waiting.current.values()) clearTimeout(w.timer);
    },
    [],
  );

  // The phone can stop the page when the user leaves it, so save now.
  useEffect(() => {
    const onHide = () => {
      if (document.visibilityState === 'hidden') flush();
    };
    document.addEventListener('visibilitychange', onHide);
    return () => document.removeEventListener('visibilitychange', onHide);
  }, [flush]);

  return {
    days: live.days,
    damaged: live.damaged as ReadonlySet<string>,
    load,
    update,
    flush,
    saveState,
    loadError,
  };
};
