import { Database } from 'bun:sqlite';
import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';

/**
 * Opens the SQLite file at `path`. Use ':memory:' for a database that only
 * the tests (or the mock data) use. In Docker the file is on a named volume
 * (REQ-HOUSE-001).
 */
const openDatabase = (path: string): Database => {
  if (path !== ':memory:') mkdirSync(dirname(path), { recursive: true });
  const db = new Database(path);
  db.run('PRAGMA journal_mode = WAL');
  db.run('PRAGMA foreign_keys = ON');
  // The admin CLI writes to the same file as the server.
  db.run('PRAGMA busy_timeout = 5000');
  return db;
};

export { openDatabase };
