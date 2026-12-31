import { Database } from 'bun:sqlite';
import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { migrate } from './migrate';

/**
 * The database. In Docker the file is on a named volume, so a redeploy keeps
 * it (REQ-HABITS-001).
 *
 * `user_days` is the log from before REQ-HABITS-017. migrate.ts copies it
 * into the new tables one time. Nothing writes to it after that.
 */
const openDatabase = (path: string): Database => {
  if (path !== ':memory:') mkdirSync(dirname(path), { recursive: true });
  const db = new Database(path);
  db.run('PRAGMA journal_mode = WAL');
  db.run('PRAGMA busy_timeout = 5000');
  db.run('PRAGMA foreign_keys = ON');
  // A delete writes zeros over the old text (REQ-HABITS-023).
  db.run('PRAGMA secure_delete = ON');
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
  if (!hasCol('users', 'bother_emails')) {
    db.run(
      'ALTER TABLE users ADD COLUMN bother_emails INTEGER NOT NULL DEFAULT 1',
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
  // Who can find the user (REQ-HABITS-034). find_note: the user did not see
  // the note about the search yet. A new user reads it at the first sign-in.
  if (!hasCol('users', 'find_by')) {
    db.run(
      "ALTER TABLE users ADD COLUMN find_by TEXT NOT NULL DEFAULT 'everyone'",
    );
    db.run('ALTER TABLE users ADD COLUMN find_note INTEGER NOT NULL DEFAULT 0');
    db.run('UPDATE users SET find_note = 1 WHERE username IS NOT NULL');
  }
  if (!hasCol('notifications', 'dismissed_at')) {
    db.run('ALTER TABLE notifications ADD COLUMN dismissed_at INTEGER');
  }
  db.run(
    "CREATE UNIQUE INDEX IF NOT EXISTS reminder_once ON notifications (user_id, date) WHERE kind = 'reminder'",
  );
  // One bother from each friend for each day (REQ-HABITS-027).
  db.run(
    "CREATE UNIQUE INDEX IF NOT EXISTS bother_once ON notifications (user_id, actor_id, date) WHERE kind = 'bother'",
  );
  // Notifications (REQ-HABITS-031). A device goes with its session.
  db.run(`CREATE TABLE IF NOT EXISTS push_key (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    public_key TEXT NOT NULL,
    private_key TEXT NOT NULL
  )`);
  db.run(`CREATE TABLE IF NOT EXISTS push_subscriptions (
    endpoint TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    session TEXT NOT NULL REFERENCES sessions(token_hash) ON DELETE CASCADE,
    p256dh TEXT NOT NULL,
    auth TEXT NOT NULL,
    created_at INTEGER NOT NULL
  )`);
  migrate(db, path);
  return db;
};

export { openDatabase };
