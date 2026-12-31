/**
 * notifs.mjs: notifications in a real browser, with the real backend
 * (REQ-HABITS-031, REQ-HABITS-032). Chrome gives the message to the service
 * worker, so the test needs no push service. A false one gives the address.
 *
 * Run it: yarn workspace habits test:notifs. It builds the page first. It
 * uses its own ports and a new database in the temporary folder.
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
const API = 4184;
const WEB = 4185;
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
    DB_PATH: join(mkdtempSync(join(tmpdir(), 'habits-notifs-')), 'h.sqlite'),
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
  // The question of the phone, and the address from its maker.
  await p.evaluateOnNewDocument(() => {
    const get = (k) => sessionStorage.getItem(k);
    Object.defineProperty(Notification, 'permission', {
      get: () => get('test-permission') ?? 'default',
    });
    Notification.requestPermission = async () => {
      sessionStorage.setItem('test-asked', '1');
      const answer = get('test-answer') ?? 'granted';
      sessionStorage.setItem('test-permission', answer);
      return answer;
    };
    const address = () => ({
      endpoint: 'https://web.push.apple.com/test',
      toJSON: () => ({
        endpoint: 'https://web.push.apple.com/test',
        keys: {
          p256dh: `B${'A'.repeat(86)}`,
          auth: 'A'.repeat(22),
        },
      }),
      unsubscribe: async () => sessionStorage.removeItem('test-address'),
    });
    PushManager.prototype.getSubscription = async () =>
      get('test-address') ? address() : null;
    PushManager.prototype.subscribe = async (o) => {
      sessionStorage.setItem('test-address', o.applicationServerKey);
      return address();
    };
    navigator.setAppBadge = async (n) =>
      sessionStorage.setItem('test-badge', String(n));
    navigator.clearAppBadge = async () =>
      sessionStorage.setItem('test-badge', '0');
  });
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
    ? p.screenshot({ path: `${process.env.SHOTS}/notifs-${name}.png` })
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
  const { p } = ann;
  const CARD = '.group.ask';
  const kept = (k) => p.evaluate((n) => sessionStorage.getItem(n), k);
  const text = () => p.evaluate(() => document.body.innerText);
  const open = async (path) => {
    await p.goto(`${SITE}${path}`);
    await p.waitForSelector('.tabs');
    await sleep(400);
  };
  const tap = async (name, inside = 'body') => {
    await p.evaluate(
      (n, box) =>
        [...document.querySelectorAll(`${box} button`)]
          .find((b) => (b.ariaLabel ?? b.innerText.trim()) === n)
          .click(),
      name,
      inside,
    );
    await sleep(400);
  };

  const { habits } = await ann.api('GET', '/shared');
  const gym = habits.find((h) => h.name === 'Gym');
  const { habit } = await ann.api('POST', `/shared/${gym.id}/add`);
  await open('/log');
  check('no card before the first entry', (await p.$(CARD)) === null);
  const today = new Date().toLocaleDateString('en-CA', {
    timeZone: 'Europe/London',
  });
  await ann.api('PUT', `/log/${today}/${habit.slug}`, {
    rest: true,
    values: {},
  });
  await open('/log');
  check('the card shows after the first entry', (await p.$(CARD)) !== null);
  check('the phone did not ask', (await kept('test-asked')) === null);
  await shot(p, 'card');

  await tap('Not now', CARD);
  check('"Not now" closes the card', (await p.$(CARD)) === null);
  await open('/log');
  check('the log does not ask again', (await p.$(CARD)) === null);
  await open('/notifs');
  check('an empty notif tray does not ask', (await p.$(CARD)) === null);

  await bob.api('PUT', '/users/ann/follow');
  await open('/log');
  check('the icon has the number', (await kept('test-badge')) === '1');
  await open('/notifs');
  check('the first item asks one more time', (await p.$(CARD)) !== null);
  check('the open tray clears the icon', (await kept('test-badge')) === '0');
  await shot(p, 'tray');

  await tap('Turn on notifications', CARD);
  check(
    'the tap opens the question of the phone',
    (await kept('test-asked')) === '1',
  );
  check(
    'it says that they are on',
    (await text()).includes('Notifications are on.'),
  );
  check('the card is gone', (await p.$(CARD)) === null);
  const { key } = await ann.api('GET', '/push');
  check(
    'the key of the server made the address',
    (await kept('test-address')) === key,
  );

  // A real message to the real service worker.
  await p.browserContext().overridePermissions(SITE, ['notifications']);
  const cdp = await p.createCDPSession();
  const worker = new Promise((done) => {
    cdp.on('ServiceWorker.workerRegistrationUpdated', ({ registrations }) => {
      if (registrations[0]) done(registrations[0].registrationId);
    });
  });
  await cdp.send('ServiceWorker.enable');
  const registrationId = await worker;
  const deliver = async (data) => {
    await cdp.send('ServiceWorker.deliverPushMessage', {
      origin: SITE,
      registrationId,
      data,
    });
    await sleep(500);
  };
  const shown = () =>
    p.evaluate(async () => {
      const r = await navigator.serviceWorker.ready;
      return (await r.getNotifications()).map((n) => ({
        title: n.title,
        body: n.body,
        path: n.data.path,
      }));
    });
  await deliver(
    JSON.stringify({
      title: 'Bob bothered you',
      body: 'Tap to fill it in.',
      path: '/feed',
      unread: 1,
    }),
  );
  const [first] = await shown();
  check(
    'the message shows',
    first?.title === 'Bob bothered you' && first?.path === '/feed',
    JSON.stringify(first),
  );
  await deliver('not JSON');
  check('a damaged message shows too', (await shown()).length === 2);
  // Chrome gives no tap on a notification to a test. This is what it sends.
  await p.evaluate(() =>
    navigator.serviceWorker.dispatchEvent(
      new MessageEvent('message', { data: { habits: 'open', path: '/feed' } }),
    ),
  );
  await sleep(300);
  check('a tap opens the page of the message', p.url() === `${SITE}/feed`);

  await open('/users/ann');
  const label = 'Send me notifications';
  const isOn = () =>
    p.$eval(`[aria-label="${label}"]`, (e) => e.getAttribute('aria-checked'));
  check('the switch is on', (await isOn()) === 'true', await isOn());
  await shot(p, 'settings');
  await tap(label);
  check('the switch turns them off', (await isOn()) === 'false');
  check('the address is gone', (await kept('test-address')) === null);
  await tap(label);
  check('the switch turns them on', (await isOn()) === 'true');
  await tap('Sign out');
  await p.waitForSelector('#email');
  await sleep(300);
  check('sign-out removes the address', (await kept('test-address')) === null);

  // Bob says no to the phone.
  const b = bob.p;
  await b.evaluate(() => sessionStorage.setItem('test-answer', 'denied'));
  await b.goto(`${SITE}/users/bob`);
  await b.waitForSelector(`[aria-label="${label}"]`);
  await b.$eval(`[aria-label="${label}"]`, (e) => e.click());
  await sleep(400);
  const after = await b.evaluate(() => document.body.innerText);
  check(
    'a "no" shows how to change it, with no switch',
    after.includes('Blocked on this') &&
      (await b.$(`[aria-label="${label}"]`)) === null,
  );
  await shot(b, 'blocked');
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
