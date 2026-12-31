import type { Database } from 'bun:sqlite';
import { createHash, randomBytes, randomInt } from 'node:crypto';
import type { Period } from './review';

/**
 * Users, sign-in codes, sessions, follows and notifications
 * (REQ-HABITS-006, REQ-HABITS-007, REQ-HABITS-009).
 */

/** A sign-in code works for 15 minutes. */
const CODE_TTL_MS = 15 * 60_000;
/** After 5 wrong tries the code stops working. 5 tries in 10^6 codes. */
const CODE_TRIES = 5;
/** A session lasts a year from its last use (REQ-HABITS-006). */
const SESSION_TTL_MS = 365 * 86_400_000;

/**
 * Who can find a user (REQ-HABITS-034). everyone: the search gives the user.
 * username: only the exact username or the invite link opens the page.
 * private: only a follower can open the page, and nobody new can follow.
 */
const FIND_BY = ['everyone', 'username', 'private'] as const;
type FindBy = (typeof FIND_BY)[number];

type User = {
  id: number;
  email: string;
  /** Null until the user picks one, after the first sign-in. */
  username: string | null;
  name: string | null;
  findBy: FindBy;
};

/** What other users can see of a user. Never the email. */
type PublicUser = { username: string; name: string };

const USERNAME = /^[a-z0-9_]{3,20}$/;
const RESERVED = new Set(['api', 'admin', 'me', 'users', 'verify', 'habits']);

const isUsername = (v: unknown): v is string =>
  typeof v === 'string' && USERNAME.test(v) && !RESERVED.has(v);

const normaliseEmail = (e: string) => e.trim().toLowerCase();

/** Permissive. The code in the email proves that the address is real. */
const isEmail = (v: unknown): v is string =>
  typeof v === 'string' &&
  v.trim().length <= 254 &&
  /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v.trim());

/** Only the hash goes in the database. A copy of the file gives no live code or session. */
const hash = (s: string) => createHash('sha256').update(s).digest('hex');

const publicUser = (u: { username: string | null; name: string | null }) => ({
  username: u.username ?? '',
  name: u.name || u.username || '',
});

type Found = PublicUser & { youFollow: boolean; followsYou: boolean };

/** Nobody can list each account with a few letters. */
const SEARCH_MIN = 3;
const SEARCH_LIMIT = 10;

/** With no accents and no capital letters. */
const searchText = (s: string) =>
  s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/\s+/g, ' ');

type FollowRow = PublicUser & { since: number };

type Notification = {
  id: number;
  kind: 'reminder' | 'follow' | 'bother';
  /** For a follow or a bother: who did it. */
  actor: (PublicUser & { followedBack: boolean; open: boolean }) | null;
  /** For a reminder: the day with no entry. For a bother: the day that was not green. */
  date: string | null;
  createdAt: number;
  read: boolean;
};

