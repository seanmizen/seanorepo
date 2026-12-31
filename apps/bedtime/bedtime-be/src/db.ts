import { Database } from 'bun:sqlite';
import { mkdirSync } from 'node:fs';
import { join } from 'node:path';
import type { StorySettings } from './ideas';

type User = { id: number; email: string };

type StoryRow = {
  id: string;
  userId: number;
  title: string;
  settings: StorySettings;
  summary: string;
  createdAt: string;
  updatedAt: string;
};

type CharacterRow = {
  id: number;
  name: string;
  description: string;
  mediaId: string | null;
};

type SceneRow = {
  id: number;
  kind: 'scene' | 'design' | 'edit';
  caption: string;
  mediaId: string;
  audioMediaId: string | null;
  createdAt: string;
};

type MediaRow = { id: string; contentType: string };

/** One piece of the words of the storyteller. */
type Line = { id: number; text: string };

const SCHEMA = `
CREATE TABLE IF NOT EXISTS users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  email TEXT NOT NULL UNIQUE,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
CREATE TABLE IF NOT EXISTS magic_tokens (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id),
  token_hash TEXT NOT NULL UNIQUE,
  expires_at INTEGER NOT NULL,
  used_at INTEGER
);
CREATE TABLE IF NOT EXISTS sessions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id),
  token_hash TEXT NOT NULL UNIQUE,
  expires_at INTEGER NOT NULL,
  revoked_at INTEGER
);
-- The balance of a user is the sum of delta. Nothing changes or deletes a
-- row. ref is the id of a Stripe checkout: UNIQUE, so one checkout adds
-- tokens one time only.
CREATE TABLE IF NOT EXISTS ledger (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id),
  delta INTEGER NOT NULL,
  reason TEXT NOT NULL,
  ref TEXT UNIQUE,
  story_id TEXT,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
CREATE INDEX IF NOT EXISTS ledger_user ON ledger (user_id);
CREATE TABLE IF NOT EXISTS stories (
  id TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id),
  title TEXT NOT NULL,
  settings TEXT NOT NULL,
  summary TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
CREATE INDEX IF NOT EXISTS stories_user ON stories (user_id, updated_at DESC);
CREATE TABLE IF NOT EXISTS characters (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  story_id TEXT NOT NULL REFERENCES stories(id),
  name TEXT NOT NULL COLLATE NOCASE,
  description TEXT NOT NULL,
  media_id TEXT,
  UNIQUE (story_id, name)
);
CREATE TABLE IF NOT EXISTS scenes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  story_id TEXT NOT NULL REFERENCES stories(id),
  kind TEXT NOT NULL,
  caption TEXT NOT NULL,
  prompt TEXT NOT NULL,
  media_id TEXT NOT NULL,
  audio_media_id TEXT,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
CREATE INDEX IF NOT EXISTS scenes_story ON scenes (story_id, id);
CREATE TABLE IF NOT EXISTS lines (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  story_id TEXT NOT NULL REFERENCES stories(id),
  text TEXT NOT NULL,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
CREATE INDEX IF NOT EXISTS lines_story ON lines (story_id, id);
CREATE TABLE IF NOT EXISTS media (
  id TEXT PRIMARY KEY,
  content_type TEXT NOT NULL,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
`;

/**
 * Opens the SQLite file in the directory `dir` and makes the tables.
 * ':memory:' gives a database that only the tests use.
 */
