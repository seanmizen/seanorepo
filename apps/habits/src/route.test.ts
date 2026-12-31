import { describe, expect, test } from 'bun:test';
import {
  type Entry,
  entryParts,
  habitState,
  type Role,
  type Rule,
  type Spec,
} from '../habits-be/src/habit';
import { addDays, type Entries, shownStatus, todayKey } from './day';
import { calendarPath, logPath, parseRoute } from './route';

const at = (url: string) => {
  const [path, search = ''] = url.split('?');
  return parseRoute(path, search);
};

describe('the URL of each view (REQ-HABITS-013)', () => {
  test('each tab has a URL', () => {
    expect(at('/')).toEqual({ view: 'log', date: null });
    expect(at('/log')).toEqual({ view: 'log', date: null });
    expect(at('/log/2026-02-28')).toEqual({ view: 'log', date: '2026-02-28' });
    expect(at('/calendar')).toEqual({
      view: 'calendar',
      month: null,
      habits: [],
    });
    expect(at('/calendar/2026-02/')).toEqual({
      view: 'calendar',
      month: '2026-02',
      habits: [],
    });
    expect(at('/feed')).toEqual({ view: 'feed' });
    expect(at('/notifs')).toEqual({ view: 'notifs' });
    expect(at('/inbox')).toEqual({ view: 'notifs' });
    expect(at('/inbox/1')).toEqual({ view: 'missing' });
    expect(at('/users')).toEqual({ view: 'people', q: null });
    expect(at('/users?q=sam')).toEqual({ view: 'people', q: 'sam' });
    expect(at('/private')).toEqual({ view: 'private' });
    expect(at('/private/code')).toEqual({ view: 'code' });
    expect(at('/private/x')).toEqual({ view: 'missing' });
  });

  test('old email links and shared links continue to work', () => {
    expect(at('/?date=2026-02-28')).toEqual({
      view: 'log',
      date: '2026-02-28',
    });
    expect(at('/users/ann?add')).toEqual({
      view: 'user',
      username: 'ann',
      add: true,
      week: null,
    });
    expect(at('/users/Ann')).toMatchObject({
      username: 'ann',
      add: false,
      week: null,
    });
  });

  test('the edit mode has a URL for each view (REQ-HABITS-018)', () => {
    expect(at('/log/edit')).toEqual({ view: 'edit' });
    expect(at('/log/edit/cold-shower')).toEqual({
      view: 'habit',
      slug: 'cold-shower',
    });
    expect(at('/log/add')).toEqual({ view: 'add' });
    expect(at('/log/new')).toEqual({ view: 'new' });
    expect(at('/private')).toEqual({ view: 'private' });
  });

  test('the privacy policy has a URL (REQ-HABITS-030)', () => {
    expect(parseRoute('/privacy', '')).toEqual({ view: 'privacy' });
    expect(parseRoute('/privacy/x', '')).toEqual({ view: 'missing' });
  });

  test('an unknown path, a bad date and a future date are missing', () => {
    for (const url of [
      '/nope',
      '/log/2026-02-31',
      '/log/x',
      `/log/${addDays(todayKey(), 1)}`,
      '/calendar/2026-13',
      '/calendar/9999-01',
      '/feed/x',
      '/log/edit/a/b',
      '/log/add/x',
      '/users/a',
      '/users/ann/x',
    ])
      expect(at(url)).toEqual({ view: 'missing' });
  });

  test('today and this month have the short URL', () => {
    expect(logPath(todayKey())).toBe('/log');
    expect(logPath('2026-02-28')).toBe('/log/2026-02-28');
    expect(calendarPath(todayKey().slice(0, 7))).toBe('/calendar');
    expect(calendarPath('2026-02')).toBe('/calendar/2026-02');
  });

  test('the calendar URL has the chosen habits (REQ-HABITS-015)', () => {
    expect(at('/calendar?habits=gym,creatine')).toEqual({
      view: 'calendar',
      month: null,
      habits: ['gym', 'creatine'],
    });
    expect(calendarPath('2026-02', ['gym', 'creatine'])).toBe(
      '/calendar/2026-02?habits=gym,creatine',
    );
  });
});

