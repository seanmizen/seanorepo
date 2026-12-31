import Fastify, { type FastifyReply, type FastifyRequest } from 'fastify';
import {
  type Accounts,
  isEmail,
  isUsername,
  publicUser,
  SESSION_TTL_MS,
  type User,
} from './accounts';
import { dayCount, isDate, londonDate, shiftDate } from './dates';
import { parseEntry, parseName, parseSpec, ROLES, type Role } from './habit';
import type { Mailer } from './mail';
import {
  PERIODS,
  type Period,
  periodOf,
  reviewEmail,
  summarise,
} from './review';
import type { HabitInput, Store, UserHabit } from './store';

type LogLevel = 'error' | 'warn' | 'info' | 'debug';

type AppOptions = {
  store: Store;
  accounts: Accounts;
  mailer: Mailer;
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
const COOKIE = 'habits_session';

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

  const me = (u: User) => ({
    email: u.email,
    username: u.username,
    name: u.name,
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
      if (!user)
        return reply.code(404).send({ error: 'No user has that name.' });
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
            'A code went out less than a minute ago. Wait, then try again.',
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
  const SHARE_NAME = { error: 'Pick a username before you share a habit.' };

  app.get('/api/habits/mine', { preHandler: signedIn }, async (request) => ({
    habits: store.habits((request.user as User).id).map(habitView),
  }));

  app.post<{ Body: HabitBody }>(
    '/api/habits/mine',
    { preHandler: signedIn },
    async (request, reply) => {
      const user = request.user as User;
      const h = parseHabit(request.body);
      if (typeof h === 'string') return reply.code(400).send({ error: h });
      if (!h.name || !h.spec)
        return reply.code(400).send({ error: 'Give name and spec.' });
      if (h.share && !user.username) return reply.code(409).send(SHARE_NAME);
      const made = store.create(
        user.id,
        {
          name: h.name,
          spec: h.spec,
          role: h.role ?? 'needed',
          private: h.private ?? false,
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

  app.get<{
    Params: { username: string };
    Querystring: { from?: string; to?: string };
  }>(
    '/api/habits/users/:username',
    { preHandler: hasUsername },
    async (request, reply) => {
      const viewer = request.user as User;
      const user = accounts.byUsername(request.params.username);
      if (!user)
        return reply.code(404).send({ error: 'No user has that name.' });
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
        ...accounts.counts(user.id),
        isYou: user.id === viewer.id,
        youFollow: accounts.isFollowing(viewer.id, user.id),
        followsYou: accounts.isFollowing(user.id, viewer.id),
        days: store.sharedDays(user.id, from, to),
        pauses: accounts.pauses(user.id),
      };
    },
  );

  app.put<{ Params: { username: string } }>(
    '/api/habits/users/:username/follow',
    { preHandler: hasUsername },
    async (request, reply) => {
      const viewer = request.user as User;
      const user = accounts.byUsername(request.params.username);
      if (!user)
        return reply.code(404).send({ error: 'No user has that name.' });
      if (user.id === viewer.id) {
        return reply.code(400).send({ error: 'You cannot follow yourself.' });
      }
      accounts.follow(viewer.id, user.id);
      return { following: true };
    },
  );

  app.delete<{ Params: { username: string } }>(
    '/api/habits/users/:username/follow',
    { preHandler: hasUsername },
    async (request, reply) => {
      const viewer = request.user as User;
      const user = accounts.byUsername(request.params.username);
      if (!user)
        return reply.code(404).send({ error: 'No user has that name.' });
      accounts.unfollow(viewer.id, user.id);
      return { following: false };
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

  // --- Settings (REQ-HABITS-011) ---

  const settings = (userId: number) => ({
    ...accounts.settings(userId, londonDate()),
    pauses: accounts.pauses(userId),
  });

  app.get('/api/habits/settings', { preHandler: signedIn }, async (request) =>
    settings((request.user as User).id),
  );

  /**
   * sendEmails: the noon email on or off. tracking: false stops tracking
   * from today, true starts it again. resumeOn: with tracking false, the
   * day that tracking starts again by itself, or null. One setting never
   * changes another.
   */
  app.put<{
    Body: {
      sendEmails?: unknown;
      tracking?: unknown;
      resumeOn?: unknown;
      reviews?: unknown;
    };
  }>(
    '/api/habits/settings',
    { preHandler: signedIn },
    async (request, reply) => {
      const userId = (request.user as User).id;
      const { sendEmails, tracking, resumeOn, reviews } = request.body ?? {};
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
      const today = londonDate();
      if (sendEmails !== undefined && typeof sendEmails !== 'boolean') {
        return reply
          .code(400)
          .send({ error: 'sendEmails must be true or false.' });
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
      if (typeof sendEmails === 'boolean')
        accounts.setSendEmails(userId, sendEmails);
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
        if (!u.sendEmails) continue;
        try {
          await mailer.send({
            to: u.email,
            subject: `Habits: nothing logged for ${longDate(date)}`,
            text: [
              `There is no entry in your habit log for ${longDate(date)}.`,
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
        const mail = reviewEmail(
          period as Period,
          from,
          to,
          summarise(store.habits(u.id), store.days(u.id, from, to), from, to),
          siteUrl,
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
