import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useState,
} from 'react';
import { getHabits, type Habit } from './api';

/** The habits of the user, in order, the removed ones too (REQ-HABITS-017). */
export const useLoadHabits = () => {
  const [habits, setHabits] = useState<Habit[] | null>(null);
  const [failed, setFailed] = useState(false);
  const refresh = useCallback(
    () =>
      getHabits().then(
        (h) => {
          setHabits(h);
          setFailed(false);
        },
        () => setFailed(true),
      ),
    [],
  );
  useEffect(() => {
    refresh();
  }, [refresh]);
  return { habits, refresh, failed };
};

export const HabitsContext = createContext<{
  habits: Habit[];
  refresh: () => Promise<void>;
}>({ habits: [], refresh: async () => undefined });

export const useHabits = () => useContext(HabitsContext);
