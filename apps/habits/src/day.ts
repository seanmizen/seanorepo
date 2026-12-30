/**
 * One day of the log. The backend checks the same shape
 * (habits-be/src/day.ts).
 */

export const GROUPS = [
  'Chest',
  'Core',
  'Push',
  'Pull',
  'Legs',
  'CrossFit',
] as const;
export const LIFTS = ['bench', 'squat', 'deadlift'] as const;

export type Group = (typeof GROUPS)[number];
export type Lift = (typeof LIFTS)[number];
export type Ticks = { am: boolean; pm: boolean };

export type Day = {
  gym: { minutes: number; groups: Group[]; rest: boolean };
  oneRepMax: Record<Lift, number | null>;
  runKm: number;
  runRest: boolean;
  minoxidil: Ticks;
  floss: Ticks;
  creatineScoops: number;
  guitarMinutes: number;
  singingMinutes: number;
  /** The user touched the day (REQ-HABITS-010). No reminder for it. */
  acknowledged: boolean;
};

export const emptyDay = (): Day => ({
  gym: { minutes: 0, groups: [], rest: false },
  oneRepMax: { bench: null, squat: null, deadlift: null },
  runKm: 0,
  runRest: false,
  minoxidil: { am: false, pm: false },
  floss: { am: false, pm: false },
  creatineScoops: 0,
  guitarMinutes: 0,
  singingMinutes: 0,
  acknowledged: false,
});

/** The habits. A habit is done when it has an entry that is not a rest. */
export const HABITS = [
  'gym',
  'run',
  'minoxidil',
  'floss',
  'creatine',
  'guitar',
  'singing',
] as const;
export type Habit = (typeof HABITS)[number];

export const habitDone = (d: Day, h: Habit): boolean => {
  switch (h) {
    case 'gym':
      return d.gym.minutes > 0 || d.gym.groups.length > 0;
    case 'run':
      return d.runKm > 0;
    case 'minoxidil':
      return d.minoxidil.am || d.minoxidil.pm;
    case 'floss':
      return d.floss.am || d.floss.pm;
    case 'creatine':
      return d.creatineScoops > 0;
    case 'guitar':
      return d.guitarMinutes > 0;
    case 'singing':
      return d.singingMinutes > 0;
  }
};

/** A rest day for gym or run. */
export const habitRest = (d: Day, h: Habit): boolean =>
  (h === 'gym' && d.gym.rest) || (h === 'run' && d.runRest);

/** The habit has an entry for the day: done, or a rest day. */
export const habitLogged = (d: Day, h: Habit): boolean =>
  habitDone(d, h) || habitRest(d, h);

export type HabitState = 'done' | 'partial' | 'rest' | 'none';

/** The state of one habit on a day. Partial: one of the two ticks of minoxidil or flossing. */
export const habitState = (d: Day, h: Habit): HabitState => {
  if (h === 'minoxidil' || h === 'floss') {
    const t = d[h];
    return t.am && t.pm ? 'done' : t.am || t.pm ? 'partial' : 'none';
  }
  if (habitDone(d, h)) return 'done';
  return habitRest(d, h) ? 'rest' : 'none';
};

/**
 * rest: the user chose not to train, and logged nothing else. empty: no
 * entry. The two are different (REQ-HABITS-016).
 * paused: no entry, on a day with tracking off (REQ-HABITS-011). An
 * unset day and a day with nothing done are the same: empty.
 */
export type DayStatus = 'full' | 'partial' | 'rest' | 'paused' | 'empty';

/**
 * The colour of a day in the calendar (REQ-HABITS-004). Full: a gym session
 * or a run (one rest day is fine, two are not), creatine, and both ticks of
 * minoxidil and flossing. Guitar and singing do not change green. Partial:
 * some other entry. Rest: only a rest day. Empty: no entry.
 */
export const dayStatus = (d: Day | undefined, paused = false): DayStatus => {
  if (!d) return paused ? 'paused' : 'empty';
  const any =
    HABITS.some((h) => habitDone(d, h)) ||
    LIFTS.some((l) => d.oneRepMax[l] !== null);
  if (!any) {
    if (HABITS.some((h) => habitRest(d, h))) return 'rest';
    return paused ? 'paused' : 'empty';
  }
  const all =
    (habitDone(d, 'gym') || habitDone(d, 'run')) &&
    d.minoxidil.am &&
    d.minoxidil.pm &&
    d.floss.am &&
    d.floss.pm &&
    habitDone(d, 'creatine');
  return all ? 'full' : 'partial';
};

/**
 * The colour of a day for only the habits in `chosen` (REQ-HABITS-015).
 * Full: each one is done. Partial: some of them, or one of two ticks. Rest: a
 * rest day, and none done. With no habit chosen, the normal rule applies.
 */
export const chosenStatus = (
  d: Day | undefined,
  chosen: readonly Habit[],
  paused = false,
): DayStatus => {
  if (chosen.length === 0) return dayStatus(d, paused);
  const states = d ? chosen.map((h) => habitState(d, h)) : [];
  if (states.length > 0 && states.every((s) => s === 'done')) return 'full';
  if (states.some((s) => s === 'done' || s === 'partial')) return 'partial';
  if (states.includes('rest')) return 'rest';
  return paused ? 'paused' : 'empty';
};

/** The local date as YYYY-MM-DD. */
export const dateKey = (d: Date): string =>
  `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

export const fromKey = (key: string): Date => {
  const [y, m, d] = key.split('-').map(Number);
  return new Date(y, m - 1, d);
};

export const addDays = (key: string, n: number): string => {
  const d = fromKey(key);
  d.setDate(d.getDate() + n);
  return dateKey(d);
};

export const todayKey = () => dateKey(new Date());

/** The words for a day colour, for a screen reader. */
export const STATUS_WORDS: Record<DayStatus | 'future', string> = {
  full: 'all done',
  partial: 'partly done',
  rest: 'rest day',
  paused: 'not tracked',
  empty: 'nothing logged',
  future: 'later',
};

/** A pause of tracking: from `start` to the day before `end`. */
export type Pause = { start: string; end: string | null };

export const inPause = (pauses: Pause[], date: string) =>
  pauses.some((p) => p.start <= date && (p.end === null || p.end > date));
