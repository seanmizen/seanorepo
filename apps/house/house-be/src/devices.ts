import type { Database } from 'bun:sqlite';
import { createHash, randomBytes, randomInt } from 'node:crypto';

/** A sensor posts readings for one room. A kiosk reads the dashboard. */
type Role = 'sensor' | 'kiosk';

const isRole = (s: unknown): s is Role => s === 'sensor' || s === 'kiosk';

type Device = {
  id: number;
  house: string;
  role: Role;
  /** The room of a sensor. Null for a kiosk. */
  room: string | null;
  name: string;
  createdAt: number;
  lastSeen: number | null;
  lastIp: string | null;
  /** The image version that a tablet sent to /hello (REQ-HOUSE-026). */
  imageVersion: string | null;
  revokedAt: number | null;
};

type NewDevice = {
  house: string;
  role: Role;
  room: string | null;
  name: string;
};

type PairingCode = NewDevice & { code: string; expiresAt: number };

/** A pairing code works once, for this long (REQ-HOUSE-006). */
const PAIRING_TTL_MS = 15 * 60_000;
/** last_seen is written at most once in this time for each device. */
const TOUCH_EVERY_MS = 60_000;

// No 0/O, 1/I/L: a person reads the code from one screen and types it on
// another.
const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const CODE_LENGTH = 8;

/** SHA-256, hex. The tokens and codes are random, so no salt is needed. */
const hash = (secret: string) =>
  createHash('sha256').update(secret).digest('hex');

/** A long-lived device token: 32 random bytes (REQ-HOUSE-004). */
const newToken = () => `hd_${randomBytes(32).toString('base64url')}`;

const newCode = () => {
  let s = '';
  for (let i = 0; i < CODE_LENGTH; i++) {
    s += CODE_ALPHABET[randomInt(CODE_ALPHABET.length)];
  }
  return `${s.slice(0, 4)}-${s.slice(4)}`;
};

/** Upper case, without the dash or spaces, so "abcd efgh" also works. */
const normalizeCode = (code: string) =>
  code.toUpperCase().replace(/[^A-Z0-9]/g, '');

type DeviceRow = {
  id: number;
  house: string;
  role: Role;
  room: string | null;
  name: string;
  created_at: number;
  last_seen: number | null;
  last_ip: string | null;
  image_version: string | null;
  revoked_at: number | null;
};

const toDevice = (r: DeviceRow): Device => ({
  id: r.id,
  house: r.house,
  role: r.role,
  room: r.room,
  name: r.name,
  createdAt: r.created_at,
  lastSeen: r.last_seen,
  lastIp: r.last_ip,
  imageVersion: r.image_version,
  revokedAt: r.revoked_at,
});

type DeviceStore = {
  createPairingCode: (input: NewDevice, now: number) => PairingCode;
  /**
   * Exchanges a pairing code for a new device and its token. Returns null
   * when the code does not exist, is used, or is too old.
   */
  redeem: (
    code: string,
    now: number,
  ) => { device: Device; token: string } | null;
  /** The device for a token. Null when the token is unknown or revoked. */
  byToken: (token: string) => Device | null;
  /** last_seen, and the LAN address and image version when given. */
  touch: (id: number, now: number, ip?: string, version?: string) => void;
  list: (house: string) => Device[];
  /** Returns false when the device does not exist in the house. */
  revoke: (house: string, id: number, now: number) => boolean;
};

