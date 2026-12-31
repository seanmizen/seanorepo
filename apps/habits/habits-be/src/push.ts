import type { Database } from 'bun:sqlite';
import webpush from 'web-push';

/**
 * Notifications on a phone or a computer (REQ-HABITS-031). The browser gives
 * an address at its maker (Apple, Google, Mozilla, Microsoft), and the server
 * sends an encrypted message to that address.
 */

type Subscription = {
  endpoint: string;
  keys: { p256dh: string; auth: string };
};
type Message = { title: string; body?: string; path: string };

/**
 * The server sends a request to an address from a user, so only these are
 * allowed. The privacy policy names the companies.
 */
const HOSTS =
  /(^|\.)(push\.apple\.com|fcm\.googleapis\.com|push\.services\.mozilla\.com|notify\.windows\.com)$/;
const TIMEOUT_MS = 10_000;
/** A phone that is off gets the message in this time, or never. */
const TTL_SECONDS = 86_400;
const MAX_DEVICES = 10;

const bytes = (v: unknown): number =>
  typeof v === 'string' && /^[A-Za-z0-9_-]{1,200}=*$/.test(v)
    ? Buffer.from(v, 'base64url').length
    : 0;

const isEndpoint = (v: unknown): v is string => {
  if (typeof v !== 'string' || v.length > 2000) return false;
  const url = URL.parse(v);
  return (
    url?.protocol === 'https:' &&
    url.port === '' &&
    url.username === '' &&
    HOSTS.test(url.hostname)
  );
};

const isSubscription = (v: unknown): v is Subscription => {
  const s = v as Partial<Subscription> | null | undefined;
  return (
    isEndpoint(s?.endpoint) &&
    bytes(s.keys?.p256dh) === 65 &&
    bytes(s.keys?.auth) === 16
  );
};

const createPush = (
  db: Database,
  {
    siteUrl,
    warn = () => undefined,
    send = fetch,
  }: {
    siteUrl: string;
    warn?: (text: string) => void;
    /** Tests give their own. */
    send?: (url: string, init: RequestInit) => Promise<{ status: number }>;
  },
) => {
  // The key says to the push service who sends. The first start makes it. A
  // new key ends each subscription, so it stays with the data.
  const saved = () =>
    db
      .query<{ public_key: string; private_key: string }, []>(
        'SELECT public_key, private_key FROM push_key',
      )
      .get();
  let key = saved();
  if (!key) {
    const made = webpush.generateVAPIDKeys();
    db.query(
      'INSERT OR IGNORE INTO push_key (id, public_key, private_key) VALUES (1, ?, ?)',
    ).run(made.publicKey, made.privateKey);
    key = saved();
  }
  if (!key) throw new Error('The push key is not in the database.');
  const { public_key: publicKey, private_key: privateKey } = key;

  const remove = (userId: number, endpoint: string) => {
    db.query(
      'DELETE FROM push_subscriptions WHERE user_id = ? AND endpoint = ?',
    ).run(userId, endpoint);
  };

  return {
    publicKey,

    /** The device belongs to the session: sign-out deletes it too. */
    add: (
      userId: number,
      session: string,
      s: Subscription,
      now = Date.now(),
    ) => {
      db.query(
        `INSERT OR REPLACE INTO push_subscriptions
           (endpoint, user_id, session, p256dh, auth, created_at) VALUES (?, ?, ?, ?, ?, ?)`,
      ).run(s.endpoint, userId, session, s.keys.p256dh, s.keys.auth, now);
      db.query(
        `DELETE FROM push_subscriptions WHERE user_id = ? AND endpoint NOT IN (
           SELECT endpoint FROM push_subscriptions WHERE user_id = ?
           ORDER BY created_at DESC, rowid DESC LIMIT ?)`,
      ).run(userId, userId, MAX_DEVICES);
    },

    remove,

    /**
     * Sends a message to each device of the user. It never throws: the item
     * is in the notif tray too. `unread` is the number on the app icon.
     */
    notify: async (
      userId: number,
      message: Message,
      unread: number,
      now = Date.now(),
    ): Promise<void> => {
      const devices = db
        .query<
          { endpoint: string; p256dh: string; auth: string },
          [number, number]
        >(
          `SELECT p.endpoint, p.p256dh, p.auth FROM push_subscriptions p
           JOIN sessions s ON s.token_hash = p.session
           WHERE p.user_id = ? AND s.expires_at > ?`,
        )
        .all(userId, now);
      await Promise.all(
        devices.map(async ({ endpoint, p256dh, auth }) => {
          try {
            const r = webpush.generateRequestDetails(
              { endpoint, keys: { p256dh, auth } },
              JSON.stringify({ ...message, unread }),
              {
                TTL: TTL_SECONDS,
                vapidDetails: { subject: siteUrl, publicKey, privateKey },
              },
            );
            const { status } = await send(endpoint, {
              method: 'POST',
              headers: r.headers as Record<string, string>,
              body: new Uint8Array(r.body),
              redirect: 'error',
              signal: AbortSignal.timeout(TIMEOUT_MS),
            });
            // The user removed the app, or blocked it.
            if (status === 404 || status === 410) remove(userId, endpoint);
            else if (status >= 300)
              warn(`a notification to user ${userId} got HTTP ${status}`);
          } catch (err) {
            // The text of the error can have the address of the device.
            warn(
              `a notification to user ${userId} did not send (${(err as Error).name})`,
            );
          }
        }),
      );
    },
  };
};

type Push = ReturnType<typeof createPush>;

export { createPush, isEndpoint, isSubscription };
export type { Message, Push, Subscription };
