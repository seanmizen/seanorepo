/**
 * week.mjs: the week, habit by habit, on the page of a user, in a real
 * browser with the real backend (REQ-HABITS-039,
 * REQ-HABITS-040).
 *
 * Run it: yarn workspace habits test:week. It builds the page first.
 */

import { run } from './app.mjs';

const day = (n) => {
  const d = new Date();
  d.setDate(d.getDate() + n);
  const two = (x) => String(x).padStart(2, '0');
  return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`;
};
/** The days since the last Monday. */
const SINCE = (new Date().getDay() + 6) % 7;

await run({ name: 'week', port: 4193 }, async ({ person, check, shot }) => {
  const ann = await person('ann', 'Ann');
  const bob = await person('bob', 'Bob');
  const add = async (name, role = 'needed') => {
    await ann.api('POST', '/mine', {
      name,
      spec: {
        fields: [{ id: 'a', label: 'Done', kind: 'check', extra: false }],
        need: 'all',
        rest: true,
      },
      role,
      private: false,
      share: false,
    });
    const { habits } = await ann.api('GET', '/mine');
    return habits.find((h) => h.name === name).slug;
  };
  const log = (slug, n, rest = false) =>
    ann.api('PUT', `/log/${day(n)}/${slug}`, {
      rest,
      values: rest ? {} : { a: true },
    });
  const gym = await add('Gym');
  await add('Call my grandmother on the phone', 'bonus');
  // Last week: Monday to Wednesday done, Thursday at rest.
  const monday = -SINCE - 7;
  for (const n of [0, 1, 2]) await log(gym, monday + n);
  await log(gym, monday + 3, true);
  await log(gym, 0);

  await bob.open('/users/ann');
  const text = async () => (await bob.text()).replace(/\s+/g, ' ');
  check('it shows this week', (await text()).includes('THIS WEEK'));
  check(
    'a needed habit has a target of the days since it started',
    (await text()).includes(`1 of ${7 - SINCE}`),
    await text(),
  );
  check(
    'another habit has a number of days',
    (await text()).includes('0 days'),
  );
  check('a past week has its green days', (await text()).includes('3 green'));
  await shot(bob.p, 'now');
  const wide = await bob.p.evaluate(
    () => document.documentElement.scrollWidth - window.innerWidth,
  );
  check('it fits', wide <= 0, wide);
  await bob.p.evaluate(() => window.scrollTo(0, 120));
  await bob.tap('Previous week');
  check(
    'the arrow opens last week, with a URL',
    bob.p.url().endsWith(`/users/ann?week=${day(monday)}`) &&
      (await text()).includes('LAST WEEK'),
    bob.p.url(),
  );
  check(
    'the page does not jump',
    (await bob.p.evaluate(() => window.scrollY)) > 60,
  );
  check('last week has 3 days', /Gym 3 of 3/.test(await text()), await text());
  await shot(bob.p, 'last');
  await bob.p.reload();
  await bob.p.waitForSelector('.week-card');
  check('a reload keeps the week', (await text()).includes('LAST WEEK'));
  await bob.tap('Next week');
  check('and back to this week', bob.p.url().endsWith('/users/ann'));
  await bob.p.setViewport({ width: 320, height: 700, deviceScaleFactor: 2 });
  await bob.open('/users/ann?week=nonsense');
  check('a bad week is this week', (await text()).includes('THIS WEEK'));
  const over = await bob.p.evaluate(() =>
    [...document.querySelectorAll('.week-row')].some(
      (r) => r.scrollWidth > r.clientWidth,
    ),
  );
  check('it fits on a phone of 320 px', !over);
  await shot(bob.p, 'small');

  // A weekly goal (REQ-HABITS-040).
  await ann.open(`/log/edit/${gym}`);
  await ann.p.evaluate(() =>
    [...document.querySelectorAll('.pick')]
      .find((b) => b.innerText.startsWith('Some days each week'))
      .click(),
  );
  await ann.tap('2', '.week-goal');
  check(
    'a weekly goal needs no choice for a green day',
    !(await ann.text()).includes('FOR A GREEN DAY'),
  );
  await ann.p.evaluate(() =>
    document.querySelector('.week-goal').scrollIntoView({ block: 'center' }),
  );
  await shot(ann.p, 'form');
  await ann.tap('Save');
  await ann.p.waitForFunction(() =>
    document.body.innerText.includes('2 days a week'),
  );
  check('the list of habits says the goal', true);
  await ann.open('/log');
  check(
    'the log counts the week',
    (await ann.text()).includes('1 of 2 days this week'),
  );
  await shot(ann.p, 'log');
  await ann.open(`/log/${day(monday + 6)}`);
  check(
    'an old day counts its own week',
    (await ann.text()).includes('3 of 2 days that week'),
  );
  await bob.p.setViewport({ width: 375, height: 812, deviceScaleFactor: 2 });
  await bob.open('/users/ann');
  check('a follower sees the goal', (await text()).includes('1 of 2'));
  await shot(bob.p, 'goal');
});
