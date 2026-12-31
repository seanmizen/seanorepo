/**
 * What a habit is, what an entry is, and the colour rules. The page imports
 * this file too, so the two sides have one rule (REQ-HABITS-017). It uses no
 * Bun, Node or browser API.
 */

/** Did it, or did not. */
type CheckField = { id: string; label: string; kind: 'check'; extra: boolean };
/** An amount. `step`: what one tap adds. `goal`: partly done below it. */
type NumberField = {
  id: string;
  label: string;
  kind: 'number';
  unit: string;
  step: number;
  goal: number | null;
  extra: boolean;
};
/** Some of the options, for example muscle groups. */
type ChoiceField = {
  id: string;
  label: string;
  kind: 'choice';
  options: string[];
  extra: boolean;
};
/** `extra`: the user can log it, and it does not make the habit done. */
type Field = CheckField | NumberField | ChoiceField;

type Spec = {
  fields: Field[];
  /** Which of the fields make the habit done. */
  need: 'all' | 'any';
  /** The user can log a rest day. */
  rest: boolean;
  /** The goal is this many days each week, 1 to 6. No value: each day. */
  week?: number;
};

/**
 * needed: a green day has it. either: a green day has one or more of these
 * (gym or run). bonus: it does not change green.
 */
type Role = 'needed' | 'either' | 'bonus';
const ROLES: Role[] = ['needed', 'either', 'bonus'];

type Value = boolean | number | string[];
/** One habit on one day. A field with no value is not in `values`. */
type Entry = { rest: boolean; values: Record<string, Value> };

type HabitState = 'done' | 'partial' | 'rest' | 'none';
type DayStatus = 'full' | 'partial' | 'rest' | 'empty';

/** The part of a habit that the colour of a day needs. */
type Rule = {
  slug: string;
  spec: Spec;
  role: Role;
  /** YYYY-MM-DD, or null: always. The day it was added. */
  addedOn: string | null;
  /** The first day without the habit, or null. */
  removedOn: string | null;
};

const LIMITS = {
  name: 40,
  label: 30,
  unit: 12,
  option: 24,
  options: 20,
  fields: 8,
  number: 1_000_000,
  week: 6,
};

const emptyEntry = (): Entry => ({ rest: false, values: {} });

const hasValue = (v: Value | undefined) =>
  Array.isArray(v) ? v.length > 0 : typeof v === 'number' ? v > 0 : v === true;

const isEmptyEntry = (e: Entry | undefined) =>
  !e || (!e.rest && !Object.values(e.values).some(hasValue));

const fieldState = (
  f: Field,
  v: Value | undefined,
): 'done' | 'partial' | 'none' => {
  if (!hasValue(v)) return 'none';
  if (f.kind === 'number' && f.goal !== null && (v as number) < f.goal)
    return 'partial';
  return 'done';
};

/** The state of one habit on one day. An entry with only an extra field is partial. */
const habitState = (spec: Spec, e: Entry | undefined): HabitState => {
  if (!e || isEmptyEntry(e)) return 'none';
  const states = spec.fields
    .filter((f) => !f.extra)
    .map((f) => fieldState(f, e.values[f.id]));
  const done =
    spec.need === 'all'
      ? states.length > 0 && states.every((s) => s === 'done')
      : states.includes('done');
  if (done) return 'done';
  if (Object.values(e.values).some(hasValue)) return 'partial';
  return 'rest';
};

const isActive = (h: Pick<Rule, 'addedOn' | 'removedOn'>, date: string) =>
  (h.addedOn === null || h.addedOn <= date) &&
  (h.removedOn === null || date < h.removedOn);

/**
 * The colour of a day (REQ-HABITS-004). Full: each needed habit is done or
 * at rest, one or more of the `either` habits is done, and something is
 * done. When the user has only bonus habits, one of them is sufficient.
 * Rest: only rest entries. Empty: no entry. A habit counts from the day it
 * was added to the day it was removed, so a change does not make old days
 * yellow. A habit with a weekly goal never holds back a green day
 * (REQ-HABITS-040).
 */
