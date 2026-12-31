import Fastify, { type FastifyReply, type FastifyRequest } from 'fastify';
import {
  type Accounts,
  FIND_BY,
  isEmail,
  isUsername,
  publicUser,
  SESSION_TTL_MS,
  type User,
} from './accounts';
import { dayCount, isDate, londonDate, shiftDate } from './dates';
import {
  isSealedSlug,
  isStoredEntry,
  parseEntry,
  parseName,
  parseSpec,
  ROLES,
  type Role,
} from './habit';
import type { Mailer } from './mail';
import { isSubscription, type Message, type Push } from './push';
import {
  PERIODS,
  type Period,
  periodOf,
  reviewEmail,
  summarise,
} from './review';
import type { HabitInput, NewEntry, Store, UserHabit, VaultKey } from './store';

type LogLevel = 'error' | 'warn' | 'info' | 'debug';

type AppOptions = {
  store: Store;
  accounts: Accounts;
  mailer: Mailer;
  push: Push;
  /** The start of each link in an email, with no / at the end. */
  siteUrl?: string;
  /** Local development only: POST /auth/code gives the code in the answer. */
  devCodes?: boolean;
  secureCookie?: boolean;
  logLevel?: LogLevel | false;
};

/** The longest range that one request gives, in days. */
const MAX_RANGE_DAYS = 400;
/** The feed shows this many days. */
const FEED_DAYS = 14;
const SEARCHES_PER_MINUTE = 60;
const COOKIE = 'habits_session';

/** An encrypted habit can have years of entries. */
const SEAL_BODY_BYTES = 20 * 1024 * 1024;

/** Text that can be ciphertext from the page (src/crypto.ts). */
const isSealed = (v: unknown, max = 64_000): v is string =>
  typeof v === 'string' &&
  v.length <= max &&
  /^A[Q-Za-f][A-Za-z0-9_-]{37,}$/.test(v);
const isId = (v: unknown): v is string =>
  typeof v === 'string' && /^[0-9a-f]{32}$/.test(v);

const parseKey = (v: unknown): VaultKey | null => {
  const k = (v ?? {}) as Record<keyof VaultKey, unknown>;
  const credential = k.kind === 'recovery' ? null : k.credential;
  if (
    !isId(k.id) ||
    (k.kind !== 'passkey' && k.kind !== 'recovery') ||
    typeof k.salt !== 'string' ||
    !/^[A-Za-z0-9_-]{43}$/.test(k.salt) ||
    !isSealed(k.wrapped, 200) ||
    (credential !== null &&
      (typeof credential !== 'string' ||
        !/^[A-Za-z0-9_-]{1,1400}$/.test(credential)))
  )
    return null;
  return {
    id: k.id,
    kind: k.kind,
    credential,
    salt: k.salt,
    wrapped: k.wrapped,
  };
};

/** The new rows of a habit that changes to or from encrypted, or null. */
const parseRows = <T>(
  v: unknown,
  toData: (row: Record<string, unknown>) => T | null,
): (Omit<NewEntry, 'data'> & { data: T })[] | null => {
  if (!Array.isArray(v)) return null;
  const out: (Omit<NewEntry, 'data'> & { data: T })[] = [];
  for (const r of v) {
    const row = (r ?? {}) as Record<string, unknown>;
    const data = toData(row);
    if (!isDate(row.date) || !Number.isInteger(row.updatedAt) || data === null)
      return null;
    out.push({ date: row.date, updatedAt: row.updatedAt as number, data });
  }
  return out;
};

/** The habit as the page gets it. The number of the row stays here. */
const habitView = ({ id: _, ...h }: UserHabit) => h;

type HabitBody = {
  name?: unknown;
  spec?: unknown;
  role?: unknown;
  private?: unknown;
  share?: unknown;
};

/** The good fields of the body, or a message that says what is wrong. */
const parseHabit = (
  body: HabitBody | undefined,
): (Partial<HabitInput> & { share?: boolean }) | string => {
  const out: Partial<HabitInput> & { share?: boolean } = {};
  const b = body ?? {};
  if (b.name !== undefined) {
    const name = parseName(b.name);
    if (!name) return 'Give the habit a name of 1 to 40 characters.';
    out.name = name;
  }
  if (b.spec !== undefined) {
    const spec = parseSpec(b.spec);
    if (typeof spec === 'string') return spec;
    out.spec = spec;
  }
  if (b.role !== undefined) {
    if (!ROLES.includes(b.role as Role))
      return `role must be one of ${ROLES.join(', ')}.`;
    out.role = b.role as Role;
  }
  for (const k of ['private', 'share'] as const) {
    const v = b[k];
    if (v === undefined) continue;
    if (typeof v !== 'boolean') return `${k} must be true or false.`;
    out[k] = v;
  }
  return out;
};

const readCookie = (request: FastifyRequest): string | null => {
  const header = request.headers.cookie;
  if (!header) return null;
  for (const part of header.split(';')) {
    const [k, ...v] = part.trim().split('=');
    if (k === COOKIE) return v.join('=') || null;
  }
  return null;
};

const longDate = (date: string) =>
  new Date(`${date}T12:00:00Z`).toLocaleDateString('en-GB', {
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    timeZone: 'UTC',
  });

declare module 'fastify' {
  interface FastifyRequest {
    user: User | null;
  }
}

