/**
 * The app for a browser test: the built page, the real backend with a new
 * database in the temporary folder, and Chrome. Each test has its own ports,
 * so the tests can run at the same time.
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

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** `name`: for the screenshots in SHOTS. It uses `port` and the next one. */
export const run = async ({ name, port, onNewPage }, test) => {
  const SITE = `http://localhost:${port}`;
  const API = port + 1;
  let failed = 0;
  const check = (what, good, detail = '') => {
    if (!good) failed++;
    console.log(good ? 'ok  ' : 'FAIL', what, good ? '' : detail);
  };
  const backend = spawn('bun', ['src/index.ts'], {
    cwd: join(HERE, 'habits-be'),
    env: {
      ...process.env,
      HABITS_DEV_CODES: '1',
      DB_PATH: join(mkdtempSync(join(tmpdir(), `habits-${name}-`)), 'h.sqlite'),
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
  }).listen(port);
  const browser = await puppeteer.launch({ args: ['--no-sandbox'] });
  const errors = [];

  /** A signed-in user on an own phone. `api` calls the backend as the user. */
  const person = async (username, displayName) => {
    const p = await (await browser.createBrowserContext()).newPage();
    await p.setViewport({
      width: 375,
      height: 812,
      deviceScaleFactor: 2,
      isMobile: true,
      hasTouch: true,
    });
    p.on('pageerror', (e) => errors.push(String(e)));
    if (onNewPage) await p.evaluateOnNewDocument(onNewPage);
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
    await api('PUT', '/me', { username, name: displayName });
    const open = async (path) => {
      await p.goto(`${SITE}${path}`);
      await p.waitForSelector('.tabs');
      await sleep(400);
    };
    const text = () => p.evaluate(() => document.body.innerText);
    /** A tap on the button or link with this name. */
    const tap = async (label, inside = 'body') => {
      await p.evaluate(
        (n, box) => {
          const all = [...document.querySelectorAll(`${box} button, ${box} a`)];
          const it = all.find((b) => (b.ariaLabel ?? b.innerText.trim()) === n);
          if (!it) throw new Error(`no button ${n}`);
          it.click();
        },
        label,
        inside,
      );
      await sleep(400);
    };
    return { p, api, open, text, tap };
  };
  const shot = (p, what) =>
    process.env.SHOTS
      ? p.screenshot({ path: `${process.env.SHOTS}/${name}-${what}.png` })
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
    await test({ SITE, browser, person, check, shot });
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
};
