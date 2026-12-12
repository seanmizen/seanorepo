import { useCallback, useEffect, useState } from 'react';

/** One metric of a room, with its latest value (GET /admin/rooms). */
type RoomMetric = {
  metric: string;
  label: string;
  unit: string;
  decimals: number;
  about: string;
  now: number | null;
  /** When the latest value was read (ms). */
  t: number | null;
};

type Room = { id: string; name: string; mock: boolean; metrics: RoomMetric[] };

/** The readings of one room over a time range (GET /admin/readings). */
type Readings = {
  room: string;
  mock: boolean;
  from: number;
  to: number;
  step: number;
  times: number[];
  metrics: (Omit<RoomMetric, 'now' | 't'> & { values: (number | null)[] })[];
};

type Device = {
  id: number;
  role: 'sensor' | 'kiosk';
  room: string | null;
  name: string;
  createdAt: number;
  lastSeen: number | null;
  lastIp: string | null;
  /** The netthings image version that a tablet sent (REQ-HOUSE-026). */
  imageVersion: string | null;
  revokedAt: number | null;
};

/** A netthings tablet that checked in (REQ-HOUSE-028). */
type Tablet = {
  /** 4 hex digits: the end of the name netthings-<id>. */
  id: string;
  firstSeen: number;
  lastSeen: number;
  version: string | null;
  label: string;
  /** REQ-HOUSE-029. */
  flags: string[];
  /** The health report of the last check-in (REQ-HOUSE-058). Null: the
   * image sends none. */
  health: {
    uptimeS: number;
    panelRestarts: number;
    lastRestartReason: string | null;
  } | null;
};

/** A flag that the panel knows, and what it does. */
type KnownFlag = { name: string; about: string };

type Pairing = {
  code: string;
  role: string;
  name: string;
  room: string | null;
  expiresAt: number;
};

/**
 * Sends a request to an admin route. Cloudflare Access adds the JWT
 * (REQ-HOUSE-007).
 */
const admin = async <T>(path: string, body?: unknown): Promise<T> => {
  const res = await fetch(`/api/house/admin${path}`, {
    method: body === undefined ? 'GET' : 'POST',
    headers: body === undefined ? {} : { 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
    cache: 'no-store',
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(json.error ?? `HTTP ${res.status}`);
  return json as T;
};

const message = (e: unknown) => String(e instanceof Error ? e.message : e);

/**
 * GETs an admin route, and again each `everyMs`. A new `path` loads again.
 * Null `path`: no request.
 */
const useAdmin = <T>(path: string | null, everyMs = 60_000) => {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  const load = useCallback(async () => {
    if (path === null) return;
    setLoading(true);
    try {
      setData(await admin<T>(path));
      setError(null);
    } catch (e) {
      setError(message(e));
    } finally {
      setLoading(false);
    }
  }, [path]);

  useEffect(() => {
    void load();
    const t = setInterval(() => void load(), everyMs);
    return () => clearInterval(t);
  }, [load, everyMs]);

  return { data, error, loading, reload: load };
};

const when = (t: number | null) =>
  t
    ? new Date(t).toLocaleString('en-GB', {
        dateStyle: 'medium',
        timeStyle: 'short',
      })
    : 'never';

const fmt = (v: number | null, decimals: number) =>
  v === null ? '--' : v.toFixed(decimals);

/** The colour of each metric: the same as on the panel (view.zig). */
const METRIC_COLOR: Record<string, string> = {
  temp: '#ff9e3d',
  humidity: '#4fb3ff',
  co2: '#a78bfa',
  voc: '#2dd4bf',
  nox: '#facc15',
  pm1: '#fb7185',
  pm25: '#f472b6',
  pm4: '#e879f9',
  pm10: '#d6b98c',
  hcho: '#94e2a0',
};

export { admin, fmt, message, METRIC_COLOR, useAdmin, when };
export type { Device, KnownFlag, Pairing, Readings, Room, RoomMetric, Tablet };
