import { expect, test } from 'bun:test';
import { createECDH, randomBytes } from 'node:crypto';
import * as ece from 'http_ece';
import { createAccounts } from './accounts';
import { buildApp } from './app';
import { londonDate, shiftDate } from './dates';
import { openDatabase } from './db';
import { offMailer } from './mail';
import { createPush, isEndpoint } from './push';
import { createStore } from './store';

/** A phone: it can read the message, as the browser does. */
const phone = (name: string) => {
  const ecdh = createECDH('prime256v1');
  const p256dh = ecdh.generateKeys('base64url');
  const auth = randomBytes(16).toString('base64url');
  return {
    subscription: {
      endpoint: `https://web.push.apple.com/${name}`,
      keys: { p256dh, auth },
    },
    read: (body: Uint8Array) =>
      JSON.parse(
        ece
          .decrypt(Buffer.from(body), {
            version: 'aes128gcm',
            privateKey: ecdh,
            authSecret: auth,
          })
          .toString(),
      ),
  };
};

const setup = async () => {
  const db = openDatabase(':memory:');
  const accounts = createAccounts(db);
  const mailer = offMailer();
  const sent: { url: string; init: RequestInit }[] = [];
  const service = { status: 201 };
  const push = createPush(db, {
    siteUrl: 'https://habits.test',
    send: async (url, init) => {
      sent.push({ url, init });
      return service;
    },
  });
  const app = buildApp({
    store: createStore(db),
    accounts,
    mailer,
    push,
    logLevel: false,
  });
  const user = (name: string) => {
    const id = Number(
      db
        .query('INSERT INTO users (email, created_at) VALUES (?, 0)')
        .run(`${name}@example.com`).lastInsertRowid,
    );
    accounts.setProfile(id, name, name.toUpperCase());
    const cookie = `habits_session=${accounts.newSession(id)}`;
    const call = async (
      method: 'GET' | 'PUT' | 'POST' | 'DELETE',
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
    return { id, call };
  };
  const bodyOf = (i: number) => sent.at(i)?.init.body as Uint8Array;
  const devices = () =>
    db
      .query<{ n: number }, []>('SELECT COUNT(*) AS n FROM push_subscriptions')
      .get()?.n;
  return { db, app, accounts, push, sent, service, user, bodyOf, devices };
};

test('a new follower reaches the phone, one time (REQ-HABITS-031)', async () => {
  const { user, sent, bodyOf, push } = await setup();
  const ann = user('ann');
  const bob = user('bob');
  const p = phone('ann');
  expect((await ann.call('GET', '/push')).json.key).toBe(push.publicKey);
  expect((await ann.call('PUT', '/push', p.subscription)).status).toBe(200);
  await bob.call('PUT', '/users/ann/follow');
  expect(sent).toHaveLength(1);
  expect(p.read(bodyOf(0))).toEqual({
    title: 'BOB followed you',
    path: '/users/bob',
    unread: 1,
  });
  // The text is not readable on the way.
  expect(Buffer.from(bodyOf(0)).toString()).not.toContain('BOB');
  await bob.call('DELETE', '/users/ann/follow');
  await bob.call('PUT', '/users/ann/follow');
  expect(sent).toHaveLength(1);
});

test('the noon reminder reaches the phone with the emails off', async () => {
  const { user, app, bodyOf, sent, db } = await setup();
  const ann = user('ann');
  const p = phone('ann');
  await ann.call('PUT', '/push', p.subscription);
  await ann.call('PUT', '/settings', { sendEmails: false });
  const date = shiftDate(londonDate(), -1);
  const { json } = await ann.call('GET', '/shared');
  await ann.call('POST', `/shared/${json.habits[0].id}/add`);
  db.query('INSERT INTO acknowledged_days (user_id, date) VALUES (?, ?)').run(
    ann.id,
    shiftDate(date, -1),
  );
  const remind = () =>
    app.inject({
      method: 'POST',
      url: '/api/habits/internal/remind',
      payload: { date },
    });
  await remind();
  await remind();
  expect(sent).toHaveLength(1);
  const message = p.read(bodyOf(0));
  expect(message.title).toStartWith('Nothing logged for ');
  expect(message.path).toBe(`/log/${date}`);
  expect(message.unread).toBe(1);
});

test('sign-out, the switch and a dead address stop the notifications', async () => {
  const { user, sent, service, devices, accounts, push } = await setup();
  const ann = user('ann');
  const fans = ['bob', 'cat', 'dan'].map(user);
  const p = phone('ann');
  await ann.call('PUT', '/push', p.subscription);
  await ann.call('DELETE', '/push', { endpoint: p.subscription.endpoint });
  await fans[0].call('PUT', '/users/ann/follow');
  expect(sent).toHaveLength(0);

  await ann.call('PUT', '/push', p.subscription);
  service.status = 410;
  await fans[1].call('PUT', '/users/ann/follow');
  await Bun.sleep(5);
  expect(sent).toHaveLength(1);
  expect(devices()).toBe(0);

  service.status = 201;
  await ann.call('PUT', '/push', p.subscription);
  // An old session gets nothing.
  await push.notify(ann.id, { title: 'x', path: '/' }, 1, Date.now() * 2);
  expect(sent).toHaveLength(1);
  await ann.call('POST', '/auth/sign-out');
  expect(devices()).toBe(0);
  await fans[2].call('PUT', '/users/ann/follow');
  expect(sent).toHaveLength(1);
  expect(accounts.unread(ann.id)).toBe(3);
});

test('a phone belongs to the last user who turned it on', async () => {
  const { user, devices, sent } = await setup();
  const ann = user('ann');
  const bob = user('bob');
  const p = phone('shared');
  await ann.call('PUT', '/push', p.subscription);
  await bob.call('PUT', '/push', p.subscription);
  expect(devices()).toBe(1);
  await bob.call('PUT', '/users/ann/follow');
  expect(sent).toHaveLength(0);
  for (let i = 0; i < 12; i++)
    await ann.call('PUT', '/push', phone(`n${i}`).subscription);
  expect(devices()).toBe(11);
});

test('the server sends only to the push services', async () => {
  const { user } = await setup();
  for (const good of [
    'https://web.push.apple.com/abc',
    'https://fcm.googleapis.com/fcm/send/abc',
    'https://updates.push.services.mozilla.com/wpush/v2/abc',
    'https://wns2-par02p.notify.windows.com/w/?token=abc',
  ])
    expect(isEndpoint(good)).toBe(true);
  for (const bad of [
    'http://web.push.apple.com/abc',
    'https://push.apple.com.evil.test/abc',
    'https://evilpush.apple.com.test/',
    'https://notpush.apple.com/abc',
    'https://web.push.apple.com:8443/abc',
    'https://x@web.push.apple.com/abc',
    'https://localhost/abc',
    'https://192.168.1.1/',
    '',
    null,
  ])
    expect(isEndpoint(bad)).toBe(false);
  const { subscription } = phone('a');
  const ann = user('ann');
  const bad = { ...subscription, keys: { p256dh: 'AAAA', auth: 'AAAA' } };
  expect((await ann.call('PUT', '/push', bad)).status).toBe(400);
});

test('the key stays the same after a restart', () => {
  const db = openDatabase(':memory:');
  const o = { siteUrl: 'https://habits.test' };
  expect(createPush(db, o).publicKey).toBe(createPush(db, o).publicKey);
});
