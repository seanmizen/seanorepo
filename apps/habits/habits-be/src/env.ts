/**
 * The environment of the backend. Each variable is in the README env table.
 * A bad value stops the backend at start, with a message.
 */

import type { LogLevel } from './app';
import type { SmtpSettings } from './mail';

const LEVELS: LogLevel[] = ['error', 'warn', 'info', 'debug'];

const fail = (message: string): never => {
  console.error(`habits-be: ${message}`);
  process.exit(1);
};

const flag = (name: string, fallback: boolean): boolean => {
  const v = process.env[name];
  if (v === undefined || v === '') return fallback;
  if (v === '1' || v === 'true') return true;
  if (v === '0' || v === 'false') return false;
  return fail(`${name} must be 1 or 0, not "${v}".`);
};

const smtp = (): SmtpSettings | null => {
  const pass = process.env.SMTP_PASS;
  if (!pass) return null;
  const user =
    process.env.SMTP_USER || fail('Set SMTP_USER. SMTP_PASS has a value.');
  const port = Number.parseInt(process.env.SMTP_PORT || '587', 10);
  if (!Number.isInteger(port) || port <= 0)
    fail('SMTP_PORT must be a port number.');
  return {
    host: process.env.SMTP_HOST || 'smtp.gmail.com',
    port,
    user,
    pass,
    fromName: 'Habits',
  };
};

const readEnv = () => {
  const logLevel = (process.env.LOG_LEVEL || 'info') as LogLevel;
  if (!LEVELS.includes(logLevel)) {
    fail(`LOG_LEVEL must be one of ${LEVELS.join(', ')}, not "${logLevel}".`);
  }
  const port = Number(process.env.PORT ?? 4141);
  if (!Number.isInteger(port) || port <= 0) fail('PORT must be a port number.');

  const production = process.env.NODE_ENV === 'production';
  // Local only: the sign-in code comes back in the answer, not by email.
  const devCodes = flag('HABITS_DEV_CODES', false);
  if (devCodes && production) {
    fail('HABITS_DEV_CODES is not allowed when NODE_ENV is production.');
  }
  const mail = smtp();
  if (!mail && production) {
    fail('Set SMTP_PASS and SMTP_USER. Without email, no one can sign in.');
  }
  if (!mail && !devCodes) {
    console.warn(
      'habits-be: SMTP_PASS is not set. Sign-in codes go to the log, and no one can sign in from a phone.',
    );
  }

  return {
    port,
    logLevel,
    // In Docker, DB_PATH is on a named volume (REQ-HABITS-001).
    dbPath: process.env.DB_PATH || './db/habits.sqlite',
    siteUrl: (
      process.env.HABITS_SITE_URL || 'https://habits.seanmizen.com'
    ).replace(/\/$/, ''),
    // The rows from before the accounts go to this user (REQ-HABITS-006).
    // It is on the server only (habits.env), never in git.
    ownerEmail: process.env.HABITS_OWNER_EMAIL?.trim() || null,
    devCodes,
    secureCookie: production,
    smtp: mail,
  };
};

export { readEnv };
