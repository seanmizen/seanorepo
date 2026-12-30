import { Database } from 'bun:sqlite';
import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { type Day, emptyDay, parseDay } from './day';

/**
 * The database. In Docker the file is on a named volume, so a redeploy keeps
 * it (REQ-HABITS-001).
 *
 * Before the accounts (REQ-HABITS-006), the table `days` held the log of one
 * person, with no user. It stays until the owner signs in for the first time
 * and gets its rows (`claimLegacyDays`).
 */
const openDatabase = (path: string): Database => {
  if (path !== ':memory:') mkdirSync(dirname(path), { recursive: true });
  const db = new Database(path);
  db.run('PRAGMA journal_mode = WAL');
  db.run('PRAGMA busy_timeout = 5000');
  db.run('PRAGMA foreign_keys = ON');
  db.run(`CREATE TABLE IF NOT EXISTS days (
    date TEXT PRIMARY KEY,
    data TEXT NOT NULL,
    updated_at INTEGER NOT NULL
  )`);
  db.run(`CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY,
    email TEXT NOT NULL UNIQUE,
    username TEXT UNIQUE,
    name TEXT,
    created_at INTEGER NOT NULL
  )`);
  db.run(`CREATE TABLE IF NOT EXISTS sign_in_codes (
    user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    code_hash TEXT NOT NULL,
    expires_at INTEGER NOT NULL,
    tries INTEGER NOT NULL DEFAULT 0
  )`);
  db.run(`CREATE TABLE IF NOT EXISTS sessions (
    token_hash TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    expires_at INTEGER NOT NULL
  )`);
  db.run(`CREATE TABLE IF NOT EXISTS user_days (
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    date TEXT NOT NULL,
    data TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (user_id, date)
  )`);
  db.run(`CREATE TABLE IF NOT EXISTS follows (
    follower_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    followee_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (follower_id, followee_id)
  )`);
  db.run(`CREATE TABLE IF NOT EXISTS notifications (
    id INTEGER PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind TEXT NOT NULL,
    actor_id INTEGER REFERENCES users(id) ON DELETE CASCADE,
    date TEXT,
    created_at INTEGER NOT NULL,
    read_at INTEGER
  )`);
  // Stop tracking (REQ-HABITS-011): no reminders from `start` to the day
  // before `end`. A null end: until the user turns tracking on.
  db.run(`CREATE TABLE IF NOT EXISTS pauses (
    id INTEGER PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    start TEXT NOT NULL,
    end TEXT
  )`);
  const hasCol = (table: string, col: string) =>
    db
      .query<{ name: string }, []>(`PRAGMA table_info(${table})`)
      .all()
      .some((c) => c.name === col);
  if (!hasCol('users', 'send_emails')) {
    db.run(
      'ALTER TABLE users ADD COLUMN send_emails INTEGER NOT NULL DEFAULT 1',
    );
  }
  // Review emails (REQ-HABITS-012). Month and year are on by default.
  for (const [col, on] of [
    ['review_week', 0],
    ['review_month', 1],
    ['review_year', 1],
  ] as const) {
    if (!hasCol('users', col)) {
      db.run(
        `ALTER TABLE users ADD COLUMN ${col} INTEGER NOT NULL DEFAULT ${on}`,
      );
    }
  }
  if (!hasCol('notifications', 'dismissed_at')) {
    db.run('ALTER TABLE notifications ADD COLUMN dismissed_at INTEGER');
  }
  db.run(
    "CREATE UNIQUE INDEX IF NOT EXISTS reminder_once ON notifications (user_id, date) WHERE kind = 'reminder'",
  );
  return db;
};

const isEmpty = (d: Day) => JSON.stringify(d) === JSON.stringify(emptyDay());

/** A row that no longer parses (an old shape) reads as empty, and is not lost. */
const readDay = (data: string): Day => parseDay(JSON.parse(data)) ?? emptyDay();

type DayStore = {
  /** The days of the user from `from` to `to`, both included, that have a row. */
  range: (
    userId: number,
    from: string,
    to: string,
  ) => { date: string; day: Day }[];
  get: (userId: number, date: string) => Day;
  /** Saves the day. A day with no entries deletes its row. */
  put: (userId: number, date: string, day: Day, now?: number) => void;
  /** Gives the rows of the table `days` (one person, no user) to the user. */
  claimLegacyDays: (userId: number) => number;
};

const createDayStore = (db: Database): DayStore => {
  const rangeQ = db.query<
    { date: string; data: string },
    [number, string, string]
  >(
    'SELECT date, data FROM user_days WHERE user_id = ? AND date >= ? AND date <= ? ORDER BY date',
  );
  const getQ = db.query<{ data: string }, [number, string]>(
    'SELECT data FROM user_days WHERE user_id = ? AND date = ?',
  );
  const putQ = db.query(
    `INSERT INTO user_days (user_id, date, data, updated_at) VALUES (?, ?, ?, ?)
     ON CONFLICT(user_id, date) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at`,
  );
  const delQ = db.query('DELETE FROM user_days WHERE user_id = ? AND date = ?');
  const claim = db.transaction((userId: number) => {
    const moved = db
      .query(
        `INSERT OR IGNORE INTO user_days (user_id, date, data, updated_at)
         SELECT ?, date, data, updated_at FROM days`,
      )
      .run(userId).changes;
    db.run('DELETE FROM days');
    return moved;
  });
  return {
    range: (userId, from, to) =>
      rangeQ
        .all(userId, from, to)
        .map((r) => ({ date: r.date, day: readDay(r.data) })),
    get: (userId, date) => {
      const row = getQ.get(userId, date);
      return row ? readDay(row.data) : emptyDay();
    },
    put: (userId, date, day, now = Date.now()) => {
      if (isEmpty(day)) delQ.run(userId, date);
      else putQ.run(userId, date, JSON.stringify(day), now);
    },
    claimLegacyDays: (userId) => claim(userId),
  };
};

export { createDayStore, isEmpty, openDatabase, readDay };
export type { DayStore };