const openStore = (dir: string) => {
  if (dir !== ':memory:') mkdirSync(dir, { recursive: true });
  const db = new Database(
    dir === ':memory:' ? dir : join(dir, 'bedtime.sqlite'),
  );
  db.run('PRAGMA journal_mode = WAL');
  db.run('PRAGMA foreign_keys = ON');
  db.exec(SCHEMA);

  const balanceQuery = db.query<{ total: number }, [number]>(
    'SELECT COALESCE(SUM(delta), 0) AS total FROM ledger WHERE user_id = ?',
  );
  const balance = (userId: number) => balanceQuery.get(userId)?.total ?? 0;

  const storyOf = (row: Record<string, unknown> | null): StoryRow | null =>
    row
      ? {
          id: row.id as string,
          userId: row.user_id as number,
          title: row.title as string,
          settings: JSON.parse(row.settings as string) as StorySettings,
          summary: row.summary as string,
          createdAt: row.created_at as string,
          updatedAt: row.updated_at as string,
        }
      : null;

  return {
    // ----------------------------------------------------------- users
    /** Finds the user of an email, or makes it. `created` is true for a new user. */
    findOrCreateUser: (email: string): { user: User; created: boolean } => {
      const found = db
        .query<User, [string]>('SELECT id, email FROM users WHERE email = ?')
        .get(email);
      if (found) return { user: found, created: false };
      const { lastInsertRowid } = db.run(
        'INSERT INTO users (email) VALUES (?)',
        [email],
      );
      return { user: { id: Number(lastInsertRowid), email }, created: true };
    },
    userById: (id: number) =>
      db
        .query<User, [number]>('SELECT id, email FROM users WHERE id = ?')
        .get(id),

    // --------------------------------------------------- magic tokens
    addMagicToken: (userId: number, tokenHash: string, expiresAt: number) => {
      db.run(
        'INSERT INTO magic_tokens (user_id, token_hash, expires_at) VALUES (?, ?, ?)',
        [userId, tokenHash, expiresAt],
      );
    },
    /**
     * Uses a magic token one time. The UPDATE has the conditions, so two
     * requests with the same token cannot both succeed.
     */
    useMagicToken: (tokenHash: string, now: number): number | null => {
      const row = db
        .query<{ user_id: number }, [number, string, number]>(
          `UPDATE magic_tokens SET used_at = ?
           WHERE token_hash = ? AND used_at IS NULL AND expires_at > ?
           RETURNING user_id`,
        )
        .get(now, tokenHash, now);
      return row?.user_id ?? null;
    },

    // -------------------------------------------------------- sessions
    addSession: (userId: number, tokenHash: string, expiresAt: number) => {
      db.run(
        'INSERT INTO sessions (user_id, token_hash, expires_at) VALUES (?, ?, ?)',
        [userId, tokenHash, expiresAt],
      );
    },
    sessionUser: (tokenHash: string, now: number): User | null =>
      db
        .query<User, [string, number]>(
          `SELECT users.id, users.email FROM sessions
           JOIN users ON users.id = sessions.user_id
           WHERE token_hash = ? AND revoked_at IS NULL AND expires_at > ?`,
        )
        .get(tokenHash, now),
    revokeSession: (tokenHash: string, now: number) => {
      db.run(
        'UPDATE sessions SET revoked_at = ? WHERE token_hash = ? AND revoked_at IS NULL',
        [now, tokenHash],
      );
    },

    // ---------------------------------------------------------- tokens
    balance,
    /**
     * Adds tokens. With a `ref` that the ledger has already, it adds
     * nothing and returns false.
     */
    credit: (
      userId: number,
      tokens: number,
      reason: string,
      ref: string | null = null,
    ) => {
      const { changes } = db.run(
        'INSERT OR IGNORE INTO ledger (user_id, delta, reason, ref) VALUES (?, ?, ?, ?)',
        [userId, tokens, reason, ref],
      );
      return changes > 0;
    },
    /** Takes tokens. Returns false, and takes nothing, when the balance is too small. */
    debit: db.transaction(
      (userId: number, tokens: number, reason: string, storyId: string) => {
        if (tokens === 0) return true;
        if (balance(userId) < tokens) return false;
        db.run(
          'INSERT INTO ledger (user_id, delta, reason, story_id) VALUES (?, ?, ?, ?)',
          [userId, -tokens, reason, storyId],
        );
        return true;
      },
    ),

    // --------------------------------------------------------- stories
    addStory: (
      id: string,
      userId: number,
      title: string,
      settings: StorySettings,
    ) => {
      db.run(
        'INSERT INTO stories (id, user_id, title, settings) VALUES (?, ?, ?, ?)',
        [id, userId, title, JSON.stringify(settings)],
      );
    },
    story: (id: string) =>
      storyOf(
        db
          .query<Record<string, unknown>, [string]>(
            'SELECT * FROM stories WHERE id = ?',
          )
          .get(id),
      ),
    storiesOf: (userId: number) =>
      db
        .query<Record<string, unknown>, [number]>(
          `SELECT stories.id, stories.title, stories.updated_at AS updatedAt,
             (SELECT COUNT(*) FROM scenes WHERE story_id = stories.id) AS scenes,
             (SELECT media_id FROM scenes WHERE story_id = stories.id ORDER BY id DESC LIMIT 1) AS coverMediaId
           FROM stories WHERE user_id = ? ORDER BY updated_at DESC LIMIT 50`,
        )
        .all(userId),
    saveSettings: (id: string, settings: StorySettings) => {
      db.run('UPDATE stories SET settings = ? WHERE id = ?', [
        JSON.stringify(settings),
        id,
      ]);
    },
    saveStoryProgress: (id: string, summary: string, title: string) => {
      db.run(
        `UPDATE stories SET summary = ?, title = ?,
           updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = ?`,
        [summary, title, id],
      );
    },

    // ------------------------------------------------------ characters
    characters: (storyId: string) =>
      db
        .query<CharacterRow, [string]>(
          `SELECT id, name, description, media_id AS mediaId
           FROM characters WHERE story_id = ? ORDER BY id`,
        )
        .all(storyId),
    /** Adds a character, or changes the character that has the same name. */
    saveCharacter: (
      storyId: string,
      name: string,
      description: string,
      mediaId: string | null,
    ) => {
      db.run(
        `INSERT INTO characters (story_id, name, description, media_id) VALUES (?, ?, ?, ?)
         ON CONFLICT (story_id, name) DO UPDATE SET
           description = excluded.description,
           media_id = COALESCE(excluded.media_id, characters.media_id)`,
        [storyId, name, description, mediaId],
      );
    },

    // ---------------------------------------------------------- scenes
    scenes: (storyId: string) =>
      db
        .query<SceneRow, [string]>(
          `SELECT id, kind, caption, media_id AS mediaId,
             audio_media_id AS audioMediaId, created_at AS createdAt
           FROM scenes WHERE story_id = ? ORDER BY id`,
        )
        .all(storyId),
    addScene: (
      storyId: string,
      kind: SceneRow['kind'],
      caption: string,
      prompt: string,
      mediaId: string,
      audioMediaId: string | null,
    ): SceneRow => {
      const row = db
        .query<
          SceneRow,
          [string, string, string, string, string, string | null]
        >(
          `INSERT INTO scenes (story_id, kind, caption, prompt, media_id, audio_media_id)
           VALUES (?, ?, ?, ?, ?, ?)
           RETURNING id, kind, caption, media_id AS mediaId,
             audio_media_id AS audioMediaId, created_at AS createdAt`,
        )
        .get(storyId, kind, caption, prompt, mediaId, audioMediaId);
      if (!row) throw new Error('The scene was not saved.');
      return row;
    },

    // ----------------------------------------------------------- lines
    /** All the words of the story, the oldest first. */
    lines: (storyId: string) =>
      db
        .query<Line, [string]>(
          'SELECT id, text FROM lines WHERE story_id = ? ORDER BY id',
        )
        .all(storyId),
    addLine: (storyId: string, text: string): Line => {
      const row = db
        .query<Line, [string, string]>(
          'INSERT INTO lines (story_id, text) VALUES (?, ?) RETURNING id, text',
        )
        .get(storyId, text);
      if (!row) throw new Error('The words were not saved.');
      return row;
    },

    // ----------------------------------------------------------- media
    addMedia: (id: string, contentType: string) => {
      db.run('INSERT INTO media (id, content_type) VALUES (?, ?)', [
        id,
        contentType,
      ]);
    },
    media: (id: string) =>
      db
        .query<MediaRow, [string]>(
          'SELECT id, content_type AS contentType FROM media WHERE id = ?',
        )
        .get(id),

    removeMedia: (id: string) => {
      db.run('DELETE FROM media WHERE id = ?', [id]);
    },

    close: () => db.close(),
  };
};

type Store = ReturnType<typeof openStore>;

export { openStore };
export type { CharacterRow, Line, SceneRow, Store, StoryRow, User };
