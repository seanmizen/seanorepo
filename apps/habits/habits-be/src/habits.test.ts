import { describe, expect, test } from 'bun:test';
import { createAccounts } from './accounts';
import { buildApp } from './app';
import { isDate, londonDate, shiftDate } from './dates';
import { openDatabase } from './db';
import {
  dayStatus,
  type Entry,
  emptyEntry,
  parseSpec,
  type Spec,
} from './habit';
import { offMailer } from './mail';
import { createPush } from './push';
import { periodOf, reviewEmail, summarise } from './review';
import { createStore, type UserHabit } from './store';

const setup = () => {
  const db = openDatabase(':memory:');
  const store = createStore(db);
  const accounts = createAccounts(db);
  const mailer = offMailer();
  const app = buildApp({
    store,
    accounts,
    mailer,
    push: createPush(db, { siteUrl: 'https://habits.test' }),
    siteUrl: 'https://habits.test',
    logLevel: false,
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

  type Method = 'GET' | 'PUT' | 'POST' | 'DELETE';
  const call = async (
    cookie: string,
    method: Method,
    path: string,
    payload?: object,
  ) => {
    const res = await app.inject({
      method,
      url: `/api/habits${path}`,
      headers: { cookie },
      payload,
    });
    return { status: res.statusCode, json: res.json() };
  };

  /** Adds a public habit by its name. */
  const add = async (cookie: string, name: string) => {
    const list = await call(cookie, 'GET', '/shared');
    const { id } = list.json.habits.find(
      (h: { name: string }) => h.name === name,
    );
    return (await call(cookie, 'POST', `/shared/${id}/add`)).json.habit;
  };

  /** Logs a gym session. Adds the habit first when it is necessary. */
  const logGym = async (
    cookie: string,
    date: string,
    entry: Entry = session(),
  ) => {
    await add(cookie, 'Gym');
    return call(cookie, 'PUT', `/log/${date}/gym`, entry);
  };

  /** A habit that was private before REQ-HABITS-023: hidden, and not encrypted. */
  const hide = (slug: string, userId?: number) =>
    db
      .query(
        'UPDATE user_habits SET private = 1 WHERE slug = ? AND user_id = COALESCE(?, user_id)',
      )
      .run(slug, userId ?? null);

  return { db, store, accounts, mailer, app, signIn, call, add, logGym, hide };
};

const session = (): Entry => ({
  rest: false,
  values: { time: 45, groups: ['Push', 'Chest'] },
});

test('isDate takes only real dates', () => {
  expect(isDate('2026-12-30')).toBe(true);
  expect(isDate('2026-02-30')).toBe(false);
  expect(isDate('2026-1-3')).toBe(false);
});

describe('sign-in (REQ-HABITS-006)', () => {
  test('the data routes need a session', async () => {
    const { app } = setup();
    const res = await app.inject({
      url: '/api/habits/log?from=2026-12-30&to=2026-12-30',
    });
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
      url: '/api/habits/log?from=2026-12-30&to=2026-12-30',
      headers: { cookie },
    });
    expect(res.statusCode).toBe(401);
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
    const { signIn, call, logGym, add } = setup();
    const a = await signIn('a@example.com');
    const b = await signIn('b@example.com');
    expect((await logGym(a, '2026-12-30')).status).toBe(200);
    await add(b, 'Gym');
    const range = '/log?from=2026-12-01&to=2026-12-31';
    const mine = await call(a, 'GET', range);
    // The options go in the order of the habit.
    expect(mine.json.days).toEqual([
      {
        date: '2026-12-30',
        acknowledged: true,
        entries: {
          gym: { rest: false, values: { time: 45, groups: ['Chest', 'Push'] } },
        },
        sealed: {},
      },
    ]);
    expect((await call(b, 'GET', range)).json.days).toHaveLength(0);
  });

  test('a save changes only its own habit', async () => {
    const { signIn, call, add, logGym } = setup();
    const a = await signIn('a@example.com');
    await add(a, 'Flossing');
    await logGym(a, '2026-12-30');
    await call(a, 'PUT', '/log/2026-12-30/flossing', {
      rest: false,
      values: { am: true },
    });
    const { entries } = (
      await call(a, 'GET', '/log?from=2026-12-30&to=2026-12-30')
    ).json.days[0];
    expect(entries.gym.values.time).toBe(45);
    expect(entries.flossing.values).toEqual({ am: true });
  });

  test('a save of nothing keeps an acknowledged day, and bad input gets 400', async () => {
    const { signIn, call, logGym } = setup();
    const a = await signIn('a@example.com');
    await logGym(a, '2026-12-29');
    await logGym(a, '2026-12-29', emptyEntry());
    const { days } = (
      await call(a, 'GET', '/log?from=2026-12-01&to=2026-12-31')
    ).json;
    expect(days).toEqual([
      { date: '2026-12-29', acknowledged: true, entries: {}, sealed: {} },
    ]);
    const bad = async (payload: object, path = '/log/2026-12-30/gym') =>
      (await call(a, 'PUT', path, payload)).status;
    expect(await bad({ values: 1 })).toBe(400);
    expect(await bad({ rest: false, values: { time: -1 } })).toBe(400);
    expect(await bad({ rest: false, values: { groups: ['Arms'] } })).toBe(400);
    expect(await bad(session(), '/log/2026-13-30/gym')).toBe(400);
    expect(await bad(session(), '/log/2026-12-30/nope')).toBe(404);
    const long = await call(a, 'GET', '/log?from=2024-01-01&to=2026-12-31');
    expect(long.status).toBe(400);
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
      open: true,
    });
    const me = await app.inject({
      url: '/api/habits/me',
      headers: { cookie: bob },
    });
    expect(me.json().unread).toBe(1);
  });

  test('a private habit has no effect on what followers see (REQ-HABITS-008)', async () => {
    const { app, signIn, call, add, logGym, hide } = setup();
    const ann = await signIn('a@example.com', 'ann');
    const bob = await signIn('b@example.com', 'bob');
    await logGym(bob, '2026-12-30');
    await add(bob, 'Flossing');
    hide('flossing');
    const floss = { rest: false, values: { am: true } };
    await call(bob, 'PUT', '/log/2026-12-30/flossing', floss);
    await call(bob, 'PUT', '/log/2026-12-29/flossing', floss);
    const before = (await call(ann, 'GET', '/feed?to=2026-12-30')).json.people;
    expect(before).toHaveLength(1);
    expect(before[0]).toMatchObject({ isYou: true, user: { username: 'ann' } });
    await call(ann, 'PUT', '/users/bob/follow');
    const feed = await app.inject({
      url: '/api/habits/feed?to=2026-12-30',
      headers: { cookie: ann },
    });
    // Green for the gym only, and no sign of a day with only a private entry.
    expect(feed.json().people[1].days).toEqual([
      {
        date: '2026-12-30',
        day: {
          status: 'full',
          chips: [{ text: 'Gym 45 min · Chest, Push', rest: false }],
        },
      },
    ]);
    const page = (await call(ann, 'GET', '/users/bob?to=2026-12-30')).json;
    expect(page.days).toEqual(feed.json().people[1].days);
    for (const text of [feed.body, JSON.stringify(page)]) {
      expect(text).not.toContain('Floss');
      expect(text).not.toContain('example.com');
    }
  });

  test('the people page lists only people with a connection (REQ-HABITS-014)', async () => {
    const { app, signIn } = setup();
    const ann = await signIn('a@example.com', 'ann');
    const bob = await signIn('b@example.com', 'bob');
    await signIn('c@example.com', 'cat');
    const dan = await signIn('d@example.com', 'dan');
    const follow = (cookie: string, who: string) =>
      app.inject({
        method: 'PUT',
        url: `/api/habits/users/${who}/follow`,
        headers: { cookie },
      });
    await follow(ann, 'bob');
    await follow(bob, 'ann');
    await follow(dan, 'ann');
    const people = async (cookie: string) =>
      (
        await app.inject({ url: '/api/habits/users', headers: { cookie } })
      ).json();
    const seen = await people(ann);
    expect(seen.following).toEqual([
      { username: 'bob', name: 'BOB', mutual: true, open: true },
    ]);
    expect(seen.followers).toEqual([
      { username: 'bob', name: 'BOB', mutual: true, open: true },
      { username: 'dan', name: 'DAN', mutual: false, open: true },
    ]);
    expect(JSON.stringify(seen)).not.toContain('cat');
    expect((await people(dan)).following).toEqual([
      { username: 'ann', name: 'ANN', mutual: false, open: true },
    ]);
    expect((await app.inject({ url: '/api/habits/users' })).statusCode).toBe(
      401,
    );
  });

  test('the card of an invite gives only the name (REQ-HABITS-022)', async () => {
    const { app, signIn } = setup();
    await signIn('a@example.com', 'ann');
    const get = (name: string) =>
      app.inject({ url: `/api/habits/card/${name}` });
    expect((await get('ann')).json() as unknown).toEqual({ name: 'ANN' });
    expect((await get('nobody')).statusCode).toBe(404);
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
    const { app, mailer, signIn, logGym } = setup();
    const ann = await signIn('a@example.com', 'ann');
    const bob = await signIn('b@example.com', 'bob');
    await signIn('c@example.com', 'cat'); // no entries in 30 days: no email
    for (const [cookie, date] of [
      [ann, '2026-12-28'],
      [bob, '2026-12-28'],
      [bob, '2026-12-29'],
    ]) {
      await logGym(cookie, date);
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
      'https://habits.test/log/2026-12-29',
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

describe('acknowledged, dismiss and settings (REQ-HABITS-010, REQ-HABITS-011)', () => {
  const remind = (app: ReturnType<typeof setup>['app'], date: string) =>
    app.inject({
      method: 'POST',
      url: '/api/habits/internal/remind',
      payload: { date },
    });

  test('a day changed back to nothing is acknowledged, and gets no reminder', async () => {
    const { app, signIn, logGym } = setup();
    const ann = await signIn('a@example.com', 'ann');
    await logGym(ann, '2026-12-27');
    await logGym(ann, '2026-12-28');
    await logGym(ann, '2026-12-28', emptyEntry());
    expect((await remind(app, '2026-12-28')).json().reminded).toBe(0);
    expect((await remind(app, '2026-12-29')).json().reminded).toBe(1);
  });

  test('a user with no habits gets no reminder', async () => {
    const { app, signIn, call, logGym } = setup();
    const ann = await signIn('a@example.com', 'ann');
    await logGym(ann, '2026-12-27');
    await call(ann, 'DELETE', '/mine/gym');
    expect((await remind(app, '2026-12-28')).json().reminded).toBe(0);
  });

  test('dismiss and dismiss all acknowledge the days', async () => {
    const { app, store, signIn, logGym } = setup();
    const ann = await signIn('a@example.com', 'ann');
    await logGym(ann, '2026-12-26');
    await remind(app, '2026-12-27');
    await remind(app, '2026-12-28');
    const list = async () =>
      (
        await app.inject({
          url: '/api/habits/notifications',
          headers: { cookie: ann },
        })
      ).json().notifications as { id: number; date: string }[];
    const first = (await list())[0];
    const one = await app.inject({
      method: 'POST',
      url: `/api/habits/notifications/${first.id}/dismiss`,
      headers: { cookie: ann },
    });
    expect(one.statusCode).toBe(200);
    const isAck = (d: string) => store.days(1, d, d)[0]?.acknowledged;
    expect(isAck(first.date)).toBe(true);
    expect(await list()).toHaveLength(1);
    const all = await app.inject({
      method: 'POST',
      url: '/api/habits/notifications/dismiss-all',
      headers: { cookie: ann },
    });
    expect(all.json().dismissed).toBe(1);
    expect(await list()).toHaveLength(0);
    expect(isAck('2026-12-27')).toBe(true);
  });

  test('send emails off still gives the inbox item, with no email', async () => {
    const { app, mailer, signIn, logGym } = setup();
    const ann = await signIn('a@example.com', 'ann');
    await logGym(ann, '2026-12-27');
    await app.inject({
      method: 'PUT',
      url: '/api/habits/settings',
      headers: { cookie: ann },
      payload: { sendEmails: false },
    });
    const sent = mailer.outbox.length;
    const res = await remind(app, '2026-12-28');
    expect(res.json()).toMatchObject({ reminded: 1, emailed: 0 });
    expect(mailer.outbox.length).toBe(sent);
  });

  test('stop tracking stops reminders, and turning it on keeps send emails', async () => {
    const { app, signIn, logGym } = setup();
    const ann = await signIn('a@example.com', 'ann');
    const today = londonDate();
    const put = (payload: object) =>
      app.inject({
        method: 'PUT',
        url: '/api/habits/settings',
        headers: { cookie: ann },
        payload,
      });
    await put({ sendEmails: false });
    const off = await put({ tracking: false, resumeOn: '2999-01-01' });
    expect(off.json()).toMatchObject({
      tracking: false,
      resumeOn: '2999-01-01',
      sendEmails: false,
    });
    expect(off.json().pauses[0].start).toBe(today);
    await logGym(ann, today);
    const tomorrow = shiftDate(today, 1);
    expect((await remind(app, tomorrow)).json().reminded).toBe(0);
    const on = await put({ tracking: true });
    expect(on.json()).toMatchObject({ tracking: true, sendEmails: false });
    expect(on.json().pauses).toHaveLength(0);
    expect((await put({ resumeOn: today })).statusCode).toBe(400);
  });
});

describe('bother (REQ-HABITS-027)', () => {
  const yesterday = shiftDate(londonDate(), -1);

  /** Ann and Bob follow each other. Bob has a gym habit from before yesterday. */
  const friends = async () => {
    const s = setup();
    const ann = await s.signIn('a@example.com', 'ann');
    const bob = await s.signIn('b@example.com', 'bob');
    await s.call(ann, 'PUT', '/users/bob/follow');
    await s.call(bob, 'PUT', '/users/ann/follow');
    await s.add(bob, 'Gym');
    s.db.run('UPDATE user_habits SET added_on = NULL');
    s.mailer.outbox.length = 0;
    const press = async () =>
      (await s.call(ann, 'POST', '/users/bob/bother')).json.result;
    const tray = async () =>
      (await s.call(bob, 'GET', '/notifications')).json.notifications.filter(
        (n: { kind: string }) => n.kind === 'bother',
      );
    return { ...s, ann, bob, press, tray };
  };

  test('gives one item and one email for each day', async () => {
    const { press, tray, mailer, call, bob, db } = await friends();
    expect(await press()).toBe('sent');
    expect(await press()).toBe('already');
    const items = await tray();
    expect(items).toHaveLength(1);
    expect(items[0]).toMatchObject({
      date: yesterday,
      read: false,
      actor: { username: 'ann', name: 'ANN' },
    });
    expect(mailer.outbox).toHaveLength(1);
    expect(mailer.outbox[0]).toMatchObject({
      to: 'b@example.com',
      subject: 'ANN bothered you on Habits',
    });
    expect(mailer.outbox[0].text).toContain(
      `https://habits.test/log/${yesterday}`,
    );
    expect(mailer.outbox[0].text).not.toContain('a@example.com');
    // A dismissed bother does not open the way for a second one.
    await call(bob, 'POST', `/notifications/${items[0].id}/dismiss`);
    expect(await tray()).toHaveLength(0);
    expect(await press()).toBe('already');
    // The next day it works again.
    db.query("UPDATE notifications SET date = ? WHERE kind = 'bother'").run(
      shiftDate(yesterday, -1),
    );
    expect(await press()).toBe('sent');
  });

  test('a green day gets no bother, and a yellow day gets one', async () => {
    const { press, tray, mailer, call, bob } = await friends();
    await call(bob, 'PUT', `/log/${yesterday}/gym`, session());
    expect(await press()).toBe('green');
    expect(await tray()).toHaveLength(0);
    expect(mailer.outbox).toHaveLength(0);
    // Gym is not done now.
    await call(bob, 'PUT', `/log/${yesterday}/gym`, {
      rest: false,
      values: {},
    });
    expect(await press()).toBe('sent');
  });

  test('a rest day gets no bother', async () => {
    const { press, tray, mailer, call, bob } = await friends();
    await call(bob, 'PUT', `/log/${yesterday}/gym`, { rest: true, values: {} });
    expect(await press()).toBe('rest');
    expect(await tray()).toHaveLength(0);
    expect(mailer.outbox).toHaveLength(0);
  });

  test('the email setting is separate, and off keeps the item', async () => {
    const { press, tray, mailer, call, bob } = await friends();
    const off = await call(bob, 'PUT', '/settings', { botherEmails: false });
    expect(off.json).toMatchObject({ botherEmails: false, sendEmails: true });
    expect(
      (await call(bob, 'PUT', '/settings', { botherEmails: 'no' })).status,
    ).toBe(400);
    expect(await press()).toBe('sent');
    expect(await tray()).toHaveLength(1);
    expect(mailer.outbox).toHaveLength(0);
    await call(bob, 'PUT', '/settings', { sendEmails: false });
    const on = await call(bob, 'PUT', '/settings', { botherEmails: true });
    expect(on.json).toMatchObject({ botherEmails: true, sendEmails: false });
  });

  test('a private habit has no effect (REQ-HABITS-008)', async () => {
    const { press, tray, call, add, bob, hide, db } = await friends();
    await add(bob, 'Flossing');
    db.run('UPDATE user_habits SET added_on = NULL');
    hide('flossing');
    await call(bob, 'PUT', `/log/${yesterday}/gym`, session());
    // The private habit is not done, and the friend does not learn that.
    expect(await press()).toBe('green');
    hide('gym');
    expect(await press()).toBe('no-habits');
    expect(await tray()).toHaveLength(0);
  });

  test('public habits that are new today count from tomorrow', async () => {
    const { press, tray, db, hide } = await friends();
    db.query('UPDATE user_habits SET added_on = ?').run(londonDate());
    expect(await press()).toBe('new-habits');
    // A new private habit stays a secret (REQ-HABITS-008).
    hide('gym');
    expect(await press()).toBe('no-habits');
    expect(await tray()).toHaveLength(0);
  });

  test('only friends, never on a pause, never yourself', async () => {
    const { press, tray, call, ann, bob, app } = await friends();
    await call(bob, 'PUT', '/settings', { tracking: false });
    expect(await press()).toBe('paused');
    await call(bob, 'PUT', '/settings', { tracking: true });
    await call(bob, 'DELETE', '/users/ann/follow');
    expect(await press()).toBe('not-friends');
    await call(bob, 'PUT', '/users/ann/follow');
    await call(ann, 'DELETE', '/users/bob/follow');
    expect(await press()).toBe('not-friends');
    expect(await tray()).toHaveLength(0);
    expect((await call(ann, 'POST', '/users/ann/bother')).status).toBe(400);
    expect((await call(ann, 'POST', '/users/nobody/bother')).status).toBe(404);
    const out = await app.inject({
      method: 'POST',
      url: '/api/habits/users/bob/bother',
    });
    expect(out.statusCode).toBe(401);
  });

  test('an email that does not send still gives the item', async () => {
    const { press, tray, mailer } = await friends();
    mailer.send = async () => {
      throw new Error('no SMTP');
    };
    expect(await press()).toBe('sent');
    expect(await tray()).toHaveLength(1);
  });
});

describe('reviews (REQ-HABITS-012)', () => {
  test('the period of each review', () => {
    expect(periodOf('week', '2026-12-28')).toEqual({
      from: '2026-12-21',
      to: '2026-12-27',
    });
    expect(periodOf('month', '2027-01-01')).toEqual({
      from: '2026-12-01',
      to: '2026-12-31',
    });
    expect(periodOf('year', '2027-12-01')).toEqual({
      from: '2026-12-01',
      to: '2027-11-30',
    });
  });

  test('the summary counts days, totals and the best green run', () => {
    const number = (id: string, extra = false) => ({
      id,
      label: id,
      kind: 'number' as const,
      unit: id === 'time' ? 'min' : 'kg',
      step: 1,
      goal: null,
      extra,
    });
    const habit = (slug: string, spec: Spec): UserHabit => ({
      id: 1,
      slug,
      name: slug,
      spec,
      role: slug === 'gym' ? 'needed' : 'bonus',
      private: false,
      sealed: null,
      addedOn: null,
      removedOn: null,
      shared: null,
    });
    const gym = habit('gym', {
      fields: [
        number('time'),
        {
          id: 'g',
          label: 'Focus',
          kind: 'choice',
          options: ['Legs'],
          extra: false,
        },
        number('Squat', true),
      ],
      need: 'any',
      rest: true,
    });
    const guitar = habit('guitar', {
      fields: [number('time')],
      need: 'all',
      rest: false,
    });
    const day = (n: number, entries: Record<string, Entry>) => ({
      date: `2026-12-0${n}`,
      acknowledged: true,
      entries,
      sealed: {},
    });
    const s = summarise(
      [gym, guitar],
      [
        day(1, { gym: { rest: false, values: { time: 60, g: ['Legs'] } } }),
        day(2, { gym: { rest: false, values: { time: 90, Squat: 140 } } }),
        day(4, { guitar: { rest: false, values: { time: 30 } } }),
        day(5, { gym: { rest: true, values: {} } }),
        day(6, {}),
      ],
      '2026-12-01',
      '2026-12-07',
    );
    expect(s).toEqual({
      days: 7,
      logged: 4,
      green: 2,
      yellow: 1,
      rest: 1,
      bestGreenRun: 2,
      habits: [
        {
          name: 'gym',
          days: 2,
          goal: null,
          totals: [{ label: 'time', unit: 'min', total: 150 }],
          best: [{ label: 'Squat', unit: 'kg', value: 140 }],
          top: ['Legs'],
        },
        {
          name: 'guitar',
          days: 1,
          goal: null,
          totals: [{ label: 'time', unit: 'min', total: 30 }],
          best: [],
          top: [],
        },
      ],
    });
  });

  test('month and year are on by default, week is off, and each one can change', async () => {
    const { app, mailer, signIn, logGym } = setup();
    const ann = await signIn('a@example.com', 'ann');
    await logGym(ann, '2026-12-10');
    const review = (period: string, date: string) =>
      app.inject({
        method: 'POST',
        url: '/api/habits/internal/review',
        payload: { period, date },
      });
    const sent = mailer.outbox.length;
    expect((await review('month', '2027-01-01')).json()).toMatchObject({
      users: 1,
      emailed: 1,
    });
    expect(mailer.outbox.at(-1)?.subject).toBe(
      'Your month in review: December 2026',
    );
    expect(mailer.outbox.at(-1)?.text).toContain('1 of 31 days logged');
    expect(mailer.outbox.at(-1)?.text).toContain(
      'Gym: 1 day, 45 min, most: Chest, Push.',
    );
    expect((await review('week', '2026-12-14')).json().users).toBe(0);
    await app.inject({
      method: 'PUT',
      url: '/api/habits/settings',
      headers: { cookie: ann },
      payload: { reviews: { week: true, year: false } },
    });
    expect((await review('week', '2026-12-14')).json().users).toBe(1);
    expect((await review('year', '2027-12-01')).json().users).toBe(0);
    expect(mailer.outbox.length).toBe(sent + 2);
    const tunnel = await app.inject({
      method: 'POST',
      url: '/api/habits/internal/review',
      headers: { 'cf-connecting-ip': '203.0.113.1' },
      payload: { period: 'week', date: '2026-12-14' },
    });
    expect(tunnel.statusCode).toBe(404);
  });
});

describe('own habits (REQ-HABITS-017, REQ-HABITS-018)', () => {
  const pages: Spec = {
    fields: [
      {
        id: 'p',
        label: 'Pages',
        kind: 'number',
        unit: 'pages',
        step: 5,
        goal: 20,
        extra: false,
      },
    ],
    need: 'all',
    rest: false,
  };

  test('a user starts with no habits, and makes one', async () => {
    const { signIn, call } = setup();
    const a = await signIn('a@example.com');
    expect((await call(a, 'GET', '/mine')).json.habits).toEqual([]);
    const made = await call(a, 'POST', '/mine', {
      name: ' Read  a book ',
      spec: pages,
    });
    expect(made.json.habit).toEqual({
      slug: 'read-a-book',
      name: 'Read a book',
      spec: pages,
      role: 'needed',
      private: false,
      addedOn: londonDate(),
      removedOn: null,
      sealed: null,
      shared: null,
    });
    const emoji = await call(a, 'POST', '/mine', {
      name: '👩‍👩‍👧 \u202e time',
      spec: pages,
    });
    expect(emoji.json.habit.name).toBe('👩‍👩‍👧 time');
    await call(a, 'DELETE', `/mine/${emoji.json.habit.slug}`);
    await call(a, 'DELETE', `/mine/${emoji.json.habit.slug}?forever=1`);
    const again = await call(a, 'POST', '/mine', {
      name: 'Read a book',
      spec: pages,
    });
    expect(again.json.habit.slug).toBe('read-a-book-2');
    const order = await call(a, 'PUT', '/mine', { slugs: ['read-a-book-2'] });
    expect(order.json.habits.map((h: UserHabit) => h.slug)).toEqual([
      'read-a-book-2',
      'read-a-book',
    ]);
  });

  test('a bad habit gets 400', async () => {
    const { signIn, call } = setup();
    const a = await signIn('a@example.com');
    const field = pages.fields[0];
    const post = async (body: object) =>
      (await call(a, 'POST', '/mine', body)).status;
    expect(await post({ name: '', spec: pages })).toBe(400);
    expect(await post({ name: 'x' })).toBe(400);
    expect(await post({ name: 'x'.repeat(41), spec: pages })).toBe(400);
    for (const fields of [
      [],
      [{ ...field, extra: true }],
      [{ ...field, step: 0 }],
      [{ ...field, kind: 'video' }],
      [field, field],
      [{ id: 'c', label: 'C', kind: 'choice', options: ['a', 'a'] }],
    ])
      expect(await post({ name: 'x', spec: { ...pages, fields } })).toBe(400);
    expect(await post({ name: 'x', spec: pages, role: 'boss' })).toBe(400);
  });

  test('a user cannot see or change the habit of another user', async () => {
    const { signIn, call } = setup();
    const a = await signIn('a@example.com');
    const b = await signIn('b@example.com');
    await call(a, 'POST', '/mine', { name: 'Read', spec: pages });
    expect((await call(b, 'GET', '/mine')).json.habits).toEqual([]);
    expect((await call(b, 'PUT', '/mine/read', { name: 'x' })).status).toBe(
      404,
    );
    expect((await call(b, 'DELETE', '/mine/read')).status).toBe(404);
    const e = { rest: false, values: { p: 1 } };
    expect((await call(b, 'PUT', '/log/2026-12-30/read', e)).status).toBe(404);
  });

  test('a removed habit keeps its entries, and comes back', async () => {
    const { signIn, call, logGym, add } = setup();
    const a = await signIn('a@example.com');
    await logGym(a, '2026-12-01');
    await call(a, 'DELETE', '/mine/gym');
    const [gone] = (await call(a, 'GET', '/mine')).json.habits;
    expect(gone.removedOn).toBe(londonDate());
    const log = async () =>
      (await call(a, 'GET', '/log?from=2026-12-01&to=2026-12-01')).json.days[0];
    expect((await log()).entries.gym.values.time).toBe(45);
    // From the public list, or from the removed ones: the same habit.
    expect((await add(a, 'Gym')).removedOn).toBeNull();
    await call(a, 'DELETE', '/mine/gym');
    const back = await call(a, 'POST', '/mine/gym/restore');
    expect(back.json.habit).toMatchObject({ slug: 'gym', removedOn: null });
    expect((await call(a, 'GET', '/mine')).json.habits).toHaveLength(1);
    // Only a removed habit can go for good.
    const forever = async () =>
      (await call(a, 'DELETE', '/mine/gym?forever=1')).status;
    expect(await forever()).toBe(404);
    await call(a, 'DELETE', '/mine/gym');
    expect(await forever()).toBe(200);
    expect((await call(a, 'GET', '/mine')).json.habits).toEqual([]);
    expect((await log()).entries).toEqual({});
  });

  test('a change to the form loses no saved value', async () => {
    const { signIn, call, logGym } = setup();
    const a = await signIn('a@example.com');
    await logGym(a, '2026-12-01');
    const [gym] = (await call(a, 'GET', '/mine')).json.habits as UserHabit[];
    const [time, groups] = gym.spec.fields;
    const spec = {
      ...gym.spec,
      fields: [{ ...groups, options: ['Legs', 'Chest'] }],
    };
    expect((await call(a, 'PUT', '/mine/gym', { spec })).status).toBe(200);
    await call(a, 'PUT', '/log/2026-12-01/gym', {
      rest: false,
      values: { groups: ['Legs', 'Push'] },
    });
    const { days } = (
      await call(a, 'GET', '/log?from=2026-12-01&to=2026-12-01')
    ).json;
    expect(days[0].entries.gym.values).toEqual({
      time: 45,
      groups: ['Legs', 'Push'],
    });
    const other = { ...spec, fields: [{ ...time, kind: 'check' }] };
    const back = await call(a, 'PUT', '/mine/gym', { spec: gym.spec });
    expect(back.status).toBe(200);
    expect((await call(a, 'PUT', '/mine/gym', { spec: other })).status).toBe(
      400,
    );
  });
});

describe('the public list (REQ-HABITS-019)', () => {
  const tick: Spec = {
    fields: [{ id: 'd', label: 'Done', kind: 'check', extra: false }],
    need: 'all',
    rest: false,
  };

  test('starts with three habits, and has the most used first', async () => {
    const { signIn, call, add, hide } = setup();
    const a = await signIn('a@example.com', 'ann');
    const b = await signIn('b@example.com', 'bob');
    const list = async (q = '') =>
      (await call(a, 'GET', `/shared?q=${encodeURIComponent(q)}`)).json.habits;
    expect((await list()).map((h: { name: string }) => h.name)).toEqual([
      'Flossing',
      'Gym',
      'Running',
    ]);
    await add(a, 'Running');
    await add(b, 'Running');
    await add(b, 'Gym');
    const yesterday = shiftDate(londonDate(), -1);
    await call(b, 'PUT', `/log/${yesterday}/running`, {
      rest: false,
      values: { distance: 5 },
    });
    const [first, second] = await list();
    expect(first).toMatchObject({
      name: 'Running',
      owner: null,
      users: 2,
      yesterday: 1,
      added: true,
    });
    expect(second).toMatchObject({ name: 'Gym', users: 1, added: false });
    // Private use is not in the counts.
    hide('running', 2);
    expect((await list('RUN'))[0]).toMatchObject({ users: 1, yesterday: 0 });
    expect(await list('100%')).toEqual([]);
    expect(await list('_')).toEqual([]);
  });

  test('a user shares a habit, and a copy does not change with it', async () => {
    const { signIn, call, add } = setup();
    const a = await signIn('a@example.com', 'ann');
    const b = await signIn('b@example.com', 'bob');
    await call(a, 'POST', '/mine', {
      name: 'Cold shower',
      spec: tick,
      share: true,
    });
    await call(a, 'POST', '/mine', { name: 'Secret', spec: tick });
    const found = (await call(b, 'GET', '/shared?q=@ANN')).json.habits;
    expect(found).toHaveLength(1);
    expect(found[0]).toMatchObject({
      name: 'Cold shower',
      owner: 'ann',
      users: 1,
    });
    expect(JSON.stringify(found)).not.toContain('example.com');
    expect((await add(b, 'Cold shower')).shared.mine).toBe(false);
    await call(a, 'PUT', '/mine/cold-shower', { name: 'Ice bath' });
    expect((await call(b, 'GET', '/mine')).json.habits[0].name).toBe(
      'Cold shower',
    );
    expect((await call(b, 'GET', '/shared?q=ice')).json.habits[0].users).toBe(
      2,
    );
    // Bob cannot change the public habit of Ann.
    await call(b, 'PUT', '/mine/cold-shower', {
      name: 'Mine now',
      share: true,
    });
    expect((await call(b, 'GET', '/shared?q=mine')).json.habits).toEqual([]);
    await call(a, 'PUT', '/mine/cold-shower', { share: false });
    expect((await call(b, 'GET', '/shared?q=ice')).json.habits).toEqual([]);
    expect((await call(b, 'GET', '/mine')).json.habits).toHaveLength(1);
    expect((await call(b, 'POST', '/shared/99/add')).status).toBe(404);
  });

  test('a user needs a username to share', async () => {
    const { signIn, call } = setup();
    const a = await signIn('a@example.com');
    const res = await call(a, 'POST', '/mine', {
      name: 'x',
      spec: tick,
      share: true,
    });
    expect(res.status).toBe(409);
  });
});

describe('a goal of days each week (REQ-HABITS-040)', () => {
  const tick = {
    fields: [{ id: 'a', label: 'Done', kind: 'check', extra: false }],
    need: 'all',
    rest: false,
  };
  const spec = (week?: unknown) => parseSpec({ ...tick, week }) as Spec;
  const habit = (slug: string, s: Spec): UserHabit => ({
    id: 0,
    slug,
    name: slug,
    spec: s,
    role: 'needed',
    private: false,
    sealed: null,
    addedOn: null,
    removedOn: null,
    shared: null,
  });
  const done = { rest: false, values: { a: true } };

  test('the form takes 1 to 6, and an old habit does not change', () => {
    expect(spec(3).week).toBe(3);
    expect(parseSpec(tick)).toEqual(tick as Spec);
    expect(spec(null)).toEqual(tick as Spec);
    for (const bad of [0, 7, 2.5, '3', -1, true])
      expect(typeof parseSpec({ ...tick, week: bad })).toBe('string');
  });

  test('it never holds back a green day', () => {
    const gym = habit('gym', spec(3));
    const read = habit('read', spec());
    const status = (entries: Record<string, Entry>) =>
      dayStatus([gym, read], entries, '2026-12-01');
    expect(status({ read: done })).toBe('full');
    expect(status({ gym: done })).toBe('partial');
    // With only weekly habits, one of them is sufficient.
    expect(dayStatus([gym], { gym: done }, '2026-12-01')).toBe('full');
  });

  test('the week in review says how the goal went', () => {
    const rows = ['2026-12-01', '2026-12-02'].map((date) => ({
      date,
      acknowledged: true,
      entries: { gym: done },
      sealed: {},
    }));
    const text = (period: 'week' | 'month') =>
      reviewEmail(
        period,
        '2026-12-01',
        '2026-12-07',
        summarise([habit('gym', spec(3))], rows, '2026-12-01', '2026-12-07'),
        'https://habits.example',
      ).text;
    expect(text('week')).toContain('gym: 2 of 3 days');
    expect(text('month')).toContain('gym: 2 days');
  });
});
