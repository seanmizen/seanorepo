import type { Database } from 'bun:sqlite';
import { existsSync, rmSync } from 'node:fs';
import {
  dayStatus,
  type Entry,
  emptyEntry,
  isEmptyEntry,
  type Rule,
} from './habit';
import { type Day, legacyStatus, parseDay } from './legacy';
import { LEGACY_HABITS, PUBLIC_SEEDS } from './seeds';

/**
 * The tables for the habits of each user (REQ-HABITS-017), the move of the
 * old log into them (REQ-HABITS-021), and the tables for encrypted habits
 * (REQ-HABITS-023).
 */

/**
 * A new table or column does not change it, so the version before can start.
 * But with an encrypted entry, that version cannot show the log of the user,
 * or the feed of the followers.
 */
const VERSION = 2;

const createTables = (db: Database) => {
  // The public list. A user who adds a habit gets a copy, so a change here
  // changes no log. owner_id null: it comes with the app.
  db.run(`CREATE TABLE shared_habits (
    id INTEGER PRIMARY KEY,
    owner_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
    seed TEXT UNIQUE,
    name TEXT NOT NULL,
    spec TEXT NOT NULL,
    listed INTEGER NOT NULL DEFAULT 1,
    created_at INTEGER NOT NULL
  )`);
  // The habits of a user. The slug is in URLs, and does not change.
  db.run(`CREATE TABLE user_habits (
    id INTEGER PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    slug TEXT NOT NULL,
    shared_id INTEGER REFERENCES shared_habits(id) ON DELETE SET NULL,
    name TEXT NOT NULL,
    spec TEXT NOT NULL,
    role TEXT NOT NULL,
    private INTEGER NOT NULL DEFAULT 0,
    position INTEGER NOT NULL,
    added_on TEXT,
    removed_on TEXT,
    created_at INTEGER NOT NULL,
    UNIQUE (user_id, slug)
  )`);
  db.run('CREATE INDEX user_habits_shared ON user_habits (shared_id)');
  db.run(`CREATE TABLE entries (
    habit_id INTEGER NOT NULL REFERENCES user_habits(id) ON DELETE CASCADE,
    date TEXT NOT NULL,
    data TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (habit_id, date)
  )`);
  // The days that the user touched (REQ-HABITS-010).
  db.run(`CREATE TABLE acknowledged_days (
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    date TEXT NOT NULL,
    PRIMARY KEY (user_id, date)
  )`);
};

const createVault = (db: Database) => {
  // Not null: the habit is encrypted. Then name, spec and role say nothing,
  // and entries.data is ciphertext too.
  db.run('ALTER TABLE user_habits ADD COLUMN sealed TEXT');
  db.run(`CREATE TABLE vaults (
    user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    id TEXT NOT NULL UNIQUE,
    -- The order of all the habits, as ciphertext.
    habit_order TEXT,
    created_at INTEGER NOT NULL
  )`);
  // The key of the user, encrypted by a passkey or by the recovery code. The
  // server never gets a key that opens one of these.
  db.run(`CREATE TABLE vault_keys (
    id TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES vaults(user_id) ON DELETE CASCADE,
    kind TEXT NOT NULL,
    credential TEXT,
    salt TEXT NOT NULL,
    wrapped TEXT NOT NULL,
    created_at INTEGER NOT NULL
  )`);
  db.run('CREATE INDEX vault_keys_user ON vault_keys (user_id)');
};

const copyPath = (path: string) => `${path}.before-custom-habits`;

/**
 * Removes the plain text that a delete leaves in the file: free pages, the
 * WAL, and the copy from before the move. False: another process reads the
 * file now, so the WAL can still have the text. Run it again later.
 */
const purge = (db: Database, path: string): boolean => {
  if (path !== ':memory:') rmSync(copyPath(path), { force: true });
  // Do not hold up the other requests while something else has the file.
  db.run('PRAGMA busy_timeout = 100');
  try {
    db.run('VACUUM');
    const r = db
      .query<{ busy: number }, []>('PRAGMA wal_checkpoint(TRUNCATE)')
      .get();
    return r?.busy === 0;
  } finally {
    db.run('PRAGMA busy_timeout = 5000');
  }
};

