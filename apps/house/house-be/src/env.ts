/**
 * The environment of the backend. Each variable is in the README env table.
 * A bad value stops the backend at start, with a message.
 */

import type { LogLevel } from './app';

const LEVELS: LogLevel[] = ['error', 'warn', 'info', 'debug'];

const fail = (message: string): never => {
  console.error(`house-be: ${message}`);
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
  const port = Number(process.env.PORT ?? 4131);
  if (!Number.isInteger(port) || port <= 0) fail('PORT must be a port number.');

  const accessTeam = process.env.HOUSE_ACCESS_TEAM_DOMAIN?.trim() || '';
  const accessAud = process.env.HOUSE_ACCESS_AUD?.trim() || '';
  if (Boolean(accessTeam) !== Boolean(accessAud)) {
    fail('Set HOUSE_ACCESS_TEAM_DOMAIN and HOUSE_ACCESS_AUD together.');
  }
  const devAdmin = flag('HOUSE_DEV_ADMIN', false);
  if (devAdmin && accessAud) {
    fail(
      'HOUSE_DEV_ADMIN is for local development. Remove it when Access is set.',
    );
  }
  if (devAdmin && process.env.NODE_ENV === 'production') {
    fail('HOUSE_DEV_ADMIN is not allowed when NODE_ENV is production.');
  }

  return {
    port,
    logLevel,
    // In Docker, DB_PATH is on a named volume, so a redeploy keeps the data.
    dbPath: process.env.DB_PATH || './db/house.sqlite',
    // Mock room data until the sensors exist (REQ-HOUSE-008).
    mock: flag('HOUSE_MOCK', true),
    // Off in the tests: no calls to TfL, National Rail or Open-Meteo.
    fetchSources: flag('HOUSE_FETCH_SOURCES', true),
    // The GitHub repo of the netthings tablet releases (REQ-HOUSE-025).
    netthingsRepo:
      process.env.HOUSE_NETTHINGS_REPO?.trim() || 'seanmizen/seanorepo',
    access: accessAud ? { teamDomain: accessTeam, aud: accessAud } : null,
    devAdmin,
  };
};

export { readEnv };
