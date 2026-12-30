import { type Day, dayStatus, LIFTS, type Lift } from './day';

/**
 * Week, month and year in review emails (REQ-HABITS-012). The cron job
 * habits-review picks the send day, and this module gives the period and
 * the text.
 */

type Period = 'week' | 'month' | 'year';
const PERIODS: Period[] = ['week', 'month', 'year'];

const shift = (date: string, n: number) =>
  new Date(Date.parse(`${date}T00:00:00Z`) + n * 86_400_000)
    .toISOString()
    .slice(0, 10);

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

const dayCount = (from: string, to: string) =>
  Math.round(
    (Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) /
      86_400_000,
  ) + 1;

type Summary = {
  days: number;
  logged: number;
  green: number;
  orange: number;
  /** Days with only a rest entry. */
  rest: number;
  bestGreenRun: number;
  gymSessions: number;
  gymMinutes: number;
  topGroups: string[];
  runs: number;
  runKm: number;
  guitarMinutes: number;
  singingMinutes: number;
  creatineDays: number;
  minoxidilBoth: number;
  flossBoth: number;
  best1RM: Record<Lift, number | null>;
};

/** Counts and totals for the days from `from` to `to`. `rows` has only the days with a row. */
const summarise = (
  rows: { date: string; day: Day }[],
  from: string,
  to: string,
): Summary => {
  const byDate = new Map(rows.map((r) => [r.date, r.day]));
  const s: Summary = {
    days: dayCount(from, to),
    logged: 0,
    green: 0,
    orange: 0,
    rest: 0,
    bestGreenRun: 0,
    gymSessions: 0,
    gymMinutes: 0,
    topGroups: [],
    runs: 0,
    runKm: 0,
    guitarMinutes: 0,
    singingMinutes: 0,
    creatineDays: 0,
    minoxidilBoth: 0,
    flossBoth: 0,
    best1RM: { bench: null, squat: null, deadlift: null },
  };
  const groups = new Map<string, number>();
  let run = 0;
  for (let date = from; date <= to; date = shift(date, 1)) {
    const d = byDate.get(date);
    const status = d ? dayStatus(d) : 'empty';
    run = status === 'full' ? run + 1 : 0;
    s.bestGreenRun = Math.max(s.bestGreenRun, run);
    if (!d || status === 'empty') continue;
    s.logged++;
    if (status === 'full') s.green++;
    else if (status === 'rest') s.rest++;
    else s.orange++;
    if (d.gym.minutes > 0 || d.gym.groups.length > 0) s.gymSessions++;
    s.gymMinutes += d.gym.minutes;
    for (const g of d.gym.groups) groups.set(g, (groups.get(g) ?? 0) + 1);
    if (d.runKm > 0) s.runs++;
    s.runKm += d.runKm;
    s.guitarMinutes += d.guitarMinutes;
    s.singingMinutes += d.singingMinutes;
    if (d.creatineScoops > 0) s.creatineDays++;
    if (d.minoxidil.am && d.minoxidil.pm) s.minoxidilBoth++;
    if (d.floss.am && d.floss.pm) s.flossBoth++;
    for (const l of LIFTS) {
      const kg = d.oneRepMax[l];
      if (kg !== null && kg > (s.best1RM[l] ?? 0)) s.best1RM[l] = kg;
    }
  }
  s.topGroups = [...groups.entries()]
    .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
    .slice(0, 3)
    .map(([g]) => g);
  s.runKm = Math.round(s.runKm * 10) / 10;
  return s;
};

const hours = (min: number) =>
  min >= 120 ? `${Math.round(min / 6) / 10} h` : `${min} min`;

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
) => {
  const lines = [
    `${s.logged} of ${s.days} days logged: ${s.green} green, ${s.orange} yellow, ${s.rest} rest.`,
    `Longest green run: ${s.bestGreenRun} ${s.bestGreenRun === 1 ? 'day' : 'days'}.`,
    '',
    `Gym: ${s.gymSessions} sessions, ${hours(s.gymMinutes)}${s.topGroups.length ? ` (most: ${s.topGroups.join(', ')})` : ''}.`,
    `Run: ${s.runs} runs, ${s.runKm} km.`,
  ];
  const lifts = LIFTS.filter((l) => s.best1RM[l] !== null).map(
    (l) => `${l} ${s.best1RM[l]} kg`,
  );
  if (lifts.length) lines.push(`Best 1RM: ${lifts.join(', ')}.`);
  if (s.guitarMinutes) lines.push(`Guitar: ${hours(s.guitarMinutes)}.`);
  if (s.singingMinutes) lines.push(`Singing: ${hours(s.singingMinutes)}.`);
  lines.push(
    `Creatine on ${s.creatineDays} days. Minoxidil twice on ${s.minoxidilBoth} days. Flossed twice on ${s.flossBoth} days.`,
    '',
    `Your calendar: ${siteUrl}/calendar/${to.slice(0, 7)}`,
    '',
    'You get this email because the review is on in your settings (Feed → My page).',
  );
  return { subject: title(period, from, to), text: lines.join('\n') };
};

export { PERIODS, periodOf, reviewEmail, summarise };
export type { Period, Summary };
