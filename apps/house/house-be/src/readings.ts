import type { Database } from 'bun:sqlite';

const MINUTE = 60_000;
const DAY = 24 * 60 * MINUTE;

/** The size of one rolled-up bucket (REQ-HOUSE-002). */
const BUCKET_MS = 15 * MINUTE;
/** Raw readings stay this long, then roll up (REQ-HOUSE-002). */
const RAW_KEEP_MS = 30 * DAY;
/** Rolled-up buckets stay this long (REQ-HOUSE-003). 10 years. */
const KEEP_MS = 3653 * DAY;

type Key = { house: string; room: string; metric: string };

type Latest = { t: number; v: number };

type ReadingStore = {
  add: (key: Key, v: number, t: number) => void;
  /**
   * The mean of each of `points` equal steps from `start` to `end` (ms).
   * A step with no data is null. Raw readings and buckets both count.
   */
  series: (
    key: Key,
    start: number,
    end: number,
    points: number,
  ) => (number | null)[];
  latest: (key: Key) => Latest | null;
  /** The metrics that have readings for the room, raw or in buckets. */
  metrics: (house: string, room: string) => string[];
  /** True when the room has a reading at or after `since` (ms). */
  hasSince: (house: string, room: string, since: number) => boolean;
  /**
   * Rolls up the raw readings older than 30 days into 15-minute buckets,
   * and deletes buckets older than 10 years. Returns the raw rows rolled up.
   */
  rollup: (now: number) => number;
};

const createReadingSchema = (db: Database) => {
  db.run(`CREATE TABLE IF NOT EXISTS readings (
    house TEXT NOT NULL,
    room TEXT NOT NULL,
    metric TEXT NOT NULL,
    t INTEGER NOT NULL,
    v REAL NOT NULL
  )`);
  db.run(
    'CREATE INDEX IF NOT EXISTS readings_key ON readings (house, room, metric, t)',
  );
  db.run(
    'CREATE INDEX IF NOT EXISTS readings_room_t ON readings (house, room, t)',
  );
  db.run(`CREATE TABLE IF NOT EXISTS readings_15m (
    house TEXT NOT NULL,
    room TEXT NOT NULL,
    metric TEXT NOT NULL,
    bucket INTEGER NOT NULL,
    mean REAL NOT NULL,
    min REAL NOT NULL,
    max REAL NOT NULL,
    count INTEGER NOT NULL,
    PRIMARY KEY (house, room, metric, bucket)
  ) WITHOUT ROWID`);
};

type StepRow = { i: number; sum: number; n: number };

const createReadingStore = (db: Database): ReadingStore => {
  createReadingSchema(db);

  const insert = db.query(
    'INSERT INTO readings (house, room, metric, t, v) VALUES (?, ?, ?, ?, ?)',
  );
  const rawSteps = db.query<
    StepRow,
    [number, number, string, string, string, number, number]
  >(
    `SELECT CAST((t - ?1) / ?2 AS INTEGER) AS i, SUM(v) AS sum, COUNT(*) AS n FROM readings
     WHERE house = ?3 AND room = ?4 AND metric = ?5 AND t >= ?6 AND t < ?7
     GROUP BY i`,
  );
  const bucketSteps = db.query<
    StepRow,
    [number, number, string, string, string, number, number]
  >(
    `SELECT CAST((bucket - ?1) / ?2 AS INTEGER) AS i, SUM(mean * count) AS sum, SUM(count) AS n
     FROM readings_15m
     WHERE house = ?3 AND room = ?4 AND metric = ?5 AND bucket >= ?6 AND bucket < ?7
     GROUP BY i`,
  );
  const latestRaw = db.query<Latest, [string, string, string]>(
    `SELECT t, v FROM readings WHERE house = ? AND room = ? AND metric = ?
     ORDER BY t DESC LIMIT 1`,
  );
  const latestBucket = db.query<Latest, [number, string, string, string]>(
    `SELECT bucket + ? AS t, mean AS v FROM readings_15m
     WHERE house = ? AND room = ? AND metric = ? ORDER BY bucket DESC LIMIT 1`,
  );
  const metricsOf = db.query<{ metric: string }, [string, string]>(
    `SELECT DISTINCT metric FROM readings WHERE house = ?1 AND room = ?2
     UNION SELECT DISTINCT metric FROM readings_15m WHERE house = ?1 AND room = ?2`,
  );
  const anySince = db.query<{ one: number }, [string, string, number]>(
    `SELECT 1 AS one FROM readings WHERE house = ? AND room = ? AND t >= ?
     LIMIT 1`,
  );
  // An older bucket can get more readings (a late reading, or a rollup in
  // two parts). The new mean weights both sides by their counts.
  const rollUp = db.query(
    `INSERT INTO readings_15m (house, room, metric, bucket, mean, min, max, count)
     SELECT house, room, metric, CAST(t / ?1 AS INTEGER) * ?1 AS b, AVG(v), MIN(v), MAX(v), COUNT(*)
     FROM readings WHERE t < ?2 GROUP BY house, room, metric, b
     ON CONFLICT (house, room, metric, bucket) DO UPDATE SET
       mean = (readings_15m.mean * readings_15m.count + excluded.mean * excluded.count)
              / (readings_15m.count + excluded.count),
       min = MIN(readings_15m.min, excluded.min),
       max = MAX(readings_15m.max, excluded.max),
       count = readings_15m.count + excluded.count`,
  );
  const deleteRaw = db.query('DELETE FROM readings WHERE t < ?');
  const deleteBuckets = db.query('DELETE FROM readings_15m WHERE bucket < ?');

  const rollup = db.transaction((now: number) => {
    // A whole bucket only: the cutoff is on a bucket edge.
    const cutoff = Math.floor((now - RAW_KEEP_MS) / BUCKET_MS) * BUCKET_MS;
    rollUp.run(BUCKET_MS, cutoff);
    const { changes } = deleteRaw.run(cutoff);
    deleteBuckets.run(now - KEEP_MS);
    return changes;
  });

  return {
    add: ({ house, room, metric }, v, t) => {
      insert.run(house, room, metric, Math.round(t), v);
    },
    series: ({ house, room, metric }, start, end, points) => {
      const step = Math.floor((end - start) / points);
      const sums = new Array<number>(points).fill(0);
      const counts = new Array<number>(points).fill(0);
      const args = [
        start,
        step,
        house,
        room,
        metric,
        start,
        start + step * points,
      ] as const;
      for (const q of [rawSteps, bucketSteps]) {
        for (const row of q.all(...args)) {
          if (row.i < 0 || row.i >= points) continue;
          sums[row.i] += row.sum;
          counts[row.i] += row.n;
        }
      }
      return sums.map((s, i) => (counts[i] ? s / counts[i] : null));
    },
    latest: ({ house, room, metric }) =>
      latestRaw.get(house, room, metric) ??
      latestBucket.get(BUCKET_MS, house, room, metric) ??
      null,
    metrics: (house, room) => metricsOf.all(house, room).map((r) => r.metric),
    hasSince: (house, room, since) => anySince.get(house, room, since) !== null,
    rollup: (now) => rollup(now),
  };
};

export { BUCKET_MS, createReadingStore, KEEP_MS, RAW_KEEP_MS };
export type { Key, ReadingStore };
