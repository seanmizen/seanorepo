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
        r.pipe(res);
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
  p.setDefaultTimeout(8000);
  p.on('pageerror', (e) => errors.push(String(e)));
  p.on('dialog', (d) => d.accept());
  return p;
};
// A page in the background has no animation frames, so look by time.
const POLL = { polling: 50 };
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
const signIn = async (p) => {
  await p.goto(`${SITE}/log`);
  await p.waitForSelector('#email');
  await p.type('#email', 'ann@example.com');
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
  const cdp = await a.createCDPSession();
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
    },
  });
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
  await wait(a, 'nobody can get your private habits back');
  await shot(a, 'setup');
  await click(a, 'Set up with a passkey');
  await wait(a, 'YOUR RECOVERY CODE');
  const code = await a.$eval('.recovery', (e) => e.textContent);
  check(
    'nothing is saved before the user has the code',
    (await sql('SELECT * FROM vaults')).length === 0,
  );
  await shot(a, 'code');
  await type(a, 'Type the last 4 characters', 'ZZZZ');
  await click(a, 'I have saved it');
  await wait(a, 'Those are not the last 4');
  await type(a, 'Type the last 4 characters', code.slice(-4));
  await click(a, 'I have saved it');
  await gone(a, 'YOUR RECOVERY CODE');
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
    (await text(a)).includes(SECRET.number) ||
      (await row(a, SECRET.name)) !== 'Not done',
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
  await click(a, SECRET.changed);
  await a.reload();
  await wait(a, 'SHOW ONLY');
  await sleep(300);
  check(
    'the calendar filter works with a private habit',
    (await a.$$('.cal-cell .dot.full')).length === 1 &&
      a.url().includes('habits=p-'),
    a.url(),
  );
  // The name in the search box goes to the form, and not to a URL.
  await a.goto(`${SITE}/log/add`);
  await wait(a, 'POPULAR');
  await click(a, '+Make your own habit');
  await wait(a, 'WHAT DO YOU LOG?');
  await type(a, 'Name of the habit', SECRET.name);
  await a.reload();
  await wait(a, 'WHAT DO YOU LOG?');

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
  await wait(a, 'Nothing changed');
  dropSeal = false;
  check(
    'an interrupted encryption changes nothing',
    JSON.stringify(await sql('SELECT * FROM entries ORDER BY habit_id')) ===
      JSON.stringify(before),
  );
  await wait(a, SECRET.converted);
  await click(a, `${SECRET.converted}: private`);
  await wait(a, 'is private and encrypted');
  await shot(a, 'edit');
  await a.goto(`${SITE}/log`);
  await wait(a, 'LOGGED');
  await wait(a, SECRET.converted);
  await sleep(300);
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
  await signIn(b);
  await wait(b, 'private habits are locked');
  check(
    'a new phone does not show the private habits',
    !(await text(b)).includes(SECRET.changed),
  );
  await click(b, 'Unlock');
  await wait(b, 'locked on this device');
  await shot(b, 'locked');
  await type(
    b,
    'Recovery code',
    `${code.slice(0, -1)}${code.endsWith('0') ? '1' : '0'}`,
  );
  await click(b, 'Unlock with the code');
  await wait(b, 'That is not your recovery code');
  await type(b, 'Recovery code', code.toLowerCase().replace(/-/g, ' '));
  await click(b, 'Unlock with the code');
  await wait(b, '2 private habits are encrypted');
  await shot(b, 'open');
  await b.goto(`${SITE}/log`);
  await wait(b, SECRET.changed);
  await sleep(300);
  check(
    'the recovery code gives the same entries',
    (await row(b, SECRET.converted)) === 'Done' &&
      (await row(b, SECRET.changed)) !== 'Not done',
  );

  // Sign out removes the key. The passkey opens it again.
  await a.goto(`${SITE}/users/ann`);
  await click(a, 'Sign out');
  await a.waitForSelector('#email');
  await signIn(a);
  await wait(a, 'private habits are locked');
  await click(a, 'Unlock');
  await click(a, 'Unlock with your passkey');
  await wait(a, '2 private habits are encrypted');
  await click(a, 'Make a new recovery code');
  await wait(a, 'YOUR RECOVERY CODE');
  const code2 = await a.$eval('.recovery', (e) => e.textContent);
  await type(a, 'Type the last 4 characters', code2.slice(-4));
  await click(a, 'I have saved it');
  await wait(a, 'The new recovery code works now');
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
  await wait(a, 'could not be read');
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
  await wait(a, 'could not be read');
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
  await wait(a, `Followers can see ${SECRET.converted}`);
  await a.goto(`${SITE}/log`);
  await wait(a, SECRET.converted);
  await sleep(300);
  check(
    'an open habit keeps its entry',
    (await row(a, SECRET.converted)) === 'Done',
  );

  // Each key is lost: start again.
  const c = await device();
  await signIn(c);
  await wait(c, '1 private habit is locked');
  await click(c, 'Unlock');
  await click(c, 'Delete them and start again');
  await wait(c, 'Set up with a passkey');
  await c.goto(`${SITE}/log`);
  await wait(c, OPEN);
  check(
    'to start again keeps the open habits',
    (await text(c)).includes(SECRET.converted) &&
      !(await text(c)).includes('locked'),
  );
  check(
    'no sideways scroll',
    (await c.evaluate(() => document.documentElement.scrollWidth)) <= 390,
  );
} catch (e) {
  failed++;
  console.log('STOP', e.message);
  for (const [i, c] of browser.browserContexts().entries())
    for (const p of await c.pages()) await shot(p, `stop-${i}`);
}
check('no errors in the page', errors.length === 0, errors);
await browser.close();
backend.kill();
proxy.close();
page.close();
console.log(failed ? `${failed} failed` : 'all good');
process.exit(failed ? 1 : 0);
