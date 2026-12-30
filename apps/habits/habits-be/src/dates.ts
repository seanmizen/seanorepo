const DATE = /^\d{4}-\d{2}-\d{2}$/;

/** True for a real calendar date in the form YYYY-MM-DD. */
const isDate = (s: unknown): s is string => {
  if (typeof s !== 'string' || !DATE.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
};

const DAY_MS = 86_400_000;

/** `date` plus `n` days. */
const shiftDate = (date: string, n: number) =>
  new Date(Date.parse(`${date}T00:00:00Z`) + n * DAY_MS)
    .toISOString()
    .slice(0, 10);

/** The days from `from` to `to`, both included. */
const dayCount = (from: string, to: string) =>
  Math.round(
    (Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / DAY_MS,
  ) + 1;

/** The London date of `t` as YYYY-MM-DD. */
const londonDate = (t = new Date()) =>
  t.toLocaleDateString('en-CA', { timeZone: 'Europe/London' });

export { dayCount, isDate, londonDate, shiftDate };
