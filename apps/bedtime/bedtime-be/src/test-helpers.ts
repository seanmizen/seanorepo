import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildApp } from './app';
import { createAuth } from './auth';
import type { Billing } from './billing';
import { readConfig } from './config';
import { openStore } from './db';
import { openMedia } from './media';
import { buildRegistry } from './providers/registry';
import { createEngine } from './story/engine';

type Overrides = {
  env?: Record<string, string>;
  billing?: Billing | null;
  /** Collects each sign-in mail. Without it, the app has no mailer. */
  mails?: { to: string; link: string }[];
};

/** The whole backend in memory, with the mock providers. */
const makeBackend = ({ env = {}, billing = null, mails }: Overrides = {}) => {
  const config = readConfig({ PUBLIC_URL: 'http://localhost:4150', ...env });
  const store = openStore(':memory:');
  const media = openMedia(
    mkdtempSync(join(tmpdir(), 'bedtime-media-')),
    store,
    config.publicUrl,
  );
  const registry = buildRegistry(config);
  const engine = createEngine({ store, media, registry });
  const auth = createAuth(store, config.sessionSecret);
  const app = buildApp({
    config,
    store,
    auth,
    media,
    registry,
    engine,
    billing,
    mailer: mails
      ? async (to, link) => {
          mails.push({ to, link });
        }
      : null,
  });
  return { app, auth, config, engine, media, registry, store };
};

/** Signs a user in and returns the cookie header of its session. */
const signIn = async (
  backend: ReturnType<typeof makeBackend>,
  email = 'parent@example.com',
) => {
  const token = backend.auth.startSignIn(email);
  const response = await backend.app.inject({
    method: 'POST',
    url: '/api/auth/verify',
    payload: { token },
  });
  const cookie = response.cookies.find((c) => c.name === 'bedtime_session');
  if (!cookie) throw new Error('The sign-in gave no cookie.');
  return `${cookie.name}=${cookie.value}`;
};

export { makeBackend, signIn };
