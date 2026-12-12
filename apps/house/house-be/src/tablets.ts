import type { Database } from 'bun:sqlite';

/**
 * The register of the netthings tablets (REQ-HOUSE-028 to REQ-HOUSE-030).
 *
 * Each tablet sends its id and its image version with each update check
 * (REQ-NETTHINGS-018). The id is the last 4 hex digits of its Wi-Fi MAC
 * address (hostname `netthings-aaaa`, id `aaaa`). The register keeps the
 * first time, the last time and the version for each id. It keeps no IP
 * address. Sean gives each id a label and flags on the devices page. The
 * labels are in this database and not in git, because the repo is public.
 *
 * The check-in has a health report too (REQ-HOUSE-058, REQ-HOUSE-059, REQ-NETTHINGS-025):
 * the uptime, the panel restarts since the start of the tablet, and the
 * reason of the last restart. The register keeps only the newest report.
 */

type Tablet = {
  /** 4 hex digits, for example "aaaa". */
  id: string;
  firstSeen: number;
  lastSeen: number;
  /** The image version of the last check-in, for example "v0.1.4+1". */
  version: string | null;
  /** Sean's name for the tablet. Empty: no label. */
  label: string;
  /** The flags of the tablet (REQ-HOUSE-029). */
  flags: string[];
  /** The health report of the last check-in that had one (REQ-HOUSE-058).
   * Null: no report yet (an older image). */
  health: Health | null;
};

type Health = {
  /** Seconds since the start of the tablet. */
  uptimeS: number;
  /** The panel restarts since the start of the tablet. */
  panelRestarts: number;
  /** The reason of the last restart, for example "hang-fetch-dashboard".
   * Null: no restart. */
  lastRestartReason: string | null;
};

/** The flags that the panel knows. A flag that is not here does nothing on
 * a tablet, but Sean can set it before an image knows it. */
const KNOWN_FLAGS: { name: string; about: string }[] = [
  {
    name: 'show-id',
    about: 'The panel shows the tablet id small at the bottom right.',
  },
];

const TABLET_ID = /^[0-9a-f]{4}$/;
const FLAG = /^[a-z][a-z0-9-]{0,31}$/;
const MAX_FLAGS = 16;
const MAX_LABEL = 60;
/** Ten years: a larger uptime is not real. */
const MAX_UPTIME_S = 10 * 366 * 86400;
const MAX_RESTARTS = 1_000_000;
const REASON = /^[a-z0-9 _-]{1,40}$/;
const COUNT = /^[0-9]{1,10}$/;
/** last_seen is written at most once in this time for each id. */
const TOUCH_EVERY_MS = 60_000;

const isTabletId = (s: unknown): s is string =>
  typeof s === 'string' && TABLET_ID.test(s);

/**
 * Checks the flags that the devices page sends. Returns the flags, with no
 * duplicates and in order, or an error.
 */
const validateFlags = (v: unknown): string[] | { error: string } => {
  if (!Array.isArray(v)) return { error: 'flags must be a list.' };
  const out: string[] = [];
  for (const f of v) {
    if (typeof f !== 'string' || !FLAG.test(f)) {
      return {
        error:
          'Each flag must be 1 to 32 characters: a-z, 0-9 and "-", with a letter first.',
      };
    }
    if (!out.includes(f)) out.push(f);
  }
  if (out.length > MAX_FLAGS) {
    return { error: `A tablet can have at most ${MAX_FLAGS} flags.` };
  }
  return out.sort();
};

/**
 * Checks the health report of a check-in (REQ-HOUSE-058): `up` and `pr`
 * are whole numbers, `why` is 1 to 40 characters of a-z, 0-9, " ", "_" and
 * "-". Null when `up` or `pr` is missing or bad: the register keeps the
 * last report. A bad `why` gives no reason.
 */
const parseHealth = (q: {
  up?: unknown;
  pr?: unknown;
  why?: unknown;
}): Health | null => {
  if (typeof q.up !== 'string' || typeof q.pr !== 'string') return null;
  if (!COUNT.test(q.up) || !COUNT.test(q.pr)) return null;
  const uptimeS = Number(q.up);
  const panelRestarts = Number(q.pr);
  if (uptimeS > MAX_UPTIME_S || panelRestarts > MAX_RESTARTS) return null;
  const lastRestartReason =
    typeof q.why === 'string' && REASON.test(q.why) ? q.why : null;
  return { uptimeS, panelRestarts, lastRestartReason };
};

type TabletRow = {
  id: string;
  first_seen: number;
  last_seen: number;
  version: string | null;
  label: string;
  flags: string;
  uptime_s: number | null;
  panel_restarts: number | null;
  last_restart_reason: string | null;
};