const dayStatus = (
  habits: Rule[],
  entries: Record<string, Entry> | undefined,
  date: string,
): DayStatus => {
  if (!entries) return 'empty';
  const all = habits.map((h) => ({
    role: h.spec.week ? 'bonus' : h.role,
    active: isActive(h, date),
    state: habitState(h.spec, entries[h.slug]),
  }));
  const some = all.some((h) => h.state === 'done' || h.state === 'partial');
  if (!some) return all.some((h) => h.state === 'rest') ? 'rest' : 'empty';
  const now = all.filter((h) => h.active);
  const needed = now.filter((h) => h.role === 'needed');
  const either = now.filter((h) => h.role === 'either');
  const full =
    needed.every((h) => h.state === 'done' || h.state === 'rest') &&
    (either.length === 0 || either.some((h) => h.state === 'done')) &&
    all.some((h) => h.state === 'done');
  return full ? 'full' : 'partial';
};

//-----------------------------------------------------------------------------
// Text
//-----------------------------------------------------------------------------

const amount = (n: number, unit: string) => {
  const text = String(Number(n.toFixed(2)));
  if (!unit) return text;
  // "1 scoop", "1 page", "1 glass".
  const one =
    n === 1 && unit.length > 3
      ? /(ss|sh|ch|x)es$/.test(unit)
        ? unit.slice(0, -2)
        : unit.replace(/([^s])s$/, '$1')
      : unit;
  return `${text} ${one}`;
};

/** The parts of an entry as text: ["45 min", "Chest, Push", "Bench 100 kg"]. */
const entryParts = (spec: Spec, e: Entry | undefined): string[] => {
  if (!e) return [];
  const parts: string[] = [];
  const checks = spec.fields.filter((f) => f.kind === 'check' && !f.extra);
  const ticked = checks.filter((f) => e.values[f.id] === true);
  if (ticked.length > 0) {
    parts.push(
      checks.length === 1
        ? 'Done'
        : ticked.length < checks.length
          ? ticked.map((f) => f.label).join(', ')
          : checks.length === 2
            ? 'Both'
            : 'All',
    );
  }
  const numbers = spec.fields.filter((f) => f.kind === 'number' && !f.extra);
  for (const f of spec.fields) {
    const v = e.values[f.id];
    if (!hasValue(v)) continue;
    if (f.kind === 'number') {
      const text = amount(v as number, f.unit);
      parts.push(f.extra || numbers.length > 1 ? `${f.label} ${text}` : text);
    } else if (f.kind === 'choice') parts.push((v as string[]).join(', '));
    else if (f.extra) parts.push(f.label);
  }
  return parts;
};

//-----------------------------------------------------------------------------
// Checks of input
//-----------------------------------------------------------------------------

const isObj = (v: unknown): v is Record<string, unknown> =>
  typeof v === 'object' && v !== null && !Array.isArray(v);

/**
 * One line of text, or null. It has no control character, and none that
 * changes the direction of text. The joiner in an emoji such as 👩‍👩‍👧 stays.
 */
const line = (v: unknown, max: number): string | null => {
  if (typeof v !== 'string') return null;
  const text = v
    .replace(/[\p{Cc}\u200e\u200f\u202a-\u202e\u2066-\u2069\ufeff\s]+/gu, ' ')
    .trim();
  return text.length > 0 && text.length <= max ? text : null;
};

const parseName = (v: unknown) => line(v, LIMITS.name);

const isAmount = (v: unknown): v is number =>
  typeof v === 'number' && Number.isFinite(v) && v >= 0 && v <= LIMITS.number;

