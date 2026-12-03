/**
 * The JSON of GET /api/house/dashboard: everything the panel draws, in one
 * response. The Zig view reads it (apps/house/panel/src/model.zig), so a
 * change to the shape needs a change there too.
 */

import {
  type Config,
  isMetric,
  METRICS,
  type Metric,
  PANEL_METRICS,
} from './config';
import type { ReadingStore } from './readings';
import type { Sources } from './sources';

type DashboardDeps = {
  config: Config;
  /** The real readings. */
  readings: ReadingStore;
  /**
   * The mock readings, or null when mock mode is off. A room with no real
   * reading in the history window shows the mock data (REQ-HOUSE-008).
   */
  mock: ReadingStore | null;
  sources: Pick<Sources, 'state' | 'schedule'> | null;
};

type Room = {
  id: string;
  name: string;
  /** True when the room shows mock data. */
  mock: boolean;
  metrics: {
    metric: Metric;
    label: string;
    unit: string;
    decimals: number;
    now: number | null;
    age_s: number | null;
    series: (number | null)[];
  }[];
};

const round = (v: number, decimals: number) =>
  Math.round(v * 10 ** decimals) / 10 ** decimals;

const localParts = (t: number, timeZone: string) => {
  const f = new Intl.DateTimeFormat('en-GB', {
    timeZone,
    weekday: 'short',
    day: 'numeric',
    month: 'short',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  });
  const p = Object.fromEntries(
    f.formatToParts(t).map((x) => [x.type, x.value]),
  );
  const local = Date.UTC(2000, 0, 1, Number(p.hour), Number(p.minute));
  const d = new Date(t);
  const utc = Date.UTC(2000, 0, 1, d.getUTCHours(), d.getUTCMinutes());
  let offset = Math.round((local - utc) / 60_000);
  if (offset > 720) offset -= 1440;
  if (offset < -720) offset += 1440;
  return { date: `${p.weekday} ${p.day} ${p.month}`, offset_min: offset };
};

/**
 * The part of the dashboard that is the same for each house in the area:
 * the time, the weather and the trains. It needs no token, so a neighbour's
 * tablet can show it with no pairing (REQ-HOUSE-009).
 */
const buildPublic = (
  { config, sources }: Pick<DashboardDeps, 'config' | 'sources'>,
  now: number,
) => {
  const lp = localParts(now, config.timezone);
  const s = sources?.state;
  const tube = s?.tube;
  return {
    now: Math.floor(now / 1000),
    tz_offset_min: lp.offset_min,
    date: lp.date,
    history_hours: config.history.hours,
    rooms: [] as Room[],
    weather: s?.weather ? { ...s.weather, updated: s.updated.weather } : null,
    transit: {
      line_updated: s?.updated.line ?? null,
      tube_updated: s?.updated.tube ?? null,
      departures_updated: s?.updated.departures ?? null,
      line: s?.line ?? null,
      // The timetable goes with each direction: when the live feed is
      // stale, the panel shows the timetable.
      tube: tube
        ? {
            ...tube,
            dirs: tube.dirs.map((d) => ({
              ...d,
              schedule: (sources?.schedule(d.name) ?? []).slice(0, 40),
            })),
          }
        : null,
      station: config.transit.station.name,
      departures: s?.departures ?? [],
    },
  };
};

/** The public part, and the rooms of the house (REQ-HOUSE-005). */
const buildDashboard = (deps: DashboardDeps, now: number) => {
  const { config, readings, mock } = deps;
  const house = config.house;
  const start = now - config.history.hours * 3600_000;

  const series = (store: ReadingStore, room: string, metric: Metric) => {
    const key = { house, room, metric };
    const d = METRICS[metric].decimals;
    const last = store.latest(key);
    return {
      metric,
      label: METRICS[metric].label,
      unit: METRICS[metric].unit,
      decimals: d,
      now: last ? round(last.v, d) : null,
      age_s: last ? Math.round((now - last.t) / 1000) : null,
      series: store
        .series(key, start, now, config.history.points)
        .map((v) => (v === null ? null : round(v, d))),
    };
  };

  return {
    ...buildPublic(deps, now),
    rooms: config.rooms.map((r): Room => {
      const store =
        mock && !readings.hasSince(house, r.id, start) ? mock : readings;
      return {
        id: r.id,
        name: r.name,
        mock: store === mock,
        // The panel's set only. The web dashboard reads all the metrics
        // from the admin routes (REQ-HOUSE-014).
        metrics: r.metrics
          .filter((m) => PANEL_METRICS.includes(m))
          .map((m) => series(store, r.id, m)),
      };
    }),
  };
};

/**
 * The real readings, or the mock readings when mock mode is on and the room
 * has no real reading in the history window (REQ-HOUSE-008).
 */
const storeFor = (deps: DashboardDeps, room: string, now: number) => {
  const { config, readings, mock } = deps;
  const start = now - config.history.hours * 3600_000;
  return mock && !readings.hasSince(config.house, room, start)
    ? mock
    : readings;
};

/** The metric names, labels and units, for the web dashboard. */
const metricInfo = (m: Metric) => ({ metric: m, ...METRICS[m] });

/**
 * Each room with all its metrics: the metrics in config.json and each
 * other known metric that has readings (REQ-HOUSE-014). For the web
 * dashboard.
 */
const buildRooms = (deps: DashboardDeps, now: number) => {
  const house = deps.config.house;
  return deps.config.rooms.map((r) => {
    const store = storeFor(deps, r.id, now);
    const stored = store.metrics(house, r.id).filter(isMetric);
    const all = [...new Set([...r.metrics, ...stored])];
    return {
      id: r.id,
      name: r.name,
      mock: store === deps.mock,
      metrics: all.map((m) => {
        const last = store.latest({ house, room: r.id, metric: m });
        const d = METRICS[m].decimals;
        return {
          ...metricInfo(m),
          now: last ? round(last.v, d) : null,
          t: last?.t ?? null,
        };
      }),
    };
  });
};

/** The most points of one readings answer. */
const MAX_POINTS = 2000;

/**
 * The mean of each metric of a room in `points` equal steps from `from` to
 * `to` (ms). A step with no data is null.
 */
const buildReadings = (
  deps: DashboardDeps,
  room: { id: string; metrics: Metric[] },
  from: number,
  to: number,
  points: number,
  now: number,
) => {
  const house = deps.config.house;
  const store = storeFor(deps, room.id, now);
  const stored = store.metrics(house, room.id).filter(isMetric);
  const all = [...new Set([...room.metrics, ...stored])];
  const step = Math.floor((to - from) / points);
  return {
    room: room.id,
    mock: store === deps.mock,
    from,
    to,
    step,
    times: Array.from({ length: points }, (_, i) => from + i * step),
    metrics: all.map((m) => ({
      ...metricInfo(m),
      values: store
        .series({ house, room: room.id, metric: m }, from, to, points)
        .map((v) => (v === null ? null : round(v, METRICS[m].decimals))),
    })),
  };
};

export { buildDashboard, buildPublic, buildReadings, buildRooms, MAX_POINTS };
export type { DashboardDeps };