const buildApp = ({
  store,
  accounts,
  mailer,
  push,
  siteUrl = 'https://habits.seanmizen.com',
  devCodes = false,
  secureCookie = false,
  logLevel = 'info',
}: AppOptions) => {
  const app = Fastify({
    logger: logLevel ? { level: logLevel } : false,
    // One line for each request is debug (.claude/rules/logging.md).
    disableRequestLogging: logLevel !== 'debug',
  });
  app.decorateRequest('user', null);

  const setCookie = (reply: FastifyReply, token: string, maxAge: number) => {
    reply.header(
      'set-cookie',
      `${COOKIE}=${token}; Path=/; Max-Age=${maxAge}; HttpOnly; SameSite=Lax${secureCookie ? '; Secure' : ''}`,
    );
  };

  /** Each data route needs a session (REQ-HABITS-006). */
  const signedIn = async (request: FastifyRequest, reply: FastifyReply) => {
    const token = readCookie(request);
    request.user = token ? accounts.session(token) : null;
    if (!request.user) return reply.code(401).send({ error: 'Sign in.' });
  };

  /** The social routes also need a username (REQ-HABITS-007). */
  const hasUsername = async (request: FastifyRequest, reply: FastifyReply) => {
    await signedIn(request, reply);
    if (reply.sent) return;
    if (!request.user?.username) {
      return reply.code(409).send({ error: 'Pick a username first.' });
    }
  };

  /**
   * To each device of the user (REQ-HABITS-031). It says only what the notif
   * tray says, and never a private habit. It does not throw.
   */
  const notify = (userId: number, message: Message) =>
    push.notify(userId, message, accounts.unread(userId));

  /**
   * The user with this page, if the viewer can open it. A private profile
   * gives the same answer as a username that nobody has (REQ-HABITS-034).
   */
  const NO_USER = { error: 'This profile isn’t available.' };
  const pageOf = (viewerId: number, username: string) => {
    const user = accounts.byUsername(username);
    return user &&
      (user.findBy !== 'private' ||
        user.id === viewerId ||
        accounts.isFollowing(viewerId, user.id))
      ? user
      : null;
  };

  const me = (u: User) => ({
    email: u.email,
    username: u.username,
    name: u.name,
    findBy: u.findBy,
    findNote: accounts.findNote(u.id),
  });

  app.get('/api/habits/health', async () => ({ ok: true }));

  /**
   * For the preview card of an invite link (server.mjs, REQ-HABITS-022). It
   * needs no session, so it gives the display name and no more.
   */
  app.get<{ Params: { username: string } }>(
    '/api/habits/card/:username',
    async (request, reply) => {
      const user = accounts.byUsername(request.params.username);
      // A private profile gives no name (REQ-HABITS-034).
      if (!user || user.findBy === 'private')
        return reply.code(404).send(NO_USER);
      return { name: publicUser(user).name };
    },
  );

  // --- Sign-in (REQ-HABITS-006) ---

  /**
   * Email a 6-digit code. The answer is the same for a known and a new
   * address. The home-screen app on an iPhone keeps its own cookies, apart
   * from Safari, so the user types the code in the app. A link in the email
   * signs in the browser that opens it.
   */
  app.post<{ Body: { email?: unknown } }>(
    '/api/habits/auth/code',
    async (request, reply) => {
      const email = request.body?.email;
      if (!isEmail(email)) {
        return reply.code(400).send({ error: 'Type a valid email address.' });
      }
      const made = accounts.newCode(email);
      if (!made) {
        return reply.code(429).send({
          error:
            'We sent you a code less than a minute ago. Check your email, or try again in a minute.',
        });
      }
      if (devCodes) return { sent: true, devCode: made.code };
      const link = `${siteUrl}/verify?email=${encodeURIComponent(made.user.email)}&code=${made.code}`;
      try {
        await mailer.send({
          to: made.user.email,
          subject: `Habits sign-in code: ${made.code}`,
          text: [
            `Your sign-in code is ${made.code}.`,
            '',
            'Type it in the Habits app. It works once, for 15 minutes.',
            `Or open this link in the browser that you use for Habits: ${link}`,
            '',
            'If you did not ask for this code, do nothing.',
          ].join('\n'),
        });
      } catch (err) {
        request.log.error({ err }, 'the sign-in email did not send');
        return reply
          .code(502)
          .send({ error: 'The email did not send. Try again soon.' });
      }
      if (!mailer.on)
        request.log.info(
          `sign-in code for ${made.user.id}: ${made.code} (email is off)`,
        );
      return { sent: true };
    },
  );

  app.post<{ Body: { email?: unknown; code?: unknown } }>(
    '/api/habits/auth/verify',
    async (request, reply) => {
      const { email, code } = request.body ?? {};
      if (!isEmail(email) || typeof code !== 'string') {
        return reply.code(400).send({ error: 'Give the email and the code.' });
      }
      const user = accounts.useCode(email, code);
      if (!user) {
        return reply
          .code(401)
          .send({ error: 'The code is wrong or too old. Ask for a new code.' });
      }
      setCookie(reply, accounts.newSession(user.id), SESSION_TTL_MS / 1000);
      return { user: me(user) };
    },
  );

  app.post('/api/habits/auth/sign-out', async (request, reply) => {
    const token = readCookie(request);
    if (token) accounts.endSession(token);
    setCookie(reply, '', 0);
    return { ok: true };
  });

  /** Signed out is not an error here: 200 with user null. */
  app.get('/api/habits/me', async (request, reply) => {
    const token = readCookie(request);
    const user = token ? accounts.session(token) : null;
    if (!user || !token) return { user: null, unread: 0 };
    // The cookie gets a new year too, as the session does.
    setCookie(reply, token, SESSION_TTL_MS / 1000);
    return { user: me(user), unread: accounts.unread(user.id) };
  });

  app.put<{ Body: { username?: unknown; name?: unknown } }>(
    '/api/habits/me',
    { preHandler: signedIn },
    async (request, reply) => {
      const user = request.user as User;
      const { username, name } = request.body ?? {};
      if (!isUsername(username)) {
        return reply.code(400).send({
          error: 'A username has 3 to 20 characters: a to z, 0 to 9 and _.',
        });
      }
      const display = typeof name === 'string' ? name.trim().slice(0, 40) : '';
      if (!accounts.setProfile(user.id, username, display || username)) {
        return reply
          .code(409)
          .send({ error: 'Another person has that username.' });
      }
      return { user: me(accounts.get(user.id) as User) };
    },
  );

  // --- The habits of the user (REQ-HABITS-017, REQ-HABITS-018) ---

  const NO_HABIT = { error: 'You have no such habit.' };
  const TOO_MANY = { error: 'You have too many habits. Remove one first.' };
  const IS_SEALED = {
    error: 'This habit is encrypted. Close Habits and open it again.',
  };
  const NOT_SEALED = {
    error: 'A private habit must be encrypted. Close Habits and open it again.',
  };
  const CHANGED = {
    error: 'The log changed on another device. Try again.',
  };
  const SHARE_NAME = { error: 'Pick a username before you share a habit.' };

  /** `order`: the order of all the habits, as ciphertext, or null. */
  app.get('/api/habits/mine', { preHandler: signedIn }, async (request) => {
    const userId = (request.user as User).id;
    return {
      habits: store.habits(userId).map(habitView),
      order: store.sealedOrder(userId),
    };
  });

  app.post<{ Body: HabitBody }>(
    '/api/habits/mine',
    { preHandler: signedIn },
    async (request, reply) => {
      const user = request.user as User;
      const h = parseHabit(request.body);
      if (typeof h === 'string') return reply.code(400).send({ error: h });
      if (!h.name || !h.spec)
        return reply.code(400).send({ error: 'Give name and spec.' });
      // Plain text of a private habit does not go in the database.
      if (h.private) return reply.code(409).send(NOT_SEALED);
      if (h.share && !user.username) return reply.code(409).send(SHARE_NAME);
      const made = store.create(
        user.id,
        {
          name: h.name,
          spec: h.spec,
          role: h.role ?? 'needed',
          private: false,
        },
        h.share ?? false,
        londonDate(),
      );
      if (!made) return reply.code(409).send(TOO_MANY);
      return { habit: habitView(made) };
    },
  );

  /** The slugs in the new order. */
  app.put<{ Body: { slugs?: unknown } }>(
    '/api/habits/mine',
    { preHandler: signedIn },
    async (request, reply) => {
      const slugs = request.body?.slugs;
      if (!Array.isArray(slugs) || !slugs.every((s) => typeof s === 'string'))
        return reply.code(400).send({ error: 'slugs must be a list of text.' });
      const userId = (request.user as User).id;
      store.order(userId, slugs);
      return { habits: store.habits(userId).map(habitView) };
    },
  );

  app.put<{ Params: { slug: string }; Body: HabitBody }>(
    '/api/habits/mine/:slug',
    { preHandler: signedIn },
    async (request, reply) => {
      const user = request.user as User;
      const { slug } = request.params;
      const h = parseHabit(request.body);
      if (typeof h === 'string') return reply.code(400).send({ error: h });
      if (h.share && !user.username) return reply.code(409).send(SHARE_NAME);
      const old = store.habit(user.id, slug);
      if (!old) return reply.code(404).send(NO_HABIT);
      if (old.sealed !== null) return reply.code(409).send(IS_SEALED);
      // A habit from before REQ-HABITS-023 can be private and not encrypted.
      if (h.private && !old.private) return reply.code(409).send(NOT_SEALED);
      // The saved entries have a value of this kind for the field.
      const changed = h.spec?.fields.some((f) =>
        old.spec.fields.some((o) => o.id === f.id && o.kind !== f.kind),
      );
      if (changed)
        return reply.code(400).send({ error: 'A field keeps its kind.' });
      const done = store.update(user.id, slug, h) as UserHabit;
      return { habit: habitView(done) };
    },
  );

  /**
   * The entries stay, and POST /restore shows the habit again. With
   * ?forever=1, a removed habit goes for good, with its entries.
   */
  app.delete<{ Params: { slug: string }; Querystring: { forever?: string } }>(
    '/api/habits/mine/:slug',
    { preHandler: signedIn },
    async (request, reply) => {
      const userId = (request.user as User).id;
      const { slug } = request.params;
      const done = request.query.forever
        ? store.destroy(userId, slug)
        : store.remove(userId, slug, londonDate());
      if (!done) return reply.code(404).send(NO_HABIT);
      return { ok: true };
    },
  );

  app.post<{ Params: { slug: string } }>(
    '/api/habits/mine/:slug/restore',
    { preHandler: signedIn },
    async (request, reply) => {
      const userId = (request.user as User).id;
      const h = store.restore(userId, request.params.slug, londonDate());
      if (!h) return reply.code(404).send(NO_HABIT);
      return { habit: habitView(h) };
    },
  );

  // --- Encrypted habits (REQ-HABITS-023). No plain text comes here. ---

  // Each write says which vault its key is from. A page that was open on
  // another device can have the key of a vault that is gone.
  const OLD_VAULT = {
    error: 'Your private habits changed on another device. Unlock them again.',
  };
  const BAD_SEALED = { error: 'The encrypted data has a bad format.' };

  app.get('/api/habits/vault', { preHandler: signedIn }, async (request) => ({
    vault: store.vault((request.user as User).id),
  }));

  app.post<{ Body: { id?: unknown; keys?: unknown } }>(
    '/api/habits/vault',
    { preHandler: signedIn },
    async (request, reply) => {
      const { id, keys } = request.body ?? {};
      const parsed = Array.isArray(keys) ? keys.map(parseKey) : [];
      const good = parsed.filter((k) => k !== null);
      if (
        !isId(id) ||
        good.length !== parsed.length ||
        // A passkey, a recovery code or both. With none, nobody opens it.
        good.length < 1 ||
        good.length > 2 ||
        good.filter((k) => k.kind === 'recovery').length > 1
      )
        return reply.code(400).send(BAD_SEALED);
      if (!store.createVault((request.user as User).id, id, good))
        return reply.code(409).send({
          error: 'Private habits are set up on another device. Unlock them.',
        });
      return { ok: true };
    },
  );

  app.post<{ Body: { key?: unknown; vault?: unknown } }>(
    '/api/habits/vault/keys',
    { preHandler: signedIn },
    async (request, reply) => {
      const { key: body, vault } = request.body ?? {};
      const key = parseKey(body);
      if (!key || !isId(vault)) return reply.code(400).send(BAD_SEALED);
      const userId = (request.user as User).id;
      if (!store.isVault(userId, vault)) return reply.code(409).send(OLD_VAULT);
      if ((store.vault(userId)?.keys.length ?? 0) >= 20)
        return reply.code(409).send({ error: 'You have too many passkeys.' });
      store.addKey(userId, key);
      return { ok: true };
    },
  );

  /**
   * Deletes each encrypted habit too: nobody can read them without a key.
   * With `empty=1`, it deletes nothing while an encrypted habit is left
   * (REQ-HABITS-028).
   */
  app.delete<{ Querystring: { vault?: string; empty?: string } }>(
    '/api/habits/vault',
    { preHandler: signedIn },
    async (request, reply) => {
      const userId = (request.user as User).id;
      if (!store.isVault(userId, String(request.query.vault)))
        return reply.code(409).send(OLD_VAULT);
      if (request.query.empty === '1') {
        if (!store.discardVault(userId))
          return reply.code(409).send({
            error: 'You added a private habit on another device. Try again.',
          });
        return { ok: true };
      }
      store.destroyVault(userId);
      return { ok: true };
    },
  );

  app.put<{ Body: { sealed?: unknown; vault?: unknown } }>(
    '/api/habits/vault/order',
    { preHandler: signedIn },
    async (request, reply) => {
      const { sealed, vault } = request.body ?? {};
      if (!isSealed(sealed) || !isId(vault))
        return reply.code(400).send(BAD_SEALED);
      const userId = (request.user as User).id;
      if (!store.isVault(userId, vault)) return reply.code(409).send(OLD_VAULT);
      store.putSealedOrder(userId, sealed);
      return { ok: true };
    },
  );

  app.post<{ Body: { slug?: unknown; sealed?: unknown; vault?: unknown } }>(
    '/api/habits/sealed',
    { preHandler: signedIn },
    async (request, reply) => {
      const userId = (request.user as User).id;
      const { slug, sealed, vault } = request.body ?? {};
      if (!isSealedSlug(slug) || !isSealed(sealed) || !isId(vault))
        return reply.code(400).send(BAD_SEALED);
      if (!store.isVault(userId, vault)) return reply.code(409).send(OLD_VAULT);
      const h = store.createSealed(userId, slug, sealed);
      if (!h) return reply.code(409).send(TOO_MANY);
      return { habit: habitView(h) };
    },
  );

  app.put<{
    Params: { slug: string };
    Body: { sealed?: unknown; vault?: unknown };
  }>(
    '/api/habits/sealed/:slug',
    { preHandler: signedIn },
    async (request, reply) => {
      const { sealed, vault } = request.body ?? {};
      if (!isSealed(sealed) || !isId(vault))
        return reply.code(400).send(BAD_SEALED);
      const userId = (request.user as User).id;
      const { slug } = request.params;
      if (!store.habit(userId, slug)?.sealed)
        return reply.code(404).send(NO_HABIT);
      if (!store.isVault(userId, vault)) return reply.code(409).send(OLD_VAULT);
      return {
        habit: habitView(store.updateSealed(userId, slug, sealed) as UserHabit),
      };
    },
  );

  /** Each entry of one habit, for a change to or from encrypted. */
  app.get<{ Params: { slug: string } }>(
    '/api/habits/mine/:slug/entries',
    { preHandler: signedIn },
    async (request, reply) => {
      const h = store.habit((request.user as User).id, request.params.slug);
      if (!h) return reply.code(404).send(NO_HABIT);
      return {
        entries: store.rows(h.id).map((r) => ({
          date: r.date,
          updatedAt: r.updated_at,
          ...(h.sealed === null
            ? { entry: JSON.parse(r.data) }
            : { sealed: r.data }),
        })),
      };
    },
  );

  /** All in one step: an interrupted request changes nothing. */
  app.post<{
    Params: { slug: string };
    Body: {
      vault?: unknown;
      slug?: unknown;
      sealed?: unknown;
      entries?: unknown;
    };
  }>(
    '/api/habits/mine/:slug/seal',
    { preHandler: signedIn, bodyLimit: SEAL_BODY_BYTES },
    async (request, reply) => {
      const { vault, slug, sealed, entries: rows } = request.body ?? {};
      const entries = parseRows(rows, (r) =>
        isSealed(r.sealed) ? r.sealed : null,
      );
      if (!isSealedSlug(slug) || !isSealed(sealed) || !entries || !isId(vault))
        return reply.code(400).send(BAD_SEALED);
      const userId = (request.user as User).id;
      const done = store.seal(userId, request.params.slug, {
        vault,
        slug,
        sealed,
        entries,
      });
      if (done === 'none') return reply.code(404).send(NO_HABIT);
      if (done === 'vault') return reply.code(409).send(OLD_VAULT);
      if (done === 'changed') return reply.code(409).send(CHANGED);
      return { ok: true };
    },
  );

  app.post<{
    Params: { slug: string };
    Body: HabitBody & {
      entries?: unknown;
      from?: unknown;
      addedOn?: unknown;
    };
  }>(
    '/api/habits/mine/:slug/unseal',
    { preHandler: signedIn, bodyLimit: SEAL_BODY_BYTES },
    async (request, reply) => {
      const user = request.user as User;
      const h = parseHabit(request.body);
      if (typeof h === 'string') return reply.code(400).send({ error: h });
      const { from, addedOn = null } = request.body ?? {};
      const entries = parseRows(request.body?.entries, (r) =>
        isStoredEntry(r.entry) ? JSON.stringify(r.entry) : null,
      );
      if (
        !h.name ||
        !h.spec ||
        !h.role ||
        !entries ||
        !(addedOn === null || isDate(addedOn))
      )
        return reply
          .code(400)
          .send({ error: 'Give name, spec, role and entries.' });
      if (h.share && !user.username) return reply.code(409).send(SHARE_NAME);
      const done = store.unseal(
        user.id,
        request.params.slug,
        { name: h.name, spec: h.spec, role: h.role, private: false },
        entries,
        Number.isInteger(from) ? (from as number) : null,
        addedOn as string | null,
        h.share ?? false,
      );
      if (done === 'none') return reply.code(404).send(NO_HABIT);
      if (done === 'changed') return reply.code(409).send(CHANGED);
      return { habit: habitView(done) };
    },
  );

  // --- The public list (REQ-HABITS-019) ---

  app.get<{ Querystring: { q?: string } }>(
    '/api/habits/shared',
    { preHandler: signedIn },
    async (request) => {
      const q = request.query.q;
      return {
        habits: store.shared(
          (request.user as User).id,
          typeof q === 'string' ? q.slice(0, 60) : '',
          londonDate(),
        ),
      };
    },
  );

  app.post<{ Params: { id: string } }>(
    '/api/habits/shared/:id/add',
    { preHandler: signedIn },
    async (request, reply) => {
      const id = Number(request.params.id);
      const h = Number.isInteger(id)
        ? store.addShared((request.user as User).id, id, londonDate())
        : null;
      if (!h)
        return reply
          .code(404)
          .send({ error: 'This habit is not on the public list now.' });
      if (h === 'full') return reply.code(409).send(TOO_MANY);
      return { habit: habitView(h) };
    },
  );

  // --- The log of the user ---

  app.get<{ Querystring: { from?: string; to?: string } }>(
    '/api/habits/log',
    { preHandler: signedIn },
    async (request, reply) => {
      const { from, to } = request.query;
      if (!isDate(from) || !isDate(to) || from > to) {
        return reply
          .code(400)
          .send({ error: 'Give from and to as YYYY-MM-DD, from <= to.' });
      }
      if (dayCount(from, to) > MAX_RANGE_DAYS) {
        return reply
          .code(400)
          .send({ error: `At most ${MAX_RANGE_DAYS} days.` });
      }
      return { days: store.days((request.user as User).id, from, to) };
    },
  );

  /** One habit on one day, so a save never changes another habit. */
  app.put<{ Params: { date: string; slug: string } }>(
    '/api/habits/log/:date/:slug',
    { preHandler: signedIn },
    async (request, reply) => {
      const { date, slug } = request.params;
      const userId = (request.user as User).id;
      if (!isDate(date))
        return reply.code(400).send({ error: 'Date must be YYYY-MM-DD.' });
      const h = store.habit(userId, slug);
      if (!h) return reply.code(404).send(NO_HABIT);
      if (h.sealed !== null) {
        const { sealed, vault } = (request.body ?? {}) as {
          sealed?: unknown;
          vault?: unknown;
        };
        if (!isSealed(sealed) || !isId(vault))
          return reply.code(409).send(IS_SEALED);
        if (!store.isVault(userId, vault))
          return reply.code(409).send(OLD_VAULT);
        store.putSealedEntry(userId, h.id, date, sealed);
        return { date };
      }
      const entry = parseEntry(h.spec, request.body, store.entry(h.id, date));
      if (!entry)
        return reply.code(400).send({ error: 'The entry has a bad value.' });
      // Each save acknowledges the day, also a save of nothing (REQ-HABITS-010).
      store.putEntry(userId, h.id, date, entry);
      return { date, entry };
    },
  );

  // --- Profiles, follows and the feed (REQ-HABITS-007, REQ-HABITS-008) ---

  /** Only people with a connection to the user, never each user (REQ-HABITS-014). */
  app.get('/api/habits/users', { preHandler: hasUsername }, async (request) =>
    accounts.people((request.user as User).id),
  );

  // One user can do this many searches in a minute (REQ-HABITS-036).
  const searches = new Map<number, number[]>();
  app.get<{ Querystring: { q?: unknown } }>(
    '/api/habits/find',
    { preHandler: hasUsername },
    async (request, reply) => {
      const { id } = request.user as User;
      const now = Date.now();
      const recent = (searches.get(id) ?? []).filter((t) => t > now - 60_000);
      if (recent.length >= SEARCHES_PER_MINUTE)
        return reply
          .code(429)
          .send({ error: 'Too many searches. Try again in a minute.' });
      searches.set(id, [...recent, now]);
      return {
        people: accounts.search(id, String(request.query.q ?? '').slice(0, 60)),
      };
    },
  );

  app.get<{
    Params: { username: string };
    Querystring: { from?: string; to?: string };
  }>(
    '/api/habits/users/:username',
    { preHandler: hasUsername },
    async (request, reply) => {
      const viewer = request.user as User;
      const user = pageOf(viewer.id, request.params.username);
      if (!user) return reply.code(404).send(NO_USER);
      const to = isDate(request.query.to) ? request.query.to : londonDate();
      const from = isDate(request.query.from)
        ? request.query.from
        : shiftDate(to, -41);
      if (from > to || dayCount(from, to) > MAX_RANGE_DAYS) {
        return reply
          .code(400)
          .send({ error: `Give at most ${MAX_RANGE_DAYS} days.` });
      }
      return {
        user: publicUser(user),
        isPrivate: user.findBy === 'private',
        ...accounts.counts(user.id),
        isYou: user.id === viewer.id,
        youFollow: accounts.isFollowing(viewer.id, user.id),
        followsYou: accounts.isFollowing(user.id, viewer.id),
        days: store.sharedDays(user.id, from, to),
        habits: store.sharedHabits(user.id, from, to),
        pauses: accounts.pauses(user.id),
      };
    },
  );

  app.put<{ Params: { username: string } }>(
    '/api/habits/users/:username/follow',
    { preHandler: hasUsername },
    async (request, reply) => {
      const viewer = request.user as User;
      const user = pageOf(viewer.id, request.params.username);
      if (!user) return reply.code(404).send(NO_USER);
      if (user.id === viewer.id) {
        return reply.code(400).send({ error: 'You cannot follow yourself.' });
      }
      if (accounts.follow(viewer.id, user.id)) {
        const { name, username } = publicUser(viewer);
        // The answer does not wait for the push service.
        void notify(user.id, {
          title: `${name} followed you`,
          // The page of a private profile does not open for the user.
          path: pageOf(user.id, username) ? `/users/${username}` : '/notifs',
        });
      }
      return { following: true };
    },
  );

  app.delete<{ Params: { username: string } }>(
    '/api/habits/users/:username/follow',
    { preHandler: hasUsername },
    async (request, reply) => {
      const viewer = request.user as User;
      const user = pageOf(viewer.id, request.params.username);
      if (!user) return reply.code(404).send(NO_USER);
      accounts.unfollow(viewer.id, user.id);
      return { following: false };
    },
  );

  /** The removed person gets no message (REQ-HABITS-033). */
  app.delete<{ Params: { username: string } }>(
    '/api/habits/followers/:username',
    { preHandler: hasUsername },
    async (request, reply) => {
      const user = accounts.byUsername(request.params.username);
      if (!user || !accounts.removeFollower((request.user as User).id, user.id))
        return reply.code(404).send({ error: 'They don’t follow you.' });
      return { ok: true };
    },
  );

  /**
   * Bothers a friend about yesterday (REQ-HABITS-027): an item in the notif
   * tray, and an email when the friend wants it. `result` tells the page what
   * happened. It depends only on what followers can see (REQ-HABITS-008).
   */
  app.post<{ Params: { username: string } }>(
    '/api/habits/users/:username/bother',
    { preHandler: hasUsername },
    async (request, reply) => {
      const viewer = request.user as User;
      const user = pageOf(viewer.id, request.params.username);
      if (!user) return reply.code(404).send(NO_USER);
      if (user.id === viewer.id) {
        return reply.code(400).send({ error: 'You cannot bother yourself.' });
      }
      if (
        !accounts.isFollowing(viewer.id, user.id) ||
        !accounts.isFollowing(user.id, viewer.id)
      ) {
        return { result: 'not-friends' };
      }
      const today = londonDate();
      const date = shiftDate(today, -1);
      const paused = accounts
        .pauses(user.id)
        .some((p) => p.start <= today && (p.end === null || p.end > date));
      if (paused) return { result: 'paused' };
      if (!store.hasShared(user.id, date)) {
        // Habits that are new today count from tomorrow.
        const isNew = store.hasShared(user.id, today);
        return { result: isNew ? 'new-habits' : 'no-habits' };
      }
      const [shared] = store.sharedDays(user.id, date, date);
      if (shared?.day.status === 'full') return { result: 'green' };
      if (shared?.day.status === 'rest') return { result: 'rest' };
      if (!accounts.bother(user.id, viewer.id, date)) {
        return { result: 'already' };
      }
      void notify(user.id, {
        title: `${publicUser(viewer).name} bothered you`,
        body: `It’s about ${longDate(date)}. Tap to fill it in.`,
        path: `/log/${date}`,
      });
      if (accounts.settings(user.id, today).botherEmails) {
        const { name } = publicUser(viewer);
        try {
          await mailer.send({
            to: user.email,
            subject: `${name} bothered you on Habits`,
            text: [
              `${name} bothered you about ${longDate(date)}.`,
              '',
              `Fill it in: ${siteUrl}/log/${date}`,
              '',
              `Turn these emails off: ${siteUrl}/users/${user.username}`,
            ].join('\n'),
          });
        } catch (err) {
          // The friend still has the item in the notif tray.
          request.log.error(
            { err },
            `the bother email to user ${user.id} did not send`,
          );
        }
      }
      return { result: 'sent' };
    },
  );

  /**
   * The days of the people that the user follows, for the last FEED_DAYS
   * days. Only the shared part of each day (REQ-HABITS-008).
   */
  app.get<{ Querystring: { to?: string } }>(
    '/api/habits/feed',
    { preHandler: hasUsername },
    async (request) => {
      const viewer = request.user as User;
      const to = isDate(request.query.to) ? request.query.to : londonDate();
      const from = shiftDate(to, -(FEED_DAYS - 1));
      // The user is always first, so the feed compares the user with the
      // people that the user follows.
      const self = { id: viewer.id, ...publicUser(viewer) };
      const people = [self, ...accounts.following(viewer.id)].map((f) => ({
        user: { username: f.username, name: f.name },
        isYou: f.id === viewer.id,
        days: store.sharedDays(f.id, from, to),
        pauses: accounts.pauses(f.id),
      }));
      return { from, to, people };
    },
  );

  // --- The inbox (REQ-HABITS-009) ---

  app.get(
    '/api/habits/notifications',
    { preHandler: signedIn },
    async (request) => ({
      notifications: accounts.notifications((request.user as User).id),
    }),
  );

  app.post(
    '/api/habits/notifications/read',
    { preHandler: signedIn },
    async (request) => {
      accounts.markRead((request.user as User).id);
      return { ok: true };
    },
  );

  /** Dismiss acknowledges the day of a reminder (REQ-HABITS-010). */
  const acknowledge = (userId: number, date: string | null) => {
    if (date) store.acknowledge(userId, date);
  };

  /** Takes one item out of the inbox. */
  app.post<{ Params: { id: string } }>(
    '/api/habits/notifications/:id/dismiss',
    { preHandler: signedIn },
    async (request, reply) => {
      const userId = (request.user as User).id;
      const id = Number(request.params.id);
      const done = Number.isInteger(id) ? accounts.dismiss(userId, id) : null;
      if (!done)
        return reply.code(404).send({ error: 'No such item in the inbox.' });
      acknowledge(userId, done.date);
      return { ok: true };
    },
  );

  /** Takes each reminder out of the inbox. */
  app.post(
    '/api/habits/notifications/dismiss-all',
    { preHandler: signedIn },
    async (request) => {
      const userId = (request.user as User).id;
      const dates = accounts.dismissReminders(userId);
      for (const d of dates) acknowledge(userId, d);
      return { dismissed: dates.length };
    },
  );

  // --- Notifications (REQ-HABITS-031) ---

  /** The key that a browser needs before it gives an address. */
  app.get('/api/habits/push', { preHandler: signedIn }, async () => ({
    key: push.publicKey,
  }));

  /** Turns notifications on for one device. The body is the PushSubscription. */
  app.put('/api/habits/push', { preHandler: signedIn }, async (req, reply) => {
    if (!isSubscription(req.body))
      return reply
        .code(400)
        .send({ error: 'This browser gave an address that we cannot use.' });
    push.add(
      (req.user as User).id,
      accounts.sessionId(readCookie(req) ?? ''),
      req.body,
    );
    return { ok: true };
  });

  app.delete<{ Body: { endpoint?: unknown } }>(
    '/api/habits/push',
    { preHandler: signedIn },
    async (request) => {
      push.remove(
        (request.user as User).id,
        String(request.body?.endpoint ?? ''),
      );
      return { ok: true };
    },
  );

  // --- Settings (REQ-HABITS-011) ---

  const settings = (userId: number) => ({
    ...accounts.settings(userId, londonDate()),
    pauses: accounts.pauses(userId),
  });

  app.get('/api/habits/settings', { preHandler: signedIn }, async (request) =>
    settings((request.user as User).id),
  );

  /**
   * sendEmails: the noon email on or off. botherEmails: the email of a
   * bother on or off (REQ-HABITS-027). tracking: false stops tracking
   * from today, true starts it again. resumeOn: with tracking false, the
   * day that tracking starts again by itself, or null. One setting never
   * changes another. findBy: who can find the user, and findNote: false
   * closes the note about it (REQ-HABITS-034).
   */
  app.put<{
    Body: {
      sendEmails?: unknown;
      botherEmails?: unknown;
      tracking?: unknown;
      resumeOn?: unknown;
      reviews?: unknown;
      findBy?: unknown;
      findNote?: unknown;
    };
  }>(
    '/api/habits/settings',
    { preHandler: signedIn },
    async (request, reply) => {
      const userId = (request.user as User).id;
      const {
        sendEmails,
        botherEmails,
        tracking,
        resumeOn,
        reviews,
        findBy,
        findNote,
      } = request.body ?? {};
      const reviewsOk =
        reviews === undefined ||
        (typeof reviews === 'object' &&
          reviews !== null &&
          Object.entries(reviews).every(
            ([k, v]) => PERIODS.includes(k as Period) && typeof v === 'boolean',
          ));
      if (!reviewsOk) {
        return reply.code(400).send({
          error:
            'reviews must be an object of week, month and year, each true or false.',
        });
      }
      const choice = FIND_BY.find((f) => f === findBy);
      if (findBy !== undefined && !choice) {
        return reply
          .code(400)
          .send({ error: `findBy must be one of ${FIND_BY.join(', ')}.` });
      }
      const today = londonDate();
      if (sendEmails !== undefined && typeof sendEmails !== 'boolean') {
        return reply
          .code(400)
          .send({ error: 'sendEmails must be true or false.' });
      }
      if (botherEmails !== undefined && typeof botherEmails !== 'boolean') {
        return reply
          .code(400)
          .send({ error: 'botherEmails must be true or false.' });
      }
      if (tracking !== undefined && typeof tracking !== 'boolean') {
        return reply
          .code(400)
          .send({ error: 'tracking must be true or false.' });
      }
      if (
        resumeOn !== undefined &&
        resumeOn !== null &&
        (!isDate(resumeOn) || resumeOn <= today)
      ) {
        return reply
          .code(400)
          .send({ error: 'resumeOn must be a date after today, or null.' });
      }
      if (choice) accounts.setFindBy(userId, choice);
      if (findNote === false) accounts.closeFindNote(userId);
      if (typeof sendEmails === 'boolean')
        accounts.setSendEmails(userId, sendEmails);
      if (typeof botherEmails === 'boolean')
        accounts.setBotherEmails(userId, botherEmails);
      for (const [k, v] of Object.entries(
        (reviews ?? {}) as Record<string, boolean>,
      )) {
        accounts.setReview(userId, k as Period, v);
      }
      if (tracking === true) accounts.startTracking(userId, today);
      else if (tracking === false) {
        accounts.stopTracking(
          userId,
          today,
          (resumeOn as string | null) ?? null,
        );
      } else if (
        resumeOn !== undefined &&
        !accounts.settings(userId, today).tracking
      ) {
        accounts.stopTracking(userId, today, resumeOn as string | null);
      }
      return settings(userId);
    },
  );

  /**
   * For the cron job habits-reminder (REQ-HABITS-005, REQ-HABITS-009): give
   * each user who missed `date` an inbox item and an email. It gives no user
   * data back. Only a caller on the Docker network can use it: each request
   * through the tunnel has cf-connecting-ip, and gets 404.
   */
  app.post<{ Body: { date?: unknown } }>(
    '/api/habits/internal/remind',
    async (request, reply) => {
      if (request.headers['cf-connecting-ip']) return reply.code(404).send();
      const date = request.body?.date;
      if (!isDate(date))
        return reply.code(400).send({ error: 'Date must be YYYY-MM-DD.' });
      const users = accounts.toRemind(date, shiftDate(date, -30));
      let emailed = 0;
      let failed = 0;
      for (const u of users) {
        accounts.addReminder(u.id, date);
        await notify(u.id, {
          title: `Nothing logged for ${longDate(date)}`,
          body: 'Tap to fill it in.',
          path: `/log/${date}`,
        });
        if (!u.sendEmails) continue;
        try {
          await mailer.send({
            to: u.email,
            subject: `Habits: nothing logged for ${longDate(date)}`,
            text: [
              `You didn't log any habits on ${longDate(date)}.`,
              '',
              `Fill it in: ${siteUrl}/log/${date}`,
            ].join('\n'),
          });
          emailed++;
        } catch (err) {
          failed++;
          request.log.error(
            { err },
            `the reminder to user ${u.id} did not send`,
          );
        }
      }
      return { date, reminded: users.length, emailed, failed };
    },
  );

  /**
   * For the cron job habits-review (REQ-HABITS-012): send the review of
   * `period` to each user with it on. `date` is the send day. Docker
   * network only, as /internal/remind.
   */
  app.post<{ Body: { period?: unknown; date?: unknown } }>(
    '/api/habits/internal/review',
    async (request, reply) => {
      if (request.headers['cf-connecting-ip']) return reply.code(404).send();
      const { period, date } = request.body ?? {};
      if (!PERIODS.includes(period as Period) || !isDate(date)) {
        return reply.code(400).send({
          error: 'Give period (week, month or year) and date (YYYY-MM-DD).',
        });
      }
      const { from, to } = periodOf(period as Period, date);
      const users = accounts.toReview(period as Period, from, to);
      let emailed = 0;
      let failed = 0;
      for (const u of users) {
        const habits = store.habits(u.id);
        const open = habits.filter((h) => !h.private);
        const mail = reviewEmail(
          period as Period,
          from,
          to,
          summarise(open, store.days(u.id, from, to), from, to),
          siteUrl,
          open.length < habits.length,
        );
        try {
          await mailer.send({ to: u.email, ...mail });
          emailed++;
        } catch (err) {
          failed++;
          request.log.error(
            { err },
            `the ${period} review to user ${u.id} did not send`,
          );
        }
      }
      return { period, from, to, users: users.length, emailed, failed };
    },
  );

  return app;
};

export { buildApp };
export type { LogLevel };
