import { Database } from 'bun:sqlite';
import { describe, expect, test } from 'bun:test';
import { existsSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { openDatabase } from './db';
import { dayStatus } from './habit';
import { type Day, emptyDay, legacyStatus } from './legacy';
import { toEntries } from './migrate';
import { createStore } from './store';

/** A database file from before REQ-HABITS-017, with these days for user 1. */
const oldFile = (days: Record<string, unknown>) => {
  const path = join(mkdtempSync(join(tmpdir(), 'habits-')), 'habits.sqlite');
  const db = new Database(path);
  db.run(
    'CREATE TABLE users (id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, username TEXT UNIQUE, name TEXT, created_at INTEGER NOT NULL)',
  );
  db.run(
    'CREATE TABLE user_days (user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, date TEXT NOT NULL, data TEXT NOT NULL, updated_at INTEGER NOT NULL, PRIMARY KEY (user_id, date))',
  );
  db.run(
    "INSERT INTO users VALUES (1, 'a@example.com', 'ann', 'Ann', 1), (2, 'b@example.com', 'bob', 'Bob', 1)",
  );
  for (const [date, d] of Object.entries(days))
    db.query('INSERT INTO user_days VALUES (1, ?, ?, 7)').run(
      date,
      JSON.stringify(d),
    );
  db.close();
  return path;
};

const full = (): Day => ({
  gym: { minutes: 45, groups: ['Chest', 'Push'], rest: false },
  oneRepMax: { bench: 102.5, squat: null, deadlift: null },
  runKm: 0,
  runRest: true,
  minoxidil: { am: true, pm: true },
  floss: { am: true, pm: true },
  creatineScoops: 2,
  guitarMinutes: 20,
  singingMinutes: 0,
  acknowledged: true,
});

describe('the move of the old log (REQ-HABITS-021)', () => {
  test('each value moves, and the old rows and a copy of the file stay', () => {
    const path = oldFile({
      '2026-12-29': full(),
      '2026-12-30': { ...emptyDay(), acknowledged: true },
    });
    const db = openDatabase(path);
    const store = createStore(db);
    expect(store.days(1, '2026-12-01', '2026-12-31')).toEqual([
      {
        date: '2026-12-29',
        acknowledged: true,
        sealed: {},
        entries: {
          gym: {
            rest: false,
            values: { time: 45, groups: ['Chest', 'Push'], bench: 102.5 },
          },
          run: { rest: true, values: {} },
          minoxidil: { rest: false, values: { am: true, pm: true } },
          floss: { rest: false, values: { am: true, pm: true } },
          creatine: { rest: false, values: { scoops: 2 } },
          guitar: { rest: false, values: { time: 20 } },
        },
      },
      { date: '2026-12-30', acknowledged: true, entries: {}, sealed: {} },
    ]);
    const habits = store.habits(1);
    expect(habits.map((h) => h.slug)).toEqual([
      'gym',
      'run',
      'minoxidil',
      'floss',
      'creatine',
      'guitar',
      'singing',
    ]);
    expect(habits.filter((h) => h.private).map((h) => h.slug)).toEqual([
      'minoxidil',
      'floss',
      'creatine',
    ]);
    expect(store.habits(2)).toEqual([]);
    const count = (d: Database) =>
      d.query<{ n: number }, []>('SELECT COUNT(*) AS n FROM user_days').get()
        ?.n;
    expect(count(db)).toBe(2);
    expect(count(new Database(`${path}.before-custom-habits`))).toBe(2);
    db.close();
    // A second start changes nothing.
    const again = createStore(openDatabase(path));
    expect(again.habits(1)).toHaveLength(7);
    expect(again.shared(1, '', '2026-12-30')).toHaveLength(3);
  });

  test('each mix of the old values keeps its colour', () => {
    const habits = createStore(
      openDatabase(oldFile({ '2026-12-29': full() })),
    ).habits(1);
    for (let bits = 0; bits < 2 ** 13; bits++) {
      const on = (n: number) => (bits & (1 << n)) !== 0;
      const day: Day = {
        gym: {
          minutes: on(0) ? 30 : 0,
          groups: on(1) ? ['Legs'] : [],
          rest: on(2),
        },
        oneRepMax: { bench: null, squat: on(3) ? 100 : null, deadlift: null },
        runKm: on(4) ? 5 : 0,
        runRest: on(5),
        minoxidil: { am: on(6), pm: on(7) },
        floss: { am: on(8), pm: on(9) },
        creatineScoops: on(10) ? 1 : 0,
        guitarMinutes: on(11) ? 10 : 0,
        singingMinutes: on(12) ? 10 : 0,
        acknowledged: true,
      };
      const now = dayStatus(habits, toEntries(day), '2026-12-29');
      if (now !== legacyStatus(day))
        throw new Error(
          `${JSON.stringify(day)}: ${now}, not ${legacyStatus(day)}`,
        );
    }
  });

  test('a bad old day stops the move, and nothing changes', () => {
    const path = oldFile({ '2026-12-29': full(), '2026-12-30': { gym: 1 } });
    expect(() => openDatabase(path)).toThrow('2026-12-30');
    expect(existsSync(`${path}.before-custom-habits`)).toBe(true);
    const db = new Database(path);
    const tables = db
      .query<{ name: string }, []>(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      )
      .all()
      .map((t) => t.name);
    expect(tables).toContain('user_days');
    expect(tables).not.toContain('entries');
  });
});
