/**
 * private.mjs: the real page, a real browser and the real backend, with a
 * proxy between them that keeps each byte the server gets (REQ-HABITS-023,
 * REQ-HABITS-024).
 *
 * Run it: yarn workspace habits test:private. It builds the page first. It
 * uses its own ports and a new database in the temporary folder.
 */

import { spawn } from 'node:child_process';
import { mkdtempSync, readdirSync, readFileSync } from 'node:fs';
import { createServer, request as httpRequest } from 'node:http';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createPageServer } from '../server.mjs';

const require = createRequire(import.meta.url);
const puppeteer = require('puppeteer');
const HERE = join(import.meta.dirname, '..');
const DIR = mkdtempSync(join(tmpdir(), 'habits-e2e-'));
const DB = join(DIR, 'habits.sqlite');
const API = 4171;
const PAGE = 4172;
const SITE = `http://localhost:${PAGE}`;

// Words that are nowhere else. Each one goes in through the page.
const SECRET = {
  name: 'Zanzibarium',
  changed: 'Quillfeather',
  label: 'Vexillology',
  option: 'Marzipanic',
  number: '73519',
  converted: 'Wobblegong',
  search: 'Kerfufflesome',
};
const OPEN = 'Openmarkerish';

let failed = 0;
const check = (name, good, detail = '') => {
  if (!good) failed++;
  console.log(good ? 'ok  ' : 'FAIL', name, good ? '' : detail);
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** The forms that a word can have in a file or a request. */
const forms = (word) => {
  const out = new Map();
  for (const w of new Set([word, word.toLowerCase(), word.toUpperCase()])) {
    const b = Buffer.from(w);
    out.set(`${w} plain`, b);
    out.set(`${w} hex`, Buffer.from(b.toString('hex')));
    out.set(`${w} utf16le`, Buffer.from(w, 'utf16le'));
    out.set(`${w} utf16be`, Buffer.from(w, 'utf16le').swap16());
    out.set(
      `${w} url`,
      Buffer.from([...b].map((x) => `%${x.toString(16)}`).join('')),
    );
    // base64 has 3 forms: it depends on the place of the word.
    for (const pad of [0, 1, 2]) {
      const s = Buffer.concat([Buffer.alloc(pad), b]).toString('base64');
      const from = Math.ceil((pad * 8) / 6);
      const to = Math.floor(((pad + b.length) * 8) / 6);
      out.set(`${w} base64+${pad}`, Buffer.from(s.slice(from, to)));
    }
  }
  return out;
};
const find = (word, buffers) => {
  const hits = [];
  for (const [form, bytes] of forms(word))
    for (const [where, b] of buffers)
      if (b.includes(bytes)) hits.push(`${form} in ${where}`);
  return hits;
};

const got = [];
let logs = '';
let dropSeal = false;
/** Holds back the answer to one path: `{ path, ms }`. */
let slow = null;

const backend = spawn('bun', ['src/index.ts'], {
  cwd: join(HERE, 'habits-be'),
  env: {
    ...process.env,
    HABITS_DEV_CODES: '1',
    LOG_LEVEL: 'debug',
    DB_PATH: DB,
    PORT: String(API),
  },
});
backend.stdout.on('data', (d) => {
  logs += d;
});
backend.stderr.on('data', (d) => {
  logs += d;
});

const page = createPageServer(
  join(HERE, 'dist'),
  `http://127.0.0.1:${API}`,
).listen(0);
const proxy = createServer((req, res) => {
  const chunks = [];
  req.on('data', (c) => chunks.push(c));
  req.on('end', () => {
    const body = Buffer.concat(chunks);
    got.push([
      `${req.method} ${req.url}`,
      Buffer.concat([
        Buffer.from(`${req.method} ${req.url}\n${JSON.stringify(req.headers)}`),
        body,
      ]),
    ]);
    if (dropSeal && req.url.endsWith('/seal')) return req.socket.destroy();
    const port = req.url.startsWith('/api/') ? API : page.address().port;
    const out = httpRequest(
      {
        port,
        host: '127.0.0.1',
        path: req.url,
        method: req.method,
        headers: req.headers,
      },
      (r) => {
        res.writeHead(r.statusCode, r.headers);
        const held =
          slow && req.method === 'GET' && req.url.startsWith(slow.path);
        const parts = [];
        r.on('data', (x) => parts.push(x));
        r.on('end', () =>
          setTimeout(() => res.end(Buffer.concat(parts)), held ? slow.ms : 0),
        );
      },
    );
    out.on('error', () => res.destroy());
    out.end(body);
  });
}).listen(PAGE);

/** One statement on the database file, from outside the backend: an admin. */
const sql = (text, ...args) =>
  new Promise((done, fail) => {
    const p = spawn('bun', [
      '-e',
      `const {Database}=require("bun:sqlite");const db=new Database(${JSON.stringify(DB)});db.run("PRAGMA busy_timeout=3000");console.log(JSON.stringify(db.query(${JSON.stringify(text)}).all(...${JSON.stringify(args)})))`,
    ]);
    let out = '';
    p.stdout.on('data', (d) => {
      out += d;
    });
    p.on('close', (c) =>
      c ? fail(new Error(`sql: ${text}`)) : done(JSON.parse(out)),
    );
  });
const files = () =>
  readdirSync(DIR).map((f) => [f, readFileSync(join(DIR, f))]);

const browser = await puppeteer.launch({ args: ['--no-sandbox'] });
const errors = [];
const device = async () => {
  const p = await (await browser.createBrowserContext()).newPage();
  await p.setViewport({ width: 390, height: 844, deviceScaleFactor: 2 });
  await p.setUserAgent(
    'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1',
  );
  // The share menu and the clipboard of the phone.
  await p.evaluateOnNewDocument(() => {
    window.sent = [];
    navigator.share = async (x) => window.sent.push(x.text);
    Object.defineProperty(navigator, 'clipboard', {
      value: { writeText: async (x) => window.sent.push(x) },
    });
  });
  p.setDefaultTimeout(8000);
  p.on('pageerror', (e) => errors.push(String(e)));
  p.asked = 0;
  p.answer = true;
  p.on('dialog', (d) => {
    p.asked++;
    return p.answer ? d.accept() : d.dismiss();
  });
  return p;
};
// A page in the background has no animation frames, so look by time.
const POLL = { polling: 50 };
/** A phone that can make passkeys. synced: they go to the next phone. */
const withPasskeys = async (p, synced) => {
  const cdp = await p.createCDPSession();
  await cdp.send('WebAuthn.enable');
  await cdp.send('WebAuthn.addVirtualAuthenticator', {
    options: {
      protocol: 'ctap2',
      ctap2Version: 'ctap2_1',
      transport: 'internal',
      hasResidentKey: true,
      hasUserVerification: true,
      hasPrf: true,
      isUserVerified: true,
      automaticPresenceSimulation: true,
      defaultBackupEligibility: synced,
      defaultBackupState: synced,
    },
  });
};
const text = (p) => p.evaluate(() => document.body.innerText);
const wait = (p, t) =>
  p
    .waitForFunction((x) => document.body.innerText.includes(x), POLL, t)
    .catch(async () => {
      throw new Error(`no text "${t}" in: ${(await text(p)).slice(0, 500)}`);
    });
const gone = (p, t) =>
  p.waitForFunction((x) => !document.body.innerText.includes(x), POLL, t);
const click = async (p, name) => {
  await p
    .waitForFunction(
      (t) => {
        const all = [...document.querySelectorAll('a,button')];
        const e =
          all.find((x) => x.getAttribute('aria-label') === t) ??
          all.find((x) => x.textContent.trim() === t) ??
          all.find((x) => x.textContent.trim().startsWith(t));
        if (!e || e.disabled) return false;
        e.click();
        return true;
      },
      POLL,
      name,
    )
    .catch(() => {
      throw new Error(`no button "${name}"`);
    });
  await sleep(150);
};
const type = async (p, label, value) => {
  const e = await p.waitForSelector(`input[aria-label="${label}"]`);
  await e.focus();
  await e.evaluate((x) => x.select());
  await e.type(value);
};
const saved = (p) =>
  sleep(700).then(() =>
    p.waitForFunction(
      () =>
        document.querySelector('.label-end output')?.textContent === 'Saved',
      POLL,
    ),
  );
const row = (p, name) =>
  p.evaluate((n) => {
    const r = [...document.querySelectorAll('.row-wrap,.row')].find(
      (x) => x.querySelector('.name')?.textContent === n,
    );
    return r?.querySelector('.value')?.textContent;
  }, name);
const signIn = async (p, email = 'ann@example.com') => {
  await p.goto(`${SITE}/log`);
  await p.waitForSelector('#email');
  await p.type('#email', email);
  await p.click('button[type=submit]');
  await wait(p, 'Local code');
  await p.type('#code', (await text(p)).match(/Local code: (\d{6})/)[1]);
  await p.click('button[type=submit]');
};
const shot = (p, name) =>
  process.env.SHOTS
    ? p.screenshot({
        path: `${process.env.SHOTS}/p-${name}.png`,
        fullPage: true,
      })
    : undefined;

try {
  for (let i = 0; i < 50; i++) {
    if (
      await fetch(`${SITE}/api/habits/health`).then(
        (r) => r.ok,
        () => false,
      )
    )
      break;
    await sleep(100);
  }
  const a = await device();
  await withPasskeys(a, false);
  await signIn(a);
  await wait(a, 'Welcome');
  const username = await a.$('input.inline');
  await username.evaluate((x) => x.select());
  await username.type('ann');
  await a.click('button[type=submit]');
  await wait(a, 'Add your first habit');

  // An open habit, so the search has something to find.
  await a.goto(`${SITE}/log/new`);
  await wait(a, 'WHAT DO YOU LOG?');
  await type(a, 'Name of the habit', OPEN);
  await click(a, 'Add to my log');
  await wait(a, 'LOGGED');
  await click(a, OPEN);
  await saved(a);

  // A private habit from the start. The setup is in the form.
  await a.goto(`${SITE}/log/new`);
  await wait(a, 'WHAT DO YOU LOG?');
  await type(a, 'Name of the habit', SECRET.name);
  await click(a, 'Pick from a list');
  await type(a, 'New option', SECRET.option);
  await click(a, 'Add');
  await click(a, '+ Number');
  await type(a, 'Name of the number', SECRET.label);
  await click(a, 'Any is done');
  await click(a, 'Private');
  await wait(a, 'can’t read them');
  await shot(a, 'setup');
  await click(a, 'Create a passkey');
  await wait(a, 'You don’t have a recovery code');
  await wait(a, 'This passkey only works on this device');
  await shot(a, 'warning');
  await click(a, 'Get my recovery code');
  await wait(a, 'We can’t recover it for you.');
  const code = await a.$eval('.recovery', (e) => e.textContent);
  const kinds = async () =>
    (await sql('SELECT kind FROM vault_keys ORDER BY kind'))
      .map((k) => k.kind)
      .join();
  check(
    'no code is saved before the user has it',
    (await kinds()) === 'passkey',
    await kinds(),
  );
  await shot(a, 'code');
  await click(a, 'Send it to myself');
  await click(a, 'Copy to clipboard');
  await wait(a, 'Copied to clipboard');
  const sent = await a.evaluate(() => window.sent);
  check(
    'the share menu and the clipboard get the code',
    sent[0] === `My Habits recovery code: ${code}` && sent[1] === code,
    JSON.stringify(sent),
  );
  await gone(a, 'Copied to clipboard');
  check('the pop-up goes away', true);
  await click(a, 'I’ve saved it');
  await gone(a, 'We can’t recover it for you.');
  check('then the code works too', (await kinds()) === 'passkey,recovery');
  check(
    'the warning goes away',
    !(await text(a)).includes('You don’t have a recovery code'),
  );
  check(
    'the form keeps its values during the setup',
    (await a.$eval('input[aria-label="Name of the habit"]', (e) => e.value)) ===
      SECRET.name,
  );
  await click(a, 'Add to my log');
  await wait(a, 'LOGGED');
  await click(a, SECRET.name);
  await click(a, SECRET.option);
  await type(a, `${SECRET.name}, ${SECRET.label}`, SECRET.number);
  await saved(a);
  await a.reload();
  await wait(a, 'LOGGED');
  await wait(a, SECRET.name);
  await sleep(300);
  check(
    'the entry comes back after a reload, with no question',
    (await row(a, SECRET.name)) === SECRET.option,
    await row(a, SECRET.name),
  );
  await shot(a, 'log');

  // Rename it, look at it in each view, and with a filter.
  await a.goto(`${SITE}/log/edit`);
  await wait(a, SECRET.name);
  await click(a, SECRET.name);
  await wait(a, 'DETAILS');
  check(
    'its URL has a random name',
    /\/log\/edit\/p-[0-9a-f]{32}$/.test(a.url()),
    a.url(),
  );
  await type(a, 'Name of the habit', SECRET.changed);
  await click(a, 'Save');
  await wait(a, 'Edit habits');
  await wait(a, SECRET.changed);
  await a.goto(`${SITE}/calendar`);
  await wait(a, 'SHOW ONLY');
  await sleep(300);
  check(
    'the day is green with both habits done',
    (await a.$$('.cal-cell .dot.full')).length === 1,
  );
  check(
    'the calendar has the private habit as one item, with no value',
    /Private habit\s+Done/.test(await text(a)),
    await text(a),
  );
  await shot(a, 'calendar');
  await click(a, 'Private habit');
  await a.reload();
  await wait(a, 'SHOW ONLY');
  await sleep(300);
  check(
    'the calendar filter works with a private habit',
    (await a.$$('.cal-cell .dot.full')).length === 1 &&
      a.url().includes('habits=p-'),
    a.url(),
  );
  // A screenshot of any page but the log has no private name.
  for (const [path, ready] of [
    ['/calendar', 'SHOW ONLY'],
    ['/feed', 'Invite a friend'],
    ['/users', 'FOLLOWING'],
    ['/users/ann', 'SETTINGS'],
    ['/notifs', 'Notif tray'],
    ['/private', 'encrypted'],
  ]) {
    await a.goto(`${SITE}${path}`);
    await wait(a, ready);
    await sleep(400);
    const all = await a.evaluate(() => document.documentElement.outerHTML);
    check(
      `${path} has no private name`,
      !all.includes(SECRET.changed) && !all.includes(SECRET.name),
    );
  }
  await a.goto(`${SITE}/log`);
  await wait(a, SECRET.changed);
  check('the log still has the private name', true);
  // The search and the name from it stay in the browser.
  await a.goto(`${SITE}/log/add`);
  await wait(a, 'POPULAR');
  await a.type('input[type=search]', SECRET.search);
  await wait(a, 'No public habit matches');
  await sleep(500);
  await click(a, '+Make');
  await wait(a, 'WHAT DO YOU LOG?');
  const typed = () =>
    a.$eval('input[aria-label="Name of the habit"]', (e) => e.value);
  check('the search word goes to the form', (await typed()) === SECRET.search);
  await a.reload();
  await wait(a, 'WHAT DO YOU LOG?');
  check('it stays after a reload', (await typed()) === SECRET.search);
  await a.goBack();
  await wait(a, 'No public habit matches');
  await a.reload();
  await wait(a, 'No public habit matches');

  // An open habit with entries becomes private.
  await a.goto(`${SITE}/log/new`);
  await wait(a, 'WHAT DO YOU LOG?');
  await type(a, 'Name of the habit', SECRET.converted);
  await click(a, 'Add to my log');
  await wait(a, 'LOGGED');
  await click(a, SECRET.converted);
  await saved(a);
  check(
    'before: the open habit is in the database',
    find(SECRET.converted, files()).length > 0,
  );
  await a.goto(`${SITE}/log/edit`);
  await wait(a, SECRET.converted);
  const before = await sql('SELECT * FROM entries ORDER BY habit_id');
  dropSeal = true;
  await click(a, `${SECRET.converted}: private`);
  await wait(a, 'isn’t encrypted. Try again.');
  dropSeal = false;
  check(
    'an interrupted encryption changes nothing',
    JSON.stringify(await sql('SELECT * FROM entries ORDER BY habit_id')) ===
      JSON.stringify(before),
  );
  await wait(a, SECRET.converted);
  await click(a, `${SECRET.converted}: private`);
  await wait(a, 'is private. Only you can read it.');
  await shot(a, 'edit');
  await a.goto(`${SITE}/log`);
  await wait(a, 'LOGGED');
  await wait(a, SECRET.converted);
  await sleep(300);
  const names = (p) =>
    p.$$eval('.group .name', (x) => x.map((e) => e.textContent).join());
  check(
    'it keeps its place',
    (await names(a)) === `${OPEN},${SECRET.changed},${SECRET.converted}`,
    await names(a),
  );
  check(
    'its entry comes with it',
    (await row(a, SECRET.converted)) === 'Done',
    await row(a, SECRET.converted),
  );

  // The jobs that write emails.
  const today = new Date().toLocaleDateString('en-CA');
  for (const [job, body] of [
    ['remind', { date: '2026-01-02' }],
    ['review', { period: 'week', date: today }],
  ])
    await fetch(`http://127.0.0.1:${API}/api/habits/internal/${job}`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(body),
    });

  // The search: files, the backup of the database, the logs, each request.
  await sql(`VACUUM INTO '${join(DIR, 'backup.sqlite')}'`);
  const server = [...files(), ['the log', Buffer.from(logs)]];
  check(
    'the search finds the open habit in the files',
    find(OPEN, server).length > 0,
  );
  check(
    'the search finds the open habit in the requests',
    find(OPEN, got).length > 0,
  );
  // The habit that was open had its name in the requests and the debug log
  // up to the request that encrypts it. After that, nothing has the name.
  const sealedAt = got.findLastIndex(([n]) => n.endsWith('/seal'));
  for (const [k, word] of Object.entries(SECRET)) {
    const hits =
      k === 'converted'
        ? [...find(word, files()), ...find(word, got.slice(sealedAt + 1))]
        : [...find(word, server), ...find(word, got)];
    check(
      `no trace of the ${k}`,
      hits.length === 0,
      JSON.stringify(hits.slice(0, 8)),
    );
  }
  const plainCode = code.replace(/-/g, '');
  check(
    'no trace of the recovery code',
    [
      ...find(code, server),
      ...find(code, got),
      ...find(plainCode, server),
      ...find(plainCode, got),
    ].length === 0,
  );
  check(
    'the log has each request line, so its search is real',
    logs.includes('/api/habits/log'),
  );

  // A new phone: the email sign-in, then the recovery code.
  const b = await device();
  await withPasskeys(b, true);
  await signIn(b);
  await wait(b, 'private habits are locked');
  check(
    'a new phone does not show the private habits',
    !(await text(b)).includes(SECRET.changed),
  );
  await click(b, 'Unlock');
  await wait(b, 'Unlock your private habits');
  await click(b, 'Use my recovery code');
  await shot(b, 'locked');
  await type(
    b,
    'Recovery code',
    `${code.slice(0, -1)}${code.endsWith('0') ? '1' : '0'}`,
  );
  await click(b, 'Unlock');
  await wait(b, 'That’s not your recovery code');
  await type(b, 'Recovery code', code.toLowerCase().replace(/-/g, ' '));
  await click(b, 'Unlock');
  await wait(b, 'Create a passkey on this phone?');
  await shot(b, 'offer');
  await click(b, 'Create passkey');
  await wait(b, 'Passkey created');
  await wait(b, '2 private habits are encrypted');
  check(
    'the new phone has its own passkey',
    (await kinds()) === 'passkey,passkey,recovery',
    await kinds(),
  );
  await shot(b, 'open');
  await b.goto(`${SITE}/log`);
  await wait(b, SECRET.changed);
  await sleep(300);
  check(
    'the recovery code gives the same entries',
    (await row(b, SECRET.converted)) === 'Done' &&
      (await row(b, SECRET.changed)) === SECRET.option,
  );

  // Sign out removes the key. The passkey opens it again.
  await a.goto(`${SITE}/users/ann`);
  await click(a, 'Sign out');
  await a.waitForSelector('#email');
  await signIn(a);
  await wait(a, 'private habits are locked');
  await click(a, 'Unlock');
  await click(a, 'Use my passkey');
  await wait(a, '2 private habits are encrypted');
  await click(a, 'Lost your recovery code?');
  check('the lost code has a URL', a.url().endsWith('/private/code'));
  await a.reload();
  await wait(a, 'Your passkey still works');
  await click(a, 'Get a new code');
  await wait(a, 'We can’t recover it for you.');
  const code2 = await a.$eval('.recovery', (e) => e.textContent);
  // The code works only after "I've saved it" (REQ-HABITS-038).
  await a.evaluate(() =>
    [...document.querySelectorAll('.tabs a')]
      .find((t) => t.innerText.trim() === 'Feed')
      .click(),
  );
  await sleep(300);
  check(
    'to leave with a new code asks first',
    (await a.evaluate(() => document.body.innerText)).includes(
      'This code doesn’t work yet',
    ),
  );
  await click(a, 'Stay on this page');
  await click(a, 'I’ve saved it');
  await wait(
    a,
    'Your new recovery code is ready. The old one no longer works.',
  );
  check('a new code is a different code', code2 !== code);

  // An admin changes one entry: an error, and not an empty day.
  const [bad] = await sql(
    'SELECT e.habit_id, e.date, e.data FROM entries e JOIN user_habits h ON h.id = e.habit_id WHERE h.sealed IS NOT NULL ORDER BY e.habit_id LIMIT 1',
  );
  const broken =
    bad.data.slice(0, 60) +
    (bad.data[60] === 'A' ? 'B' : 'A') +
    bad.data.slice(61);
  await sql(
    'UPDATE entries SET data = ? WHERE habit_id = ? AND date = ?',
    broken,
    bad.habit_id,
    bad.date,
  );
  await a.goto(`${SITE}/log`);
  await wait(a, 'can’t be read');
  await shot(a, 'damaged');
  check(
    'a changed row does not look like an empty day',
    (await a.$$('.strip .dot.unreadable')).length === 1,
  );
  await click(a, SECRET.changed).catch(() => undefined);
  await sleep(900);
  const [after] = await sql(
    'SELECT data FROM entries WHERE habit_id = ? AND date = ?',
    bad.habit_id,
    bad.date,
  );
  check('the page does not write over it', after.data === broken);
  // The entry of another habit in its place fails too.
  const [other] = await sql(
    'SELECT e.data FROM entries e JOIN user_habits h ON h.id = e.habit_id WHERE h.sealed IS NOT NULL AND e.habit_id <> ?',
    bad.habit_id,
  );
  await sql(
    'UPDATE entries SET data = ? WHERE habit_id = ? AND date = ?',
    other.data,
    bad.habit_id,
    bad.date,
  );
  await a.reload();
  await wait(a, 'can’t be read');
  check(
    'a row from another habit does not open',
    (await a.$$('.strip .dot.unreadable')).length === 1,
  );
  await sql(
    'UPDATE entries SET data = ? WHERE habit_id = ? AND date = ?',
    bad.data,
    bad.habit_id,
    bad.date,
  );

  // Open again.
  await a.goto(`${SITE}/log/edit`);
  await wait(a, SECRET.converted);
  await click(a, `${SECRET.converted}: private`);
  await wait(a, `Your followers can see ${SECRET.converted}`);
  await a.goto(`${SITE}/log`);
  await wait(a, SECRET.converted);
  await sleep(300);
  check(
    'an open habit keeps its entry',
    (await row(a, SECRET.converted)) === 'Done',
  );

  // Move a private habit up, then the open ones on a locked phone.
  await a.goto(`${SITE}/log/edit`);
  await wait(a, SECRET.changed);
  const up = async (p, name) => {
    const h = await p.$(`button[aria-label^="Move ${name}"]`);
    await h.focus();
    await h.press('ArrowUp');
    await sleep(500);
  };
  await up(a, SECRET.changed);
  await a.reload();
  await wait(a, SECRET.changed);
  const full = `${SECRET.changed},${OPEN},${SECRET.converted}`;
  check(
    'a private habit moves',
    (await names(a)).startsWith(full),
    await names(a),
  );
  const c = await device();
  await signIn(c);
  await wait(c, '1 private habit is locked');
  await c.goto(`${SITE}/log/edit`);
  await wait(c, SECRET.converted);
  await up(c, SECRET.converted);
  await a.reload();
  await wait(a, SECRET.changed);
  check(
    'a move on a locked phone keeps the place of the private one',
    (await names(a)).startsWith(
      `${SECRET.changed},${SECRET.converted},${OPEN}`,
    ),
    await names(a),
  );

  // The form asks before it shows a private habit to others.
  await click(a, SECRET.changed);
  await wait(a, 'DETAILS');
  await click(a, 'Private');
  a.answer = false;
  const asked = a.asked;
  await click(a, 'Save');
  await sleep(400);
  check(
    'the form asks first',
    a.asked === asked + 1 &&
      (await sql('SELECT 1 FROM user_habits WHERE sealed IS NOT NULL'))
        .length === 1,
  );
  a.answer = true;

  // Each key is lost on this phone: start again, while `a` is open.
  await a.goto(`${SITE}/log/edit`);
  await wait(a, SECRET.converted);
  await c.goto(`${SITE}/log`);
  await wait(c, '1 private habit is locked');
  await click(c, 'Unlock');
  await click(c, 'Delete them and start again');
  await wait(c, 'Create a passkey');
  await c.goto(`${SITE}/log`);
  await wait(c, OPEN);
  check(
    'to start again keeps the open habits',
    (await text(c)).includes(SECRET.converted) &&
      !(await text(c)).includes('locked'),
  );
  // The phone sets up a new vault. The other page still has the old key.
  await c.goto(`${SITE}/private`);
  await click(c, 'Use a recovery code');
  await wait(
    c,
    'If you lose it, you lose your private habits for good. We can’t recover it for you.',
  );
  const code3 = await c.$eval('.recovery', (e) => e.textContent);
  await type(c, 'Type the last 4 characters', 'ZZZZ');
  await click(c, 'I’ve saved it');
  await wait(c, 'Those aren’t the last 4');
  await type(c, 'Type the last 4 characters', code3.slice(-4));
  await click(c, 'I’ve saved it');
  await wait(c, 'No private habits yet');
  await click(a, `${SECRET.converted}: private`);
  await wait(a, 'changed on another device');
  const kept = await sql(
    'SELECT name FROM user_habits WHERE sealed IS NULL ORDER BY position',
  );
  check(
    'an old key encrypts nothing',
    kept.length === 2 && kept.some((h) => h.name === SECRET.converted),
    JSON.stringify(kept),
  );

  // Encrypt on one phone, while the log is open on the other one.
  await a.goto(`${SITE}/log`);
  await wait(a, SECRET.converted);
  await sleep(300);
  await c.goto(`${SITE}/log/edit`);
  await wait(c, SECRET.converted);
  await click(c, `${SECRET.converted}: private`);
  await wait(c, 'is private. Only you can read it.');
  await click(a, SECRET.converted);
  await wait(a, 'The habit changed');
  await wait(a, '1 private habit is locked');
  check(
    'an old page says that it did not save, and shows what is there',
    (await row(a, SECRET.converted)) === undefined,
  );

  // Another person signs in, in a second tab of the same browser.
  const tab2 = await c.browserContext().newPage();
  tab2.setDefaultTimeout(8000);
  await c.goto(`${SITE}/log`);
  await wait(c, SECRET.converted);
  await tab2.goto(`${SITE}/users/ann`);
  await click(tab2, 'Sign out');
  await signIn(tab2, 'dan@example.com');
  await wait(tab2, 'Welcome');
  await tab2.$eval('input.inline', (x) => x.select());
  await tab2.type('input.inline', 'dan');
  await tab2.click('button[type=submit]');
  await wait(tab2, 'Add your first habit');
  await c.bringToFront();
  check(
    'the first tab is on the screen again',
    (await c.evaluate(() => document.visibilityState)) === 'visible',
  );
  await c.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await wait(c, 'Add your first habit');
  check(
    'nothing of the first person stays on the screen',
    !(await text(c)).includes(SECRET.converted),
  );
  check(
    'no sideways scroll',
    (await c.evaluate(() => document.documentElement.scrollWidth)) <= 390,
  );

  // Slow answers, and a browser that cannot save the key.
  const back = (p) =>
    p.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  const e = await device();
  await e.bringToFront();
  await signIn(e, 'eve@example.com');
  await wait(e, 'Welcome');
  await e.$eval('input.inline', (x) => x.select());
  await e.type('input.inline', 'eve');
  await e.click('button[type=submit]');
  await wait(e, 'Add your first habit');
  await e.goto(`${SITE}/log/new`);
  await wait(e, 'WHAT DO YOU LOG?');
  await type(e, 'Name of the habit', 'Alpha');
  await click(e, 'Add to my log');
  await wait(e, 'LOGGED');
  // Another device adds a habit, so the days load again during a tap.
  await e.evaluate(() =>
    fetch('/api/habits/mine', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        name: 'Beta',
        spec: {
          fields: [{ id: 'a', label: 'A', kind: 'check', extra: false }],
          need: 'all',
          rest: false,
        },
      }),
    }),
  );
  slow = { path: '/api/habits/log', ms: 1500 };
  await click(e, 'Alpha');
  await back(e);
  await wait(e, 'Beta');
  await sleep(2500);
  slow = null;
  check(
    'a slow old answer does not hide a saved tap',
    (await row(e, 'Alpha')) === 'Done',
    await row(e, 'Alpha'),
  );

  await e.goto(`${SITE}/private`);
  await click(e, 'Use a recovery code');
  await wait(
    e,
    'If you lose it, you lose your private habits for good. We can’t recover it for you.',
  );
  const code4 = await e.$eval('.recovery', (x) => x.textContent);
  slow = { path: '/api/habits/vault', ms: 2000 };
  await back(e);
  await sleep(200);
  await type(e, 'Type the last 4 characters', code4.slice(-4));
  await click(e, 'I’ve saved it');
  await wait(e, 'No private habits yet');
  await sleep(2300);
  slow = null;
  await e.reload();
  await wait(e, 'Private habits');
  await sleep(300);
  check(
    'a slow old answer does not lock a new vault',
    (await text(e)).includes('No private habits yet'),
    await text(e),
  );
  await e.goto(`${SITE}/log/edit`);
  await click(e, 'Alpha: private');
  await wait(e, 'is private. Only you can read it.');

  const f = await device();
  await f.evaluateOnNewDocument(() => {
    IDBObjectStore.prototype.put = () => {
      throw new Error('no storage');
    };
  });
  await f.bringToFront();
  await signIn(f, 'eve@example.com');
  await wait(f, 'is locked');
  await click(f, 'Unlock');
  await type(f, 'Recovery code', code4);
  await click(f, 'Unlock');
  await wait(f, 'private habit is encrypted');
  check(
    'a user with only a code gets no question about a passkey',
    !(await text(f)).includes('Create a passkey on this phone?'),
  );
  await click(f, 'Log');
  await click(f, 'Edit');
  await click(f, 'Alpha');
  await wait(f, 'DETAILS');
  await type(f, 'Name of the habit', 'Alpha two');
  await back(f);
  await sleep(600);
  check(
    'a browser that cannot save the key keeps the form',
    (await f
      .$eval('input[aria-label="Name of the habit"]', (x) => x.value)
      .catch(() => '')) === 'Alpha two',
    await text(f),
  );

  // A user with only a code adds a passkey later.
  await withPasskeys(e, true);
  await e.bringToFront();
  await e.goto(`${SITE}/private`);
  await click(e, 'Add a passkey');
  await type(e, 'Recovery code', code4);
  await click(e, 'Create passkey');
  await wait(e, 'Passkey created.');
  await wait(e, 'Alternatively, use the recovery code you created.');
  check(
    'a user with only a code can add a passkey',
    (await text(e)).includes('Lost your recovery code?'),
  );
  await e.goto(`${SITE}/users/eve`);
  await click(e, 'Sign out');
  await e.waitForSelector('#email');
  await signIn(e, 'eve@example.com');
  await wait(e, 'is locked');
  await click(e, 'Unlock');
  await click(e, 'Use my recovery code');
  await type(e, 'Recovery code', code4);
  await click(e, 'Unlock');
  await click(e, 'Create passkey');
  await wait(e, 'This device already has your passkey.');
  check('a second passkey on the same phone is refused, with the reason', true);
  await shot(e, 'has-one');

  // One tap on the lock, then the passkey. No code, and no second tap.
  const h = await device();
  await h.bringToFront();
  await withPasskeys(h, true);
  await signIn(h, 'hal@example.com');
  await wait(h, 'Welcome');
  await h.$eval('input.inline', (x) => x.select());
  await h.type('input.inline', 'hal');
  await h.click('button[type=submit]');
  await wait(h, 'Add your first habit');
  for (const n of ['Minoxidil', 'Guitar']) {
    await h.goto(`${SITE}/log/new`);
    await wait(h, 'WHAT DO YOU LOG?');
    await type(h, 'Name of the habit', n);
    await click(h, 'Add to my log');
    await wait(h, 'LOGGED');
  }
  const hal = () =>
    sql(
      "SELECT h.name, h.sealed IS NOT NULL AS sealed FROM user_habits h JOIN users u ON u.id = h.user_id WHERE u.username = 'hal' ORDER BY h.name",
    );
  await h.goto(`${SITE}/log/edit`);
  await wait(h, 'Minoxidil');
  await shot(h, 'f1');
  await click(h, 'Minoxidil: private');
  await wait(h, 'Create a passkey');
  await shot(h, 'f2');
  await click(h, 'Create a passkey');
  await wait(h, 'Your habit is private. Only you can read it.');
  await wait(h, 'gone for good');
  const saw = await hal();
  check(
    'the passkey encrypts the habit of the lock, and no other one',
    saw.length === 2 &&
      saw.some((x) => x.sealed && x.name === '') &&
      saw.some((x) => !x.sealed && x.name === 'Guitar'),
    JSON.stringify(saw),
  );
  check(
    'a synced passkey has the text about iPhone and Android',
    (await text(h)).includes('before you switch between iPhone and Android') &&
      !(await text(h)).includes('only works on this device'),
  );
  await wait(
    h,
    'A recovery code will always allow you to recover your activities. Save it!',
  );
  await shot(h, 'f3');
  await click(h, 'Not now');
  await wait(h, 'Edit habits');
  await sleep(500);
  check(
    'the new private habit is open on this phone, in its place',
    (await names(h)) === 'Minoxidil,Guitar' &&
      !(await text(h)).includes('locked'),
    await text(h),
  );
  await shot(h, 'f4');
  await h.goto(`${SITE}/private`);
  await wait(h, 'gone for good');
  check('the warning stays on the page Private habits', true);
  check(
    'it offers no way that needs a code',
    !(await text(h)).includes('Create passkey') &&
      !(await text(h)).includes('Lost your recovery code'),
  );
  await click(h, 'Log');
  await h.goBack();
  await wait(h, 'gone for good');
  await sleep(300);
  check(
    'Back does not encrypt something else',
    (await hal()).filter((x) => x.sealed).length === 1,
  );

  // Only the passkey opens it after a sign-out.
  await h.goto(`${SITE}/users/hal`);
  await click(h, 'Sign out');
  await h.waitForSelector('#email');
  await signIn(h, 'hal@example.com');
  await wait(h, 'is locked');
  await click(h, 'Unlock');
  await wait(h, 'Use my passkey');
  check(
    'a locked device with no code says where to get one',
    (await text(h)).includes('Get a recovery code from a phone') &&
      (await h.$('input[aria-label="Recovery code"]')) === null,
  );
  await shot(h, 'f5');
  await click(h, 'Use my passkey');
  await wait(h, 'Your private habit is encrypted');

  // A code much later: the passkey makes it. It opens a phone with no passkey.
  await click(h, 'Get my recovery code');
  await wait(h, 'We can’t recover it for you.');
  const code5 = await h.$eval('.recovery', (x) => x.textContent);
  await shot(h, 'f6');
  await click(h, 'I’ve saved it');
  await wait(h, 'Recovery code created.');
  check(
    'the warning goes after a late code',
    !(await text(h)).includes('You don’t have a recovery code'),
  );
  const k = await device();
  await k.bringToFront();
  await signIn(k, 'hal@example.com');
  await wait(k, 'is locked');
  await click(k, 'Unlock');
  await click(k, 'Use my recovery code');
  await type(k, 'Recovery code', code5);
  await click(k, 'Unlock');
  await wait(k, 'Create a passkey on this phone?');
  await click(k, 'Not now');
  check(
    'the late code opens a new phone',
    (await text(k)).includes('Your private habit is encrypted'),
  );
  // Discard both: the habits open first, and no entry is lost.
  await h.bringToFront();
  const entriesOf = () =>
    sql(
      "SELECT e.date, e.data FROM entries e JOIN user_habits x ON x.id = e.habit_id JOIN users u ON u.id = x.user_id WHERE u.username = 'hal' ORDER BY e.date",
    );
  await h.goto(`${SITE}/log`);
  await wait(h, 'LOGGED');
  // Both habits. The first one is the private one.
  for (const row of await h.$$('.row-wrap .row')) await row.click();
  for (const chip of await h.$$('.row-body [role=switch], .row-body .chip'))
    await chip.click();
  await h.click('button[aria-label$=" more"]');
  await sleep(1500);
  await saved(h);
  const values = async () => [
    await row(h, 'Minoxidil'),
    await row(h, 'Guitar'),
  ];
  const valuesBefore = await values();
  // The second habit is private too.
  await h.goto(`${SITE}/log/edit`);
  await click(h, 'Guitar: private');
  await wait(h, 'Guitar is private. Only you can read it.');
  const sealedRows = await entriesOf();
  await h.goto(`${SITE}/private`);
  await wait(h, 'Discard my passkey and recovery code');
  await h.evaluate(() => {
    window.signals = [];
    PublicKeyCredential.signalUnknownCredential = async (o) => {
      window.signals.push(o);
    };
  });
  const openDialog = async () => {
    await click(h, 'Discard my passkey and recovery code');
    await wait(h, 'be private any more.');
  };
  await openDialog();
  await shot(h, 'd1');
  await click(h, 'Cancel');
  check(
    'Cancel discards nothing',
    (await hal()).filter((x) => x.sealed).length === 2 &&
      (await h.evaluate(() => window.signals.length)) === 0,
  );
  // The second habit does not open: the keys and the habit must stay.
  await h.evaluate(() => {
    const real = window.fetch;
    let n = 0;
    window.fetch = (url, init) =>
      String(url).endsWith('/unseal') && ++n === 2
        ? Promise.reject(new TypeError('no network'))
        : real(url, init);
  });
  await openDialog();
  check(
    'the dialog gives the number of habits, and no name',
    (await text(h)).includes('2 private habits won’t be private any more.'),
  );
  await click(h, 'Discard and show my habits');
  await wait(h, 'One habit is still private. Try again.');
  await shot(h, 'd3');
  check(
    'an error in the middle keeps the passkey, the code and the other habit',
    (await hal()).filter((x) => x.sealed).length === 1 &&
      (await h.evaluate(() => window.signals.length)) === 0 &&
      (
        await sql(
          "SELECT k.kind FROM vault_keys k JOIN users u ON u.id = k.user_id WHERE u.username = 'hal'",
        )
      ).length === 2,
  );
  await openDialog();
  await click(h, 'Discard and show my habits');
  await wait(h, 'Your passkey and recovery code are discarded');
  await shot(h, 'd2');
  const [halVault] = await sql(
    "SELECT COUNT(*) AS n FROM vaults v JOIN users u ON u.id = v.user_id WHERE u.username = 'hal'",
  );
  const openRows = await entriesOf();
  check(
    'the discard opens each habit, and then deletes the keys',
    (await hal()).every((x) => !x.sealed && x.name !== '') && halVault.n === 0,
    JSON.stringify(await hal()),
  );
  check(
    'no entry is lost, and each one is readable',
    sealedRows.length > 0 &&
      openRows.length === sealedRows.length &&
      openRows.every((x) => JSON.parse(x.data).values),
    JSON.stringify([sealedRows.length, openRows]),
  );
  const signals = await h.evaluate(() => window.signals);
  check(
    'the page asks the browser to delete the passkey',
    signals.length === 1 &&
      signals[0].rpId === 'localhost' &&
      /^[\w-]{16,}$/.test(signals[0].credentialId),
    JSON.stringify(signals),
  );
  await click(h, 'Done');
  await wait(h, 'SETTINGS');
  await h.goto(`${SITE}/log`);
  await wait(h, 'LOGGED');
  await sleep(500);
  check(
    'the log shows the same values as before',
    valuesBefore.every((x) => x && x !== 'Not done') &&
      JSON.stringify(await values()) === JSON.stringify(valuesBefore),
    JSON.stringify([valuesBefore, await values()]),
  );
  await h.goto(`${SITE}/private`);
  await wait(h, 'Create a passkey');
  check('the page starts again from the setup', true);

  check(
    'no request had a code of the user',
    [code, code5].every(
      (x) =>
        find(x, got).length === 0 &&
        find(x.replace(/-/g, ''), got).length === 0,
    ),
  );
} catch (e) {
  failed++;
  console.log('STOP', e.message);
  for (const [i, c] of browser.browserContexts().entries())
    for (const p of await c.pages())
      await Promise.race([shot(p, `stop-${i}`), sleep(2000)]).catch(() => 0);
}
check('no errors in the page', errors.length === 0, errors);
await browser.close();
backend.kill();
proxy.close();
page.close();
console.log(failed ? `${failed} failed` : 'all good');
process.exit(failed ? 1 : 0);
