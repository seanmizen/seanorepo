import { createAccessVerifier } from './access';
import { buildApp } from './app';
import { config } from './config';
import { openDatabase } from './db';
import { createDeviceStore } from './devices';
import { readEnv } from './env';
import { createMock, MOCK_TICK_MS } from './mock';
import { createNetthingsReleases } from './netthings';
import { createReadingStore } from './readings';
import { createSources } from './sources';
import { createTabletStore } from './tablets';

const env = readEnv();

const db = openDatabase(env.dbPath);
const readings = createReadingStore(db);
const devices = createDeviceStore(db);
const tablets = createTabletStore(db);

// The mock data is in memory only, so it never mixes with real readings.
let mock: ReturnType<typeof createReadingStore> | null = null;
if (env.mock) {
  mock = createReadingStore(openDatabase(':memory:'));
  const m = createMock(mock, config.house, config.rooms);
  const now = Date.now();
  // A week, so the web dashboard has data for its longer ranges.
  m.backfill(now - Math.max(config.history.hours, 7 * 24) * 3600_000, now);
  setInterval(() => m.tick(Date.now()), MOCK_TICK_MS);
}

// The sources log through the app's logger. They log only after start().
const sources = createSources(config, { warn: (m: string) => app.log.warn(m) });
// The newest tablet image. It calls GitHub only when a tablet asks, and
// at most once in NETTHINGS_CACHE_MS.
const netthings = env.fetchSources
  ? createNetthingsReleases({
      repo: env.netthingsRepo,
      log: { warn: (m: string) => app.log.warn(m) },
    })
  : null;
const access = env.access ? createAccessVerifier(env.access) : null;

const app = buildApp({
  config,
  readings,
  devices,
  tablets,
  mock,
  sources,
  access,
  devAdmin: env.devAdmin,
  netthings,
  logLevel: env.logLevel,
});

if (env.fetchSources) sources.start();

/** Rolls up old readings once an hour (REQ-HOUSE-002). */
const ROLLUP_EVERY_MS = 3600_000;
const rollup = () => {
  try {
    const n = readings.rollup(Date.now());
    if (n) app.log.info(`rolled up ${n} raw readings`);
  } catch (e) {
    app.log.error(`rollup failed: ${e}`);
  }
};
rollup();
setInterval(rollup, ROLLUP_EVERY_MS);

app.log.info(
  `mock ${env.mock ? 'on' : 'off'}, Access ${access ? 'on' : env.devAdmin ? 'off (HOUSE_DEV_ADMIN)' : 'not set'}`,
);

try {
  await app.listen({ port: env.port, host: '0.0.0.0' });
} catch (err) {
  app.log.error(err);
  process.exit(1);
}
