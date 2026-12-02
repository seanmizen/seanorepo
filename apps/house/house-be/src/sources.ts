/**
 * The outside data on the dashboard: weather (Open-Meteo), the District
 * line status and the East Putney trains (TfL), and the Putney departures
 * (National Rail). Ported from the prototype (~/house-panel/server).
 *
 * All sources are free and need no key. The National Rail data comes from
 * the __NEXT_DATA__ JSON in the departures page, so it can stop when the
 * site changes. The Rail Data Marketplace feed is the next step.
 */

import type { FastifyBaseLogger } from 'fastify';
import type { Config } from './config';

type Line = {
  name: string;
  status: string;
  severity: number;
  reason: string | null;
};
type Departure = {
  sched: string;
  exp: string;
  dest: string;
  plat: string;
  status: string;
};
/** at: Unix seconds when the train is due. live: TfL tracks it. */
type TubeTrain = { at: number; live: boolean };
type TubeDir = {
  name: string;
  label: string;
  towards: string;
  trains: TubeTrain[];
};
type Tube = { station: string; dirs: TubeDir[] };
type Weather = {
  temp: number;
  feels: number;
  code: number;
  is_day: boolean;
  wind_kmh: number;
  hi: number;
  lo: number;
  rain_pct: number;
  sunrise: string;
  sunset: string;
};
type SourceName = 'line' | 'tube' | 'departures' | 'weather';

type Timetable = {
  horizon: number;
  days: Record<string, { t: number; dest: string }[]>;
};

// biome-ignore lint/suspicious/noExplicitAny: the TfL and National Rail JSON has no types.
type Json = any;

const TRANSIT_EVERY_MS = 60_000;
const WEATHER_EVERY_MS = 10 * 60_000;
const TIMETABLE_EVERY_MS = 6 * 3600_000;

const stationName = (s: string) =>
  s.replace(/ Underground Station$/, '').replace(/ \(.*\)$/, '');

