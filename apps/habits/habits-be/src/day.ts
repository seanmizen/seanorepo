/**
 * One day of the log, and its check. The frontend has the same type in
 * apps/habits/src/day.ts.
 */

const GROUPS = ['Chest', 'Core', 'Push', 'Pull', 'Legs', 'CrossFit'] as const;
const LIFTS = ['bench', 'squat', 'deadlift'] as const;

type Group = (typeof GROUPS)[number];
type Lift = (typeof LIFTS)[number];
type Ticks = { am: boolean; pm: boolean };

type Day = {
  /** rest: the user chose not to train that day. It counts as an entry. */
  gym: { minutes: number; groups: Group[]; rest: boolean };
  /** A 1RM attempt in kg, only on a day with an attempt. Null: none. */
  oneRepMax: Record<Lift, number | null>;
  runKm: number;
  /** A rest day for running. It counts as an entry. */
  runRest: boolean;
  minoxidil: Ticks;
  floss: Ticks;
  creatineScoops: number;
  /** Practice time in minutes. */
  guitarMinutes: number;
  singingMinutes: number;
  /**
   * The user touched the day: changed any value, even back to nothing, or
   * dismissed its reminder (REQ-HABITS-010). Like "dirty" on a form. An
   * acknowledged day gets no reminder. It does not change the colour.
   */
  acknowledged: boolean;
};

const emptyDay = (): Day => ({
  gym: { minutes: 0, groups: [], rest: false },
  oneRepMax: { bench: null, squat: null, deadlift: null },
  runKm: 0,
  runRest: false,
  minoxidil: { am: false, pm: false },
  floss: { am: false, pm: false },
  creatineScoops: 0,
  guitarMinutes: 0,
  singingMinutes: 0,
  acknowledged: false,
});

const DATE = /^\d{4}-\d{2}-\d{2}$/;

/** True for a real calendar date in the form YYYY-MM-DD. */
const isDate = (s: unknown): s is string => {
  if (typeof s !== 'string' || !DATE.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
};

const isObj = (v: unknown): v is Record<string, unknown> =>
  typeof v === 'object' && v !== null && !Array.isArray(v);

const num = (v: unknown, max: number): number | null =>
  typeof v === 'number' && Number.isFinite(v) && v >= 0 && v <= max ? v : null;

const ticks = (v: unknown): Ticks | null =>
  isObj(v) && typeof v.am === 'boolean' && typeof v.pm === 'boolean'
    ? { am: v.am, pm: v.pm }
    : null;

/** The day in `v`, or null when a field is missing or out of range. */
const parseDay = (v: unknown): Day | null => {
  if (!isObj(v) || !isObj(v.gym) || !isObj(v.oneRepMax)) return null;
  const minutes = num(v.gym.minutes, 24 * 60);
  const groupsIn = v.gym.groups;
  if (minutes === null || !Array.isArray(groupsIn)) return null;
  if (!groupsIn.every((g) => GROUPS.includes(g as Group))) return null;
  const groups = GROUPS.filter((g) => groupsIn.includes(g));
  // A day saved before the rest flags has none: it means no rest.
  const rest = v.gym.rest ?? false;
  const runRest = v.runRest ?? false;
  if (typeof rest !== 'boolean' || typeof runRest !== 'boolean') return null;
  const oneRepMax = emptyDay().oneRepMax;
  for (const lift of LIFTS) {
    const kg = v.oneRepMax[lift];
    if (kg === null || kg === undefined) continue;
    const n = num(kg, 1000);
    if (n === null) return null;
    oneRepMax[lift] = n;
  }
  const runKm = num(v.runKm, 500);
  const creatineScoops = num(v.creatineScoops, 50);
  const minoxidil = ticks(v.minoxidil);
  const floss = ticks(v.floss);
  if (runKm === null || creatineScoops === null || !minoxidil || !floss) {
    return null;
  }
  if (!Number.isInteger(creatineScoops)) return null;
  // A day saved before guitar and singing has neither: it means 0.
  const guitarMinutes = num(v.guitarMinutes ?? 0, 24 * 60);
  const singingMinutes = num(v.singingMinutes ?? 0, 24 * 60);
  if (guitarMinutes === null || singingMinutes === null) return null;
  // A day saved before the flag: not acknowledged.
  const acknowledged = v.acknowledged ?? false;
  if (typeof acknowledged !== 'boolean') return null;
  return {
    gym: { minutes, groups, rest },
    oneRepMax,
    runKm,
    runRest,
    minoxidil,
    floss,
    creatineScoops,
    guitarMinutes,
    singingMinutes,
    acknowledged,
  };
};

type DayStatus = 'full' | 'partial' | 'rest' | 'empty';

/**
 * The colour of the day (REQ-HABITS-004). The frontend has the same rule in
 * apps/habits/src/day.ts (dayStatus). The feed sends it, so that a follower
 * sees the colour and not the private habits.
 */
const dayStatus = (d: Day): DayStatus => {
  const trained = d.gym.minutes > 0 || d.gym.groups.length > 0 || d.runKm > 0;
  const any =
    trained ||
    d.minoxidil.am ||
    d.minoxidil.pm ||
    d.floss.am ||
    d.floss.pm ||
    d.creatineScoops > 0 ||
    d.guitarMinutes > 0 ||
    d.singingMinutes > 0 ||
    LIFTS.some((l) => d.oneRepMax[l] !== null);
  // A rest day is a choice. An empty day has no entry (REQ-HABITS-016).
  if (!any) return d.gym.rest || d.runRest ? 'rest' : 'empty';
  const all =
    trained &&
    d.minoxidil.am &&
    d.minoxidil.pm &&
    d.floss.am &&
    d.floss.pm &&
    d.creatineScoops > 0;
  return all ? 'full' : 'partial';
};

/**
 * The part of a day that followers can see (REQ-HABITS-008): training,
 * practice and the colour. Minoxidil, flossing and creatine stay private.
 */
type SharedDay = {
  gym: Day['gym'];
  oneRepMax: Day['oneRepMax'];
  runKm: number;
  runRest: boolean;
  guitarMinutes: number;
  singingMinutes: number;
  status: DayStatus;
};

const sharedDay = (d: Day): SharedDay => ({
  gym: d.gym,
  oneRepMax: d.oneRepMax,
  runKm: d.runKm,
  runRest: d.runRest,
  guitarMinutes: d.guitarMinutes,
  singingMinutes: d.singingMinutes,
  status: dayStatus(d),
});

export { dayStatus, emptyDay, GROUPS, isDate, LIFTS, parseDay, sharedDay };
export type { Day, DayStatus, Group, Lift, SharedDay, Ticks };
