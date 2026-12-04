import type { Database } from 'bun:sqlite';

/**
 * The games of the house panel, and the highest score that each game can
 * give. A higher score is not from a real game (REQ-HOUSE-023). Snake has
 * a grid of 32 x 16 cells, so 509 points at most.
 */
const GAMES = { snake: 1000 } as const;

type Game = keyof typeof GAMES;

const isGame = (s: unknown): s is Game =>
  typeof s === 'string' && Object.hasOwn(GAMES, s);

/** The board shows this many devices (REQ-HOUSE-023). */
const TOP_N = 10;

type Score = { name: string; score: number };

type ScoreStore = {
  /**
   * Keeps the best score of each device. Returns the device's best score
   * after the add.
   */
  add: (
    key: { house: string; game: Game; deviceId: number; name: string },
    score: number,
    now: number,
  ) => number;
  /** The best devices, highest first. A tie goes to the earlier score. */
  top: (house: string, game: Game, n?: number) => Score[];
};

const createScoreStore = (db: Database): ScoreStore => {
  db.run(`CREATE TABLE IF NOT EXISTS scores (
    house TEXT NOT NULL,
    game TEXT NOT NULL,
    device_id INTEGER NOT NULL,
    name TEXT NOT NULL,
    score INTEGER NOT NULL,
    at INTEGER NOT NULL,
    PRIMARY KEY (house, game, device_id)
  ) WITHOUT ROWID`);
  db.run(
    'CREATE INDEX IF NOT EXISTS scores_top ON scores (house, game, score DESC, at)',
  );

  // A new best replaces the old one. The name follows the device's name.
  const upsert = db.query<
    { score: number },
    [string, string, number, string, number, number]
  >(
    `INSERT INTO scores (house, game, device_id, name, score, at)
     VALUES (?1, ?2, ?3, ?4, ?5, ?6)
     ON CONFLICT (house, game, device_id) DO UPDATE SET
       name = excluded.name,
       at = CASE WHEN excluded.score > score THEN excluded.at ELSE at END,
       score = MAX(score, excluded.score)
     RETURNING score`,
  );
  const topQuery = db.query<Score, [string, string, number]>(
    'SELECT name, score FROM scores WHERE house = ? AND game = ? ORDER BY score DESC, at ASC LIMIT ?',
  );

  return {
    add: ({ house, game, deviceId, name }, score, now) => {
      const row = upsert.get(house, game, deviceId, name, score, now);
      return row?.score ?? score;
    },
    top: (house, game, n = TOP_N) => topQuery.all(house, game, n),
  };
};

export { createScoreStore, GAMES, isGame, TOP_N };
export type { Game, Score, ScoreStore };