const createSources = (
  config: Config,
  log: Pick<FastifyBaseLogger, 'warn'>,
  fetchFn: typeof fetch = fetch,
) => {
  const tz = config.timezone;
  const state = {
    line: null as Line | null,
    tube: null as Tube | null,
    departures: [] as Departure[],
    weather: null as Weather | null,
    /** When each source last gave good data (Unix seconds). */
    updated: {
      line: null,
      tube: null,
      departures: null,
      weather: null,
    } as Record<SourceName, number | null>,
  };
  const stamp = (k: SourceName) => {
    state.updated[k] = Math.floor(Date.now() / 1000);
  };
  let errors: string[] = [];

  const hhmm = (iso?: string | null) =>
    iso
      ? new Date(iso).toLocaleTimeString('en-GB', {
          hour: '2-digit',
          minute: '2-digit',
          timeZone: tz,
        })
      : '';

  const getJson = async (url: string): Promise<Json> => {
    const r = await fetchFn(url);
    if (!r.ok) throw new Error(`HTTP ${r.status}`);
    return r.json();
  };

  const refreshLine = async () => {
    try {
      const j = await getJson(
        `https://api.tfl.gov.uk/Line/${config.transit.line}/Status`,
      );
      const s = j[0]?.lineStatuses?.[0];
      state.line = {
        name: j[0]?.name ?? config.transit.line,
        status: s?.statusSeverityDescription ?? 'Unknown',
        severity: s?.statusSeverity ?? 0,
        reason: s?.reason ?? null,
      };
      if (s) stamp('line');
    } catch (e) {
      errors.push(`tfl: ${e}`);
    }
  };

  const refreshDepartures = async () => {
    try {
      const r = await fetchFn(
        `https://www.nationalrail.co.uk/live-trains/departures/${config.transit.station.slug}/`,
        { headers: { 'user-agent': 'Mozilla/5.0 house-panel' } },
      );
      const html = await r.text();
      const m = html.match(/<script id="__NEXT_DATA__"[^>]*>(.*?)<\/script>/s);
      if (!m) throw new Error(`no __NEXT_DATA__ (HTTP ${r.status})`);
      const next = JSON.parse(m[1]);
      const services =
        next?.props?.pageProps?.liveTrainsState?.queries?.[0]?.state?.data
          ?.pages?.[0]?.services;
      if (!Array.isArray(services)) {
        throw new Error('no services in __NEXT_DATA__');
      }
      // Keep up to 20: the booked times are the fallback when this feed
      // goes stale.
      state.departures = services.slice(0, 20).map((s: Json) => {
        const sched = hhmm(s.departureInfo?.scheduled);
        const exp = hhmm(s.departureInfo?.estimated);
        const raw = s.status?.status ?? 'Unknown';
        const status =
          raw === 'OnTime'
            ? 'On time'
            : raw === 'Cancelled'
              ? 'Cancelled'
              : exp && exp !== sched
                ? `Exp ${exp}`
                : raw;
        return {
          sched,
          exp,
          dest: s.destination?.[0]?.locationName ?? '',
          plat: s.platform ?? '',
          status,
        };
      });
      stamp('departures');
    } catch (e) {
      errors.push(`rail: ${e}`);
    }
  };

  // TfL predicts a train only when it runs. At East Putney, eastbound
  // trains start at Wimbledon (8 min away), so the live feed misses trains
  // that did not leave yet. The timetable fills that gap: past the live
  // horizon (the time from the origin to this stop), a timetabled train
  // shows unless a live train is within 2 min of it.
  const timetables = new Map<string, Timetable>();
  let timetableAt = 0;

  const refreshTimetables = async () => {
    if (Date.now() - timetableAt < TIMETABLE_EVERY_MS) return;
    const cfg = config.transit.tube;
    const raw: Record<string, Json> = {};
    for (const dir of ['inbound', 'outbound']) {
      raw[dir] = await getJson(
        `https://api.tfl.gov.uk/Line/${config.transit.line}/Timetable/${cfg.stop}?direction=${dir}`,
      );
    }
    for (const dir of ['inbound', 'outbound']) {
      const other =
        raw[dir === 'inbound' ? 'outbound' : 'inbound'].timetable.routes[0];
      // The nearest origin of this direction's trains is the nearest end of
      // the other direction.
      const horizon = Math.min(
        ...other.stationIntervals.map(
          (si: Json) => si.intervals.at(-1).timeToArrival,
        ),
      );
      const r = raw[dir].timetable.routes[0];
      const names = new Map<string, string>(
        raw[dir].stops.map((s: Json) => [s.id, stationName(s.name)]),
      );
      const destOf = new Map<string, string>(
        r.stationIntervals.map((si: Json) => [
          String(si.id),
          names.get(si.intervals.at(-1).stopId) ?? '',
        ]),
      );
      const days: Timetable['days'] = {};
      for (const sc of r.schedules) {
        days[sc.name] = sc.knownJourneys.map((k: Json) => ({
          t: Number(k.hour) * 60 + Number(k.minute),
          dest: destOf.get(String(k.intervalId)) ?? '',
        }));
      }
      timetables.set(dir, { horizon, days });
    }
    timetableAt = Date.now();
  };

  /** Timetabled departures for the next `hours` (at: Unix seconds). */
  const scheduled = (dir: string, hours = 3) => {
    const tt = timetables.get(dir);
    if (!tt) return [];
    const p = Object.fromEntries(
      new Intl.DateTimeFormat('en-GB', {
        timeZone: tz,
        weekday: 'short',
        hour: '2-digit',
        minute: '2-digit',
        second: '2-digit',
        hour12: false,
      })
        .formatToParts(Date.now())
        .map((x) => [x.type, x.value]),
    );
    const nowMin =
      Number(p.hour) * 60 + Number(p.minute) + Number(p.second) / 60;
    const day =
      p.weekday === 'Sun'
        ? 'Sunday'
        : p.weekday === 'Sat'
          ? 'Saturdays and Public Holidays'
          : 'Monday - Friday';
    const list = tt.days[day] ?? [];
    const nowS = Date.now() / 1000;
    // A day's journeys continue past midnight. Also take tomorrow's early
    // ones.
    return [...list, ...list.map((j) => ({ ...j, t: j.t + 1440 }))]
      .map((j) => ({ min: j.t - nowMin, dest: j.dest }))
      .filter((j) => j.min >= 0 && j.min <= hours * 60)
      .map((j) => ({
        min: Math.floor(j.min),
        at: Math.round(nowS + j.min * 60),
        dest: j.dest,
      }));
  };

  // The next trains at the tube stop, for each direction (from the
  // platform name, "Westbound - Platform 2"): live predictions merged with
  // the timetable.
  const refreshTube = async () => {
    const cfg = config.transit.tube;
    try {
      await refreshTimetables().catch((e) => errors.push(`timetable: ${e}`));
      const arr = (
        (await getJson(
          `https://api.tfl.gov.uk/StopPoint/${cfg.stop}/Arrivals`,
        )) as Json[]
      ).filter((a) => a.lineId === config.transit.line);
      const by = new Map<string, Json[]>();
      for (const name of Object.keys(cfg.timetable)) by.set(name, []);
      for (const a of arr) {
        const dir = String(a.platformName ?? '').split(' - ')[0] || 'Trains';
        const list = by.get(dir) ?? [];
        list.push(a);
        by.set(dir, list);
      }
      const nowS = Math.floor(Date.now() / 1000);
      state.tube = {
        station: cfg.name,
        dirs: [...by.entries()]
          .sort(([a], [b]) => a.localeCompare(b))
          .map(([name, list]) => {
            list.sort((a, b) => a.timeToStation - b.timeToStation);
            const live = list.map((a) => ({
              min: Math.floor(a.timeToStation / 60),
              at: nowS + a.timeToStation,
              live: true,
            }));
            const ttDir = cfg.timetable[name];
            const horizon = timetables.get(ttDir)?.horizon ?? Infinity;
            const sched = scheduled(ttDir);
            const gaps = sched
              .filter(
                (s) =>
                  s.min > horizon &&
                  !live.some((l) => Math.abs(l.min - s.min) <= 2),
              )
              .map((s) => ({ min: s.min, at: s.at, live: false }));
            const named = list.find(
              (a) => !/check front/i.test(a.destinationName ?? a.towards ?? ''),
            );
            const towards = named
              ? stationName(named.destinationName ?? named.towards ?? '')
              : (sched[0]?.dest ?? '');
            return {
              name,
              label: cfg.labels[name] ?? name,
              towards,
              trains: [...live, ...gaps]
                .sort((a, b) => a.at - b.at)
                .slice(0, cfg.per_direction)
                .map(({ at, live }) => ({ at, live })),
            };
          }),
      };
      stamp('tube');
    } catch (e) {
      errors.push(`tube: ${e}`);
    }
  };

  const refreshTransit = async () => {
    errors = [];
    await Promise.all([refreshLine(), refreshDepartures(), refreshTube()]);
    if (errors.length) log.warn(`transit: ${errors.join('; ')}`);
  };

  const refreshWeather = async () => {
    const w = config.weather;
    const q = new URLSearchParams({
      latitude: String(w.lat),
      longitude: String(w.lon),
      timezone: tz,
      forecast_days: '1',
      current:
        'temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m',
      daily:
        'temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset',
    });
    try {
      const j = await getJson(`https://api.open-meteo.com/v1/forecast?${q}`);
      const c = j.current;
      const d = j.daily;
      state.weather = {
        temp: c.temperature_2m,
        feels: c.apparent_temperature,
        code: c.weather_code,
        is_day: c.is_day === 1,
        wind_kmh: Math.round(c.wind_speed_10m),
        hi: d.temperature_2m_max[0],
        lo: d.temperature_2m_min[0],
        rain_pct: d.precipitation_probability_max[0] ?? 0,
        sunrise: String(d.sunrise[0]).slice(11, 16),
        sunset: String(d.sunset[0]).slice(11, 16),
      };
      stamp('weather');
    } catch (e) {
      log.warn(`weather: ${e}`);
    }
  };

  const timers: ReturnType<typeof setInterval>[] = [];

  return {
    state,
    /** The timetable for a tube direction name ("Westbound"). */
    schedule: (dirName: string) =>
      scheduled(config.transit.tube.timetable[dirName] ?? '').map((x) => x.at),
    start: () => {
      void refreshTransit();
      void refreshWeather();
      timers.push(setInterval(refreshTransit, TRANSIT_EVERY_MS));
      timers.push(setInterval(refreshWeather, WEATHER_EVERY_MS));
    },
    stop: () => {
      for (const t of timers) clearInterval(t);
    },
  };
};

type Sources = ReturnType<typeof createSources>;

export { createSources };
export type { Sources };
