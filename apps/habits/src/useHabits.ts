import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useRef,
  useState,
} from 'react';
import { getHabits, type Habit } from './api';
import { readHabit, readOrder } from './sealed';
import type { VaultState } from './useVault';

type Loaded = {
  habits: Habit[];
  /** The slugs of all the habits, the locked and unreadable ones too. */
  order: string[];
  /** The private habits that wait for a key. */
  locked: number;
  /** The private habits that did not decrypt. */
  unreadable: number;
};

/**
 * The habits of the user, in order, the removed ones too (REQ-HABITS-017).
 * The private ones are decrypted here, when the vault is open.
 */
export const useLoadHabits = (vault: VaultState | null) => {
  const [loaded, setLoaded] = useState<Loaded | null>(null);
  const [failed, setFailed] = useState(false);
  const open = vault?.status === 'open' ? vault : null;
  const ready = vault !== null;
  // A step that opens the vault calls the `refresh` from before it. That one
  // must use the key too, and an old answer must not replace a newer one.
  const now = useRef(open);
  now.current = open;
  const turn = useRef(0);
  const refresh = useCallback(async () => {
    if (!ready) return;
    const mine = ++turn.current;
    const { current } = now;
    try {
      const out: Loaded = { habits: [], order: [], locked: 0, unreadable: 0 };
      const got = await getHabits();
      out.order = await readOrder(
        current,
        got.order,
        got.habits.map((h) => h.slug),
      );
      for (const h of got.habits) {
        if (h.sealed === null) out.habits.push(h);
        else if (!current) out.locked++;
        else
          await readHabit(current.key, h).then(
            (x) => out.habits.push(x),
            () => out.unreadable++,
          );
      }
      const place = (h: Habit) => out.order.indexOf(h.slug);
      out.habits.sort((a, b) => place(a) - place(b));
      if (turn.current !== mine) return;
      setLoaded(out);
      setFailed(false);
    } catch {
      if (turn.current === mine) setFailed(true);
    }
  }, [ready]);
  // biome-ignore lint/correctness/useExhaustiveDependencies: a new key reads more habits.
  useEffect(() => {
    refresh();
  }, [refresh, open]);
  return { loaded, refresh, failed };
};

export const HabitsContext = createContext<{
  habits: Habit[];
  order: string[];
  locked: number;
  refresh: () => Promise<void>;
  /** Sends each waiting save. False: one did not work. */
  flush: () => Promise<boolean>;
  /** `date/slug` of each private entry that did not decrypt. */
  damaged: ReadonlySet<string>;
}>({
  habits: [],
  order: [],
  locked: 0,
  refresh: async () => undefined,
  flush: async () => true,
  damaged: new Set(),
});

export const useHabits = () => useContext(HabitsContext);

/** The day has a private entry that did not decrypt. It is not empty. */
export const isDamaged = (damaged: ReadonlySet<string>, date: string) =>
  [...damaged].some((k) => k.startsWith(`${date}/`));
