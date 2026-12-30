import { describe, expect, test } from 'bun:test';
import type { AccessVerifier } from './access';
import { buildApp } from './app';
import { emptyDay, isDate, parseDay } from './day';
import { createDayStore, openDatabase } from './db';

const setup = (
  opts: { access?: AccessVerifier | null; devAuth?: boolean } = {
    devAuth: true,
  },
) => {
  const days = createDayStore(openDatabase(':memory:'));
  return { days, app: buildApp({ days, logLevel: false, ...opts }) };
};

const sample = () => ({
  ...emptyDay(),
  gym: { minutes: 45, groups: ['Push', 'Chest'] },
  oneRepMax: { bench: 100, squat: null, deadlift: null },
  minoxidil: { am: true, pm: false },
});

describe('day', () => {
  test('isDate takes only real dates', () => {
    expect(isDate('2026-12-30')).toBe(true);
    expect(isDate('2026-02-30')).toBe(false);
    expect(isDate('2026-1-3')).toBe(false);
  });

  test('parseDay sorts the groups and refuses bad values', () => {
    expect(parseDay(sample())?.gym.groups).toEqual(['Chest', 'Push']);
    expect(parseDay({ ...sample(), runKm: -1 })).toBeNull();
    expect(parseDay({ ...sample(), creatineScoops: 1.5 })).toBeNull();
    expect(
      parseDay({ ...sample(), gym: { minutes: 10, groups: ['Arms'] } }),
    ).toBeNull();
  });
});

describe('guitar and singing', () => {
  test('a day saved before them reads as 0 minutes', () => {
    const old = { ...sample() } as Record<string, unknown>;
    delete old.guitarMinutes;
    delete old.singingMinutes;
    const d = parseDay(old);
    expect(d?.guitarMinutes).toBe(0);
    expect(d?.singingMinutes).toBe(0);
  });

  test('practice alone counts as an entry for the cron job', async () => {
    const { app } = setup();
    await app.inject({
      method: 'PUT',
      url: '/api/habits/days/2026-12-29',
      payload: { ...emptyDay(), singingMinutes: 20 },
    });
    const res = await app.inject({
      url: '/api/habits/internal/logged?date=2026-12-29',
    });
    expect(res.json().logged).toBe(true);
  });

  test('refuses negative minutes', () => {
    expect(parseDay({ ...sample(), guitarMinutes: -10 })).toBeNull();
  });
});

describe('rest days', () => {
  test('a day saved before the rest flags reads as no rest', () => {
    const old = {
      ...sample(),
      gym: { minutes: 45, groups: ['Push'] },
    } as Record<string, unknown>;
    delete old.runRest;
    const d = parseDay(old);
    expect(d?.gym.rest).toBe(false);
    expect(d?.runRest).toBe(false);
  });

  test('a rest day alone counts as an entry for the cron job', async () => {
    const { app } = setup();
    const rest = {
      ...emptyDay(),
      gym: { minutes: 0, groups: [], rest: true },
      runRest: true,
    };
    await app.inject({
      method: 'PUT',
      url: '/api/habits/days/2026-12-29',
      payload: rest,
    });
    const res = await app.inject({
      url: '/api/habits/internal/logged?date=2026-12-29',
    });
    expect(res.json().logged).toBe(true);
  });

  test('refuses a rest flag that is not a boolean', () => {
    expect(parseDay({ ...sample(), runRest: 'yes' })).toBeNull();
  });
});

describe('api', () => {
  test('saves a day and reads it back in a range', async () => {
    const { app } = setup();
    const put = await app.inject({
      method: 'PUT',
      url: '/api/habits/days/2026-12-30',
      payload: sample(),
    });
    expect(put.statusCode).toBe(200);
    const res = await app.inject({
      url: '/api/habits/days?from=2026-12-01&to=2026-12-31',
    });
    expect(res.json().days).toHaveLength(1);
    expect(res.json().days[0].day.oneRepMax.bench).toBe(100);
  });

  test('an empty day deletes the row', async () => {
    const { app, days } = setup();
    days.put('2026-12-29', parseDay(sample()) ?? emptyDay());
    await app.inject({
      method: 'PUT',
      url: '/api/habits/days/2026-12-29',
      payload: emptyDay(),
    });
    expect(days.range('2026-12-01', '2026-12-31')).toHaveLength(0);
  });

  test('refuses a bad body and a long range', async () => {
    const { app } = setup();
    const bad = await app.inject({
      method: 'PUT',
      url: '/api/habits/days/2026-12-30',
      payload: { gym: 1 },
    });
    expect(bad.statusCode).toBe(400);
    const long = await app.inject({
      url: '/api/habits/days?from=2024-01-01&to=2026-12-31',
    });
    expect(long.statusCode).toBe(400);
  });

  test('the data routes need Access (REQ-HABITS-002)', async () => {
    const off = setup({ access: null, devAuth: false });
    expect(
      (await off.app.inject({ url: '/api/habits/days/2026-12-30' })).statusCode,
    ).toBe(503);
    const access: AccessVerifier = {
      verify: async (jwt) => (jwt === 'good' ? { email: 'x' } : null),
    };
    const on = setup({ access, devAuth: false });
    expect(
      (await on.app.inject({ url: '/api/habits/days/2026-12-30' })).statusCode,
    ).toBe(401);
    const ok = await on.app.inject({
      url: '/api/habits/days/2026-12-30',
      headers: { 'cf-access-jwt-assertion': 'good' },
    });
    expect(ok.statusCode).toBe(200);
  });

  test('internal/logged answers on the Docker network only (REQ-HABITS-005)', async () => {
    const { app, days } = setup({ access: null, devAuth: false });
    days.put('2026-12-29', parseDay(sample()) ?? emptyDay());
    const yes = await app.inject({
      url: '/api/habits/internal/logged?date=2026-12-29',
    });
    expect(yes.json() as unknown).toEqual({ date: '2026-12-29', logged: true });
    const no = await app.inject({
      url: '/api/habits/internal/logged?date=2026-12-28',
    });
    expect(no.json().logged).toBe(false);
    const tunnel = await app.inject({
      url: '/api/habits/internal/logged?date=2026-12-29',
      headers: { 'cf-connecting-ip': '203.0.113.1' },
    });
    expect(tunnel.statusCode).toBe(404);
  });
});
