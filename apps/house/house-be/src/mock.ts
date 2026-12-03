/**
 * Mock room readings, for the time before the sensors exist
 * (REQ-HOUSE-008). Ported from the prototype (~/house-panel/server).
 * The values follow the day, with more CO2, VOC and dust in the evening.
 */

import type { Metric, Room } from './config';
import type { ReadingStore } from './readings';

/** One mock reading for each room and metric, this often. */
const MOCK_TICK_MS = 60_000;
/** The step of the history that the mock makes at start. */
const BACKFILL_STEP_MS = 5 * 60_000;

const WALK_STEP: Record<Metric, number> = {
  temp: 0.25,
  humidity: 1.2,
  co2: 40,
  voc: 6,
  nox: 2,
  pm1: 4,
  pm25: 6,
  pm4: 6,
  pm10: 6,
  hcho: 3,
};

const seedOf = (room: string) =>
  [...room].reduce((a, c) => a + c.charCodeAt(0), 0);

const mockBase = (metric: Metric, t: number, seed: number): number => {
  const day = (t / 86_400_000) * 2 * Math.PI;
  const hour = new Date(t).getHours();
  const noise =
    (Math.sin(t / 97_000 + seed) + Math.sin(t / 311_000 + seed * 3)) * 0.5;
  const evening = hour >= 18 && hour <= 23 ? 1 : 0;
  switch (metric) {
    case 'temp':
      return (
        18.5 +
        (seed % 4) * 0.6 +
        (1.2 + (seed % 3) * 0.6) * Math.sin(day - 2 + seed) +
        (hour >= 7 && hour < 9 ? 0.8 : 0) +
        0.3 * noise
      );
    case 'humidity':
      return 48 + (seed % 7) * 2 + 8 * Math.sin(day + 1 + seed) + 2 * noise;
    case 'co2':
      return (
        520 + 650 * evening * (0.6 + 0.4 * Math.sin(t / 1_800_000)) + 60 * noise
      );
    case 'voc':
      // An index: 100 is the mean of the last 24 h (REQ-HOUSE-014).
      return 100 + 90 * evening + 25 * noise;
    case 'nox':
      // An index: 1 is clean air, and cooking makes it go up.
      return Math.max(
        1,
        1 + 40 * evening * Math.max(0, Math.sin(t / 1_500_000)) + 2 * noise,
      );
    case 'hcho':
      return Math.max(1, 15 + 10 * evening + 3 * noise);
    case 'pm1':
      return Math.max(
        1,
        4 + 6 * evening * Math.max(0, Math.sin(t / 2_400_000)) + 1.5 * noise,
      );
    case 'pm4':
      return Math.max(
        1,
        8 + 10 * evening * Math.max(0, Math.sin(t / 2_400_000)) + 2.5 * noise,
      );
    case 'pm25':
      return Math.max(
        1,
        6 + 9 * evening * Math.max(0, Math.sin(t / 2_400_000)) + 2 * noise,
      );
    case 'pm10':
      return Math.max(
        1,
        10 + 12 * evening * Math.max(0, Math.sin(t / 2_400_000)) + 3 * noise,
      );
  }
};

type Mock = {
  /** Adds one reading for each room and metric at time `t`. */
  tick: (t: number) => void;
  /** Adds readings from `from` to `to`, one each 5 minutes. */
  backfill: (from: number, to: number) => void;
};

const createMock = (
  store: ReadingStore,
  house: string,
  rooms: Room[],
  random: () => number = Math.random,
): Mock => {
  const walks = new Map<string, number>();
  const walk = (key: string, step: number, pull: number) => {
    const v = walks.get(key) ?? 0;
    const next = v * (1 - pull) + (random() - 0.5) * step;
    walks.set(key, next);
    return next;
  };

  const value = (room: string, metric: Metric, t: number) => {
    const v =
      mockBase(metric, t, seedOf(room)) +
      walk(`${room}/${metric}`, WALK_STEP[metric], 0.04);
    if (metric === 'temp') return v;
    if (metric === 'voc' || metric === 'nox') {
      return Math.min(500, Math.max(1, v));
    }
    return Math.max(metric === 'humidity' ? 5 : 1, v);
  };

  const tick = (t: number) => {
    for (const room of rooms) {
      for (const metric of room.metrics) {
        store.add(
          { house, room: room.id, metric },
          value(room.id, metric, t),
          t,
        );
      }
    }
  };

  return {
    tick,
    backfill: (from, to) => {
      for (let t = from; t <= to; t += BACKFILL_STEP_MS) tick(t);
    },
  };
};

export { createMock, MOCK_TICK_MS };
export type { Mock };
