import { afterAll, beforeAll, describe, expect, test } from 'bun:test';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { cardName, createPageServer } from './server.mjs';

const NAMES = {
  sean: 'Sean',
  evil: '"><script>alert(1)</script>',
  dollar: "$& $1 $'",
  link: 'Win at evil.com now',
};

const listen = (server) =>
  new Promise((done) =>
    server.listen(0, '127.0.0.1', () =>
      done(`http://127.0.0.1:${server.address().port}`),
    ),
  );

describe('the page server (REQ-HABITS-022)', () => {
  let page;
  let offline;
  const servers = [];
  beforeAll(async () => {
    const dir = mkdtempSync(join(tmpdir(), 'page-'));
    mkdirSync(join(dir, 'static'));
    writeFileSync(join(dir, 'static', 'a.js'), 'let a');
    // The real head of the page.
    writeFileSync(
      join(dir, 'index.html'),
      readFileSync(join(import.meta.dirname, 'public', 'index.html')),
    );
    const api = createServer((req, res) => {
      const name = NAMES[req.url.replace('/api/habits/card/', '')];
      res.writeHead(name ? 200 : 404).end(JSON.stringify({ name }));
    });
    const start = async (s) => {
      servers.push(s);
      return listen(s);
    };
    page = await start(createPageServer(dir, await start(api)));
    offline = await start(createPageServer(dir, 'http://127.0.0.1:1'));
  });
  afterAll(() => {
    for (const s of servers) s.close();
  });

  const card = async (path, base = page) => {
    const res = await fetch(base + path);
    const html = await res.text();
    const get = (p) =>
      html.match(new RegExp(`property="og:${p}" content="([^"]*)"`))?.[1];
    return {
      status: res.status,
      title: get('title'),
      text: get('description'),
      html,
    };
  };

  test('an invite has the name', async () => {
    const c = await card('/users/Sean?add');
    expect(c.title).toBe('Add Sean on Habits');
    expect(c.text).toBe('Log your habits and keep up with Sean’s.');
    expect(c.html).toContain('<div id="root">');
  });

  test('each other page, an unknown user, and no backend: the general card', async () => {
    for (const path of [
      '/',
      '/log',
      '/users/sean',
      '/users/nobody?add',
      '/x?add',
    ])
      expect((await card(path)).title).toBe('Habits');
    expect(await card('/users/sean?add', offline)).toMatchObject({
      status: 200,
      title: 'Habits',
    });
  });

  test('a name cannot add HTML', async () => {
    const c = await card('/users/evil?add');
    expect(c.html).not.toContain('<script>alert');
    expect(c.title).toStartWith('Add &#34;&#62;&#60;script');
    expect((await card('/users/dollar?add')).title).toBe(
      'Add $&#38; $1 $&#39; on Habits',
    );
    expect((await card('/users/link?add')).title).toBe('Add @link on Habits');
  });

  test('files, caching and bad requests', async () => {
    const js = await fetch(`${page}/static/a.js`);
    expect(js.headers.get('content-type')).toContain('text/javascript');
    expect(js.headers.get('cache-control')).toContain('immutable');
    const again = await fetch(`${page}/static/a.js`, {
      headers: { 'if-none-match': js.headers.get('etag') },
    });
    expect(again.status).toBe(304);
    expect((await fetch(`${page}/static/old.js`)).status).toBe(404);
    expect((await fetch(`${page}/log`, { method: 'POST' })).status).toBe(405);
    const up = await fetch(`${page}/%2e%2e/%2e%2e/etc/passwd`);
    expect(await up.text()).toContain('<div id="root">');
  });
});

test('the name on a card', () => {
  expect(cardName('Sean', 'sean')).toBe('Sean');
  expect(cardName('  Ann\n\u202e B ', 'ann')).toBe('Ann B');
  expect(cardName('Dr. J. Smith', 'j')).toBe('Dr. J. Smith');
  expect(cardName('A very long name that goes on', 'x')).toBe(
    'A very long name th…',
  );
  expect(cardName('👩‍👩‍👧'.repeat(30), 'x')).toBe(`${'👩‍👩‍👧'.repeat(19)}…`);
  for (const bad of ['', null, '***', 'see www.x', 'http://x', 'evil.com'])
    expect(cardName(bad, 'x')).toBe('@x');
});
