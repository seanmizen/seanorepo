import { createAccounts } from './accounts';
import { buildApp } from './app';
import { openDatabase } from './db';
import { readEnv } from './env';
import { offMailer, smtpMailer } from './mail';
import { createStore } from './store';

const env = readEnv();
const db = openDatabase(env.dbPath);
const store = createStore(db, env.dbPath);
const accounts = createAccounts(db);
const mailer = env.smtp ? smtpMailer(env.smtp) : offMailer();
const app = buildApp({
  store,
  accounts,
  mailer,
  siteUrl: env.siteUrl,
  devCodes: env.devCodes,
  secureCookie: env.secureCookie,
  logLevel: env.logLevel,
});

app.log.info(
  `email ${mailer.on ? 'on' : 'off'}${env.devCodes ? ', sign-in codes in the answer (HABITS_DEV_CODES)' : ''}`,
);

try {
  await app.listen({ port: env.port, host: '0.0.0.0' });
} catch (err) {
  app.log.error(err);
  process.exit(1);
}
