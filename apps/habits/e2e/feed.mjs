/**
 * feed.mjs: the feed and the button Bother in a real browser, with the real
 * backend (REQ-HABITS-027).
 *
 * Run it: yarn workspace habits test:feed. It builds the page first. It uses
 * its own ports and a new database in the temporary folder.
 */

import { run, sleep } from './app.mjs';

await run(
  { name: 'feed', port: 4181 },
  async ({ SITE, person, check, shot }) => {
    const ann = await person('ann', 'Ann');
    const bob = await person('bob', 'Bob');
    await ann.api('PUT', '/users/bob/follow');
    await bob.api('PUT', '/users/ann/follow');
    const { habits } = await bob.api('GET', '/shared');
    const slugs = [];
    for (const n of ['Gym', 'Running']) {
      const { id } = habits.find((h) => h.name === n);
      for (const who of [ann, bob]) {
        const { habit } = await who.api('POST', `/shared/${id}/add`);
        if (who === bob) slugs.push(habit.slug);
      }
    }
    const yesterday = new Date(Date.now() - 86_400_000).toLocaleDateString(
      'en-CA',
      { timeZone: 'Europe/London' },
    );
    const rest = (who) =>
      Promise.all(
        slugs.map((s) =>
          who.api('PUT', `/log/${yesterday}/${s}`, { rest: true, values: {} }),
        ),
      );
    const open = async () => {
      await ann.p.goto(`${SITE}/feed`);
      await ann.p.waitForSelector('.bother');
      await sleep(200);
    };
    const press = async () => {
      await ann.p.click('.bother');
      await ann.p.waitForSelector('.toast');
      return ann.p.$eval('.toast', (e) => e.textContent);
    };
    const fits = () =>
      ann.p.evaluate(
        () => document.documentElement.scrollWidth <= window.innerWidth,
      );

    await rest(ann);
    await rest(bob);
    await open();
    check(
      'each friend has a Bother, and you have none',
      (await ann.p.$$('.feed-person')).length === 2 &&
        (await ann.p.$$('.bother')).length === 1,
    );
    const place = await ann.p.$eval('.bother', (e) => {
      const b = e.getBoundingClientRect();
      const r = e.closest('.feed-person').getBoundingClientRect();
      return {
        off: Math.abs(b.top + b.bottom - r.top - r.bottom) / 2,
        height: b.height,
      };
    });
    check(
      'Bother is in the middle of the entry, and easy to tap',
      place.off < 1 && place.height >= 44,
      JSON.stringify(place),
    );
    await shot(ann.p, 'rest');
    const text = await press();
    check(
      'Bother says what happened: Bob added the habits only today',
      text ===
        "Bob's public habits are new today. You can bother them from tomorrow.",
      text,
    );
    check('Bother stays on the feed', ann.p.url() === `${SITE}/feed`);

    await ann.p.click('.feed-link[href="/users/bob"] b');
    await sleep(300);
    check(
      'a tap on the name opens the page of the friend',
      ann.p.url() === `${SITE}/users/bob`,
      ann.p.url(),
    );
    const own = await ann.p.$('button[aria-label="Bother Bob"]');
    check('the page of the friend still has a Bother', own !== null);

    await bob.api('PUT', '/me', {
      username: 'abcdefghijklmnopqrst',
      name: 'abcdefghijklmnopqrst',
    });
    await open();
    check('a long name fits on the feed', await fits());
    await shot(ann.p, 'long');

    await person('long_name_1502', 'long_name_1502');
    await ann.api('PUT', '/users/long_name_1502/follow');
    await open();
    const none = await ann.p.$eval('.feed-link[href$="1502"]', (e) => {
      const line = e.querySelector('.sub');
      const name = e.querySelector('b').getBoundingClientRect();
      return {
        text: line.textContent,
        rows: Math.round(line.getBoundingClientRect().height / 24),
        below: line.getBoundingClientRect().top >= name.bottom,
      };
    });
    check(
      'no entries: one line, below the name',
      none.text === 'No entries in 2 weeks' && none.rows === 1 && none.below,
      JSON.stringify(none),
    );
    await shot(ann.p, 'none');
  },
);
