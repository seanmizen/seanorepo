import { buildApp } from './app';
import { createAuth } from './auth';
import { createBilling } from './billing';
import { readConfig } from './config';
import { openStore } from './db';
import { createMailer, isEmailConfigured } from './email';
import { openMedia } from './media';
import { buildRegistry } from './providers/registry';
import { createEngine } from './story/engine';

const config = readConfig();
const store = openStore(config.dbPath);
const media = openMedia(config.mediaPath, store, config.publicUrl);
const registry = buildRegistry(config);

// The engine logs through the logger of the app. The app needs the engine
// first, so these two functions find the logger when the engine calls them.
const engine = createEngine({
  store,
  media,
  registry,
  log: {
    warn: (fields, message) => app.log.warn(fields, message),
    debug: (fields, message) => app.log.debug(fields, message),
  },
});
const app = buildApp({
  config,
  store,
  auth: createAuth(store, config.sessionSecret),
  media,
  registry,
  engine,
  mailer: isEmailConfigured(config.smtp) ? createMailer(config.smtp) : null,
  billing:
    config.stripe.secretKey && config.stripe.webhookSecret
      ? createBilling(config)
      : null,
  logger: true,
});

if (config.notConfigured) {
  app.log.error(
    `The server is not configured: ${config.notConfigured} Each request gets 503.`,
  );
}
app.log.info(
  {
    directors: [...registry.directors.keys()],
    images: [...registry.images.keys()],
    audios: [...registry.audios.keys()],
    transcribers: [...registry.transcribers.keys()],
    payments: config.stripe.secretKey
      ? 'stripe'
      : config.devMode
        ? 'dev'
        : 'off',
  },
  'providers',
);

try {
  await app.listen({ port: config.port, host: '0.0.0.0' });
} catch (err) {
  app.log.error(err);
  process.exit(1);
}
