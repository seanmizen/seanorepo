import { Database } from 'bun:sqlite';
import { describe, expect, test } from 'bun:test';
import { mkdtempSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {
  at,
  ENTRY_SIZE,
  fromBase64,
  HABIT_SIZE,
  importDataKey,
  newSealedSlug,
  randomBytes,
  seal,
  toBase64,
  unseal,
  unwrapKey,
  wrapKey,
} from '../../src/crypto';
import { createAccounts } from './accounts';
import { buildApp } from './app';
import { londonDate, shiftDate } from './dates';
import { openDatabase } from './db';
import type { Spec } from './habit';
import { offMailer } from './mail';
import { createStore } from './store';

/** Encrypted habits on the server (REQ-HABITS-023). */

const MARK = 'Zanzibarium';
const OPEN = 'Openmarkerish';
const today = londonDate();
const spec: Spec = {
  fields: [
    {
      id: 'kind',
      label: `${MARK} label`,
      kind: 'choice',
      options: [`${MARK} option`],
      extra: false,
    },
  ],
  need: 'all',
  rest: true,
};
const entry = { rest: false, values: { kind: [`${MARK} option`] } };

const start = async () => {
  const dir = mkdtempSync(join(tmpdir(), 'habits-private-'));
  const path = join(dir, 'habits.sqlite');
  const db = openDatabase(path);
  const store = createStore(db, path);
  const accounts = createAccounts(db);
  const mailer = offMailer();
  const app = buildApp({ store, accounts, mailer, logLevel: false });
  const signIn = async (email: string, username: string) => {
    const made = accounts.newCode(email) as { code: string };
    const user = accounts.useCode(email, made.code) as { id: number };
    accounts.setProfile(user.id, username, username);
    return {
      id: user.id,
      cookie: `habits_session=${accounts.newSession(user.id)}`,
    };
  };
  const call = async (
    cookie: string,
    method: 'GET' | 'PUT' | 'POST' | 'DELETE',
    url: string,
    payload?: object,
  ) => {
    const res = await app.inject({
      method,
      url: `/api/habits${url}`,
      headers: { cookie },
      payload,
    });
    return { status: res.statusCode, json: res.json() };
  };
  const ann = await signIn('ann@example.com', 'ann');
  return { dir, path, db, store, accounts, mailer, signIn, call, ann };
};

/** A vault with a recovery key, as the page makes it. */
const makeVault = async () => {
  const raw = randomBytes(32);
  const secret = randomBytes(20);
  const salt = randomBytes(32);
  const vault = toHex(randomBytes(16));
  const id = toHex(randomBytes(16));
  const wrapped = await wrapKey(
    raw.slice(),
    secret,
    salt,
    'recovery',
    at.key(vault, id),
  );
  return {
    key: await importDataKey(raw),
    secret,
    body: {
      id: vault,
      keys: [
        {
          id,
          kind: 'recovery',
          credential: null,
          salt: toBase64(salt),
          wrapped,
        },
      ],
    },
  };
};
const toHex = (b: Uint8Array) => Buffer.from(b).toString('hex');

/** The files of the database that have the text in them. */
const filesWith = (dir: string, text: string) =>
  readdirSync(dir).filter((f) => readFileSync(join(dir, f)).includes(text));

type Env = Awaited<ReturnType<typeof start>>;

/** An open habit with 3 days, and the body that encrypts it. */
const openHabit = async (s: Env, key: CryptoKey) => {
  await s.call(s.ann.cookie, 'POST', '/mine', {
    name: `${MARK} name`,
    spec,
    share: true,
  });
  const slug = 'zanzibarium-name';
  for (const n of [0, 1, 2])
    await s.call(
      s.ann.cookie,
      'PUT',
      `/log/${shiftDate(today, -n)}/${slug}`,
      entry,
    );
  const next = newSealedSlug();
  const body = async () => ({
    slug: next,
    sealed: await seal(
      key,
      { name: `${MARK} name`, spec, role: 'needed', from: null },
      at.habit(next),
      HABIT_SIZE,
    ),
    entries: await Promise.all(
      (
        await s.call(s.ann.cookie, 'GET', `/mine/${slug}/entries`)
      ).json.entries.map(
        async (r: { date: string; updatedAt: number; entry: object }) => ({
          date: r.date,
          updatedAt: r.updatedAt,
          sealed: await seal(key, r.entry, at.entry(next, r.date), ENTRY_SIZE),
        }),
      ),
    ),
  });
  return { slug, next, body };
};

describe('a habit that becomes private', () => {
  test('its plain text leaves each file of the database', async () => {
    const s = await start();
    const v = await makeVault();
    s.db
      .query('INSERT INTO user_days VALUES (?, ?, ?, 1)')
      .run(s.ann.id, today, `{"old":"${MARK}"}`);
    writeFileSync(`${s.path}.before-custom-habits`, MARK);
    await s.call(s.ann.cookie, 'POST', '/mine', { name: OPEN, spec });
    const h = await openHabit(s, v.key);
    // A removed name stays in free pages when nothing cleans them.
    expect(filesWith(s.dir, MARK).length).toBeGreaterThan(1);

    expect((await s.call(s.ann.cookie, 'POST', '/vault', v.body)).status).toBe(
      200,
    );
    const done = await s.call(
      s.ann.cookie,
      'POST',
      `/mine/${h.slug}/seal`,
      await h.body(),
    );
    expect(done.status).toBe(200);
    // The other habit has the marker in its form, so take it out too.
    await s.call(s.ann.cookie, 'PUT', '/mine/openmarkerish', {
      spec: {
        ...spec,
        fields: [{ id: 'a', label: 'A', kind: 'check', extra: false }],
      },
    });
    s.db.query('PRAGMA wal_checkpoint(TRUNCATE)').all();
    expect(filesWith(s.dir, MARK)).toEqual([]);
    expect(filesWith(s.dir, MARK.toLowerCase())).toEqual([]);
    // The search works: it finds the open habit.
    expect(filesWith(s.dir, OPEN)).toContain('habits.sqlite');
    expect(readdirSync(s.dir)).not.toContain(
      'habits.sqlite.before-custom-habits',
    );
    // The public list does not have it.
    expect(
      (await s.call(s.ann.cookie, 'GET', '/shared')).json.habits.length,
    ).toBe(3);
  });

  test('the same values come back for the user, and nothing for others', async () => {
    const s = await start();
    const v = await makeVault();
    const h = await openHabit(s, v.key);
    await s.call(s.ann.cookie, 'POST', '/vault', v.body);
    await s.call(s.ann.cookie, 'POST', `/mine/${h.slug}/seal`, await h.body());
    const log = await s.call(
      s.ann.cookie,
      'GET',
      `/log?from=${shiftDate(today, -5)}&to=${today}`,
    );
    expect(log.json.days.length).toBe(3);
    for (const d of log.json.days) {
      expect(d.entries).toEqual({});
      expect(
        await unseal(v.key, d.sealed[h.next], at.entry(h.next, d.date)),
      ).toEqual(entry);
    }
    const bob = await s.signIn('bob@example.com', 'bob');
    const seen = await s.call(bob.cookie, 'GET', '/users/ann');
    expect(seen.json.days).toEqual([]);
    expect(JSON.stringify(seen.json)).not.toContain('p-');
    // Another user cannot get or change it.
    const sealed = log.json.days[0].sealed[h.next];
    for (const [method, url, body] of [
      ['GET', `/mine/${h.next}/entries`],
      ['PUT', `/sealed/${h.next}`, { sealed }],
      ['PUT', `/log/${today}/${h.next}`, { sealed }],
      ['DELETE', `/mine/${h.next}`],
    ] as const)
      expect((await s.call(bob.cookie, method, url, body)).status).toBe(404);
    expect((await s.call(bob.cookie, 'GET', '/vault')).json.vault).toBeNull();
  });

  test('a change on another device, or a missing day, changes nothing', async () => {
    const s = await start();
    const v = await makeVault();
    const h = await openHabit(s, v.key);
    await s.call(s.ann.cookie, 'POST', '/vault', v.body);
    const before = s.db.query('SELECT * FROM entries').all();
    const url = `/mine/${h.slug}/seal`;
    const body = await h.body();
    for (const entries of [
      body.entries.slice(1),
      [body.entries[0], body.entries[0], body.entries[1]],
      [],
    ])
      expect(
        (await s.call(s.ann.cookie, 'POST', url, { ...body, entries })).status,
      ).toBe(409);
    // Also a save in the same millisecond.
    await s.call(s.ann.cookie, 'PUT', `/log/${today}/${h.slug}`, {
      rest: true,
      values: {},
    });
    expect((await s.call(s.ann.cookie, 'POST', url, body)).status).toBe(409);
    expect(s.db.query('SELECT COUNT(*) AS n FROM entries').get()).toEqual({
      n: before.length,
    });
    expect(s.store.habit(s.ann.id, h.slug)?.name).toBe(`${MARK} name`);
    expect(
      (await s.call(s.ann.cookie, 'POST', url, await h.body())).status,
    ).toBe(200);
  });

  test('it can be open again, with each value', async () => {
    const s = await start();
    const v = await makeVault();
    const h = await openHabit(s, v.key);
    await s.call(s.ann.cookie, 'POST', '/vault', v.body);
    await s.call(s.ann.cookie, 'POST', `/mine/${h.slug}/seal`, await h.body());
    const rows = (await s.call(s.ann.cookie, 'GET', `/mine/${h.next}/entries`))
      .json.entries as { date: string; updatedAt: number; sealed: string }[];
    const entries = await Promise.all(
      rows.map(async (r) => ({
        date: r.date,
        updatedAt: r.updatedAt,
        entry: await unseal(v.key, r.sealed, at.entry(h.next, r.date)),
      })),
    );
    const body = { name: `${MARK} name`, spec, role: 'needed', entries };
    const url = `/mine/${h.next}/unseal`;
    const bad = [{ ...entries[0], entry: { rest: false, values: { a: {} } } }];
    expect(
      (await s.call(s.ann.cookie, 'POST', url, { ...body, entries: bad }))
        .status,
    ).toBe(400);
    const done = await s.call(s.ann.cookie, 'POST', url, body);
    expect(done.json.habit).toMatchObject({
      slug: 'zanzibarium-name',
      private: false,
      sealed: null,
    });
    const log = await s.call(
      s.ann.cookie,
      'GET',
      `/log?from=${shiftDate(today, -5)}&to=${today}`,
    );
    expect(
      log.json.days.map(
        (d: { entries: object }) => Object.values(d.entries)[0],
      ),
    ).toEqual([entry, entry, entry]);
  });
});

describe('the server takes no plain text for a private habit', () => {
  test('old pages get an error, and nothing is saved', async () => {
    const s = await start();
    const v = await makeVault();
    const { cookie } = s.ann;
    const plain = { name: MARK, spec, private: true };
    expect((await s.call(cookie, 'POST', '/mine', plain)).status).toBe(409);
    const h = await openHabit(s, v.key);
    expect(
      (await s.call(cookie, 'PUT', `/mine/${h.slug}`, { private: true }))
        .status,
    ).toBe(409);
    await s.call(cookie, 'POST', '/vault', v.body);
    await s.call(cookie, 'POST', `/mine/${h.slug}/seal`, await h.body());
    expect(
      (await s.call(cookie, 'PUT', `/log/${today}/${h.next}`, entry)).status,
    ).toBe(409);
    expect(
      (await s.call(cookie, 'PUT', `/mine/${h.next}`, { name: MARK })).status,
    ).toBe(409);
    for (const sealed of [MARK, '', 'A'.repeat(60), JSON.stringify(entry), 7])
      expect(
        (await s.call(cookie, 'PUT', `/log/${today}/${h.next}`, { sealed }))
          .status,
      ).toBe(409);
    expect(
      (await s.call(cookie, 'POST', '/sealed', { slug: MARK, sealed: 'x' }))
        .status,
    ).toBe(400);
    expect(filesWith(s.dir, `"name":"${MARK}"`)).toEqual([]);
  });

  test('the review email leaves the encrypted habits out', async () => {
    const s = await start();
    const v = await makeVault();
    const h = await openHabit(s, v.key);
    await s.call(s.ann.cookie, 'POST', '/vault', v.body);
    await s.call(s.ann.cookie, 'POST', `/mine/${h.slug}/seal`, await h.body());
    s.accounts.setReview(s.ann.id, 'week', true);
    const res = await s.call('', 'POST', '/internal/review', {
      period: 'week',
      date: shiftDate(today, 1),
    });
    expect(res.json).toMatchObject({ failed: 0 });
    const text = s.mailer.outbox.map((m) => m.subject + m.text).join();
    expect(text).not.toContain(MARK);
    expect(text).toContain('private habits are not in this email');
  });
});

describe('the keys on the server (REQ-HABITS-024)', () => {
  test('nothing in the database opens the data key', async () => {
    const s = await start();
    const v = await makeVault();
    const h = await openHabit(s, v.key);
    await s.call(s.ann.cookie, 'POST', '/vault', v.body);
    await s.call(s.ann.cookie, 'POST', `/mine/${h.slug}/seal`, await h.body());
    // Each value in each table, as text and as bytes: what an admin has.
    const admin = new Database(s.path, { readonly: true });
    const values = new Set<string>();
    const tables = admin
      .query<{ name: string }, []>(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      )
      .all();
    for (const t of tables)
      for (const row of admin.query(`SELECT * FROM ${t.name}`).all())
        for (const x of Object.values(row as object))
          if (x !== null) values.add(String(x));
    expect(
      values.has(
        s.db.query<{ id: string }, []>('SELECT id FROM vaults').get()?.id ?? '',
      ),
    ).toBe(true);
    const [k] = v.body.keys;
    const salt = fromBase64(k.salt);
    const open = (secret: Uint8Array<ArrayBuffer>) =>
      unwrapKey(k.wrapped, secret, salt, 'recovery', at.key(v.body.id, k.id));
    for (const x of values) {
      const forms = [
        new TextEncoder().encode(x),
        Uint8Array.from(Buffer.from(x, 'hex')),
        Uint8Array.from(Buffer.from(x, 'base64url')),
      ] as Uint8Array<ArrayBuffer>[];
      for (const f of forms)
        if (f.length > 0) expect(open(f)).rejects.toThrow();
    }
    // The same code opens it with the recovery code, so the test can fail.
    expect((await open(v.secret)).length).toBe(32);
  });

  test('a second setup does not replace the first', async () => {
    const s = await start();
    const { cookie } = s.ann;
    const a = await makeVault();
    const b = await makeVault();
    expect((await s.call(cookie, 'POST', '/vault', a.body)).status).toBe(200);
    expect((await s.call(cookie, 'POST', '/vault', b.body)).status).toBe(409);
    expect((await s.call(cookie, 'GET', '/vault')).json.vault).toEqual(a.body);
    // A vault with no recovery code is not possible.
    const c = await makeVault();
    expect(
      (await s.call(cookie, 'POST', '/vault', { ...c.body, keys: [] })).status,
    ).toBe(400);
    // A new recovery code replaces the old one, and only that.
    const [key] = c.body.keys;
    await s.call(cookie, 'POST', '/vault/keys', { key });
    expect((await s.call(cookie, 'GET', '/vault')).json.vault.keys).toEqual([
      key,
    ]);
  });

  test('to start again deletes the encrypted habits and no other', async () => {
    const s = await start();
    const v = await makeVault();
    const { cookie } = s.ann;
    await s.call(cookie, 'POST', '/mine', { name: OPEN, spec });
    const h = await openHabit(s, v.key);
    await s.call(cookie, 'POST', '/vault', v.body);
    await s.call(cookie, 'POST', `/mine/${h.slug}/seal`, await h.body());
    await s.call(cookie, 'DELETE', '/vault');
    const mine = (await s.call(cookie, 'GET', '/mine')).json.habits;
    expect(mine.map((x: { name: string }) => x.name)).toEqual([OPEN]);
    expect((await s.call(cookie, 'GET', '/vault')).json.vault).toBeNull();
    expect(s.db.query('SELECT 1 FROM entries').all()).toEqual([]);
  });
});
