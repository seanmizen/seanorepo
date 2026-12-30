import { describe, expect, test } from 'bun:test';
import { addDays, chosenStatus, dayStatus, emptyDay, todayKey } from './day';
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
    expect(at('/inbox')).toEqual({ view: 'inbox' });
    expect(at('/users')).toEqual({ view: 'people' });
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
    });
    expect(at('/users/Ann')).toMatchObject({ username: 'ann', add: false });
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
    expect(at('/calendar?habits=creatine,gym,nope')).toEqual({
      view: 'calendar',
      month: null,
      habits: ['gym', 'creatine'],
    });
    expect(calendarPath('2026-02', ['gym', 'creatine'])).toBe(
      '/calendar/2026-02?habits=gym,creatine',
    );
  });
});

describe('the colour for chosen habits (REQ-HABITS-015)', () => {
  const gym = { ...emptyDay(), gym: { minutes: 45, groups: [], rest: false } };
  const both = { ...gym, creatineScoops: 1 };

  test('one habit: green when done, else empty', () => {
    expect(chosenStatus(gym, ['gym'])).toBe('full');
    expect(chosenStatus({ ...emptyDay(), creatineScoops: 1 }, ['gym'])).toBe(
      'empty',
    );
    expect(chosenStatus(undefined, ['gym'])).toBe('empty');
  });

  test('two habits: green for both, yellow for one', () => {
    expect(chosenStatus(both, ['gym', 'creatine'])).toBe('full');
    expect(chosenStatus(gym, ['gym', 'creatine'])).toBe('partial');
  });

  test('one tick of two is partial, and a rest day is rest (REQ-HABITS-016)', () => {
    const tick = { ...emptyDay(), floss: { am: true, pm: false } };
    expect(chosenStatus(tick, ['floss'])).toBe('partial');
    const rest = { ...emptyDay(), gym: { minutes: 0, groups: [], rest: true } };
    expect(chosenStatus(rest, ['gym'])).toBe('rest');
    expect(chosenStatus(rest, ['creatine'])).toBe('empty');
    expect(
      chosenStatus({ ...rest, creatineScoops: 1 }, ['gym', 'creatine']),
    ).toBe('partial');
    expect(dayStatus(rest)).toBe('rest');
    expect(dayStatus(rest, true)).toBe('rest');
    expect(dayStatus(emptyDay())).toBe('empty');
    expect(chosenStatus(undefined, ['gym'], true)).toBe('paused');
  });

  test('no choice: the normal rule', () => {
    expect(chosenStatus(both, [])).toBe(dayStatus(both));
  });
});
