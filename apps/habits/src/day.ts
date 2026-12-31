import {
  type DayStatus,
  dayStatus,
  type Entry,
  habitState,
  type Rule,
} from '../habits-be/src/habit';

/** The entries of one day, by the slug of the habit. */
export type Entries = Record<string, Entry>;

/** unreadable: a private entry did not decrypt (REQ-HABITS-023). paused: no entry, on a day with tracking off (REQ-HABITS-011). */
export type ShownStatus = DayStatus | 'paused' | 'unreadable';

/**
 * The colour of a day on the calendar. `chosen`: only these habits count
 * (REQ-HABITS-015). Full: each one is done. Partial: some of them. Rest: a
 * rest day, and none done. With no habit chosen, the normal rule applies.
 */
export const shownStatus = (
  habits: Rule[],
  entries: Entries | undefined,
  date: string,
  paused: boolean,
  chosen: Rule[] = [],
): ShownStatus => {
  let status: DayStatus = 'empty';
  if (chosen.length === 0) status = dayStatus(habits, entries, date);
  else {
    const states = chosen.map((h) => habitState(h.spec, entries?.[h.slug]));
    if (states.every((s) => s === 'done')) status = 'full';
    else if (states.some((s) => s === 'done' || s === 'partial'))
      status = 'partial';
    else if (states.includes('rest')) status = 'rest';
  }
  return status === 'empty' && paused ? 'paused' : status;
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
export const STATUS_WORDS: Record<ShownStatus | 'future', string> = {
  full: 'all done',
  partial: 'partly done',
  rest: 'rest day',
  paused: 'not tracked',
  empty: 'nothing logged',
  unreadable: 'could not be read',
  future: 'later',
};

/** A pause of tracking: from `start` to the day before `end`. */
export type Pause = { start: string; end: string | null };

export const inPause = (pauses: Pause[], date: string) =>
  pauses.some((p) => p.start <= date && (p.end === null || p.end > date));
