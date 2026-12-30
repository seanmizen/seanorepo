/**
 * Week, month and year in review emails for habits.seanmizen.com
 * (REQ-HABITS-012). habits-be picks the users and sends the emails. These
 * jobs only pick the day and call it on the Docker network `edge`.
 *
 * - Week: each Monday at 09:00 London, for the 7 days before.
 * - Month: the 1st of each month at 09:00, for the month before.
 * - Year: on the Spotify Wrapped day at 09:00, for the 12 months before.
 *   Wrapped has come out on the Wednesday after US Thanksgiving (the 4th
 *   Thursday of November) each year from 2021 to 2026.
 */

import type { Job, Outcome } from '../job';

const API = process.env.HABITS_API_URL || 'http://habits-backend:4141';
const TIMEOUT_MS = 120_000;

const londonDate = (t: Date) =>
  t.toLocaleDateString('en-CA', { timeZone: 'Europe/London' });

/** The Wednesday after the 4th Thursday of November in `year`, as YYYY-MM-DD. */
export const wrappedDay = (year: number) => {
  const first = new Date(Date.UTC(year, 10, 1)).getUTCDay();
  const thanksgiving = 1 + ((4 - first + 7) % 7) + 21;
  return new Date(Date.UTC(year, 10, thanksgiving + 6))
    .toISOString()
    .slice(0, 10);
};

const review = async (period: 'week' | 'month' | 'year'): Promise<Outcome> => {
  const date = londonDate(new Date());
  const res = await fetch(`${API}/api/habits/internal/review`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ period, date }),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  if (!res.ok) throw new Error(`habits-be: HTTP ${res.status}`);
  const body = (await res.json()) as Record<string, unknown>;
  const { users, emailed, failed } = body;
  if (
    typeof users !== 'number' ||
    typeof emailed !== 'number' ||
    typeof failed !== 'number'
  ) {
    throw new Error('habits-be: the answer has no counts');
  }
  const summary = `${period} review for ${body.from} to ${body.to}: ${emailed} of ${users} emailed.`;
  if (failed > 0) throw new Error(`habits-be: ${summary} ${failed} failed.`);
  return { status: emailed > 0 ? 'notice' : 'ok', summary };
};

export const habitsWeekReview: Job = {
  id: 'habits-week-review',
  title: 'Habits week in review',
  description:
    'Each Monday, email the week in review to each habits user who has it on.',
  schedule: '0 9 * * 1',
  run: () => review('week'),
};

export const habitsMonthReview: Job = {
  id: 'habits-month-review',
  title: 'Habits month in review',
  description:
    'On the 1st, email the month in review to each habits user who has it on.',
  schedule: '0 9 1 * *',
  run: () => review('month'),
};

export const habitsYearReview: Job = {
  id: 'habits-year-review',
  title: 'Habits year in review',
  description:
    'On the Spotify Wrapped day (the Wednesday after US Thanksgiving), email the year in review to each habits user who has it on.',
  // Each Wednesday in November and December. Only the Wrapped day sends.
  schedule: '0 9 * 11,12 3',
  run: async () => {
    const today = londonDate(new Date());
    if (today !== wrappedDay(Number(today.slice(0, 4)))) {
      return {
        summary: `Not the Wrapped day (${wrappedDay(Number(today.slice(0, 4)))}).`,
      };
    }
    return review('year');
  },
};
