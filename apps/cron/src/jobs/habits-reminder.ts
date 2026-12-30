/**
 * At 12:00 London time, ask habits-be whether yesterday has an entry. When
 * it has none, send one email with a link to that day (REQ-HABITS-005). The
 * address is CRON_EMAIL_TO, from the server's cron.env, never from git.
 *
 * habits-be answers on the Docker network `edge`, as habits-backend. The
 * dashboard is public, so the summary gives only the date and the result.
 */

import type { Job } from '../job';

const API = process.env.HABITS_API_URL || 'http://habits-backend:4141';
const SITE = 'https://habits.seanmizen.com';
const TIMEOUT_MS = 15_000;

/** The London date of `t` as YYYY-MM-DD. */
const londonDate = (t: Date) =>
  t.toLocaleDateString('en-CA', { timeZone: 'Europe/London' });

/** The day before `now` in London. At 12:00 a day of 23 or 25 hours still gives yesterday. */
export const yesterdayInLondon = (now: Date) =>
  londonDate(new Date(now.getTime() - 24 * 3600_000));

const longDate = (date: string) =>
  new Date(`${date}T12:00:00Z`).toLocaleDateString('en-GB', {
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    timeZone: 'UTC',
  });

export const habitsReminder: Job = {
  id: 'habits-reminder',
  title: 'Habits reminder',
  description:
    'At noon, email Sean when yesterday has no entry in habits.seanmizen.com.',
  schedule: '0 12 * * *',
  run: async (ctx) => {
    const date = yesterdayInLondon(new Date());
    const res = await fetch(`${API}/api/habits/internal/logged?date=${date}`, {
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    if (!res.ok) throw new Error(`habits-be: HTTP ${res.status}`);
    const body = (await res.json()) as { logged?: unknown };
    if (typeof body.logged !== 'boolean') {
      throw new Error('habits-be: the answer has no "logged" value');
    }
    if (body.logged) return { summary: `${date}: has entries. No email.` };

    const email = await ctx.email(
      `Habits: nothing logged for ${longDate(date)}`,
      [
        `There is no entry in your habit log for ${longDate(date)}.`,
        '',
        `Fill it in: ${SITE}/?date=${date}`,
      ].join('\n'),
    );
    return {
      status: 'notice',
      summary: `${date}: no entries. Email: ${email}.`,
    };
  },
};