/** An old day as one entry for each habit. */
const toEntries = (d: Day): Record<string, Entry> => {
  const out: Record<string, Entry> = {};
  const add = (slug: string, values: Entry['values'], rest = false) => {
    const e = emptyEntry();
    e.rest = rest;
    for (const [k, v] of Object.entries(values)) {
      if (Array.isArray(v) ? v.length > 0 : v) e.values[k] = v;
    }
    if (!isEmptyEntry(e)) out[slug] = e;
  };
  add(
    'gym',
    {
      time: d.gym.minutes,
      groups: d.gym.groups,
      bench: d.oneRepMax.bench ?? 0,
      squat: d.oneRepMax.squat ?? 0,
      deadlift: d.oneRepMax.deadlift ?? 0,
    },
    d.gym.rest,
  );
  add('run', { distance: d.runKm }, d.runRest);
  add('minoxidil', d.minoxidil);
  add('floss', d.floss);
  add('creatine', { scoops: d.creatineScoops });
  add('guitar', { time: d.guitarMinutes });
  add('singing', { time: d.singingMinutes });
  return out;
};

const LEGACY_RULES: Rule[] = LEGACY_HABITS.map((h) => ({
  ...h,
  addedOn: null,
  removedOn: null,
}));

/**
 * Copies `user_days` into the new tables. The table `user_days` does not
 * change. When a day does not have the same colour after the move, or does
 * not parse, the move stops and nothing changes.
 */
const moveLog = (db: Database, now: number) => {
  const rows = db
    .query<
      { user_id: number; date: string; data: string; updated_at: number },
      []
    >('SELECT user_id, date, data, updated_at FROM user_days ORDER BY date')
    .all();
  const habitIds = new Map<string, number>();
  for (const userId of new Set(rows.map((r) => r.user_id))) {
    LEGACY_HABITS.forEach((h, i) => {
      const row = db
        .query<{ id: number }, (string | number | null)[]>(
          `INSERT INTO user_habits
             (user_id, slug, shared_id, name, spec, role, private, position, created_at)
           VALUES (?, ?, (SELECT id FROM shared_habits WHERE seed = ?), ?, ?, ?, ?, ?, ?)
           RETURNING id`,
        )
        .get(
          userId,
          h.slug,
          h.seed,
          h.name,
          JSON.stringify(h.spec),
          h.role,
          h.private ? 1 : 0,
          i,
          now,
        );
      habitIds.set(`${userId}/${h.slug}`, (row as { id: number }).id);
    });
  }
  for (const r of rows) {
    const day = parseDay(JSON.parse(r.data));
    if (!day) throw new Error(`user ${r.user_id}, ${r.date}: a bad old day`);
    const entries = toEntries(day);
    if (dayStatus(LEGACY_RULES, entries, r.date) !== legacyStatus(day)) {
      throw new Error(`user ${r.user_id}, ${r.date}: the colour is different`);
    }
    db.query('INSERT INTO acknowledged_days (user_id, date) VALUES (?, ?)').run(
      r.user_id,
      r.date,
    );
    for (const [slug, e] of Object.entries(entries)) {
      db.query(
        'INSERT INTO entries (habit_id, date, data, updated_at) VALUES (?, ?, ?, ?)',
      ).run(
        habitIds.get(`${r.user_id}/${slug}`) as number,
        r.date,
        JSON.stringify(e),
        r.updated_at,
      );
    }
  }
};

/** Runs one time for each database file. */
const migrate = (db: Database, path: string, now = Date.now()) => {
  const version = db
    .query<{ user_version: number }, []>('PRAGMA user_version')
    .get()?.user_version;
  if (version === VERSION) {
    const has = db
      .query("SELECT 1 FROM sqlite_master WHERE name = 'vaults'")
      .get();
    if (!has) db.transaction(() => createVault(db)).immediate();
    return;
  }
  // A copy of the file from before the move, on the same volume.
  const copy = copyPath(path);
  const hasLog = db.query('SELECT 1 FROM user_days LIMIT 1').get() !== null;
  if (hasLog && path !== ':memory:' && !existsSync(copy)) {
    db.query('VACUUM INTO ?').run(copy);
  }
  db.transaction(() => {
    createTables(db);
    for (const s of PUBLIC_SEEDS) {
      db.query(
        'INSERT INTO shared_habits (seed, name, spec, created_at) VALUES (?, ?, ?, ?)',
      ).run(s.key, s.name, JSON.stringify(s.spec), now);
    }
    moveLog(db, now);
    createVault(db);
    db.run(`PRAGMA user_version = ${VERSION}`);
  }).immediate();
};

export { migrate, purge, toEntries };
