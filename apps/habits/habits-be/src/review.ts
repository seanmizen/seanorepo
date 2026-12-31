import { dayCount, shiftDate as shift } from './dates';
import { amount, dayStatus, habitState } from './habit';
import type { Day, UserHabit } from './store';

/**
 * Week, month and year in review emails (REQ-HABITS-012). The cron job
 * habits-review picks the send day, and this module gives the period and
 * the text.
 */

type Period = 'week' | 'month' | 'year';
const PERIODS: Period[] = ['week', 'month', 'year'];

/**
 * The days that a review sent on `sent` covers, both included. Week: the 7
 * days before. Month: the calendar month before. Year: the 12 months before
 * (the year review goes out on the Spotify Wrapped day, in December).
 */
const periodOf = (
  period: Period,
  sent: string,
): { from: string; to: string } => {
  const to = shift(sent, -1);
  if (period === 'week') return { from: shift(sent, -7), to };
  if (period === 'month') return { from: `${to.slice(0, 7)}-01`, to };
  const [y, m, d] = sent.split('-');
  return { from: `${Number(y) - 1}-${m}-${d}`, to };
};

type HabitSummary = {
  name: string;
  /** Days with an entry that is not a rest day. */
  days: number;
  /** With a weekly goal: the goal, and the days that are done. */
  goal: { done: number; week: number } | null;
  /** For each number: the total, or the best value of an extra number. */
  totals: { label: string; unit: string; total: number }[];
  best: { label: string; unit: string; value: number }[];
  /** The 3 options that the user chose most. */
  top: string[];
};

type Summary = {
  days: number;
  logged: number;
  green: number;
  yellow: number;
  /** Days with only rest entries. */
  rest: number;
  bestGreenRun: number;
  /** The habits with an entry in the period, in the order of the user. */
  habits: HabitSummary[];
};

/** Counts and totals for the days from `from` to `to`. `rows` has only the days with a row. */
const summarise = (
  habits: UserHabit[],
  rows: Day[],
  from: string,
  to: string,
): Summary => {
  const byDate = new Map(rows.map((r) => [r.date, r.entries]));
  const s: Summary = {
    days: dayCount(from, to),
    logged: 0,
    green: 0,
    yellow: 0,
    rest: 0,
    bestGreenRun: 0,
    habits: [],
  };
  let run = 0;
  for (let date = from; date <= to; date = shift(date, 1)) {
    const status = dayStatus(habits, byDate.get(date), date);
    run = status === 'full' ? run + 1 : 0;
    s.bestGreenRun = Math.max(s.bestGreenRun, run);
    if (status === 'empty') continue;
    s.logged++;
    if (status === 'full') s.green++;
    else if (status === 'rest') s.rest++;
    else s.yellow++;
  }
  for (const h of habits) {
    const entries = rows
      .map((r) => r.entries[h.slug])
      .filter((e) => !['none', 'rest'].includes(habitState(h.spec, e)));
    if (entries.length === 0) continue;
    const out: HabitSummary = {
      name: h.name,
      days: entries.length,
      goal: h.spec.week
        ? {
            done: entries.filter((e) => habitState(h.spec, e) === 'done')
              .length,
            week: h.spec.week,
          }
        : null,
      totals: [],
      best: [],
      top: [],
    };
    const counts = new Map<string, number>();
    for (const f of h.spec.fields) {
      const values = entries.map((e) => e.values[f.id]);
      if (f.kind === 'number') {
        const nums = values.filter((v) => typeof v === 'number');
        if (nums.length === 0) continue;
        const { label, unit } = f;
        if (f.extra) out.best.push({ label, unit, value: Math.max(...nums) });
        else
          out.totals.push({
            label,
            unit,
            total: nums.reduce((a, b) => a + b, 0),
          });
      } else if (f.kind === 'choice') {
        for (const o of values.flatMap((v) => (Array.isArray(v) ? v : [])))
          counts.set(o, (counts.get(o) ?? 0) + 1);
      }
    }
    out.top = [...counts.entries()]
      .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
      .slice(0, 3)
      .map(([o]) => o);
    s.habits.push(out);
  }
  return s;
};

/** Long times are in hours. */
const total = (n: number, unit: string) =>
  unit === 'min' && n >= 120
    ? `${Math.round(n / 6) / 10} h`
    : amount(Math.round(n * 10) / 10, unit);

const short = (date: string) =>
  new Date(`${date}T12:00:00Z`).toLocaleDateString('en-GB', {
    day: 'numeric',
    month: 'short',
    year: 'numeric',
    timeZone: 'UTC',
  });

const title = (period: Period, from: string, to: string) => {
  if (period === 'month') {
    const month = new Date(`${from}T12:00:00Z`).toLocaleDateString('en-GB', {
      month: 'long',
      year: 'numeric',
      timeZone: 'UTC',
    });
    return `Your month in review: ${month}`;
  }
  return `Your ${period} in review: ${short(from)} to ${short(to)}`;
};

/** The subject and plain text of one review email. */
const reviewEmail = (
  period: Period,
  from: string,
  to: string,
  s: Summary,
  siteUrl: string,
  /** The user has private habits. They do not go in an email. */
  hasPrivate = false,
) => {
  const lines = [
    `${s.logged} of ${s.days} days logged: ${s.green} green, ${s.yellow} yellow, ${s.rest} rest.`,
    `Longest green run: ${s.bestGreenRun} ${s.bestGreenRun === 1 ? 'day' : 'days'}.`,
    '',
    ...s.habits.map((h) => {
      const parts = [
        period === 'week' && h.goal
          ? `${h.goal.done} of ${h.goal.week} ${h.goal.week === 1 ? 'day' : 'days'}`
          : `${h.days} ${h.days === 1 ? 'day' : 'days'}`,
        ...h.totals.map((t) =>
          h.totals.length > 1
            ? `${t.label} ${total(t.total, t.unit)}`
            : total(t.total, t.unit),
        ),
        ...h.best.map((b) => `best ${b.label} ${amount(b.value, b.unit)}`),
        ...(h.top.length > 0 ? [`most: ${h.top.join(', ')}`] : []),
      ];
      return `${h.name}: ${parts.join(', ')}.`;
    }),
    ...(hasPrivate ? ['', 'Your private habits are not in this email.'] : []),
    '',
    `Your calendar: ${siteUrl}/calendar/${to.slice(0, 7)}`,
    '',
    'You get this email because the review is on in your settings (Profile → Settings).',
  ];
  return { subject: title(period, from, to), text: lines.join('\n') };
};

export { PERIODS, periodOf, reviewEmail, summarise };
export type { Period, Summary };
