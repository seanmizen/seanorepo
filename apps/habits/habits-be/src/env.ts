/**
 * The environment of the backend. Each variable is in the README env table.
 * A bad value stops the backend at start, with a message.
 */

import type { LogLevel } from './app';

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

const readEnv = () => {
  const logLevel = (process.env.LOG_LEVEL || 'info') as LogLevel;
  if (!LEVELS.includes(logLevel)) {
    fail(`LOG_LEVEL must be one of ${LEVELS.join(', ')}, not "${logLevel}".`);
  }
  const port = Number(process.env.PORT ?? 4141);
  if (!Number.isInteger(port) || port <= 0) fail('PORT must be a port number.');

  const accessTeam = process.env.HABITS_ACCESS_TEAM_DOMAIN?.trim() || '';
  const accessAud = process.env.HABITS_ACCESS_AUD?.trim() || '';
  if (Boolean(accessTeam) !== Boolean(accessAud)) {
    fail('Set HABITS_ACCESS_TEAM_DOMAIN and HABITS_ACCESS_AUD together.');
  }
  const devAuth = flag('HABITS_DEV_AUTH', false);
  if (devAuth && accessAud) {
    fail(
      'HABITS_DEV_AUTH is for local development. Remove it when Access is set.',
    );
  }
  if (devAuth && process.env.NODE_ENV === 'production') {
    fail('HABITS_DEV_AUTH is not allowed when NODE_ENV is production.');
  }

  return {
    port,
    logLevel,
    // In Docker, DB_PATH is on a named volume (REQ-HABITS-001).
    dbPath: process.env.DB_PATH || './db/habits.sqlite',
    access: accessAud ? { teamDomain: accessTeam, aud: accessAud } : null,
    devAuth,
  };
};

export { readEnv };
