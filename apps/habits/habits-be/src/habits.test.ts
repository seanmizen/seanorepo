import { describe, expect, test } from 'bun:test';
import { createAccounts } from './accounts';
import { buildApp } from './app';
import { dayStatus, emptyDay, isDate, parseDay, sharedDay } from './day';
import { createDayStore, openDatabase } from './db';
import { offMailer } from './mail';

const setup = (opts: { ownerEmail?: string } = {}) => {
  const db = openDatabase(':memory:');
  const days = createDayStore(db);
  const accounts = createAccounts(db);
  const mailer = offMailer();
  const app = buildApp({
    days,
    accounts,
    mailer,
    siteUrl: 'https://habits.test',
    logLevel: false,
    ...opts,
  });

  /** Sign in by email code. Gives the Cookie header of the session. */
  const signIn = async (email: string, username?: string) => {
    await app.inject({
      method: 'POST',
      url: '/api/habits/auth/code',
      payload: { email },
    });
    const sent = mailer.outbox.at(-1);
    const code = sent?.subject.match(/(\d{6})$/)?.[1] ?? '';
    const res = await app.inject({
      method: 'POST',
      url: '/api/habits/auth/verify',
      payload: { email, code },
    });
    const cookie = String(res.headers['set-cookie']).split(';')[0];
    if (username) {
      await app.inject({
        method: 'PUT',
        url: '/api/habits/me',
        headers: { cookie },
        payload: { username, name: username.toUpperCase() },
      });
    }
    return cookie;
  };

  return { db, days, accounts, mailer, app, signIn };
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
    expect(parseDay({ ...sample(), runRest: 'yes' })).toBeNull();
    expect(parseDay({ ...sample(), guitarMinutes: -10 })).toBeNull();
  });

  test('a day saved before rest flags and practice reads as none', () => {
    const old = {
      ...sample(),
      gym: { minutes: 45, groups: ['Push'] },
    } as Record<string, unknown>;
    delete old.runRest;
    delete old.guitarMinutes;
    delete old.singingMinutes;
    const d = parseDay(old);
    expect(d?.gym.rest).toBe(false);
    expect(d?.runRest).toBe(false);
    expect(d?.guitarMinutes).toBe(0);
  });

  test('dayStatus: green, orange, empty (REQ-HABITS-004)', () => {
    const full = {
      ...emptyDay(),
      runKm: 5,
      gym: { minutes: 0, groups: [], rest: true },
      minoxidil: { am: true, pm: true },
      floss: { am: true, pm: true },
      creatineScoops: 1,
    };
    expect(dayStatus(full)).toBe('full');
    expect(dayStatus({ ...full, runKm: 0, runRest: true })).toBe('partial');
    expect(dayStatus({ ...emptyDay(), guitarMinutes: 10 })).toBe('partial');
    expect(dayStatus(emptyDay())).toBe('empty');
  });

  test('the shared day has no private habits (REQ-HABITS-008)', () => {
    const s = sharedDay(parseDay(sample()) ?? emptyDay()) as Record<
      string,
      unknown
    >;
    expect(s.minoxidil).toBeUndefined();
    expect(s.floss).toBeUndefined();
    expect(s.creatineScoops).toBeUndefined();
    expect(s.status).toBe('partial');
  });
});