const parseFlags = (s: string): string[] => {
  try {
    const v = JSON.parse(s);
    return Array.isArray(v) ? v.filter((f) => typeof f === 'string') : [];
  } catch {
    return [];
  }
};

const toTablet = (r: TabletRow): Tablet => ({
  id: r.id,
  firstSeen: r.first_seen,
  lastSeen: r.last_seen,
  version: r.version,
  label: r.label,
  flags: parseFlags(r.flags),
  health:
    r.uptime_s === null
      ? null
      : {
          uptimeS: r.uptime_s,
          panelRestarts: r.panel_restarts ?? 0,
          lastRestartReason: r.last_restart_reason,
        },
});

type TabletStore = {
  /** A check-in: a new id is added, a known id gets the time, the version
   * and the health report. */
  checkIn: (
    id: string,
    version: string | null,
    now: number,
    health?: Health | null,
  ) => void;
  list: () => Tablet[];
  get: (id: string) => Tablet | null;
  /** Returns false when the id has not checked in. */
  update: (id: string, change: { label?: string; flags?: string[] }) => boolean;
};

const createTabletStore = (db: Database): TabletStore => {
  db.run(`CREATE TABLE IF NOT EXISTS netthings_tablets (
    id TEXT PRIMARY KEY,
    first_seen INTEGER NOT NULL,
    last_seen INTEGER NOT NULL,
    version TEXT,
    label TEXT NOT NULL DEFAULT '',
    flags TEXT NOT NULL DEFAULT '[]'
  )`);
  // The health columns (REQ-HOUSE-058). A table of an older release has
  // no such columns: add them. Each one can be null, so the old rows stay.
  const cols = db
    .query<{ name: string }, []>('PRAGMA table_info(netthings_tablets)')
    .all()
    .map((c) => c.name);
  for (const [name, type] of [
    ['uptime_s', 'INTEGER'],
    ['panel_restarts', 'INTEGER'],
    ['last_restart_reason', 'TEXT'],
  ]) {
    if (!cols.includes(name)) {
      db.run(`ALTER TABLE netthings_tablets ADD COLUMN ${name} ${type}`);
    }
  }
  // A check-in with a health report writes the 3 values together. A
  // check-in with none keeps the last report.
  const insert = db.query(
    `INSERT INTO netthings_tablets
       (id, first_seen, last_seen, version, uptime_s, panel_restarts, last_restart_reason)
     VALUES (?1, ?2, ?2, ?3, ?4, ?5, ?6)
     ON CONFLICT (id) DO UPDATE SET
       last_seen = excluded.last_seen,
       version = COALESCE(excluded.version, version),
       uptime_s = COALESCE(excluded.uptime_s, uptime_s),
       panel_restarts = COALESCE(excluded.panel_restarts, panel_restarts),
       last_restart_reason = CASE WHEN excluded.uptime_s IS NULL
         THEN last_restart_reason ELSE excluded.last_restart_reason END
     WHERE last_seen < ?2 - ${TOUCH_EVERY_MS}
       OR version IS NOT COALESCE(excluded.version, version)
       OR excluded.uptime_s IS NOT NULL`,
  );
  const all = db.query<TabletRow, []>(
    'SELECT * FROM netthings_tablets ORDER BY id',
  );
  const one = db.query<TabletRow, [string]>(
    'SELECT * FROM netthings_tablets WHERE id = ?',
  );
  const setLabel = db.query(
    'UPDATE netthings_tablets SET label = ? WHERE id = ?',
  );
  const setFlags = db.query(
    'UPDATE netthings_tablets SET flags = ? WHERE id = ?',
  );

  const get = (id: string) => {
    const row = one.get(id);
    return row ? toTablet(row) : null;
  };

  return {
    checkIn: (id, version, now, health) => {
      insert.run(
        id,
        now,
        version,
        health?.uptimeS ?? null,
        health?.panelRestarts ?? null,
        health?.lastRestartReason ?? null,
      );
    },
    list: () => all.all().map(toTablet),
    get,
    update: (id, change) => {
      if (!one.get(id)) return false;
      if (change.label !== undefined) setLabel.run(change.label, id);
      if (change.flags !== undefined) {
        setFlags.run(JSON.stringify(change.flags), id);
      }
      return true;
    },
  };
};

export {
  createTabletStore,
  isTabletId,
  KNOWN_FLAGS,
  MAX_LABEL,
  parseHealth,
  TOUCH_EVERY_MS,
  validateFlags,
};
export type { Health, Tablet, TabletStore };
