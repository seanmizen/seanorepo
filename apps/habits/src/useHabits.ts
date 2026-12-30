import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useState,
} from 'react';
import { getHabits, type Habit } from './api';
import { readHabit } from './sealed';
import type { VaultState } from './useVault';

type Loaded = {
  habits: Habit[];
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
  const key = vault?.status === 'open' ? vault.key : null;
  const ready = vault !== null;
  const refresh = useCallback(async () => {
    if (!ready) return;
    try {
      const out: Loaded = { habits: [], locked: 0, unreadable: 0 };
      for (const h of await getHabits()) {
        if (h.sealed === null) out.habits.push(h);
        else if (!key) out.locked++;
        else
          await readHabit(key, h).then(
            (x) => out.habits.push(x),
            () => out.unreadable++,
          );
      }
      setLoaded(out);
      setFailed(false);
    } catch {
      setFailed(true);
    }
  }, [ready, key]);
  useEffect(() => {
    refresh();
  }, [refresh]);
  return { loaded, refresh, failed };
};

export const HabitsContext = createContext<{
  habits: Habit[];
  locked: number;
  refresh: () => Promise<void>;
  /** After a habit changes to or from private: its slug is new. */
  reload: () => Promise<void>;
  /** Sends each waiting save. False: one did not work. */
  flush: () => Promise<boolean>;
  /** `date/slug` of each private entry that did not decrypt. */
  damaged: ReadonlySet<string>;
}>({
  habits: [],
  locked: 0,
  refresh: async () => undefined,
  reload: async () => undefined,
  flush: async () => true,
  damaged: new Set(),
});

export const useHabits = () => useContext(HabitsContext);

/** The day has a private entry that did not decrypt. It is not empty. */
export const isDamaged = (damaged: ReadonlySet<string>, date: string) =>
  [...damaged].some((k) => k.startsWith(`${date}/`));
