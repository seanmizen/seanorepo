import { describe, expect, test } from 'bun:test';
import type { SharedWeekHabit } from './api';
import {
  habitDots,
  mondayOf,
  weekCount,
  weekDays,
  weekFrom,
  weekHabits,
  weekName,
} from './week';

const TODAY = '2026-12-31'; // A Thursday.
const days = weekDays('2026-12-28');
const habit = (change: Partial<SharedWeekHabit> = {}): SharedWeekHabit => ({
  name: 'Gym',
  role: 'needed',
  week: null,
  addedOn: null,
  removedOn: null,
  states: {},
  ...change,
});

describe('a week on the page of a user (REQ-HABITS-039)', () => {
  test('the week of the URL', () => {
    expect(mondayOf('2027-01-03')).toBe('2026-12-28');
    expect(weekFrom('2026-12-16', TODAY)).toBe('2026-12-14');
    expect(weekFrom('2026-01-05', TODAY)).toBe('2026-01-05');
    for (const bad of [null, '', 'x', '2026-13-40', '2027-01-04', '2024-01-01'])
      expect(weekFrom(bad, TODAY)).toBe('2026-12-28');
  });

  test('the name of a week', () => {
    expect(weekName('2026-12-21')).toBe('21–27 Dec');
    expect(weekName('2026-12-28')).toBe('28 Dec–3 Jan');
  });

  test('a day before the habit, a pause and the future are not misses', () => {
    const h = habit({
      addedOn: '2026-12-29',
      states: { '2026-12-29': 'done', '2026-12-30': 'rest' },
    });
    const pauses = [{ start: '2026-12-31', end: '2027-01-02' }];
    expect(habitDots(h, days, pauses, TODAY)).toEqual([
      'off',
      'full',
      'rest',
      'paused',
      'future',
      'future',
      'future',
    ]);
    // The 29th, the 2nd and the 3rd.
    expect(weekCount(h, days, pauses)).toEqual({ text: '1 of 3', met: false });
  });

  test('a habit that is not needed has no target', () => {
    const states = { '2026-12-28': 'done', '2026-12-29': 'partial' } as const;
    expect(weekCount(habit({ role: 'bonus', states }), days, []).text).toBe(
      '1 day',
    );
    expect(weekCount(habit({ states }), days, []).text).toBe('1 of 7');
    const all = Object.fromEntries(days.map((d) => [d, 'done' as const]));
    expect(weekCount(habit({ states: all }), days, []).met).toBe(true);
  });

  test('a weekly goal is the target (REQ-HABITS-040)', () => {
    const states = {
      '2026-12-28': 'done',
      '2026-12-29': 'partial',
      '2026-12-30': 'done',
    } as const;
    const count = (week: number) =>
      weekCount(habit({ week, states }), days, []);
    expect(count(3)).toEqual({ text: '2 of 3', met: false });
    expect(count(2)).toEqual({ text: '2 of 2', met: true });
    expect(count(1)).toEqual({ text: '2 of 1', met: true });
  });

  test('a habit from another time has no row', () => {
    const old = habit({ name: 'Old', removedOn: '2026-12-28' });
    const next = habit({ name: 'Next', addedOn: '2027-01-01' });
    expect(weekHabits([old, next, habit()], days, TODAY)).toEqual([habit()]);
  });
});
