import { createAccounts } from './accounts';
import { buildApp } from './app';
import { openDatabase } from './db';
import { offMailer } from './mail';
import { createPush } from './push';
import { createStore } from './store';

/** For the tests: the backend with an empty database and no real sends. */
export const setup = async () => {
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
  return {
    db,
    app,
    accounts,
    mailer,
    push,
    sent,
    service,
    user,
    bodyOf,
    devices,
  };
};