const createAccounts = (db: Database) => {
  const userQ = db.query<User, [number]>(
    'SELECT id, email, username, name, find_by AS findBy FROM users WHERE id = ?',
  );
  const byEmailQ = db.query<User, [string]>(
    'SELECT id, email, username, name, find_by AS findBy FROM users WHERE email = ?',
  );
  const byNameQ = db.query<User, [string]>(
    'SELECT id, email, username, name, find_by AS findBy FROM users WHERE username = ?',
  );

  return {
    get: (id: number) => userQ.get(id),
    byUsername: (username: string) => byNameQ.get(username),

    /**
     * Find or make the user, and make a new 6-digit code. A new code
     * replaces the last one. The caller emails the code. It is not kept.
     */
    newCode: (email: string, now = Date.now()) => {
      const address = normaliseEmail(email);
      let user = byEmailQ.get(address);
      if (user) {
        // One email each minute for an address, so that the form cannot
        // fill an inbox.
        const last = db
          .query<{ expires_at: number }, [number]>(
            'SELECT expires_at FROM sign_in_codes WHERE user_id = ?',
          )
          .get(user.id);
        if (last && last.expires_at - CODE_TTL_MS > now - 60_000) return null;
      }
      if (!user) {
        db.query('INSERT INTO users (email, created_at) VALUES (?, ?)').run(
          address,
          now,
        );
        user = byEmailQ.get(address) as User;
      }
      const code = String(randomInt(0, 1_000_000)).padStart(6, '0');
      db.query(
        `INSERT INTO sign_in_codes (user_id, code_hash, expires_at, tries) VALUES (?, ?, ?, 0)
         ON CONFLICT(user_id) DO UPDATE SET code_hash = excluded.code_hash,
           expires_at = excluded.expires_at, tries = 0`,
      ).run(user.id, hash(code), now + CODE_TTL_MS);
      return { code, user };
    },

    /**
     * The user when the code is correct and live, else null. A correct code
     * works once. Each wrong try counts, and after CODE_TRIES the code is
     * gone, so a guess of all the codes is not possible.
     */
    useCode: (email: string, code: string, now = Date.now()): User | null => {
      const user = byEmailQ.get(normaliseEmail(email));
      if (!user) return null;
      const row = db
        .query<
          { code_hash: string; expires_at: number; tries: number },
          [number]
        >(
          'SELECT code_hash, expires_at, tries FROM sign_in_codes WHERE user_id = ?',
        )
        .get(user.id);
      if (!row || row.expires_at <= now || row.tries >= CODE_TRIES) return null;
      if (row.code_hash !== hash(code.trim())) {
        db.query(
          'UPDATE sign_in_codes SET tries = tries + 1 WHERE user_id = ?',
        ).run(user.id);
        return null;
      }
      db.query('DELETE FROM sign_in_codes WHERE user_id = ?').run(user.id);
      return user;
    },

    newSession: (userId: number, now = Date.now()) => {
      const token = randomBytes(32).toString('base64url');
      db.query(
        'INSERT INTO sessions (token_hash, user_id, expires_at) VALUES (?, ?, ?)',
      ).run(hash(token), userId, now + SESSION_TTL_MS);
      return token;
    },

    /** The user of a live session. Each use moves the end of the session to a year later. */
    session: (token: string, now = Date.now()): User | null => {
      const h = hash(token);
      const row = db
        .query<{ user_id: number; expires_at: number }, [string]>(
          'SELECT user_id, expires_at FROM sessions WHERE token_hash = ?',
        )
        .get(h);
      if (!row || row.expires_at <= now) return null;
      // A write for each request is not necessary: once a day is enough.
      if (row.expires_at - now < SESSION_TTL_MS - 86_400_000) {
        db.query('UPDATE sessions SET expires_at = ? WHERE token_hash = ?').run(
          now + SESSION_TTL_MS,
          h,
        );
      }
      return userQ.get(row.user_id);
    },

    /** The name of a session in the database. */
    sessionId: (token: string) => hash(token),

    endSession: (token: string) => {
      db.query('DELETE FROM sessions WHERE token_hash = ?').run(hash(token));
    },

    /** Sets the username and name. False when another user has the username. */
    setProfile: (userId: number, username: string, name: string) => {
      const other = byNameQ.get(username);
      if (other && other.id !== userId) return false;
      db.query('UPDATE users SET username = ?, name = ? WHERE id = ?').run(
        username,
        name,
        userId,
      );
      return true;
    },

    /** Follows `followee`. True when the followee gets an item in the notif tray: only the first time. */
    follow: (followerId: number, followeeId: number, now = Date.now()) => {
      const added = db
        .query(
          'INSERT OR IGNORE INTO follows (follower_id, followee_id, created_at) VALUES (?, ?, ?)',
        )
        .run(followerId, followeeId, now).changes;
      if (!added) return false;
      return (
        db
          .query(
            `INSERT INTO notifications (user_id, kind, actor_id, created_at)
             SELECT ?, 'follow', ?, ? WHERE NOT EXISTS (
               SELECT 1 FROM notifications WHERE user_id = ? AND kind = 'follow' AND actor_id = ?)`,
          )
          .run(followeeId, followerId, now, followeeId, followerId).changes > 0
      );
    },

    unfollow: (followerId: number, followeeId: number) => {
      db.query(
        'DELETE FROM follows WHERE follower_id = ? AND followee_id = ?',
      ).run(followerId, followeeId);
    },

    /**
     * Takes a follower away (REQ-HABITS-033). The old item goes from the notif
     * tray, so a new follow gives a new one. False when it is no follower.
     */
    removeFollower: db.transaction((userId: number, followerId: number) => {
      const gone = db
        .query('DELETE FROM follows WHERE follower_id = ? AND followee_id = ?')
        .run(followerId, userId).changes;
      if (!gone) return false;
      db.query(
        "DELETE FROM notifications WHERE user_id = ? AND kind = 'follow' AND actor_id = ?",
      ).run(userId, followerId);
      return true;
    }),

    isFollowing: (followerId: number, followeeId: number) =>
      db
        .query(
          'SELECT 1 FROM follows WHERE follower_id = ? AND followee_id = ?',
        )
        .get(followerId, followeeId) !== null,

    counts: (userId: number) =>
      db
        .query<{ followers: number; following: number }, [number, number]>(
          `SELECT (SELECT COUNT(*) FROM follows WHERE followee_id = ?) AS followers,
                  (SELECT COUNT(*) FROM follows WHERE follower_id = ?) AS following`,
        )
        .get(userId, userId) ?? { followers: 0, following: 0 },

    /** The users that `userId` follows, with a username. */
    following: (userId: number): (FollowRow & { id: number })[] =>
      db
        .query<
          { id: number; username: string; name: string | null; since: number },
          [number]
        >(
          `SELECT u.id, u.username, u.name, f.created_at AS since FROM follows f
           JOIN users u ON u.id = f.followee_id
           WHERE f.follower_id = ? AND u.username IS NOT NULL ORDER BY u.username`,
        )
        .all(userId)
        .map((r) => ({ id: r.id, ...publicUser(r), since: r.since })),

    /**
     * People by name and username together (REQ-HABITS-036). It obeys "Who
     * can find me" (REQ-HABITS-034): the exact username also finds a person
     * who is not in the search, and a private profile shows only to a follower.
     * The best matches are first.
     */
    search: (viewerId: number, text: string): Found[] => {
      const words = searchText(text.trim().replace(/^@/, ''));
      if (words.length < SEARCH_MIN) return [];
      const rank = (u: User) => {
        const name = searchText(u.name ?? '');
        if (u.username === words) return 0;
        if (name.startsWith(words) || u.username?.startsWith(words)) return 1;
        if (name.includes(` ${words}`)) return 2;
        return name.includes(words) || u.username?.includes(words) ? 3 : null;
      };
      // JavaScript compares the names, so "jose" finds "José".
      return db
        .query<
          User & { youFollow: number; followsYou: number },
          [number, number, number]
        >(
          `SELECT u.id, u.email, u.username, u.name, u.find_by AS findBy,
             EXISTS (SELECT 1 FROM follows WHERE follower_id = ? AND followee_id = u.id) AS youFollow,
             EXISTS (SELECT 1 FROM follows WHERE follower_id = u.id AND followee_id = ?) AS followsYou
           FROM users u WHERE u.username IS NOT NULL AND u.id != ?`,
        )
        .all(viewerId, viewerId, viewerId)
        .flatMap((u) => {
          const r = rank(u);
          const allowed =
            u.youFollow ||
            u.findBy === 'everyone' ||
            (u.findBy === 'username' && r === 0);
          return r !== null && allowed ? [{ u, r }] : [];
        })
        .sort(
          (a, b) =>
            a.r - b.r || (a.u.username ?? '').localeCompare(b.u.username ?? ''),
        )
        .slice(0, SEARCH_LIMIT)
        .map(({ u }) => ({
          ...publicUser(u),
          youFollow: u.youFollow === 1,
          followsYou: u.followsYou === 1,
        }));
    },

    /** Who the user follows, and who follows the user (REQ-HABITS-014). */
    people: (userId: number) => {
      const list = (mine: 'follower_id' | 'followee_id') => {
        const theirs = mine === 'follower_id' ? 'followee_id' : 'follower_id';
        return db
          .query<
            {
              username: string;
              name: string | null;
              private: number;
              back: number | null;
            },
            [number]
          >(
            `SELECT u.username, u.name, u.find_by = 'private' AS private,
               (SELECT 1 FROM follows b WHERE b.${theirs} = f.${mine}
                 AND b.${mine} = f.${theirs}) AS back
             FROM follows f JOIN users u ON u.id = f.${theirs}
             WHERE f.${mine} = ? AND u.username IS NOT NULL ORDER BY u.username`,
          )
          .all(userId)
          .map((r) => ({
            ...publicUser(r),
            mutual: r.back === 1,
            // The user can open the page: follows, or it is not private.
            open: mine === 'follower_id' || r.back === 1 || !r.private,
          }));
      };
      return { following: list('follower_id'), followers: list('followee_id') };
    },

    notifications: (userId: number, limit = 50): Notification[] =>
      db
        .query<
          {
            id: number;
            kind: 'reminder' | 'follow' | 'bother';
            date: string | null;
            created_at: number;
            read_at: number | null;
            username: string | null;
            name: string | null;
            private: number | null;
            back: number | null;
          },
          [number, number, number]
        >(
          `SELECT n.id, n.kind, n.date, n.created_at, n.read_at, u.username, u.name, u.find_by = 'private' AS private,
             (SELECT 1 FROM follows WHERE follower_id = ? AND followee_id = n.actor_id) AS back
           FROM notifications n LEFT JOIN users u ON u.id = n.actor_id
           WHERE n.user_id = ? AND n.dismissed_at IS NULL ORDER BY n.created_at DESC, n.id DESC LIMIT ?`,
        )
        .all(userId, userId, limit)
        .filter((r) => r.kind === 'reminder' || r.username)
        .map((r) => ({
          id: r.id,
          kind: r.kind,
          actor:
            r.kind !== 'reminder'
              ? {
                  ...publicUser(r),
                  followedBack: r.back === 1,
                  open: r.back === 1 || !r.private,
                }
              : null,
          date: r.date,
          createdAt: r.created_at,
          read: r.read_at !== null,
        })),

    unread: (userId: number) =>
      db
        .query<{ n: number }, [number]>(
          'SELECT COUNT(*) AS n FROM notifications WHERE user_id = ? AND read_at IS NULL AND dismissed_at IS NULL',
        )
        .get(userId)?.n ?? 0,

    markRead: (userId: number, now = Date.now()) => {
      db.query(
        'UPDATE notifications SET read_at = ? WHERE user_id = ? AND read_at IS NULL',
      ).run(now, userId);
    },

    /**
     * The users to remind about `date` (REQ-HABITS-009): a username, no
     * row for `date` (each save acknowledges the day: REQ-HABITS-010), a row
     * in the 30 days before it, a habit, tracking on that day
     * (REQ-HABITS-011), and no reminder for `date` yet. A user who stopped using the app gets no
     * more reminders.
     */
    toRemind: (date: string, since: string) =>
      db
        .query<
          { id: number; email: string; send_emails: number },
          [string, string, string, string, string, string]
        >(
          `SELECT u.id, u.email, u.send_emails FROM users u
           WHERE u.username IS NOT NULL
             AND NOT EXISTS (SELECT 1 FROM acknowledged_days d WHERE d.user_id = u.id AND d.date = ?)
             AND EXISTS (SELECT 1 FROM acknowledged_days d WHERE d.user_id = u.id AND d.date >= ? AND d.date < ?)
             AND EXISTS (SELECT 1 FROM user_habits h WHERE h.user_id = u.id AND h.removed_on IS NULL)
             AND NOT EXISTS (SELECT 1 FROM pauses p WHERE p.user_id = u.id
               AND p.start <= ? AND (p.end IS NULL OR p.end > ?))
             AND NOT EXISTS (SELECT 1 FROM notifications n
               WHERE n.user_id = u.id AND n.kind = 'reminder' AND n.date = ?)`,
        )
        .all(date, since, date, date, date, date)
        .map((r) => ({
          id: r.id,
          email: r.email,
          sendEmails: r.send_emails === 1,
        })),

    /** Takes a notification out of the inbox. Gives the reminder date, if any. */
    dismiss: (userId: number, id: number, now = Date.now()) => {
      const row = db
        .query<{ kind: string; date: string | null }, [number, number]>(
          'SELECT kind, date FROM notifications WHERE id = ? AND user_id = ? AND dismissed_at IS NULL',
        )
        .get(id, userId);
      if (!row) return null;
      db.query('UPDATE notifications SET dismissed_at = ? WHERE id = ?').run(
        now,
        id,
      );
      return { date: row.kind === 'reminder' ? row.date : null };
    },

    /** Takes each reminder out of the inbox. Gives their dates. */
    dismissReminders: (userId: number, now = Date.now()) =>
      db
        .query<{ date: string }, [number, number]>(
          `UPDATE notifications SET dismissed_at = ?
           WHERE user_id = ? AND kind = 'reminder' AND dismissed_at IS NULL
           RETURNING date`,
        )
        .all(now, userId)
        .map((r) => r.date),

    /** The pauses of the user (REQ-HABITS-011), oldest first. */
    pauses: (userId: number) =>
      db
        .query<{ start: string; end: string | null }, [number]>(
          'SELECT start, end FROM pauses WHERE user_id = ? ORDER BY start',
        )
        .all(userId),

    settings: (userId: number, today: string) => {
      const u = db
        .query<
          {
            send_emails: number;
            bother_emails: number;
            review_week: number;
            review_month: number;
            review_year: number;
            find_by: FindBy;
          },
          [number]
        >(
          'SELECT send_emails, bother_emails, review_week, review_month, review_year, find_by FROM users WHERE id = ?',
        )
        .get(userId);
      const active = db
        .query<{ start: string; end: string | null }, [number, string, string]>(
          `SELECT start, end FROM pauses WHERE user_id = ?
           AND start <= ? AND (end IS NULL OR end > ?) ORDER BY start DESC`,
        )
        .get(userId, today, today);
      return {
        sendEmails: u?.send_emails !== 0,
        botherEmails: u?.bother_emails !== 0,
        reviews: {
          week: u?.review_week === 1,
          month: u?.review_month !== 0,
          year: u?.review_year !== 0,
        },
        findBy: u?.find_by ?? 'private',
        tracking: !active,
        resumeOn: active?.end ?? null,
      };
    },

    /** The user made a choice, so the note about the search goes too. */
    setFindBy: (userId: number, findBy: FindBy) => {
      db.query('UPDATE users SET find_by = ?, find_note = 0 WHERE id = ?').run(
        findBy,
        userId,
      );
    },

    /** The one-time note about the search (REQ-HABITS-034). */
    findNote: (userId: number) =>
      db
        .query<{ find_note: number }, [number]>(
          'SELECT find_note FROM users WHERE id = ?',
        )
        .get(userId)?.find_note === 1,
    closeFindNote: (userId: number) => {
      db.query('UPDATE users SET find_note = 0 WHERE id = ?').run(userId);
    },

    setReview: (userId: number, period: Period, on: boolean) => {
      db.query(`UPDATE users SET review_${period} = ? WHERE id = ?`).run(
        on ? 1 : 0,
        userId,
      );
    },

    /** The users with this review on, a username, and a row in the period. */
    toReview: (period: Period, from: string, to: string) =>
      db
        .query<{ id: number; email: string }, [string, string]>(
          `SELECT u.id, u.email FROM users u
           WHERE u.username IS NOT NULL AND u.review_${period} = 1
             AND EXISTS (SELECT 1 FROM acknowledged_days d WHERE d.user_id = u.id
               AND d.date >= ? AND d.date <= ?)`,
        )
        .all(from, to),

    setSendEmails: (userId: number, on: boolean) => {
      db.query('UPDATE users SET send_emails = ? WHERE id = ?').run(
        on ? 1 : 0,
        userId,
      );
    },

    setBotherEmails: (userId: number, on: boolean) => {
      db.query('UPDATE users SET bother_emails = ? WHERE id = ?').run(
        on ? 1 : 0,
        userId,
      );
    },

    /** Puts a bother in the notif tray (REQ-HABITS-027). False when it is there for `date` already. */
    bother: (
      userId: number,
      actorId: number,
      date: string,
      now = Date.now(),
    ): boolean =>
      db
        .query(
          `INSERT OR IGNORE INTO notifications (user_id, kind, actor_id, date, created_at)
           VALUES (?, 'bother', ?, ?, ?)`,
        )
        .run(userId, actorId, date, now).changes > 0,

    /**
     * Stop tracking from `today`. `resumeOn`: the day tracking starts again
     * by itself, or null. Stop again with a pause on: only `resumeOn`
     * changes.
     */
    stopTracking: (userId: number, today: string, resumeOn: string | null) => {
      const active = db
        .query<{ id: number }, [number, string, string]>(
          `SELECT id FROM pauses WHERE user_id = ?
           AND start <= ? AND (end IS NULL OR end > ?)`,
        )
        .get(userId, today, today);
      if (active) {
        db.query('UPDATE pauses SET end = ? WHERE id = ?').run(
          resumeOn,
          active.id,
        );
      } else {
        db.query(
          'INSERT INTO pauses (user_id, start, end) VALUES (?, ?, ?)',
        ).run(userId, today, resumeOn);
      }
    },

    /** Tracking on again from `today`. A pause that started today goes. */
    startTracking: (userId: number, today: string) => {
      db.query(`DELETE FROM pauses WHERE user_id = ? AND start >= ?`).run(
        userId,
        today,
      );
      db.query(
        `UPDATE pauses SET end = ? WHERE user_id = ? AND (end IS NULL OR end > ?)`,
      ).run(today, userId, today);
    },

    addReminder: (userId: number, date: string, now = Date.now()) => {
      db.query(
        `INSERT OR IGNORE INTO notifications (user_id, kind, date, created_at)
         VALUES (?, 'reminder', ?, ?)`,
      ).run(userId, date, now);
    },
  };
};

type Accounts = ReturnType<typeof createAccounts>;

export {
  CODE_TRIES,
  createAccounts,
  FIND_BY,
  isEmail,
  isUsername,
  normaliseEmail,
  publicUser,
  SESSION_TTL_MS,
};
export type { Accounts, FindBy, Notification, PublicUser, User };
