/**
 * server.mjs: serves the page in production, on port 4140.
 *
 * Where: the image of the page (dockerfile). The dev server is RSBuild.
 * Why:   a chat app reads the preview card of a link from the HTML, and runs
 *        no JavaScript. This server puts the name of the user in the card of
 *        an invite link, /users/<username>?add (REQ-HABITS-022).
 *
 * It has no dependencies. It reads dist/ into memory one time.
 */

import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { extname, join, relative } from 'node:path';
import { pathToFileURL } from 'node:url';

const TYPES = {
  '.css': 'text/css; charset=utf-8',
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.txt': 'text/plain; charset=utf-8',
  '.webmanifest': 'application/manifest+json',
};

/** The longest name on a card. */
const NAME_LENGTH = 20;
/** A chat app waits only a short time for the page. */
const NAME_TIMEOUT_MS = 1500;

const escapeHtml = (s) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

/**
 * The name for a card. A user can type any name, and the card is on our
 * domain. So a long name is cut, and the username replaces a name that has a
 * link in it, or that has no letter, number or emoji.
 */
export const cardName = (name, username) => {
  const text = String(name ?? '')
    // Control characters, and the ones that change the direction of text.
    .replace(/[\p{Cc}\u200e\u200f\u202a-\u202e\u2066-\u2069\ufeff\s]+/gu, ' ')
    .trim();
  const isLink = /:\/\/|www\.|[\p{L}\p{N}-]\.[\p{L}]{2,}/iu.test(text);
  if (isLink || !/[\p{L}\p{N}\p{Extended_Pictographic}]/u.test(text))
    return `@${username}`;
  // By what the reader sees as one character, so an emoji is not cut.
  const parts = [...new Intl.Segmenter().segment(text)].map((p) => p.segment);
  return parts.length <= NAME_LENGTH
    ? text
    : `${parts
        .slice(0, NAME_LENGTH - 1)
        .join('')
        .trimEnd()}…`;
};

/** The page with the card of an invite. */
export const inviteHtml = (html, name) => {
  const tags = {
    'og:title': `Add ${name} on Habits`,
    'og:description': `Log your habits and keep up with ${name}’s.`,
  };
  let out = html;
  for (const [property, content] of Object.entries(tags)) {
    out = out.replace(
      new RegExp(`<meta property="${property}"[^>]*>`),
      () => `<meta property="${property}" content="${escapeHtml(content)}">`,
    );
  }
  return out;
};

/** The username of an invite link, or null. */
const invited = (url) => {
  const user = url.pathname.match(/^\/users\/([a-z0-9_]{3,20})\/?$/i);
  return user && url.searchParams.has('add') ? user[1].toLowerCase() : null;
};

const readFiles = (dir) =>
  new Map(
    readdirSync(dir, { recursive: true, withFileTypes: true })
      .filter((f) => f.isFile())
      .map((f) => {
        const path = join(f.parentPath, f.name);
        const body = readFileSync(path);
        return [
          `/${relative(dir, path)}`,
          {
            body,
            type: TYPES[extname(path)] ?? 'application/octet-stream',
            etag: `"${createHash('sha256').update(body).digest('base64url')}"`,
          },
        ];
      }),
  );

export const createPageServer = (dir, api) => {
  const files = readFiles(dir);
  const index = files.get('/index.html');
  if (!index) throw new Error(`${dir} has no index.html`);

  /** The name of the user, or null: no such user, or no answer. */
  const nameOf = async (username) => {
    try {
      const res = await fetch(`${api}/api/habits/card/${username}`, {
        signal: AbortSignal.timeout(NAME_TIMEOUT_MS),
      });
      return res.ok ? cardName((await res.json()).name, username) : null;
    } catch {
      return null;
    }
  };

  return createServer(async (req, res) => {
    const send = (status, headers, body) => {
      res.writeHead(status, headers);
      res.end(req.method === 'HEAD' ? undefined : body);
    };
    if (req.method !== 'GET' && req.method !== 'HEAD')
      return send(405, { allow: 'GET, HEAD' });
    const url = URL.parse(req.url, 'http://page');
    if (!url) return send(400, {});

    const file = files.get(url.pathname);
    // Each other path is a view of the page (REQ-HABITS-013). A missing
    // script is a 404, not the page.
    if (!file && url.pathname.startsWith('/static/')) return send(404, {});
    const { body, type, etag } = file ?? index;
    const user = file ? null : invited(url);
    const name = user && (await nameOf(user));
    if (name) {
      return send(
        200,
        { 'content-type': type, 'cache-control': 'no-cache' },
        inviteHtml(body.toString('utf8'), name),
      );
    }
    const headers = {
      'content-type': type,
      etag,
      // The names in /static/ have a hash of the content.
      'cache-control': url.pathname.startsWith('/static/')
        ? 'public, max-age=31536000, immutable'
        : 'no-cache',
    };
    if (req.headers['if-none-match'] === etag) return send(304, headers);
    send(200, headers, body);
  });
};

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const api = process.env.API_URL || 'http://backend:4141';
  createPageServer(join(import.meta.dirname, 'dist'), api).listen(4140, () =>
    console.log(`the page is on port 4140, and asks ${api} for names`),
  );
  // Node is process 1 in the container, and does not stop without this.
  process.on('SIGTERM', () => process.exit(0));
}
