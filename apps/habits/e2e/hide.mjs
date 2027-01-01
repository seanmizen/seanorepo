/**
 * hide.mjs: the eye that hides a habit on the log for a screenshot, in a
 * real browser with the real backend (REQ-HABITS-043).
 *
 * Run it: yarn workspace habits test:hide. It builds the page first.
 */

import { run, sleep } from './app.mjs';

await run({ name: 'hide', port: 4202 }, async ({ person, check, shot }) => {
  const { p, api, open, text, tap } = await person('ann', 'Ann');
  const { habits } = await api('GET', '/shared');
  for (const n of ['Gym', 'Running', 'Flossing'])
    await api('POST', `/shared/${habits.find((h) => h.name === n).id}/add`);
  const sent = [];
  p.on('request', (r) => r.method() !== 'GET' && sent.push(r.url()));
  const names = () =>
    p.$$eval('.row-head .name', (all) => all.map((e) => e.innerText));
  const fits = () =>
    p.evaluate(() => document.documentElement.scrollWidth <= innerWidth);

  await open('/log');
  await shot(p, 'all');
  const eyes = await p.$$eval('.eye', (all) =>
    all.map((e) => {
      const b = e.getBoundingClientRect();
      return Math.min(b.width, b.height);
    }),
  );
  check(
    'each habit has an eye, easy to tap',
    eyes.length === 3 && eyes.every((n) => n >= 44),
    eyes,
  );

  // Running is done and open, so there is much to hide.
  await p.click('.row-wrap:nth-child(2) .row');
  await p.click('.row-body [role=switch]');
  await sleep(1500);
  const before = await text();
  check('it is done', before.includes('1 OF 3 LOGGED'), before);
  const today = () => p.$eval('.strip-day.sel .dot', (e) => e.className);
  const colour = await today();
  await tap('Hide Running');
  const row = await p.$eval('.row-wrap:nth-child(2)', (e) => ({
    text: e.innerText.trim(),
    icons: e.querySelectorAll('.habit-icon, .row, .row-body').length,
  }));
  check(
    'the row says only "hidden habit"',
    row.text === 'hidden habit' && row.icons === 0,
    JSON.stringify(row),
  );
  const one = await text();
  check('the name is nowhere on the page', !one.includes('Running'));
  check('the count does not tell', one.includes('0 OF 2 LOGGED'), one);
  check(
    'the colour of the day does not tell',
    colour !== 'dot empty' && (await today()) === 'dot empty',
    `${colour}, ${await today()}`,
  );
  await shot(p, 'one');

  await tap('Previous day');
  check('it stays hidden on another day', (await names()).length === 2);
  await tap('Calendar', '.tabs');
  await tap('Log', '.tabs');
  check('and after another tab', (await names()).length === 2);
  await tap('Hide Gym');
  await tap('Show Running');
  check(
    'the eye shows that habit again, and no other',
    (await names()).join() === 'Running,Flossing',
    await names(),
  );
  await tap('Show Gym');
  check('and the day has its colour again', (await today()) === colour);

  sent.length = 0;
  await tap('Hide Gym');
  check('nothing goes to the server', sent.length === 0, sent.join());
  await open('/log');
  check('a new start shows all', (await names()).length === 3);

  await p.setViewport({ width: 320, height: 640, isMobile: true });
  // The new size loads the page again.
  await open('/log');
  check(
    'it fits on a small phone',
    (await names()).length === 3 && (await fits()),
  );
  const lines = await p.$$eval('.row-head .name', (all) =>
    all.map((e) => {
      const r = document.createRange();
      r.selectNodeContents(e);
      return r.getClientRects().length;
    }),
  );
  check('each name is on one line there', Math.max(...lines) === 1, lines);
  await shot(p, 'small');

  await open('/log/new');
  check('the preview of the form has no eye', (await p.$('.eye')) === null);
});
