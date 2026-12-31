/**
 * notifs.mjs: notifications in a real browser, with the real backend
 * (REQ-HABITS-031, REQ-HABITS-032). Chrome gives the message to the service
 * worker, so the test needs no push service. A false one gives the address.
 *
 * Run it: yarn workspace habits test:notifs. It builds the page first. It
 * uses its own ports and a new database in the temporary folder.
 */

import { run, sleep } from './app.mjs';

const onNewPage = () => {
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
};

await run(
  { name: 'notifs', port: 4184, onNewPage },
  async ({ SITE, person, check, shot }) => {
    const ann = await person('ann', 'Ann');
    const bob = await person('bob', 'Bob');
    const { p } = ann;
    const CARD = '.group.ask';
    const kept = (k) => p.evaluate((n) => sessionStorage.getItem(n), k);
    const { open, tap, text } = ann;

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
        new MessageEvent('message', {
          data: { habits: 'open', path: '/feed' },
        }),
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
    check(
      'sign-out removes the address',
      (await kept('test-address')) === null,
    );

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
  },
);