describe('sign-in (REQ-HABITS-006)', () => {
  test('the data routes need a session', async () => {
    const { app } = setup();
    const res = await app.inject({ url: '/api/habits/days/2026-12-30' });
    expect(res.statusCode).toBe(401);
    const me = await app.inject({ url: '/api/habits/me' });
    expect(me.json().user).toBeNull();
  });

  test('an emailed code signs in, works once, and lasts a year', async () => {
    const { app, mailer } = setup();
    await app.inject({
      method: 'POST',
      url: '/api/habits/auth/code',
      payload: { email: 'Ann@Example.com' },
    });
    const mail = mailer.outbox[0];
    expect(mail.to).toBe('ann@example.com');
    const code = mail.subject.slice(-6);
    expect(mail.text).toContain(
      `https://habits.test/verify?email=ann%40example.com&code=${code}`,
    );
    const ok = await app.inject({
      method: 'POST',
      url: '/api/habits/auth/verify',
      payload: { email: 'ann@example.com', code },
    });
    expect(ok.statusCode).toBe(200);
    const cookie = String(ok.headers['set-cookie']);
    expect(cookie).toContain('Max-Age=31536000');
    expect(cookie).toContain('HttpOnly');
    const again = await app.inject({
      method: 'POST',
      url: '/api/habits/auth/verify',
      payload: { email: 'ann@example.com', code },
    });
    expect(again.statusCode).toBe(401);
    const me = await app.inject({
      url: '/api/habits/me',
      headers: { cookie: cookie.split(';')[0] },
    });
    expect(me.json().user.email).toBe('ann@example.com');
  });

  test('5 wrong codes stop the code, and a second code waits a minute', async () => {
    const { app, mailer } = setup();
    const ask = () =>
      app.inject({
        method: 'POST',
        url: '/api/habits/auth/code',
        payload: { email: 'b@example.com' },
      });
    await ask();
    expect((await ask()).statusCode).toBe(429);
    const code = mailer.outbox[0].subject.slice(-6);
    const wrong = code === '000000' ? '000001' : '000000';
    for (let i = 0; i < 5; i++) {
      await app.inject({
        method: 'POST',
        url: '/api/habits/auth/verify',
        payload: { email: 'b@example.com', code: wrong },
      });
    }
    const late = await app.inject({
      method: 'POST',
      url: '/api/habits/auth/verify',
      payload: { email: 'b@example.com', code },
    });
    expect(late.statusCode).toBe(401);
  });

  test('sign-out ends the session', async () => {
    const { app, signIn } = setup();
    const cookie = await signIn('c@example.com');
    await app.inject({
      method: 'POST',
      url: '/api/habits/auth/sign-out',
      headers: { cookie },
    });
    const res = await app.inject({
      url: '/api/habits/days/2026-12-30',
      headers: { cookie },
    });
    expect(res.statusCode).toBe(401);
  });

  test('the owner gets the days from before the accounts', async () => {
    const { db, app, signIn } = setup({ ownerEmail: 'Sean@example.com' });
    db.query('INSERT INTO days (date, data, updated_at) VALUES (?, ?, 1)').run(
      '2026-12-01',
      JSON.stringify(sample()),
    );
    const other = await signIn('x@example.com');
    const none = await app.inject({
      url: '/api/habits/days?from=2026-12-01&to=2026-12-31',
      headers: { cookie: other },
    });
    expect(none.json().days).toHaveLength(0);
    const cookie = await signIn('sean@example.com');
    const res = await app.inject({
      url: '/api/habits/days?from=2026-12-01&to=2026-12-31',
      headers: { cookie },
    });
    expect(res.json().days).toHaveLength(1);
  });

  test('a username is unique and has a fixed form', async () => {
    const { app, signIn } = setup();
    await signIn('a@example.com', 'ann');
    const cookie = await signIn('b@example.com');
    const put = (username: string) =>
      app.inject({
        method: 'PUT',
        url: '/api/habits/me',
        headers: { cookie },
        payload: { username },
      });
    expect((await put('ann')).statusCode).toBe(409);
    expect((await put('Bad Name')).statusCode).toBe(400);
    expect((await put('bob')).statusCode).toBe(200);
  });
});

describe('the log', () => {
  test('each user has a separate log', async () => {
    const { app, signIn } = setup();
    const a = await signIn('a@example.com');
    const b = await signIn('b@example.com');
    const put = await app.inject({
      method: 'PUT',
      url: '/api/habits/days/2026-12-30',
      headers: { cookie: a },
      payload: sample(),
    });
    expect(put.statusCode).toBe(200);
    const mine = await app.inject({
      url: '/api/habits/days?from=2026-12-01&to=2026-12-31',
      headers: { cookie: a },
    });
    expect(mine.json().days[0].day.oneRepMax.bench).toBe(100);
    const theirs = await app.inject({
      url: '/api/habits/days?from=2026-12-01&to=2026-12-31',
      headers: { cookie: b },
    });
    expect(theirs.json().days).toHaveLength(0);
  });

  test('an empty day deletes the row, and bad input gets 400', async () => {
    const { app, days, signIn } = setup();
    const cookie = await signIn('a@example.com');
    await app.inject({
      method: 'PUT',
      url: '/api/habits/days/2026-12-29',
      headers: { cookie },
      payload: sample(),
    });
    await app.inject({
      method: 'PUT',
      url: '/api/habits/days/2026-12-29',
      headers: { cookie },
      payload: emptyDay(),
    });
    expect(days.range(1, '2026-12-01', '2026-12-31')).toHaveLength(0);
    const bad = await app.inject({
      method: 'PUT',
      url: '/api/habits/days/2026-12-30',
      headers: { cookie },
      payload: { gym: 1 },
    });
    expect(bad.statusCode).toBe(400);
    const long = await app.inject({
      url: '/api/habits/days?from=2024-01-01&to=2026-12-31',
      headers: { cookie },
    });
    expect(long.statusCode).toBe(400);
  });
});