/** The spec in `v`, or a message that says what is wrong. */
const parseSpec = (v: unknown): Spec | string => {
  if (!isObj(v) || !Array.isArray(v.fields)) return 'A habit needs fields.';
  if (v.fields.length < 1 || v.fields.length > LIMITS.fields)
    return `A habit has 1 to ${LIMITS.fields} things to log.`;
  const fields: Field[] = [];
  for (const f of v.fields) {
    if (
      !isObj(f) ||
      typeof f.id !== 'string' ||
      !/^[a-z0-9_]{1,20}$/.test(f.id)
    )
      return 'A field has a bad id.';
    if (fields.some((x) => x.id === f.id))
      return 'Two fields have the same id.';
    const label = line(f.label, LIMITS.label);
    if (!label)
      return `Give each thing to log a name of 1 to ${LIMITS.label} characters.`;
    const base = { id: f.id, label, extra: f.extra === true };
    if (f.kind === 'check') fields.push({ ...base, kind: 'check' });
    else if (f.kind === 'number') {
      const unit = f.unit === '' ? '' : line(f.unit, LIMITS.unit);
      if (unit === null) return `A unit has at most ${LIMITS.unit} characters.`;
      if (!isAmount(f.step) || f.step < 0.01)
        return `"${label}": each tap must add more than 0.`;
      const goal = f.goal ?? null;
      if (goal !== null && (!isAmount(goal) || goal === 0))
        return `"${label}": the goal must be more than 0.`;
      fields.push({ ...base, kind: 'number', unit, step: f.step, goal });
    } else if (f.kind === 'choice') {
      const options = Array.isArray(f.options)
        ? f.options.map((o) => line(o, LIMITS.option))
        : [];
      if (options.length < 1 || options.length > LIMITS.options)
        return `"${label}": give 1 to ${LIMITS.options} options.`;
      if (options.some((o) => o === null))
        return `"${label}": an option has 1 to ${LIMITS.option} characters.`;
      if (new Set(options).size !== options.length)
        return `"${label}": two options are the same.`;
      fields.push({ ...base, kind: 'choice', options: options as string[] });
    } else return 'A field has a bad kind.';
  }
  if (fields.every((f) => f.extra))
    return 'One thing to log or more must count as done.';
  const week = v.week ?? null;
  if (
    week !== null &&
    !(
      Number.isInteger(week) &&
      isAmount(week) &&
      week >= 1 &&
      week <= LIMITS.week
    )
  )
    return `A weekly goal is 1 to ${LIMITS.week} days.`;
  return {
    fields,
    need: v.need === 'any' ? 'any' : 'all',
    rest: v.rest === true,
    ...(week !== null && { week: week as number }),
  };
};

/**
 * The entry in `v`, or null when a value is bad. `old`: the saved entry. Its
 * values for fields that the habit no longer has stay, so a change to the
 * form loses no data.
 */
const parseEntry = (spec: Spec, v: unknown, old?: Entry): Entry | null => {
  if (!isObj(v) || typeof v.rest !== 'boolean' || !isObj(v.values)) return null;
  const values: Record<string, Value> = {};
  const known = new Set(spec.fields.map((f) => f.id));
  for (const [k, x] of Object.entries(old?.values ?? {}))
    if (!known.has(k)) values[k] = x;
  for (const f of spec.fields) {
    const x = Object.hasOwn(v.values, f.id) ? v.values[f.id] : undefined;
    if (x === undefined || x === null) continue;
    if (f.kind === 'check') {
      if (typeof x !== 'boolean') return null;
      if (x) values[f.id] = true;
    } else if (f.kind === 'number') {
      if (!isAmount(x)) return null;
      if (x > 0) values[f.id] = x;
    } else {
      if (!Array.isArray(x)) return null;
      // An option that the user removed later stays in the old entries.
      const before = old?.values[f.id];
      const allowed = [...f.options, ...(Array.isArray(before) ? before : [])];
      if (!x.every((o) => allowed.includes(o))) return null;
      const chosen = [...new Set(allowed)].filter((o) => x.includes(o));
      if (chosen.length > 0) values[f.id] = chosen;
    }
  }
  return { rest: spec.rest && v.rest, values };
};

//-----------------------------------------------------------------------------
// Encrypted habits (REQ-HABITS-023)
//-----------------------------------------------------------------------------

/** The random slug of an encrypted habit. slugOf() never makes one this long. */
const isSealedSlug = (v: unknown): v is string =>
  typeof v === 'string' && /^p-[0-9a-f]{32}$/.test(v);

/**
 * An entry with values of the correct kinds, for a habit that stops being
 * private. It can have values for fields that the habit no longer has.
 */
const isStoredEntry = (v: unknown): v is Entry =>
  isObj(v) &&
  typeof v.rest === 'boolean' &&
  isObj(v.values) &&
  Object.entries(v.values).every(
    ([k, x]) =>
      /^[a-z0-9_]{1,20}$/.test(k) &&
      (typeof x === 'boolean' ||
        isAmount(x) ||
        (Array.isArray(x) &&
          x.length <= LIMITS.options * 2 &&
          x.every((o) => line(o, LIMITS.option) === o))),
  );

export {
  dayStatus,
  emptyEntry,
  entryParts,
  amount,
  habitState,
  hasValue,
  isActive,
  isEmptyEntry,
  isSealedSlug,
  isStoredEntry,
  LIMITS,
  parseEntry,
  parseName,
  parseSpec,
  ROLES,
};
export type { DayStatus, Entry, Field, HabitState, Role, Rule, Spec, Value };
