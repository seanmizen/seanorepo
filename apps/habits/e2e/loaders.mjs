/**
 * loaders.mjs: the loaders show while a page loads, in a real browser with
 * the real backend (REQ-HABITS-041).
 *
 * Run it: yarn workspace habits test:loaders. It builds the page first.
 */

import { run, sleep } from './app.mjs';

await run({ name: 'loaders', port: 4196 }, async ({ person, check, shot }) => {
  const { p, open, tap, text } = await person('ann', 'Ann');
  let hold = '';
  let fail = false;
  let held = [];
  await p.setRequestInterception(true);
  p.on('request', (r) => {
    if (hold && new URL(r.url()).pathname.startsWith(`/api/habits${hold}`))
      held.push(r);
    else r.continue();
  });
  const release = async () => {
    hold = '';
    for (const r of held) await (fail ? r.abort() : r.continue());
    held = [];
    await sleep(400);
  };
  /** How much of the loader the user can see. Null: it is not there. */
  const seen = (what) =>
    p.evaluate((s) => {
      const e = document.querySelector(s);
      return e && Number(getComputedStyle(e).opacity);
    }, what);

  /** Where the middle of the icon loader is, in pixels. */
  const middle = () =>
    p.$eval('.load-ticks', (e) => {
      const r = e.getBoundingClientRect();
      return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
    });

  await open('/log');
  hold = '/mine';
  await p.reload({ waitUntil: 'domcontentloaded' });
  await p.waitForSelector('.load-ticks');
  check('a short load shows nothing', (await seen('.load-ticks')) === 0);
  await sleep(1900);
  check('an empty page shows the ticks', (await seen('.load-ticks')) === 1);
  await shot(p, 'ticks');
  const start = await middle();
  await release();
  check('they go after the load', (await seen('.load-ticks')) === null);

  for (const [tab, path] of [
    ['Feed', '/feed'],
    ['Notif tray', '/notifications'],
    ['Profile', '/users/ann'],
  ]) {
    hold = path;
    await tap(tab, '.tabs');
    await sleep(900);
    check(`${tab} shows the ticks`, (await seen('.load-ticks')) === 1);
    check(`${tab} has no line`, (await seen('.load-line')) === null);
    const at = await middle();
    check(
      `${tab} has them where the app opens with them`,
      Math.abs(at.x - start.x) < 1 && Math.abs(at.y - start.y) < 1,
      JSON.stringify([start, at]),
    );
    await sleep(900);
    await shot(p, `ticks-${tab.split(' ')[0].toLowerCase()}`);
    const width = await p.evaluate(
      () => document.documentElement.scrollWidth - window.innerWidth,
    );
    check(`${tab} fits`, width <= 0);
    await release();
    check(`${tab} loses the ticks`, (await seen('.load-ticks')) === null);
  }

  hold = '/users';
  await open('/users');
  await sleep(1900);
  check('Friends shows the ticks', (await seen('.load-ticks')) === 1);
  await shot(p, 'ticks-friends');
  await release();
  check('Friends loses the ticks', (await seen('.load-ticks')) === null);
  await tap('Profile', '.tabs');
  await sleep(400);

  // An old week: the page stays, and only the card loads.
  for (let i = 0; i < 5; i++) await tap('Previous week');
  hold = '/users/ann';
  await tap('Previous week');
  await sleep(900);
  check('a card loads by itself', (await seen('.week-card .load-line')) === 1);
  check('and the page stays', (await text()).includes('@ann'));
  await shot(p, 'card');
  await release();

  hold = '/log';
  await open('/calendar/2026-01');
  await sleep(500);
  check('the calendar shows the line', (await seen('.cal .load-line')) === 1);
  await release();
  check('and loses it', (await seen('.load-line')) === null);

  fail = true;
  hold = '/feed';
  await tap('Feed', '.tabs');
  await sleep(500);
  await release();
  check(
    'a failed load shows the error, not a loader',
    (await seen('.load-ticks')) === null &&
      (await text()).includes('Could not load the feed.'),
  );
  fail = false;

  // The button that saves: the box stays in place when the text changes.
  await open('/log/new');
  await p.type('[aria-label="Name of the habit"]', 'Stretch');
  hold = '/mine';
  await tap('Add to my log');
  await sleep(300);
  const box = () =>
    p.evaluate(() => {
      const r = document.querySelector('.save-box svg').getBoundingClientRect();
      const words = document.querySelector('.save-text [aria-hidden="false"]');
      return { at: `${r.x},${r.y}`, words: words.innerText };
    });
  const busy = await box();
  await shot(p, 'saving');
  hold = '';
  for (const r of held.splice(0)) await r.continue();
  await p.waitForSelector('.save-box.done');
  await sleep(250);
  const done = await box();
  await shot(p, 'saved');
  check(
    'the button says what it does',
    busy.words === 'Adding…' && done.words === 'Added',
    JSON.stringify([busy, done]),
  );
  check('the box does not move', busy.at === done.at, busy.at + done.at);
  await p.waitForFunction(() => window.location.pathname === '/log');
  check('then the page goes on', (await text()).includes('Stretch'));

  await p.emulateMediaFeatures([
    { name: 'prefers-reduced-motion', value: 'reduce' },
  ]);
  hold = '/feed';
  await tap('Calendar', '.tabs');
  await tap('Feed', '.tabs');
  await sleep(700);
  const moving = await p.evaluate(
    () =>
      document
        .getAnimations()
        .filter((a) => a.effect.getTiming().iterations === Infinity).length,
  );
  check('reduced motion stops the movement', moving === 0, moving);
  await release();
});
