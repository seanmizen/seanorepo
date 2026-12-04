import Fastify, { type FastifyReply, type FastifyRequest } from 'fastify';
import type { AccessIdentity, AccessVerifier } from './access';
import { type Config, isMetric } from './config';
import {
  buildDashboard,
  buildPublic,
  buildReadings,
  buildRooms,
  type DashboardDeps,
  MAX_POINTS,
} from './dashboard';
import { type Device, type DeviceStore, isRole, type Role } from './devices';
import { createRateLimiter } from './rate-limit';
import type { ReadingStore } from './readings';
import { GAMES, isGame, type ScoreStore } from './scores';

type LogLevel = 'error' | 'warn' | 'info' | 'debug';

type AppOptions = {
  config: Config;
  readings: ReadingStore;
  devices: DeviceStore;
  scores: ScoreStore;
  mock?: ReadingStore | null;
  sources?: DashboardDeps['sources'];
  /**
   * Checks the Cloudflare Access JWT of the admin routes. Null: the admin
   * routes answer 503, unless `devAdmin` is true.
   */
  access?: AccessVerifier | null;
  /**
   * Local development only: the admin routes need no Access JWT. index.ts
   * refuses it when Access is set.
   */
  devAdmin?: boolean;
  logLevel?: LogLevel | false;
  now?: () => number;
};

/** Pairing attempts for each IP address in each minute. */
const PAIR_LIMIT = 10;
/** Values outside this range are not a reading from a working sensor. */
const MAX_ABS_VALUE = 100_000;
const MAX_NAME = 60;

/**
 * cloudflared sets cf-connecting-ip to the client's address, and a client
 * cannot override it. With no Cloudflare in front (local dev, the tests),
 * the key is the address of the socket.
 */
const clientIp = (request: FastifyRequest): string => {
  const cf = request.headers['cf-connecting-ip'];
  const value = Array.isArray(cf) ? cf[0] : cf;
  return value?.trim() || request.ip;
};

const bearer = (request: FastifyRequest): string | null => {
  const h = request.headers.authorization;
  if (!h) return null;
  const m = /^Bearer\s+(\S+)$/i.exec(h);
  return m ? m[1] : null;
};

