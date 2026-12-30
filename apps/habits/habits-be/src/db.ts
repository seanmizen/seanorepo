import { Database } from 'bun:sqlite';
import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { type Day, emptyDay, parseDay } from './day';

/**
 * The days, one row for each date that has an entry. In Docker the file is
 * on a named volume, so a redeploy keeps it (REQ-HABITS-001).
 */
const openDatabase = (path: string): Database => {
  if (path !== ':memory:') mkdirSync(dirname(path), { recursive: true });
  const db = new Database(path);
  db.run('PRAGMA journal_mode = WAL');
  db.run('PRAGMA busy_timeout = 5000');
  db.run(`CREATE TABLE IF NOT EXISTS days (
    date TEXT PRIMARY KEY,
    data TEXT NOT NULL,
    updated_at INTEGER NOT NULL
  )`);
  return db;
};

type DayStore = {
  /** The days from `from` to `to`, both included, that have a row. */
  range: (from: string, to: string) => { date: string; day: Day }[];
  get: (date: string) => Day;
  /** Saves the day. A day with no entries deletes its row. */
  put: (date: string, day: Day, now?: number) => void;
};

const isEmpty = (d: Day) => JSON.stringify(d) === JSON.stringify(emptyDay());

const createDayStore = (db: Database): DayStore => {
  const rangeQ = db.query<{ date: string; data: string }, [string, string]>(
    'SELECT date, data FROM days WHERE date >= ? AND date <= ? ORDER BY date',
  );
  const getQ = db.query<{ data: string }, [string]>(
    'SELECT data FROM days WHERE date = ?',
  );
  const putQ = db.query(
    `INSERT INTO days (date, data, updated_at) VALUES (?, ?, ?)
     ON CONFLICT(date) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at`,
  );
  const delQ = db.query('DELETE FROM days WHERE date = ?');
  // A row that no longer parses (an old shape) reads as empty, and is not lost.
  const read = (data: string): Day => parseDay(JSON.parse(data)) ?? emptyDay();
  return {
    range: (from, to) =>
      rangeQ.all(from, to).map((r) => ({ date: r.date, day: read(r.data) })),
    get: (date) => {
      const row = getQ.get(date);
      return row ? read(row.data) : emptyDay();
    },
    put: (date, day, now = Date.now()) => {
      if (isEmpty(day)) delQ.run(date);
      else putQ.run(date, JSON.stringify(day), now);
    },
  };
};

export { createDayStore, isEmpty, openDatabase };
export type { DayStore };