const createDeviceStore = (db: Database): DeviceStore => {
  db.run(`CREATE TABLE IF NOT EXISTS devices (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    house TEXT NOT NULL,
    role TEXT NOT NULL CHECK (role IN ('sensor', 'kiosk')),
    room TEXT,
    name TEXT NOT NULL,
    token_hash TEXT NOT NULL UNIQUE,
    created_at INTEGER NOT NULL,
    last_seen INTEGER,
    last_ip TEXT,
    revoked_at INTEGER
  )`);
  // A database from before the image version gets the column.
  const cols = db
    .query<{ name: string }, []>('PRAGMA table_info(devices)')
    .all()
    .map((c) => c.name);
  if (!cols.includes('image_version')) {
    db.run('ALTER TABLE devices ADD COLUMN image_version TEXT');
  }
  db.run(`CREATE TABLE IF NOT EXISTS pairing_codes (
    code_hash TEXT PRIMARY KEY,
    house TEXT NOT NULL,
    role TEXT NOT NULL CHECK (role IN ('sensor', 'kiosk')),
    room TEXT,
    name TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL,
    used_at INTEGER,
    device_id INTEGER REFERENCES devices (id)
  )`);

  const insertCode = db.query(
    `INSERT INTO pairing_codes (code_hash, house, role, room, name, created_at, expires_at)
     VALUES (?, ?, ?, ?, ?, ?, ?)`,
  );
  const findCode = db.query<
    { house: string; role: Role; room: string | null; name: string },
    [string, number]
  >(
    `SELECT house, role, room, name FROM pairing_codes
     WHERE code_hash = ? AND used_at IS NULL AND expires_at > ?`,
  );
  const useCode = db.query(
    'UPDATE pairing_codes SET used_at = ?, device_id = ? WHERE code_hash = ?',
  );
  const insertDevice = db.query<
    DeviceRow,
    [string, Role, string | null, string, string, number]
  >(
    `INSERT INTO devices (house, role, room, name, token_hash, created_at)
     VALUES (?, ?, ?, ?, ?, ?) RETURNING *`,
  );
  const findToken = db.query<DeviceRow, [string]>(
    'SELECT * FROM devices WHERE token_hash = ? AND revoked_at IS NULL',
  );
  const touchSeen = db.query(
    'UPDATE devices SET last_seen = ? WHERE id = ? AND (last_seen IS NULL OR last_seen < ?)',
  );
  const touchHello = db.query(
    `UPDATE devices SET last_seen = ?, last_ip = COALESCE(?, last_ip),
     image_version = COALESCE(?, image_version) WHERE id = ?`,
  );
  const listQuery = db.query<DeviceRow, [string]>(
    'SELECT * FROM devices WHERE house = ? ORDER BY id',
  );
  const revokeQuery = db.query(
    'UPDATE devices SET revoked_at = ? WHERE house = ? AND id = ? AND revoked_at IS NULL',
  );
  const exists = db.query<{ one: number }, [string, number]>(
    'SELECT 1 AS one FROM devices WHERE house = ? AND id = ?',
  );

  const redeem = db.transaction((code: string, now: number) => {
    const codeHash = hash(normalizeCode(code));
    const pending = findCode.get(codeHash, now);
    if (!pending) return null;
    const token = newToken();
    const row = insertDevice.get(
      pending.house,
      pending.role,
      pending.room,
      pending.name,
      hash(token),
      now,
    );
    if (!row) throw new Error('INSERT INTO devices returned no row');
    useCode.run(now, row.id, codeHash);
    return { device: toDevice(row), token };
  });

  return {
    createPairingCode: (input, now) => {
      const code = newCode();
      const expiresAt = now + PAIRING_TTL_MS;
      insertCode.run(
        hash(normalizeCode(code)),
        input.house,
        input.role,
        input.role === 'sensor' ? input.room : null,
        input.name,
        now,
        expiresAt,
      );
      return { ...input, code, expiresAt };
    },
    redeem: (code, now) => redeem(code, now),
    byToken: (token) => {
      const row = findToken.get(hash(token));
      return row ? toDevice(row) : null;
    },
    touch: (id, now, ip, version) => {
      if (ip || version) touchHello.run(now, ip ?? null, version ?? null, id);
      else touchSeen.run(now, id, now - TOUCH_EVERY_MS);
    },
    list: (house) => listQuery.all(house).map(toDevice),
    revoke: (house, id, now) => {
      if (!exists.get(house, id)) return false;
      revokeQuery.run(now, house, id);
      return true;
    },
  };
};

export { createDeviceStore, isRole, normalizeCode, PAIRING_TTL_MS };
export type { Device, DeviceStore, NewDevice, PairingCode, Role };
