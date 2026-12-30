import Fastify, { type FastifyReply, type FastifyRequest } from 'fastify';
import {
  type Accounts,
  isEmail,
  isUsername,
  normaliseEmail,
  publicUser,
  SESSION_TTL_MS,
  type User,
} from './accounts';
import { isDate, parseDay, sharedDay } from './day';
import type { DayStore } from './db';
import type { Mailer } from './mail';
import {
  PERIODS,
  type Period,
  periodOf,
  reviewEmail,
  summarise,
} from './review';

type LogLevel = 'error' | 'warn' | 'info' | 'debug';

type AppOptions = {
  days: DayStore;
  accounts: Accounts;
  mailer: Mailer;
  /** The start of each link in an email, with no / at the end. */
  siteUrl?: string;
  /** The first sign-in of this address gets the rows from before the accounts. */
  ownerEmail?: string | null;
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

const dayNumber = (date: string) =>
  Math.round(new Date(`${date}T00:00:00Z`).getTime() / 86_400_000);

const shiftDate = (date: string, n: number) =>
  new Date(Date.parse(`${date}T00:00:00Z`) + n * 86_400_000)
    .toISOString()
    .slice(0, 10);

/** The London date of `t` as YYYY-MM-DD. */
const londonDate = (t = new Date()) =>
  t.toLocaleDateString('en-CA', { timeZone: 'Europe/London' });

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
  days,
  accounts,
  mailer,
  siteUrl = 'https://habits.seanmizen.com',
  ownerEmail = null,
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
      if (ownerEmail && normaliseEmail(ownerEmail) === user.email) {
        const moved = days.claimLegacyDays(user.id);
        if (moved) request.log.info(`moved ${moved} old days to the owner`);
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

  // --- The log of the user ---

  app.get<{ Querystring: { from?: string; to?: string } }>(
    '/api/habits/days',
    { preHandler: signedIn },
    async (request, reply) => {
      const { from, to } = request.query;
      if (!isDate(from) || !isDate(to) || from > to) {
        return reply
          .code(400)
          .send({ error: 'Give from and to as YYYY-MM-DD, from <= to.' });
      }
      if (dayNumber(to) - dayNumber(from) >= MAX_RANGE_DAYS) {
        return reply
          .code(400)
          .send({ error: `At most ${MAX_RANGE_DAYS} days.` });
      }
      return { days: days.range((request.user as User).id, from, to) };
    },
  );

  app.get<{ Params: { date: string } }>(
    '/api/habits/days/:date',
    { preHandler: signedIn },
    async (request, reply) => {
      const { date } = request.params;
      if (!isDate(date))
        return reply.code(400).send({ error: 'Date must be YYYY-MM-DD.' });
      return { date, day: days.get((request.user as User).id, date) };
    },
  );

  app.put<{ Params: { date: string } }>(
    '/api/habits/days/:date',
    { preHandler: signedIn },
    async (request, reply) => {
      const { date } = request.params;
      if (!isDate(date))
        return reply.code(400).send({ error: 'Date must be YYYY-MM-DD.' });
      const day = parseDay(request.body);
      if (!day)
        return reply
          .code(400)
          .send({ error: 'The day has a missing or bad field.' });
      // Each save acknowledges the day, also a save of nothing (REQ-HABITS-010).
      const saved = { ...day, acknowledged: true };
      days.put((request.user as User).id, date, saved);
      return { date, day: saved };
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
      if (from > to || dayNumber(to) - dayNumber(from) >= MAX_RANGE_DAYS) {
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
        days: days
          .range(user.id, from, to)
          .map((r) => ({ date: r.date, day: sharedDay(r.day) })),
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
        days: days
          .range(f.id, from, to)
          .map((r) => ({ date: r.date, day: sharedDay(r.day) })),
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
    if (!date) return;
    days.put(userId, date, { ...days.get(userId, date), acknowledged: true });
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
          summarise(days.range(u.id, from, to), from, to),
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

export { buildApp, londonDate };
export type { LogLevel };
