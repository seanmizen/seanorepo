import { randomBytes } from 'node:crypto';
import cookie from '@fastify/cookie';
import Fastify, { type FastifyReply, type FastifyRequest } from 'fastify';
import { type Auth, COOKIE, isEmail, normalise, SESSION_TTL_MS } from './auth';
import { type Billing, packById } from './billing';
import type { Config } from './config';
import type { Store, StoryRow, User } from './db';
import type { Mailer } from './email';
import {
  CADENCE_MAX_SEC,
  CADENCE_MIN_SEC,
  COSTS,
  DEFAULT_SETTINGS,
  PACKS,
  STYLES,
  type StorySettings,
} from './ideas';
import type { MediaStore } from './media';
import { describe, type Registry } from './providers/registry';
import { ProviderError } from './providers/types';
import { createRateLimiter } from './rate-limit';
import { DEFAULT_TITLE, type Engine, type StoryEvent } from './story/engine';

type AppOptions = {
  config: Config;
  store: Store;
  auth: Auth;
  media: MediaStore;
  registry: Registry;
  engine: Engine;
  /** null: SMTP is not configured. */
  mailer: Mailer | null;
  /** null: Stripe is not configured. */
  billing: Billing | null;
  logger?: boolean;
};

/**
 * The address of the client. cloudflared sets `cf-connecting-ip`, and a
 * client cannot override it. A client can write its own X-Forwarded-For, so
 * the app does not trust that header.
 */
const clientKey = (request: FastifyRequest) => {
  const cf = request.headers['cf-connecting-ip'];
  const value = Array.isArray(cf) ? cf[0] : cf;
  return value?.trim() || request.ip;
};

