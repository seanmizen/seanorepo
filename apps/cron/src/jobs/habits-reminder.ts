/**
 * At 12:00 London time, ask habits-be to remind each user who has no entry
 * for yesterday (REQ-HABITS-005, REQ-HABITS-009). habits-be puts an item in
 * the inbox of each such user and sends each one an email. The addresses
 * stay in habits-be, never in git or in this job.
 *
 * habits-be answers on the Docker network `edge`, as habits-backend. The
 * dashboard is public, so the summary gives only the date and the counts.
 */

import type { Job } from '../job';

const API = process.env.HABITS_API_URL || 'http://habits-backend:4141';
const TIMEOUT_MS = 60_000;

/** The London date of `t` as YYYY-MM-DD. */
const londonDate = (t: Date) =>
  t.toLocaleDateString('en-CA', { timeZone: 'Europe/London' });

/** The day before `now` in London. At 12:00 a day of 23 or 25 hours still gives yesterday. */
export const yesterdayInLondon = (now: Date) =>
  londonDate(new Date(now.getTime() - 24 * 3600_000));

const count = (v: unknown, name: string): number => {
  if (typeof v !== 'number') {
    throw new Error(`habits-be: the answer has no "${name}" value`);
  }
  return v;
};

export const habitsReminder: Job = {
  id: 'habits-reminder',
  title: 'Habits reminder',
  description:
    'At noon, habits.seanmizen.com reminds each user who has no entry for yesterday.',
  schedule: '0 12 * * *',
  run: async () => {
    const date = yesterdayInLondon(new Date());
    const res = await fetch(`${API}/api/habits/internal/remind`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ date }),
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    if (!res.ok) throw new Error(`habits-be: HTTP ${res.status}`);
    const body = (await res.json()) as Record<string, unknown>;
    const reminded = count(body.reminded, 'reminded');
    const emailed = count(body.emailed, 'emailed');
    const failed = count(body.failed, 'failed');
    const summary = `${date}: ${reminded} reminded, ${emailed} emailed, ${failed} failed.`;
    if (failed > 0) throw new Error(`habits-be: ${summary}`);
    return { status: reminded > 0 ? 'notice' : 'ok', summary };
  },
};
