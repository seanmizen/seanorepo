import { createAccounts } from './accounts';
import { buildApp } from './app';
import { openDatabase } from './db';
import { readEnv } from './env';
import { offMailer, smtpMailer } from './mail';
import { createPush } from './push';
import { createStore } from './store';

const env = readEnv();
const db = openDatabase(env.dbPath);
let warn = (text: string): void => console.warn(text);
const store = createStore(db, env.dbPath, (text) => warn(text));
const accounts = createAccounts(db);
const mailer = env.smtp ? smtpMailer(env.smtp) : offMailer();
const app = buildApp({
  store,
  accounts,
  mailer,
  push: createPush(db, {
    siteUrl: env.siteUrl,
    warn: (text) => warn(text),
  }),
  siteUrl: env.siteUrl,
  devCodes: env.devCodes,
  secureCookie: env.secureCookie,
  logLevel: env.logLevel,
});

warn = (text) => app.log.warn(text);
app.log.info(
  `email ${mailer.on ? 'on' : 'off'}${env.devCodes ? ', sign-in codes in the answer (HABITS_DEV_CODES)' : ''}`,
);

try {
  await app.listen({ port: env.port, host: '0.0.0.0' });
} catch (err) {
  app.log.error(err);
  process.exit(1);
}
