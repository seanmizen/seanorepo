/**
 * The JSON of GET /api/house/dashboard: everything the panel draws, in one
 * response. The Zig view reads it (apps/house/panel/src/model.zig), so a
 * change to the shape needs a change there too.
 */

import { type Config, METRICS, type Metric } from './config';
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
        metrics: r.metrics.map((m) => series(store, r.id, m)),
      };
    }),
  };
};

export { buildDashboard, buildPublic };
export type { DashboardDeps };
