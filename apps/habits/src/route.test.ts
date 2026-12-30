import { describe, expect, test } from 'bun:test';
import { addDays, todayKey } from './day';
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
    expect(at('/calendar')).toEqual({ view: 'calendar', month: null });
    expect(at('/calendar/2026-02/')).toEqual({
      view: 'calendar',
      month: '2026-02',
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
});