const buildApp = ({
  config,
  store,
  auth,
  media,
  registry,
  engine,
  mailer,
  billing,
  logger = false,
}: AppOptions) => {
  const app = Fastify({
    logger: logger ? { level: config.logLevel } : false,
    // One line for each request is at debug (the onResponse hook).
    disableRequestLogging: true,
    trustProxy: false,
    bodyLimit: 64 * 1024,
  });
  app.register(cookie);

  // The Stripe webhook needs the bytes of the body for the signature.
  app.addContentTypeParser(
    'application/json',
    { parseAs: 'buffer' },
    (request, body, done) => {
      (request as FastifyRequest & { rawBody?: Buffer }).rawBody =
        body as Buffer;
      try {
        done(null, body.length ? JSON.parse(body.toString()) : {});
      } catch {
        const err = new Error('The body is not JSON.') as Error & {
          statusCode: number;
        };
        err.statusCode = 400;
        done(err);
      }
    },
  );
  app.addContentTypeParser(
    /^audio\//,
    { parseAs: 'buffer' },
    (_request, body, done) => done(null, body),
  );

  app.addHook('onResponse', async (request, reply) => {
    request.log.debug(
      { method: request.method, url: request.url, status: reply.statusCode },
      'request',
    );
  });

  // Production with no secret file: only the health check answers.
  app.addHook('onRequest', async (request, reply) => {
    if (config.notConfigured && request.url !== '/api/health') {
      return reply.code(503).send({ error: 'The server is not configured.' });
    }
  });

  const linkLimiter = createRateLimiter(5, 15 * 60_000);
  const mailLimiter = createRateLimiter(5, 15 * 60_000);
  const allowed = new Set(config.allowedEmails);
  // A recording costs money at the transcriber, and nobody pays a token for it.
  const sayLimiter = createRateLimiter(120, 60_000);
  const listenLimiter = createRateLimiter(30, 60_000);
  const tooFast = (reply: FastifyReply) =>
    reply
      .code(429)
      .send({ error: 'Too many words in one minute. Wait a moment.' });

  const signedIn = (request: FastifyRequest) =>
    auth.user(request.cookies[COOKIE]);

  /** The user and the story of a request, or an error answer. */
  const ownStory = (
    request: FastifyRequest,
    reply: FastifyReply,
  ): { user: User; story: StoryRow } | null => {
    const user = signedIn(request);
    if (!user) {
      reply.code(401).send({ error: 'Sign in first.' });
      return null;
    }
    const { id } = request.params as { id: string };
    const story = store.story(id);
    // A story of another user answers 404 too: the id must not show that it exists.
    if (!story || story.userId !== user.id) {
      reply.code(404).send({ error: 'No story has this id.' });
      return null;
    }
    return { user, story };
  };

  const storyView = (story: StoryRow) => ({
    id: story.id,
    title: story.title,
    settings: story.settings,
    characters: store.characters(story.id).map(engine.characterView),
    lines: store.lines(story.id),
    scenes: store.scenes(story.id).map(engine.sceneView),
  });

  // ------------------------------------------------------------------ meta

  app.get('/api/health', async () => ({
    ok: true,
    configured: !config.notConfigured,
  }));

  app.get('/api/config', async () => ({
    packs: PACKS,
    costs: COSTS,
    styles: Object.keys(STYLES),
    cadence: { min: CADENCE_MIN_SEC, max: CADENCE_MAX_SEC },
    providers: describe(registry),
    defaults: { ...DEFAULT_SETTINGS, ...registry.defaults },
    payments: billing ? 'stripe' : config.devMode ? 'dev' : 'off',
  }));

  // ------------------------------------------------------------------ auth

  app.post('/api/auth/request', async (request, reply) => {
    const { email } = (request.body ?? {}) as { email?: unknown };
    if (!isEmail(email))
      return reply.code(400).send({ error: 'Give a valid email address.' });
    if (
      !linkLimiter.allow(clientKey(request)) ||
      !mailLimiter.allow(normalise(email))
    ) {
      return reply.code(429).send({
        error: 'Too many sign-in links. Wait 15 minutes and try again.',
      });
    }
    // The answer is the same for an address that is not on the list, so the
    // list stays private.
    if (allowed.size && !allowed.has(normalise(email))) return { sent: true };
    const link = `${config.publicUrl}/#verify=${auth.startSignIn(email)}`;
    if (mailer) {
      try {
        await mailer(normalise(email), link);
      } catch (err) {
        request.log.error({ err }, 'the sign-in mail failed');
        return reply
          .code(502)
          .send({ error: 'The sign-in mail could not be sent. Try again.' });
      }
      return { sent: true };
    }
    // Development with no SMTP: the page shows the link.
    if (config.devMode) return { sent: true, devLink: link };
    return reply.code(503).send({ error: 'Sign-in mail is not configured.' });
  });

  app.post('/api/auth/verify', async (request, reply) => {
    const { token } = (request.body ?? {}) as { token?: unknown };
    const session = typeof token === 'string' ? auth.finishSignIn(token) : null;
    if (!session) {
      return reply.code(400).send({
        error: 'This sign-in link is used or too old. Ask for a new link.',
      });
    }
    reply.setCookie(COOKIE, session, {
      path: '/',
      httpOnly: true,
      sameSite: 'lax',
      secure: config.production,
      maxAge: SESSION_TTL_MS / 1000,
    });
    return { ok: true };
  });

  // Signed out is an answer, not an error: each visitor asks this on page load.
  app.get('/api/auth/me', async (request) => {
    const user = signedIn(request);
    return user
      ? { user: { email: user.email }, tokens: store.balance(user.id) }
      : { user: null, tokens: 0 };
  });

  app.post('/api/auth/logout', async (request, reply) => {
    const session = request.cookies[COOKIE];
    if (session) auth.signOut(session);
    reply.clearCookie(COOKIE, { path: '/' });
    return { ok: true };
  });

  // --------------------------------------------------------------- billing

  app.post('/api/billing/checkout', async (request, reply) => {
    const user = signedIn(request);
    if (!user) return reply.code(401).send({ error: 'Sign in first.' });
    const pack = packById(
      (request.body as { packId?: unknown } | null)?.packId,
    );
    if (!pack) return reply.code(400).send({ error: 'No pack has this id.' });
    if (billing) {
      try {
        return { url: await billing.createCheckout(user, pack) };
      } catch (err) {
        request.log.error({ err }, 'the checkout failed');
        return reply
          .code(502)
          .send({ error: 'The payment page could not be made. Try again.' });
      }
    }
    // Development with no Stripe key: the tokens are free.
    if (config.devMode) {
      store.credit(user.id, pack.tokens, `dev grant: ${pack.id}`);
      return { url: null, tokens: store.balance(user.id) };
    }
    return reply.code(503).send({ error: 'Payments are not configured.' });
  });

  app.post('/api/billing/webhook', async (request, reply) => {
    if (!billing)
      return reply.code(503).send({ error: 'Payments are not configured.' });
    const signature = request.headers['stripe-signature'];
    const rawBody = (request as FastifyRequest & { rawBody?: Buffer }).rawBody;
    if (typeof signature !== 'string' || !rawBody) {
      return reply.code(400).send({ error: 'The signature is missing.' });
    }
    let purchase: Awaited<ReturnType<Billing['readWebhook']>>;
    try {
      purchase = await billing.readWebhook(rawBody, signature);
    } catch {
      return reply.code(400).send({ error: 'The signature is wrong.' });
    }
    if (purchase && store.userById(purchase.userId)) {
      // Stripe can send one event more than one time. The ref stops a second credit.
      const added = store.credit(
        purchase.userId,
        purchase.pack.tokens,
        `purchase: ${purchase.pack.id}`,
        purchase.ref,
      );
      if (added)
        request.log.info(
          { user: purchase.userId, pack: purchase.pack.id },
          'tokens added',
        );
    }
    return { received: true };
  });

  // --------------------------------------------------------------- stories

  app.get('/api/stories', async (request, reply) => {
    const user = signedIn(request);
    if (!user) return reply.code(401).send({ error: 'Sign in first.' });
    return {
      stories: store.storiesOf(user.id).map((row) => ({
        id: row.id,
        title: row.title,
        updatedAt: row.updatedAt,
        scenes: row.scenes,
        cover: row.coverMediaId ? media.path(row.coverMediaId as string) : null,
      })),
    };
  });

  app.post('/api/stories', async (request, reply) => {
    const user = signedIn(request);
    if (!user) return reply.code(401).send({ error: 'Sign in first.' });
    const base: StorySettings = {
      ...DEFAULT_SETTINGS,
      ...registry.defaults,
      listen: registry.defaults.listen || 'browser',
    };
    const patch = ((request.body as { settings?: unknown } | null)?.settings ??
      {}) as Record<string, unknown>;
    const id = randomBytes(12).toString('hex');
    store.addStory(
      id,
      user.id,
      DEFAULT_TITLE,
      engine.mergeSettings(base, patch),
    );
    const story = store.story(id);
    if (!story) throw new Error('The story was not saved.');
    return reply.code(201).send(storyView(story));
  });

  app.get('/api/stories/:id', async (request, reply) => {
    const own = ownStory(request, reply);
    return own ? storyView(own.story) : reply;
  });

  app.post('/api/stories/:id/settings', async (request, reply) => {
    const own = ownStory(request, reply);
    if (!own) return reply;
    const settings = engine.mergeSettings(
      own.story.settings,
      (request.body ?? {}) as Record<string, unknown>,
    );
    store.saveSettings(own.story.id, settings);
    engine.emit(own.story.id, { type: 'settings', settings });
    return { settings };
  });

  app.post('/api/stories/:id/say', async (request, reply) => {
    const own = ownStory(request, reply);
    if (!own) return reply;
    if (!sayLimiter.allow(String(own.user.id))) return tooFast(reply);
    const { text } = (request.body ?? {}) as { text?: unknown };
    if (typeof text !== 'string' || !text.trim()) {
      return reply.code(400).send({ error: 'Give the words in "text".' });
    }
    return { line: engine.say(own.story.id, text) };
  });

  // One short recording from the page. The transcriber of the story turns it into words.
  app.post(
    '/api/stories/:id/listen',
    { bodyLimit: 3 * 1024 * 1024 },
    async (request, reply) => {
      const own = ownStory(request, reply);
      if (!own) return reply;
      if (!listenLimiter.allow(String(own.user.id))) return tooFast(reply);
      const transcriber = registry.transcribers.get(own.story.settings.listen);
      if (!transcriber) {
        return reply
          .code(409)
          .send({ error: 'This story does not use a server transcriber.' });
      }
      const body = request.body;
      if (!(body instanceof Uint8Array) || body.length === 0) {
        return reply.code(400).send({
          error: 'Send the recording as the body, with an audio content type.',
        });
      }
      const audio = {
        bytes: new Uint8Array(body),
        contentType: (request.headers['content-type'] ?? 'audio/mp4').split(
          ';',
        )[0],
      };
      // The transcriber fetches the recording by its URL. The file is the
      // voice of a person, so it goes away when the words are there.
      const recordingId = await media.save(audio);
      try {
        const text = await transcriber.transcribe(
          audio,
          media.url(recordingId),
        );
        return { line: text ? engine.say(own.story.id, text) : null };
      } catch (err) {
        request.log.warn({ err }, 'the transcription failed');
        const message =
          err instanceof ProviderError
            ? err.message
            : 'The recording could not be read.';
        return reply.code(502).send({ error: message });
      } finally {
        await media.remove(recordingId);
      }
    },
  );

  // Server-sent events: each thing that happens in the story, as it happens.
  app.get('/api/stories/:id/events', async (request, reply) => {
    const own = ownStory(request, reply);
    if (!own) return reply;
    reply.hijack();
    reply.raw.writeHead(200, {
      'content-type': 'text/event-stream',
      'cache-control': 'no-cache, no-transform',
      connection: 'keep-alive',
      // A proxy must not hold the events back.
      'x-accel-buffering': 'no',
    });
    const send = (event: StoryEvent) =>
      reply.raw.write(`data: ${JSON.stringify(event)}\n\n`);
    send({ type: 'balance', tokens: store.balance(own.user.id) });
    const unsubscribe = engine.subscribe(own.story.id, send);
    // Cloudflare closes a connection that sends nothing for 100 seconds. The
    // page also uses the beat to find a dead connection.
    const beat = setInterval(() => send({ type: 'beat' }), 15_000);
    request.raw.on('close', () => {
      clearInterval(beat);
      unsubscribe();
    });
  });

  // ----------------------------------------------------------------- media

  // No session: the id is 32 random bytes, and it is the permission (media.ts).
  app.get('/api/media/:id', async (request, reply) => {
    const file = await media.read((request.params as { id: string }).id);
    if (!file) return reply.code(404).send({ error: 'No file has this id.' });
    return (
      reply
        .header('content-type', file.contentType)
        .header('cache-control', 'public, max-age=31536000, immutable')
        // An SVG from a provider must not run a script when it is opened by its URL.
        .header(
          'content-security-policy',
          "default-src 'none'; img-src data:; style-src 'unsafe-inline'",
        )
        .header('x-content-type-options', 'nosniff')
        .send(Buffer.from(file.bytes))
    );
  });

  return app;
};

export { buildApp };
