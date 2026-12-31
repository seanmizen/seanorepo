import type { DayStatus } from '../habits-be/src/habit';
import type { SharedWeekHabit } from './api';
import { addDays, dateKey, fromKey, inPause, type Pause } from './day';

/** The page of a user goes back this many weeks (REQ-HABITS-039). */
export const WEEKS_BACK = 52;

/** The Monday of the week of `date`. */
export const mondayOf = (date: string) =>
  addDays(date, -((fromKey(date).getDay() + 6) % 7));

/** The Monday of the week in the URL. A bad week, or one too far, is this week. */
export const weekFrom = (text: string | null, today: string) => {
  const now = mondayOf(today);
  if (!text || !/^\d{4}-\d{2}-\d{2}$/.test(text)) return now;
  if (dateKey(fromKey(text)) !== text) return now;
  const monday = mondayOf(text);
  return monday > now || monday < addDays(now, -WEEKS_BACK * 7) ? now : monday;
};

export const weekDays = (monday: string) =>
  Array.from({ length: 7 }, (_, i) => addDays(monday, i));

/** "21–27 Dec", or "28 Dec–3 Jan". */
export const weekName = (monday: string) => {
  const [a, b] = [monday, addDays(monday, 6)].map(fromKey);
  const month = (d: Date) => d.toLocaleDateString('en-GB', { month: 'short' });
  return a.getMonth() === b.getMonth()
    ? `${a.getDate()}–${b.getDate()} ${month(b)}`
    : `${a.getDate()} ${month(a)}–${b.getDate()} ${month(b)}`;
};

/** off: the user did not have the habit on this day. */
export type WeekDot = DayStatus | 'paused' | 'future' | 'off';

const DOT = { done: 'full', partial: 'partial', rest: 'rest' } as const;

const isOn = (h: SharedWeekHabit, d: string) =>
  (h.addedOn === null || h.addedOn <= d) &&
  (h.removedOn === null || d < h.removedOn);

export const habitDots = (
  h: SharedWeekHabit,
  days: string[],
  pauses: Pause[],
  today: string,
): WeekDot[] =>
  days.map((d) => {
    const state = h.states[d];
    if (state) return DOT[state];
    if (!isOn(h, d)) return 'off';
    if (d > today) return 'future';
    return inPause(pauses, d) ? 'paused' : 'empty';
  });

/** The habits with a row in this week: the user had them, or logged them. */
export const weekHabits = (
  habits: SharedWeekHabit[],
  days: string[],
  today: string,
) =>
  habits.filter((h) =>
    days.some((d) => h.states[d] || (d <= today && isOn(h, d))),
  );

/** The text on the log for a weekly goal. */
export const goalText = (done: number, goal: number, isNow: boolean) =>
  `${done} of ${goal} ${goal === 1 ? 'day' : 'days'} ${isNow ? 'this' : 'that'} week`;

const plural = (n: number) => `${n} ${n === 1 ? 'day' : 'days'}`;

/**
 * What the user did in the week. A weekly goal is the target. A needed habit has a target: each day, less
 * the rest days, the paused days and the days without the habit.
 */
export const weekCount = (
  h: SharedWeekHabit,
  days: string[],
  pauses: Pause[],
): { text: string; met: boolean } => {
  const done = days.filter((d) => h.states[d] === 'done').length;
  if (h.week) return { text: `${done} of ${h.week}`, met: done >= h.week };
  if (h.role !== 'needed') return { text: plural(done), met: false };
  const target = days.filter((d) => {
    const state = h.states[d];
    if (state) return state !== 'rest';
    return isOn(h, d) && !inPause(pauses, d);
  }).length;
  return target === 0
    ? { text: '–', met: false }
    : { text: `${done} of ${target}`, met: done === target };
};
