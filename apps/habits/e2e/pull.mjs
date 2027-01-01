/**
 * pull.mjs: pull down to refresh on the feed, in a real browser with the real
 * backend (REQ-HABITS-042). Chrome has no rubber band, so the test acts as
 * iOS: it moves the page and gives a `scrollY` below 0.
 *
 * Run it: yarn workspace habits test:pull. It builds the page first.
 */

import { run, sleep } from './app.mjs';

const actAsPhone = () => {
  let y = 0;
  Object.defineProperty(navigator, 'standalone', { get: () => window.phone });
  window.phone = true;
  const real = Object.getOwnPropertyDescriptor(window, 'scrollY');
  Object.defineProperty(window, 'scrollY', {
    get: () => (y > 0 ? -y : real.get.call(window)),
  });
  window.band = (px) => {
    y = px;
    // As on iOS, a fixed part of the page does not move with the band.
    const app = document.querySelector('.app');
    app.style.position = 'relative';
    app.style.top = `${px}px`;
    window.dispatchEvent(new Event('scroll'));
  };
  window.finger = (type) => {
    const t = new Touch({ identifier: 1, target: document.body });
    window.dispatchEvent(
      new TouchEvent(type, { touches: type === 'touchstart' ? [t] : [] }),
    );
  };
};

await run(
  { name: 'pull', port: 4199, onNewPage: actAsPhone },
  async ({ SITE, person, check, shot }) => {
    const { p, api, open, text } = await person('ann', 'Ann');
    const bob = await person('bob', 'Bob');
    await api('PUT', '/users/bob/follow');
    let loads = 0;
    let fail = false;
    await p.setRequestInterception(true);
    p.on('request', (r) => {
      const feed = new URL(r.url()).pathname === '/api/habits/feed';
      if (feed) loads++;
      if (feed && fail) r.abort();
      else r.continue();
    });
    const band = (px) => p.evaluate((n) => window.band(n), px);
    const finger = (type) => p.evaluate((t) => window.finger(t), type);
    const now = () =>
      p.evaluate(() => {
        const e = document.querySelector('.pull');
        const ticks = e.querySelector('.pull-ticks');
        const b = ticks.querySelector('svg').getBoundingClientRect();
        const h = e.querySelector('.head').getBoundingClientRect();
        return {
          state: e.dataset.pull ?? 'rest',
          held: 'held' in e.dataset,
          seen: getComputedStyle(ticks).visibility === 'visible',
          ticked: [...e.querySelectorAll('.pull-ticks .full')].filter(
            (f) => Number(getComputedStyle(f).opacity) === 1,
          ).length,
          top: Math.round(b.top + b.height / 2),
          // All of it is on the screen, and not on the heading.
          clear: b.top >= 0 && b.bottom <= h.top,
          head: h.top,
        };
      });
    /** Pulls to `px` in small steps, as a finger does. */
    const pull = async (px) => {
      await finger('touchstart');
      for (let y = 10; y <= px; y += 10) await band(y);
    };
    /** The finger goes up, and the rubber band closes. */
    const letGo = async () => {
      await finger('touchend');
      for (const y of [50, 30, 15, 5, 0]) await band(y);
    };

    await open('/feed');
    const rest = await now();
    check('at rest there is nothing', !rest.seen && rest.state === 'rest');
    loads = 0;

    await pull(20);
    check('a touch of a pull shows nothing', !(await now()).seen);
    await pull(70);
    const part = await now();
    check(
      'a part of a pull gives a part of the ticks',
      part.seen && part.ticked > 0 && part.ticked < 4 && part.clear,
      JSON.stringify(part),
    );
    await shot(p, 'part');
    await letGo();
    await sleep(100);
    check(
      'a short pull does nothing',
      loads === 0 && (await now()).state === 'rest',
      loads,
    );

    // Bob changes, so the refresh has something to show.
    await bob.api('PUT', '/me', { username: 'bob', name: 'Bobby' });
    await pull(100);
    const busy = await now();
    check(
      'a full pull starts the refresh, with the finger still down',
      busy.state === 'busy' && loads === 1 && busy.clear,
      JSON.stringify([busy, loads]),
    );
    await shot(p, 'full');
    // The finger stays down for more than a lap: it goes on.
    await sleep(1200);
    check('it waits for the finger', (await now()).state === 'busy');
    const t = Date.now();
    await letGo();
    await sleep(500);
    const held = await now();
    check(
      'the page stays open for the loader',
      held.held && held.state === 'busy' && held.clear && held.top === part.top,
      JSON.stringify(held),
    );
    await shot(p, 'busy');
    check('the feed is new', (await text()).includes('Bobby'));
    await p.waitForSelector('.pull[data-pull="done"]');
    check('it runs for a lap with the finger up', Date.now() - t >= 900);
    const done = await now();
    check('it ends with four ticks', done.ticked === 4, JSON.stringify(done));
    await shot(p, 'done');
    await p.waitForSelector('.pull:not([data-pull])');
    const end = await now();
    check(
      'then all is as before',
      !end.seen && !end.held && Math.abs(end.head - rest.head) < 1,
      JSON.stringify([rest, end]),
    );
    check('one pull is one refresh', loads === 1, loads);

    // A flick that hits the top is not a pull.
    for (const y of [40, 90, 40, 0]) await band(y);
    check('a bounce with no finger does nothing', loads === 1, loads);

    // A scroll down during the refresh: the boxes do not cover the page.
    await pull(100);
    await letGo();
    await p.evaluate(() => {
      document.body.style.minHeight = '2000px';
      window.scrollTo(0, 120);
    });
    await sleep(400);
    check(
      'a scroll down hides the loader',
      await p.$eval('.pull-ticks', (e) => getComputedStyle(e).opacity === '0'),
    );
    await p.evaluate(() => window.scrollTo(0, 0));
    await p.waitForSelector('.pull:not([data-pull])');

    fail = true;
    await pull(100);
    await letGo();
    await p.waitForSelector('.toast');
    const said = await text();
    check(
      'a failed refresh says so and keeps the feed',
      said.includes('Could not refresh the feed. Try again.') &&
        said.includes('Bobby'),
    );
    const next = await p.waitForFunction(() => {
      const s = document.querySelector('.pull').dataset.pull;
      return s !== 'busy' && (s ?? 'rest');
    });
    check('with no end ticks', (await next.jsonValue()) !== 'done');
    fail = false;
    await sleep(500);

    await p.evaluateOnNewDocument(() => {
      window.phone = false;
    });
    await p.goto(`${SITE}/feed`);
    await sleep(500);
    loads = 0;
    await pull(100);
    check(
      'a browser keeps its own refresh',
      loads === 0 && (await now()).state === 'rest',
    );
  },
);
