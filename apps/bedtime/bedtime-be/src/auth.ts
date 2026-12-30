import { createHmac, randomBytes } from 'node:crypto';
import type { Store, User } from './db';
import { WELCOME_TOKENS } from './ideas';

/** A magic link is a credential in an inbox, so it stays valid for a short time. */
const MAGIC_TTL_MS = 15 * 60_000;
/** The session and its cookie use this one value. */
const SESSION_TTL_MS = 30 * 24 * 60 * 60_000;
const COOKIE = 'bedtime_session';

const normalise = (email: string) => email.trim().toLowerCase();

const isEmail = (value: unknown): value is string =>
  typeof value === 'string' &&
  value.trim().length <= 254 &&
  /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value.trim());

/**
 * Sign-in with a magic link. There are no passwords.
 *
 * The database holds only an HMAC of each token. A copy of the database
 * gives no link and no session that works.
 */
const createAuth = (
  store: Store,
  secret: string,
  now: () => number = Date.now,
) => {
  const digest = (token: string) =>
    createHmac('sha256', secret).update(token).digest('hex');
  return {
    /** Makes the user if the email is new, and returns the token for the link. */
    startSignIn: (email: string) => {
      const { user, created } = store.findOrCreateUser(normalise(email));
      if (created && WELCOME_TOKENS > 0)
        store.credit(user.id, WELCOME_TOKENS, 'welcome');
      const token = randomBytes(32).toString('hex');
      store.addMagicToken(user.id, digest(token), now() + MAGIC_TTL_MS);
      return token;
    },
    /** Uses the token of a link one time. Returns the session token, or null. */
    finishSignIn: (token: string) => {
      const userId = store.useMagicToken(digest(token), now());
      if (userId === null) return null;
      const session = randomBytes(32).toString('hex');
      store.addSession(userId, digest(session), now() + SESSION_TTL_MS);
      return session;
    },
    user: (session: string | undefined): User | null =>
      session ? store.sessionUser(digest(session), now()) : null,
    signOut: (session: string) => store.revokeSession(digest(session), now()),
  };
};

type Auth = ReturnType<typeof createAuth>;

export { COOKIE, createAuth, isEmail, MAGIC_TTL_MS, normalise, SESSION_TTL_MS };
export type { Auth };