const buildApp = ({
  config,
  readings,
  devices,
  scores,
  mock = null,
  sources = null,
  access = null,
  devAdmin = false,
  logLevel = false,
  now = Date.now,
}: AppOptions) => {
  const app = Fastify({
    logger: logLevel ? { level: logLevel } : false,
    // A client can write its own X-Forwarded-For. See clientIp.
    trustProxy: false,
    bodyLimit: 4096,
    // One line for each request, at debug (.claude/rules/logging.md).
    disableRequestLogging: true,
  });
  const house = config.house;
  const pairLimiter = createRateLimiter(PAIR_LIMIT, 60_000);
  const deps: DashboardDeps = { config, readings, mock, sources };

  app.addHook('onResponse', async (request, reply) => {
    request.log.debug(
      {
        method: request.method,
        url: request.url,
        status: reply.statusCode,
        ms: Math.round(reply.elapsedTime),
      },
      'request',
    );
  });

  /**
   * The device of the bearer token, with the role `role`. Sends 401 or
   * 403 and returns null when the token does not allow the request
   * (REQ-HOUSE-005).
   */
  const requireDevice = (
    request: FastifyRequest,
    reply: FastifyReply,
    role: Role | null,
  ): Device | null => {
    const token = bearer(request);
    const device = token ? devices.byToken(token) : null;
    if (!device) {
      reply
        .code(401)
        .header('www-authenticate', 'Bearer')
        .send({ error: 'Send a valid device token.' });
      return null;
    }
    if (device.house !== house || (role && device.role !== role)) {
      reply.code(403).send({ error: 'This device cannot do this.' });
      return null;
    }
    devices.touch(device.id, now());
    return device;
  };

  /** The Access identity, or null after a 401 or 503 (REQ-HOUSE-007). */
  const requireAdmin = async (
    request: FastifyRequest,
    reply: FastifyReply,
  ): Promise<AccessIdentity | null> => {
    if (devAdmin && !access) return { email: 'dev@localhost' };
    if (!access) {
      reply.code(503).send({ error: 'Cloudflare Access is not set.' });
      return null;
    }
    const h = request.headers['cf-access-jwt-assertion'];
    const jwt = Array.isArray(h) ? h[0] : h;
    let who: AccessIdentity | null = null;
    if (jwt) {
      try {
        who = await access.verify(jwt);
      } catch (e) {
        request.log.error(`Access JWT check failed: ${e}`);
      }
    }
    if (!who) {
      reply.code(401).send({ error: 'Sign in with Cloudflare Access.' });
      return null;
    }
    return who;
  };

  app.get('/api/house/health', async () => ({ ok: true }));

  // The time, weather and trains: the same for each house in the area, so
  // no token (REQ-HOUSE-009). A tablet with no token shows this.
  app.get('/api/house/public', async () => buildPublic(deps, now()));

  // A kiosk token reads its house's dashboard. Room data shows when the
  // house is empty, so the route needs a token (REQ-HOUSE-005).
  app.get('/api/house/dashboard', async (request, reply) => {
    if (!requireDevice(request, reply, 'kiosk')) return reply;
    return buildDashboard(deps, now());
  });

  // One reading from a sensor. The room is the room of the token.
  app.post('/api/house/readings', async (request, reply) => {
    const device = requireDevice(request, reply, 'sensor');
    if (!device) return reply;
    const body = request.body as Record<string, unknown> | null;
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      return reply.code(400).send({ error: 'Send a JSON object.' });
    }
    if (body.room !== undefined && body.room !== device.room) {
      return reply
        .code(403)
        .send({ error: `This token posts for room "${device.room}" only.` });
    }
    const room = config.rooms.find((r) => r.id === device.room);
    if (!room) {
      return reply
        .code(409)
        .send({ error: `Room "${device.room}" is not in config.json.` });
    }
    const t = now();
    let stored = 0;
    for (const [k, v] of Object.entries(body)) {
      if (k === 'room') continue;
      if (!isMetric(k)) {
        return reply.code(400).send({ error: `Unknown metric "${k}".` });
      }
      if (typeof v !== 'number' || !Number.isFinite(v)) {
        return reply.code(400).send({ error: `"${k}" must be a number.` });
      }
      if (Math.abs(v) > MAX_ABS_VALUE) {
        return reply.code(400).send({ error: `"${k}" is out of range.` });
      }
    }
    for (const [k, v] of Object.entries(body)) {
      if (k === 'room' || !isMetric(k)) continue;
      readings.add({ house, room: room.id, metric: k }, v as number, t);
      stored++;
    }
    return reply.code(201).send({ ok: true, stored });
  });

  // A device sends its LAN address when it gets one, so a PC can find it.
  app.get('/api/house/hello', async (request, reply) => {
    const device = requireDevice(request, reply, null);
    if (!device) return reply;
    const { ip } = request.query as { ip?: string };
    if (ip && /^[0-9.]{7,15}$/.test(ip)) {
      devices.touch(device.id, now(), ip);
      request.log.info(`device ${device.id} (${device.name}) is at ${ip}`);
    }
    return { ok: true };
  });

  // The best score of each tablet. The tablet name is the device name. A
  // kiosk token posts, so a score comes from a tablet of this house
  // (REQ-HOUSE-023).
  app.post('/api/house/scores', async (request, reply) => {
    const device = requireDevice(request, reply, 'kiosk');
    if (!device) return reply;
    const { game, score } = (request.body ?? {}) as Record<string, unknown>;
    if (!isGame(game)) {
      return reply
        .code(400)
        .send({ error: `game must be: ${Object.keys(GAMES).join(', ')}.` });
    }
    if (
      typeof score !== 'number' ||
      !Number.isInteger(score) ||
      score < 0 ||
      score > GAMES[game]
    ) {
      return reply
        .code(400)
        .send({ error: `score must be a whole number, 0 to ${GAMES[game]}.` });
    }
    const best = scores.add(
      { house, game, deviceId: device.id, name: device.name },
      score,
      now(),
    );
    request.log.debug(`device ${device.id} scored ${score} at ${game}`);
    return reply.code(201).send({ ok: true, best });
  });

  // The top 10 of a game: the names and scores only, so no token. A tablet
  // with no token can show it too (REQ-HOUSE-023).
  app.get('/api/house/scores', async (request, reply) => {
    const { game } = request.query as { game?: string };
    if (!isGame(game)) {
      return reply
        .code(400)
        .send({ error: `game must be: ${Object.keys(GAMES).join(', ')}.` });
    }
    return { game, scores: scores.top(house, game) };
  });

  // A new device exchanges its one-time code for its token (REQ-HOUSE-006).
  app.post('/api/house/pair', async (request, reply) => {
    if (!pairLimiter.allow(clientIp(request), now())) {
      return reply
        .code(429)
        .send({ error: 'Too many attempts. Wait one minute.' });
    }
    const { code } = (request.body ?? {}) as { code?: unknown };
    if (typeof code !== 'string' || code.length > 20) {
      return reply.code(400).send({ error: 'Send the pairing code.' });
    }
    const result = devices.redeem(code, now());
    if (!result) {
      return reply
        .code(400)
        .send({ error: 'The code is wrong, used or too old.' });
    }
    const { device, token } = result;
    request.log.info(`paired device ${device.id} (${device.name})`);
    return reply.code(201).send({ token, device });
  });

  // ---- admin (Cloudflare Access) ------------------------------------------

  app.get('/api/house/admin/me', async (request, reply) => {
    const who = await requireAdmin(request, reply);
    if (!who) return reply;
    return { email: who.email, house };
  });

  app.get('/api/house/admin/dashboard', async (request, reply) => {
    if (!(await requireAdmin(request, reply))) return reply;
    return buildDashboard(deps, now());
  });

  // The rooms and all their metrics, for the web dashboard (REQ-HOUSE-014).
  app.get('/api/house/admin/rooms', async (request, reply) => {
    if (!(await requireAdmin(request, reply))) return reply;
    return { rooms: buildRooms(deps, now()) };
  });

  // The readings of one room over a time range, for the graphs and tables
  // of the web dashboard. ?room=lounge&from=<ms>&to=<ms>&points=<n>. With
  // no from, ?span=<ms> (default 24 h) before to. With no to, now.
  app.get('/api/house/admin/readings', async (request, reply) => {
    if (!(await requireAdmin(request, reply))) return reply;
    const q = request.query as Record<string, string | undefined>;
    const room = config.rooms.find((r) => r.id === q.room);
    if (!room) return reply.code(404).send({ error: 'No such room.' });
    const t = now();
    const to = q.to === undefined ? t : Number(q.to);
    const span = q.span === undefined ? 24 * 3600_000 : Number(q.span);
    const from = q.from === undefined ? to - span : Number(q.from);
    const points = q.points === undefined ? 200 : Number(q.points);
    if (!Number.isFinite(from) || !Number.isFinite(to) || from >= to) {
      return reply
        .code(400)
        .send({ error: 'from and to must be times in ms, from < to.' });
    }
    if (!Number.isInteger(points) || points < 2 || points > MAX_POINTS) {
      return reply
        .code(400)
        .send({ error: `points must be 2 to ${MAX_POINTS}.` });
    }
    if (to - from < points * 1000) {
      return reply.code(400).send({ error: 'Each point needs 1 s or more.' });
    }
    return buildReadings(deps, room, from, to, points, t);
  });

  app.get('/api/house/admin/devices', async (request, reply) => {
    if (!(await requireAdmin(request, reply))) return reply;
    return {
      devices: devices.list(house),
      rooms: config.rooms.map(({ id, name }) => ({ id, name })),
    };
  });

  app.post('/api/house/admin/pairing-codes', async (request, reply) => {
    const who = await requireAdmin(request, reply);
    if (!who) return reply;
    const body = (request.body ?? {}) as Record<string, unknown>;
    const result = validatePairing(config, body);
    if ('error' in result) return reply.code(400).send(result);
    const pairing = devices.createPairingCode({ house, ...result }, now());
    request.log.info(
      `${who.email} made a ${pairing.role} pairing code for "${pairing.name}"`,
    );
    return reply.code(201).send(pairing);
  });

  app.post('/api/house/admin/devices/:id/revoke', async (request, reply) => {
    const who = await requireAdmin(request, reply);
    if (!who) return reply;
    const id = Number((request.params as { id: string }).id);
    if (!Number.isInteger(id) || !devices.revoke(house, id, now())) {
      return reply.code(404).send({ error: 'No such device.' });
    }
    request.log.info(`${who.email} revoked device ${id}`);
    return { ok: true };
  });

  return app;
};

/** Checks the body of a new pairing code. The CLI uses it too. */
const validatePairing = (
  config: Config,
  body: Record<string, unknown>,
): { role: Role; room: string | null; name: string } | { error: string } => {
  const { role, room, name } = body;
  if (!isRole(role)) return { error: 'role must be "sensor" or "kiosk".' };
  if (typeof name !== 'string' || !name.trim() || name.length > MAX_NAME) {
    return { error: `name must be 1 to ${MAX_NAME} characters.` };
  }
  if (role === 'sensor') {
    if (typeof room !== 'string' || !config.rooms.some((r) => r.id === room)) {
      return {
        error: `A sensor needs a room: ${config.rooms.map((r) => r.id).join(', ')}.`,
      };
    }
    return { role, room, name: name.trim() };
  }
  return { role, room: null, name: name.trim() };
};

export { buildApp, validatePairing };
export type { LogLevel };
