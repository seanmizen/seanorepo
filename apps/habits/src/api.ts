import type { Day } from './day';

/**
 * The calls to habits-be. Cloudflare Access signs Sean in before the page
 * loads, and the browser sends the Access cookie with each call.
 */

const check = async (res: Response) => {
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return res.json();
};

export const fetchRange = async (
  from: string,
  to: string,
): Promise<{ date: string; day: Day }[]> =>
  (
    await check(
      await fetch(`/api/habits/days?from=${from}&to=${to}`, {
        credentials: 'same-origin',
      }),
    )
  ).days;

export const saveDay = async (date: string, day: Day): Promise<void> => {
  await check(
    await fetch(`/api/habits/days/${date}`, {
      method: 'PUT',
      credentials: 'same-origin',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(day),
    }),
  );
};
