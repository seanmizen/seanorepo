import Fastify, { type FastifyReply, type FastifyRequest } from 'fastify';
import type { AccessVerifier } from './access';
import { isDate, parseDay } from './day';
import { type DayStore, isEmpty } from './db';

type LogLevel = 'error' | 'warn' | 'info' | 'debug';

type AppOptions = {
  days: DayStore;
  /** Checks the Cloudflare Access JWT. Null: the data routes answer 503,
   * unless `devAuth` is true. */
  access?: AccessVerifier | null;
  /** Local development only: the data routes need no Access JWT. */
  devAuth?: boolean;
  logLevel?: LogLevel | false;
};

/** The longest range that one GET /days gives, in days. */
const MAX_RANGE_DAYS = 400;

const dayNumber = (date: string) =>
  Math.round(new Date(`${date}T00:00:00Z`).getTime() / 86_400_000);

const buildApp = ({
  days,
  access = null,
  devAuth = false,
  logLevel = 'info',
}: AppOptions) => {
  const app = Fastify({ logger: logLevel ? { level: logLevel } : false });

  /**
   * Each data route needs the Access JWT (REQ-HABITS-002). Cloudflare Access
   * signs Sean in before a request gets to the tunnel. This check stops a
   * request that did not come through Access.
   */
  const signedIn = async (request: FastifyRequest, reply: FastifyReply) => {
    if (devAuth) return;
    if (!access) {
      return reply.code(503).send({ error: 'Access is not set up.' });
    }
    const jwt = request.headers['cf-access-jwt-assertion'];
    const token = Array.isArray(jwt) ? jwt[0] : jwt;
    const who = token ? await access.verify(token).catch(() => null) : null;
    if (!who) return reply.code(401).send({ error: 'Sign in with Access.' });
  };

  app.get('/api/habits/health', async () => ({ ok: true }));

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
      return { days: days.range(from, to) };
    },
  );

  app.get<{ Params: { date: string } }>(
    '/api/habits/days/:date',
    { preHandler: signedIn },
    async (request, reply) => {
      const { date } = request.params;
      if (!isDate(date))
        return reply.code(400).send({ error: 'Date must be YYYY-MM-DD.' });
      return { date, day: days.get(date) };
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
      days.put(date, day);
      return { date, day };
    },
  );

  /**
   * For the cron job habits-reminder (REQ-HABITS-005): did the day get an
   * entry? It gives no other data. Only a caller on the Docker network can
   * use it: each request through the tunnel has cf-connecting-ip, and gets
   * 404.
   */
  app.get<{ Querystring: { date?: string } }>(
    '/api/habits/internal/logged',
    async (request, reply) => {
      if (request.headers['cf-connecting-ip']) return reply.code(404).send();
      const { date } = request.query;
      if (!isDate(date))
        return reply.code(400).send({ error: 'Date must be YYYY-MM-DD.' });
      return { date, logged: !isEmpty(days.get(date)) };
    },
  );

  return app;
};

export { buildApp };
export type { LogLevel };
