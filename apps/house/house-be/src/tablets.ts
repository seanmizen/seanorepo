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

type TabletRow = {
  id: string;
  first_seen: number;
  last_seen: number;
  version: string | null;
  label: string;
  flags: string;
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
});

type TabletStore = {
  /** A check-in: a new id is added, a known id gets the time and version. */
  checkIn: (id: string, version: string | null, now: number) => void;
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
  const insert = db.query(
    `INSERT INTO netthings_tablets (id, first_seen, last_seen, version)
     VALUES (?1, ?2, ?2, ?3)
     ON CONFLICT (id) DO UPDATE SET
       last_seen = excluded.last_seen,
       version = COALESCE(excluded.version, version)
     WHERE last_seen < ?2 - ${TOUCH_EVERY_MS}
       OR version IS NOT COALESCE(excluded.version, version)`,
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
    checkIn: (id, version, now) => {
      insert.run(id, now, version);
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
  TOUCH_EVERY_MS,
  validateFlags,
};
export type { Tablet, TabletStore };
