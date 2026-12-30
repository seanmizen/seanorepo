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
  gym: { minutes: number; groups: Group[] };
  oneRepMax: Record<Lift, number | null>;
  runKm: number;
  minoxidil: Ticks;
  floss: Ticks;
  creatineScoops: number;
};

export const emptyDay = (): Day => ({
  gym: { minutes: 0, groups: [] },
  oneRepMax: { bench: null, squat: null, deadlift: null },
  runKm: 0,
  minoxidil: { am: false, pm: false },
  floss: { am: false, pm: false },
  creatineScoops: 0,
});

/** The five habits. A habit is done when it has any entry. */
export const HABITS = ['gym', 'run', 'minoxidil', 'floss', 'creatine'] as const;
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
  }
};

export type DayStatus = 'full' | 'partial' | 'empty';

/**
 * The colour of a day in the calendar (REQ-HABITS-004). Full: each habit has
 * an entry, and both ticks of minoxidil and flossing are on. Partial: some
 * entry. Empty: no entry.
 */
export const dayStatus = (d: Day | undefined): DayStatus => {
  if (!d) return 'empty';
  const any =
    HABITS.some((h) => habitDone(d, h)) ||
    LIFTS.some((l) => d.oneRepMax[l] !== null);
  if (!any) return 'empty';
  const all =
    habitDone(d, 'gym') &&
    habitDone(d, 'run') &&
    d.minoxidil.am &&
    d.minoxidil.pm &&
    d.floss.am &&
    d.floss.pm &&
    habitDone(d, 'creatine');
  return all ? 'full' : 'partial';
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
