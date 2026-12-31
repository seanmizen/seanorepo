/**
 * feed.mjs: the feed and the button Bother in a real browser, with the real
 * backend (REQ-HABITS-027).
 *
 * Run it: yarn workspace habits test:feed. It builds the page first. It uses
 * its own ports and a new database in the temporary folder.
 */

import { spawn } from 'node:child_process';
import { mkdtempSync } from 'node:fs';
import { createServer, request } from 'node:http';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createPageServer } from '../server.mjs';

const puppeteer = createRequire(import.meta.url)('puppeteer');
const HERE = join(import.meta.dirname, '..');
const API = 4181;
const WEB = 4182;
const SITE = `http://localhost:${WEB}`;

let failed = 0;
const check = (name, good, detail = '') => {
  if (!good) failed++;
  console.log(good ? 'ok  ' : 'FAIL', name, good ? '' : detail);
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const backend = spawn('bun', ['src/index.ts'], {
  cwd: join(HERE, 'habits-be'),
  env: {
    ...process.env,
    HABITS_DEV_CODES: '1',
    DB_PATH: join(mkdtempSync(join(tmpdir(), 'habits-feed-')), 'h.sqlite'),
    PORT: String(API),
  },
  stdio: 'ignore',
});
const page = createPageServer(
  join(HERE, 'dist'),
  `http://127.0.0.1:${API}`,
).listen(0);
const proxy = createServer((req, res) => {
  const up = request(
    {
      host: '127.0.0.1',
      port: req.url.startsWith('/api/') ? API : page.address().port,
      path: req.url,
      method: req.method,
      headers: req.headers,
    },
    (answer) => {
      res.writeHead(answer.statusCode, answer.headers);
      answer.pipe(res);
    },
  );
  up.on('error', () => {
    res.statusCode = 502;
    res.end();
  });
  req.pipe(up);
}).listen(WEB);

const browser = await puppeteer.launch({ args: ['--no-sandbox'] });
const errors = [];

/** A signed-in user on an own phone. `api` calls the backend as the user. */
const person = async (username, name) => {
  const p = await (await browser.createBrowserContext()).newPage();
  await p.setViewport({
    width: 375,
    height: 812,
    deviceScaleFactor: 2,
    isMobile: true,
    hasTouch: true,
  });
  p.on('pageerror', (e) => errors.push(String(e)));
  await p.goto(SITE);
  const api = (method, path, body) =>
    p.evaluate(
      async (m, u, b) => {
        const res = await fetch(`/api/habits${u}`, {
          method: m,
          headers: b ? { 'content-type': 'application/json' } : {},
          body: b && JSON.stringify(b),
        });
        return res.json();
      },
      method,
      path,
      body,
    );
  const email = `${username}@example.com`;
  const { devCode } = await api('POST', '/auth/code', { email });
  await api('POST', '/auth/verify', { email, code: devCode });
  await api('PUT', '/me', { username, name });
  return { p, api };
};

const shot = (p, name) =>
  process.env.SHOTS
    ? p.screenshot({ path: `${process.env.SHOTS}/feed-${name}.png` })
    : undefined;

try {
  for (let i = 0; i < 100; i++) {
    const up = await fetch(`${SITE}/api/habits/health`).then(
      (r) => r.ok,
      () => false,
    );
    if (up) break;
    await sleep(100);
  }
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
    text === "Can't bother Bob. Bob had no public habits yesterday.",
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
  check('no errors in the page', errors.length === 0, errors.join());
} catch (e) {
  failed++;
  console.log('STOP', e.message);
}
await browser.close();
backend.kill();
proxy.close();
page.close();
console.log(failed ? `${failed} failed` : 'all good');
process.exit(failed ? 1 : 0);