describe('the colour of a day', () => {
  const rule = (
    slug: string,
    role: Role,
    ticks = 1,
    more: Partial<Rule> = {},
  ): Rule => ({
    slug,
    role,
    addedOn: null,
    removedOn: null,
    spec: {
      fields: Array.from({ length: ticks }, (_, i) => ({
        id: `t${i}`,
        label: `T${i}`,
        kind: 'check' as const,
        extra: false,
      })),
      need: 'all',
      rest: true,
    },
    ...more,
  });
  const done = { rest: false, values: { t0: true } };
  const rest = { rest: true, values: {} };
  const D = '2026-12-10';
  const gym = rule('gym', 'either');
  const run = rule('run', 'either');
  const creatine = rule('creatine', 'needed');
  const guitar = rule('guitar', 'bonus');
  const all = [gym, run, creatine, guitar];
  const normal = (e: Entries, habits = all) => shownStatus(habits, e, D, false);
  const only = (e: Entries | undefined, ...chosen: Rule[]) =>
    shownStatus(all, e, D, false, chosen);

  test('needed, one of a set, and bonus (REQ-HABITS-004)', () => {
    expect(normal({ gym: done, creatine: done })).toBe('full');
    expect(normal({ gym: done, run: rest, creatine: done })).toBe('full');
    expect(normal({ gym: rest, run: rest, creatine: done })).toBe('partial');
    expect(normal({ gym: done, guitar: done })).toBe('partial');
    expect(normal({ gym: done, creatine: rest })).toBe('full');
    expect(normal({ guitar: done }, [guitar])).toBe('full');
    expect(normal({ gym: rest })).toBe('rest');
    expect(normal({})).toBe('empty');
  });

  test('a habit counts from the day it was added to the day it was removed', () => {
    const later = rule('late', 'needed', 1, { addedOn: '2026-12-11' });
    const gone = rule('gone', 'needed', 1, { removedOn: D });
    const e = { gym: done, creatine: done };
    expect(normal(e, [...all, later, gone])).toBe('full');
    expect(normal(e, [...all, rule('late', 'needed', 1, { addedOn: D })])).toBe(
      'partial',
    );
  });

  test('a goal is partly done below it, and an optional number is not done', () => {
    const number = (more: object) => ({
      id: 'n',
      label: 'N',
      kind: 'number' as const,
      unit: '',
      step: 1,
      goal: null,
      extra: false,
      ...more,
    });
    const spec = (...fields: ReturnType<typeof number>[]): Spec => ({
      fields,
      need: 'any',
      rest: true,
    });
    const n = (v: number) => ({ rest: false, values: { n: v } });
    expect(habitState(spec(number({ goal: 8 })), n(7))).toBe('partial');
    expect(habitState(spec(number({ goal: 8 })), n(8))).toBe('done');
    expect(habitState(spec(number({ extra: true })), n(8))).toBe('partial');
  });

  test('only the chosen habits (REQ-HABITS-015, REQ-HABITS-016)', () => {
    expect(only({ gym: done }, gym)).toBe('full');
    expect(only({ creatine: done }, gym)).toBe('empty');
    expect(only(undefined, gym)).toBe('empty');
    expect(only({ gym: done }, gym, creatine)).toBe('partial');
    expect(only({ gym: rest, creatine: done }, gym, creatine)).toBe('partial');
    expect(only({ gym: rest }, gym)).toBe('rest');
    expect(only({ x: done }, rule('x', 'needed', 2))).toBe('partial');
    expect(shownStatus(all, undefined, D, true, [gym])).toBe('paused');
    expect(shownStatus(all, { gym: rest }, D, true)).toBe('rest');
  });
});

test('the text of an entry', () => {
  const spec: Spec = {
    fields: [
      {
        id: 's',
        label: 'Scoops',
        kind: 'number',
        unit: 'scoops',
        step: 1,
        goal: null,
        extra: false,
      },
      { id: 'a', label: 'Morning', kind: 'check', extra: false },
      { id: 'b', label: 'Evening', kind: 'check', extra: false },
    ],
    need: 'any',
    rest: false,
  };
  const text = (values: Entry['values']) =>
    entryParts(spec, { rest: false, values });
  expect(text({ s: 1 })).toEqual(['1 scoop']);
  expect(text({ s: 2.5, a: true })).toEqual(['Morning', '2.5 scoops']);
  expect(text({ a: true, b: true })).toEqual(['Both']);
});