describe('follows and the feed (REQ-HABITS-007, REQ-HABITS-008)', () => {
  test('a follow goes one way and tells the followee once', async () => {
    const { app, signIn } = setup();
    const ann = await signIn('a@example.com', 'ann');
    const bob = await signIn('b@example.com', 'bob');
    const follow = () =>
      app.inject({
        method: 'PUT',
        url: '/api/habits/users/bob/follow',
        headers: { cookie: ann },
      });
    expect((await follow()).statusCode).toBe(200);
    await app.inject({
      method: 'DELETE',
      url: '/api/habits/users/bob/follow',
      headers: { cookie: ann },
    });
    await follow();
    const page = await app.inject({
      url: '/api/habits/users/ann',
      headers: { cookie: bob },
    });
    expect(page.json().followsYou).toBe(true);
    expect(page.json().youFollow).toBe(false);
    expect(page.json().followers).toBe(0);
    const inbox = await app.inject({
      url: '/api/habits/notifications',
      headers: { cookie: bob },
    });
    const items = inbox.json().notifications;
    expect(items).toHaveLength(1);
    expect(items[0].actor).toEqual({
      username: 'ann',
      name: 'ANN',
      followedBack: false,
    });
    const me = await app.inject({
      url: '/api/habits/me',
      headers: { cookie: bob },
    });
    expect(me.json().unread).toBe(1);
  });

  test('the feed shows followed people, with no private habits', async () => {
    const { app, signIn } = setup();
    const ann = await signIn('a@example.com', 'ann');
    const bob = await signIn('b@example.com', 'bob');
    await app.inject({
      method: 'PUT',
      url: '/api/habits/days/2026-12-30',
      headers: { cookie: bob },
      payload: sample(),
    });
    const before = await app.inject({
      url: '/api/habits/feed?to=2026-12-30',
      headers: { cookie: ann },
    });
    expect(before.json().people).toHaveLength(0);
    await app.inject({
      method: 'PUT',
      url: '/api/habits/users/bob/follow',
      headers: { cookie: ann },
    });
    const feed = await app.inject({
      url: '/api/habits/feed?to=2026-12-30',
      headers: { cookie: ann },
    });
    const day = feed.json().people[0].days[0].day;
    expect(day.gym.minutes).toBe(45);
    expect(day.minoxidil).toBeUndefined();
    expect(JSON.stringify(feed.json())).not.toContain('example.com');
  });

  test('the social routes need a username', async () => {
    const { app, signIn } = setup();
    await signIn('a@example.com', 'ann');
    const cookie = await signIn('b@example.com');
    const res = await app.inject({
      url: '/api/habits/feed',
      headers: { cookie },
    });
    expect(res.statusCode).toBe(409);
    const self = await signIn('c@example.com', 'cat');
    const me = await app.inject({
      method: 'PUT',
      url: '/api/habits/users/cat/follow',
      headers: { cookie: self },
    });
    expect(me.statusCode).toBe(400);
  });
});

describe('the reminder (REQ-HABITS-005, REQ-HABITS-009)', () => {
  test('reminds each user who missed the day, once, on the Docker network only', async () => {
    const { app, mailer, signIn } = setup();
    const ann = await signIn('a@example.com', 'ann');
    const bob = await signIn('b@example.com', 'bob');
    await signIn('c@example.com', 'cat'); // no entries in 30 days: no email
    for (const [cookie, date] of [
      [ann, '2026-12-28'],
      [bob, '2026-12-28'],
      [bob, '2026-12-29'],
    ]) {
      await app.inject({
        method: 'PUT',
        url: `/api/habits/days/${date}`,
        headers: { cookie },
        payload: sample(),
      });
    }
    const sent = mailer.outbox.length;
    const remind = (headers = {}) =>
      app.inject({
        method: 'POST',
        url: '/api/habits/internal/remind',
        headers,
        payload: { date: '2026-12-29' },
      });
    expect(
      (await remind({ 'cf-connecting-ip': '203.0.113.1' })).statusCode,
    ).toBe(404);
    const res = await remind();
    expect(res.json() as unknown).toEqual({
      date: '2026-12-29',
      reminded: 1,
      emailed: 1,
      failed: 0,
    });
    expect(mailer.outbox.at(-1)?.to).toBe('a@example.com');
    expect(mailer.outbox.at(-1)?.text).toContain(
      'https://habits.test/?date=2026-12-29',
    );
    expect((await remind()).json().reminded).toBe(0);
    expect(mailer.outbox.length).toBe(sent + 1);
    const inbox = await app.inject({
      url: '/api/habits/notifications',
      headers: { cookie: ann },
    });
    expect(inbox.json().notifications[0]).toMatchObject({
      kind: 'reminder',
      date: '2026-12-29',
    });
  });
});
