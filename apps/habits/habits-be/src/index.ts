import { createAccessVerifier } from './access';
import { buildApp } from './app';
import { createDayStore, openDatabase } from './db';
import { readEnv } from './env';

const env = readEnv();
const days = createDayStore(openDatabase(env.dbPath));
const access = env.access ? createAccessVerifier(env.access) : null;
const app = buildApp({
  days,
  access,
  devAuth: env.devAuth,
  logLevel: env.logLevel,
});

app.log.info(
  `Access ${access ? 'on' : env.devAuth ? 'off (HABITS_DEV_AUTH)' : 'not set: the data routes answer 503'}`,
);

try {
  await app.listen({ port: env.port, host: '0.0.0.0' });
} catch (err) {
  app.log.error(err);
  process.exit(1);
}
