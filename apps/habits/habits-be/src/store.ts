import type { Database } from 'bun:sqlite';
import { shiftDate } from './dates';
import {
  type DayStatus,
  dayStatus,
  type Entry,
  entryParts,
  type HabitState,
  habitState,
  isActive,
  isEmptyEntry,
  type Role,
  type Rule,
  type Spec,
} from './habit';
import { purge } from './migrate';

/**
 * The habits of each user, the public list, and the entries
 * (REQ-HABITS-017 to REQ-HABITS-020).
 */

/** A user can have this many habits, the removed ones included. */
const MAX_HABITS = 100;

type UserHabit = Rule & {
  id: number;
  name: string;
  private: boolean;
  /** The habit as ciphertext, or null. Then name, spec and role are empty. */
  sealed: string | null;
  /** The public habit that it comes from, or that it is. */
  shared: { id: number; mine: boolean; listed: boolean } | null;
};

type SharedHabit = {
  id: number;
  name: string;
  spec: Spec;
  /** The username. Null: it comes with the app, or its owner shows no name. */
  owner: string | null;
  /** It comes with the app. */
  ours: boolean;
  /** People who use it now, and not in private. */
  users: number;
  /** Of these, the people who logged it yesterday. */
  yesterday: number;
  /** The user has it now. */
  added: boolean;
};

type Day = {
  date: string;
  acknowledged: boolean;
  entries: Record<string, Entry>;
  /** The entries of encrypted habits, as ciphertext. */
  sealed: Record<string, string>;
};

type Chip = { text: string; rest: boolean };
type SharedDay = { status: DayStatus; chips: Chip[] };

/** `updatedAt`: from the row that `data` replaces. */
type NewEntry = { date: string; data: string; updatedAt: number };

type VaultKey = {
  id: string;
  kind: 'passkey' | 'recovery';
  /** The id of the passkey. */
  credential: string | null;
  salt: string;
  wrapped: string;
};

type HabitInput = { name: string; spec: Spec; role: Role; private: boolean };

type HabitRow = {
  id: number;
  slug: string;
  name: string;
  spec: string;
  role: Role;
  private: number;
  sealed: string | null;
  added_on: string | null;
  removed_on: string | null;
  shared_id: number | null;
  owner_id: number | null;
  listed: number | null;
};

const HABIT_SQL = `SELECT h.id, h.slug, h.name, h.spec, h.role, h.private, h.sealed,
    h.added_on, h.removed_on, h.shared_id, s.owner_id, s.listed
  FROM user_habits h LEFT JOIN shared_habits s ON s.id = h.shared_id
  WHERE h.user_id = ?`;

/** A name as it goes in a URL: "Cold shower" -> "cold-shower". */
const slugOf = (name: string) =>
  name
    .normalize('NFKD')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 30)
    .replace(/-+$/, '') || 'habit';

/** How long to wait before a purge that did not work goes again. */
const PURGE_RETRY_MS = 60_000;

/** The place of each encrypted habit. The real one is in the ciphertext. */
const SEALED_PLACE = 1_000_000;

/** A row number that does not show when the row was made. */
const randomId = () =>
  Number(crypto.getRandomValues(new BigUint64Array(1))[0] >> 12n) + 1_000_000;

/** `warn`: for the log. It gets no user data. */
const createStore = (
  db: Database,
  path = ':memory:',
  warn: (text: string) => void = () => undefined,
) => {
  /** Never throws: the change before it is saved. It runs until it works. */
  const clean = () => {
    let done = false;
    try {
      done = purge(db, path);
    } catch {
      // For example, the disk is full.
    }
    if (done) return;
    warn('old plain text can still be in the database file, trying again soon');
    setTimeout(clean, PURGE_RETRY_MS).unref();
  };
  // The last run can have stopped before its purge.
  if (db.query('SELECT 1 FROM user_habits WHERE sealed IS NOT NULL').get())
    clean();

  const toHabit = (userId: number, r: HabitRow): UserHabit => ({
    id: r.id,
    slug: r.slug,
    name: r.name,
    spec: JSON.parse(r.spec),
    role: r.role,
    private: r.private === 1,
    sealed: r.sealed,
    addedOn: r.added_on,
    removedOn: r.removed_on,
    shared:
      r.shared_id === null
        ? null
        : {
            id: r.shared_id,
            mine: r.owner_id === userId,
            listed: r.listed === 1,
          },
  });

  /** Each habit of the user, in order. The removed ones too: old days need them. */
  const habits = (userId: number) =>
    db
      .query<HabitRow, [number]>(`${HABIT_SQL} ORDER BY h.position, h.id`)
      .all(userId)
      .map((r) => toHabit(userId, r));

  const habit = (userId: number, slug: string) => {
    const r = db
      .query<HabitRow, [number, string]>(`${HABIT_SQL} AND h.slug = ?`)
      .get(userId, slug);
    return r ? toHabit(userId, r) : null;
  };

  const freeSlug = (userId: number, name: string) => {
    const base = slugOf(name);
    for (let n = 1; ; n++) {
      const slug = n === 1 ? base : `${base}-${n}`;
      if (!habit(userId, slug)) return slug;
    }
  };

  /** The number of habits, and the place of a new one. */
  const room = (userId: number) => {
    const { n, last } = db
      .query<{ n: number; last: number | null }, [number]>(
        'SELECT COUNT(*) AS n, MAX(IIF(sealed IS NULL, position, NULL)) AS last FROM user_habits WHERE user_id = ?',
      )
      .get(userId) ?? { n: 0, last: null };
    return n >= MAX_HABITS ? null : (last ?? -1) + 1;
  };

  /** Null: the user has too many habits. */
  const insert = (
    userId: number,
    h: HabitInput,
    sharedId: number | null,
    today: string,
    now: number,
  ): UserHabit | null => {
    const position = room(userId);
    if (position === null) return null;
    const slug = freeSlug(userId, h.name);
    db.query(
      `INSERT INTO user_habits
         (user_id, slug, shared_id, name, spec, role, private, position, added_on, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).run(
      userId,
      slug,
      sharedId,
      h.name,
      JSON.stringify(h.spec),
      h.role,
      h.private ? 1 : 0,
      position,
      today,
      now,
    );
    return habit(userId, slug);
  };

  /**
   * Puts the habit on the public list, or changes it there, or takes it off.
   * Only a habit that the user made can go on the list.
   */
  const setShared = (
    userId: number,
    h: UserHabit,
    share: boolean,
    now: number,
  ) => {
    if (h.shared && !h.shared.mine) return;
    if (h.shared) {
      db.query(
        'UPDATE shared_habits SET name = ?, spec = ?, listed = ? WHERE id = ?',
      ).run(h.name, JSON.stringify(h.spec), share ? 1 : 0, h.shared.id);
    } else if (share) {
      const row = db
        .query<{ id: number }, [number, string, string, number]>(
          `INSERT INTO shared_habits (owner_id, name, spec, created_at)
           VALUES (?, ?, ?, ?) RETURNING id`,
        )
        .get(userId, h.name, JSON.stringify(h.spec), now);
      db.query('UPDATE user_habits SET shared_id = ? WHERE id = ?').run(
        (row as { id: number }).id,
        h.id,
      );
    }
  };

  /** Shows a removed habit again. It counts for green from today. */
  const restore = (h: UserHabit, today: string) => {
    if (h.removedOn === null) return;
    db.query(
      'UPDATE user_habits SET removed_on = NULL, added_on = ? WHERE id = ?',
    ).run(h.removedOn === today ? h.addedOn : today, h.id);
  };

  const days = (userId: number, from: string, to: string): Day[] => {
    const out = new Map<string, Day>();
    const at = (date: string) => {
      const d = out.get(date) ?? {
        date,
        acknowledged: false,
        entries: {},
        sealed: {},
      };
      out.set(date, d);
      return d;
    };
    for (const r of db
      .query<{ date: string }, [number, string, string]>(
        'SELECT date FROM acknowledged_days WHERE user_id = ? AND date >= ? AND date <= ?',
      )
      .all(userId, from, to))
      at(r.date).acknowledged = true;
    for (const r of db
      .query<
        { date: string; slug: string; data: string; sealed: number },
        [number, string, string]
      >(
        `SELECT e.date, h.slug, e.data, h.sealed IS NOT NULL AS sealed FROM entries e
         JOIN user_habits h ON h.id = e.habit_id
         WHERE h.user_id = ? AND e.date >= ? AND e.date <= ?`,
      )
      .all(userId, from, to)) {
      const d = at(r.date);
      if (r.sealed) d.sealed[r.slug] = r.data;
      else d.entries[r.slug] = JSON.parse(r.data);
    }
    return [...out.values()].sort((a, b) => a.date.localeCompare(b.date));
  };

  /**
   * The vault of the user is `id`. A page that was open on another device
   * can have the key of a vault that is gone: nobody could read its text.
   */
  const isVault = (userId: number, id: string) =>
    db
      .query('SELECT 1 FROM vaults WHERE user_id = ? AND id = ?')
      .get(userId, id) !== null;

  const rowsOf = (habitId: number) =>
    db
      .query<{ date: string; data: string; updated_at: number }, [number]>(
        'SELECT date, data, updated_at FROM entries WHERE habit_id = ? ORDER BY date',
      )
      .all(habitId);

  /** False: `next` is not from the entries as they are now. */
  const isCurrent = (habitId: number, next: NewEntry[]) => {
    const now = rowsOf(habitId);
    const byDate = new Map(next.map((e) => [e.date, e]));
    return (
      next.length === now.length &&
      byDate.size === now.length &&
      now.every((r) => byDate.get(r.date)?.updatedAt === r.updated_at)
    );
  };

  /**
   * Takes a habit of the user off the public list with its plain text. When
   * other people use it, the row stays for them with no owner.
   */
  const forgetShared = (h: UserHabit) => {
    if (!h.shared?.mine) return;
    db.query('UPDATE user_habits SET shared_id = NULL WHERE id = ?').run(h.id);
    const used = db
      .query('SELECT 1 FROM user_habits WHERE shared_id = ?')
      .get(h.shared.id);
    db.query(
      used
        ? // The time it was made can show whose it was.
          'UPDATE shared_habits SET owner_id = NULL, listed = 0, created_at = 0 WHERE id = ?'
        : 'DELETE FROM shared_habits WHERE id = ?',
    ).run(h.shared.id);
  };

  /**
   * A new row takes the place of the old one. The number, the place and the
   * dates of the old row can show which habit it was.
   */
  const insertSealed = (userId: number, slug: string, sealed: string) => {
    const id = randomId();
    db.query(
      `INSERT INTO user_habits
         (id, user_id, slug, sealed, name, spec, role, private, position, created_at)
       VALUES (?, ?, ?, ?, '', '{}', 'needed', 1, ?, 0)`,
    ).run(id, userId, slug, sealed, SEALED_PLACE);
    return id;
  };

  const sealRows = db.transaction(
    (
      userId: number,
      slug: string,
      next: {
        vault: string;
        slug: string;
        sealed: string;
        entries: NewEntry[];
      },
      now = Date.now(),
    ): 'none' | 'vault' | 'changed' | 'ok' => {
      const h = habit(userId, slug);
      if (!h || h.sealed !== null) return 'none';
      if (!isVault(userId, next.vault)) return 'vault';
      if (!isCurrent(h.id, next.entries)) return 'changed';
      forgetShared(h);
      const id = insertSealed(userId, next.slug, next.sealed);
      db.query('UPDATE user_habits SET removed_on = ? WHERE id = ?').run(
        h.removedOn,
        id,
      );
      for (const e of next.entries) putRow(id, e.date, e.data, now);
      db.query('DELETE FROM user_habits WHERE id = ?').run(h.id);
      // The log from before REQ-HABITS-017 has the same entries in plain text.
      db.query('DELETE FROM user_days WHERE user_id = ?').run(userId);
      return 'ok';
    },
  );

  const acknowledge = (userId: number, date: string) => {
    db.query(
      'INSERT OR IGNORE INTO acknowledged_days (user_id, date) VALUES (?, ?)',
    ).run(userId, date);
  };

  const putRow = (habitId: number, date: string, data: string, now: number) =>
    // A later save always has a later number, also in the same millisecond.
    db
      .query(
        `INSERT INTO entries (habit_id, date, data, updated_at) VALUES (?, ?, ?, ?)
         ON CONFLICT(habit_id, date) DO UPDATE SET data = excluded.data,
           updated_at = MAX(excluded.updated_at, entries.updated_at + 1)`,
      )
      .run(habitId, date, data, now);

  const insertKey = (userId: number, k: VaultKey, now: number) =>
    db
      .query(
        `INSERT INTO vault_keys (id, user_id, kind, credential, salt, wrapped, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)`,
      )
      .run(k.id, userId, k.kind, k.credential, k.salt, k.wrapped, now);

  return {
    habits,
    habit,
    days,
    acknowledge,

    // --- Encrypted habits (REQ-HABITS-023). The page makes each ciphertext. ---

    vault: (userId: number): { id: string; keys: VaultKey[] } | null => {
      const v = db
        .query<{ id: string }, [number]>(
          'SELECT id FROM vaults WHERE user_id = ?',
        )
        .get(userId);
      if (!v) return null;
      const keys = db
        .query<VaultKey, [number]>(
          `SELECT id, kind, credential, salt, wrapped FROM vault_keys
           WHERE user_id = ? ORDER BY created_at, id`,
        )
        .all(userId);
      return { id: v.id, keys };
    },

    /** False: the user has a vault. A second one would lose the first key. */
    createVault: db.transaction(
      (userId: number, id: string, keys: VaultKey[], now = Date.now()) => {
        const has = db
          .query('SELECT 1 FROM vaults WHERE user_id = ?')
          .get(userId);
        if (has) return false;
        db.query(
          'INSERT INTO vaults (user_id, id, created_at) VALUES (?, ?, ?)',
        ).run(userId, id, now);
        for (const k of keys) insertKey(userId, k, now);
        return true;
      },
    ),

    /** Adds a passkey, or replaces the recovery code. */
    addKey: db.transaction((userId: number, k: VaultKey, now = Date.now()) => {
      if (k.kind === 'recovery')
        db.query(
          "DELETE FROM vault_keys WHERE user_id = ? AND kind = 'recovery'",
        ).run(userId);
      insertKey(userId, k, now);
      return true;
    }),

    isVault,

    /** The order of all the habits, as ciphertext, or null. */
    sealedOrder: (userId: number) =>
      db
        .query<{ habit_order: string | null }, [number]>(
          'SELECT habit_order FROM vaults WHERE user_id = ?',
        )
        .get(userId)?.habit_order ?? null,

    putSealedOrder: (userId: number, sealed: string) => {
      db.query('UPDATE vaults SET habit_order = ? WHERE user_id = ?').run(
        sealed,
        userId,
      );
    },

    /**
     * For a user who made each habit open: deletes the vault. False: an
     * encrypted habit is left, and without the vault nobody can read it.
     */
    discardVault: db.transaction((userId: number) => {
      const left = db
        .query(
          'SELECT 1 FROM user_habits WHERE user_id = ? AND sealed IS NOT NULL',
        )
        .get(userId);
      if (left) return false;
      db.query('DELETE FROM vaults WHERE user_id = ?').run(userId);
      return true;
    }),

    /** For a user who lost each key: deletes the vault and what is in it. */
    destroyVault: db.transaction((userId: number) => {
      db.query(
        'DELETE FROM user_habits WHERE user_id = ? AND sealed IS NOT NULL',
      ).run(userId);
      db.query('DELETE FROM vaults WHERE user_id = ?').run(userId);
    }),

    rows: (habitId: number) => rowsOf(habitId),

    createSealed: db.transaction(
      (userId: number, slug: string, sealed: string) => {
        if (room(userId) === null || habit(userId, slug)) return null;
        insertSealed(userId, slug, sealed);
        return habit(userId, slug);
      },
    ),

    updateSealed: (userId: number, slug: string, sealed: string) => {
      db.query(
        'UPDATE user_habits SET sealed = ? WHERE user_id = ? AND slug = ? AND sealed IS NOT NULL',
      ).run(sealed, userId, slug);
      return habit(userId, slug);
    },

    /** Encrypts an open habit: the page sends its ciphertext and a new slug. */
    seal: (...args: Parameters<typeof sealRows>) => {
      const done = sealRows(...args);
      if (done === 'ok') clean();
      return done;
    },

    /** Makes an encrypted habit open again. The user sends its plain text. */
    unseal: db.transaction(
      (
        userId: number,
        slug: string,
        h: HabitInput,
        entries: NewEntry[],
        from: number | null,
        addedOn: string | null,
        share: boolean,
        now = Date.now(),
      ) => {
        const old = habit(userId, slug);
        if (!old || old.sealed === null) return 'none' as const;
        if (!isCurrent(old.id, entries)) return 'changed' as const;
        for (const e of entries) putRow(old.id, e.date, e.data, now);
        const next = freeSlug(userId, h.name);
        // One habit goes and one comes, so there is always a place.
        const position = room(userId) ?? MAX_HABITS;
        db.query(
          `UPDATE user_habits SET slug = ?, sealed = NULL, name = ?, spec = ?,
             role = ?, private = 0, added_on = ?, position = ?, created_at = ?,
             shared_id = (SELECT id FROM shared_habits WHERE id = ?) WHERE id = ?`,
        ).run(
          next,
          h.name,
          JSON.stringify(h.spec),
          h.role,
          addedOn,
          position,
          now,
          from,
          old.id,
        );
        const made = habit(userId, next) as UserHabit;
        if (share) setShared(userId, made, true, now);
        return habit(userId, next) as UserHabit;
      },
    ),

    putSealedEntry: db.transaction(
      (
        userId: number,
        habitId: number,
        date: string,
        data: string,
        now = Date.now(),
      ) => {
        putRow(habitId, date, data, now);
        acknowledge(userId, date);
      },
    ),

    create: db.transaction(
      (
        userId: number,
        h: HabitInput,
        share: boolean,
        today: string,
        now = Date.now(),
      ) => {
        const made = insert(userId, h, null, today, now);
        if (!made) return null;
        if (share) setShared(userId, made, true, now);
        return habit(userId, made.slug);
      },
    ),

    /** Null: the habit is not on the list. 'full': too many habits. */
    addShared: db.transaction(
      (userId: number, sharedId: number, today: string, now = Date.now()) => {
        const mine = habits(userId).find((h) => h.shared?.id === sharedId);
        // The user had it before: the old entries come back with it.
        if (mine) {
          restore(mine, today);
          return habit(userId, mine.slug);
        }
        const s = db
          .query<{ name: string; spec: string }, [number]>(
            'SELECT name, spec FROM shared_habits WHERE id = ? AND listed = 1',
          )
          .get(sharedId);
        if (!s) return null;
        const h: HabitInput = {
          name: s.name,
          spec: JSON.parse(s.spec),
          role: 'needed',
          private: false,
        };
        return insert(userId, h, sharedId, today, now) ?? ('full' as const);
      },
    ),

    update: db.transaction(
      (
        userId: number,
        slug: string,
        change: Partial<HabitInput> & { share?: boolean },
        now = Date.now(),
      ) => {
        const old = habit(userId, slug);
        if (!old) return null;
        const h = { ...old, ...change };
        db.query(
          'UPDATE user_habits SET name = ?, spec = ?, role = ?, private = ? WHERE id = ?',
        ).run(h.name, JSON.stringify(h.spec), h.role, h.private ? 1 : 0, h.id);
        setShared(userId, h, change.share ?? old.shared?.listed ?? false, now);
        return habit(userId, slug);
      },
    ),

    /** The entries stay. */
    remove: (userId: number, slug: string, today: string) => {
      const h = habit(userId, slug);
      if (!h) return false;
      if (h.removedOn === null)
        db.query('UPDATE user_habits SET removed_on = ? WHERE id = ?').run(
          today,
          h.id,
        );
      return true;
    },

    /** Deletes a removed habit and each of its entries, for good. */
    destroy: db.transaction((userId: number, slug: string) => {
      const h = habit(userId, slug);
      if (!h || h.removedOn === null) return false;
      // Nobody can change it on the public list after this.
      if (h.shared?.mine) setShared(userId, h, false, 0);
      db.query('DELETE FROM user_habits WHERE id = ?').run(h.id);
      return true;
    }),

    restore: (userId: number, slug: string, today: string) => {
      const h = habit(userId, slug);
      if (h) restore(h, today);
      return habit(userId, slug);
    },

    /**
     * The slugs in their new order. The others go after them. The place of an
     * encrypted habit is only in the ciphertext.
     */
    order: db.transaction((userId: number, slugs: string[]) => {
      const all = habits(userId).filter((h) => h.sealed === null);
      const at = (h: UserHabit) => {
        const i = slugs.indexOf(h.slug);
        return i < 0 ? slugs.length : i;
      };
      // The sort keeps the order of equal items.
      [...all]
        .sort((a, b) => at(a) - at(b))
        .forEach((h, i) => {
          db.query('UPDATE user_habits SET position = ? WHERE id = ?').run(
            i,
            h.id,
          );
        });
    }),

    /**
     * The public list, the most used first (REQ-HABITS-019). `search` looks
     * in the habit name and the username. Private use is not in the counts,
     * because a small count can show who it is.
     */
    shared: (
      userId: number,
      search: string,
      today: string,
      // The page searches in this list itself (REQ-HABITS-023).
      limit = 500,
    ): SharedHabit[] => {
      const like = `%${search
        .trim()
        .replace(/^@/, '')
        .replace(/[\\%_]/g, '\\$&')}%`;
      return db
        .query<
          {
            id: number;
            name: string;
            spec: string;
            username: string | null;
            ours: number;
            users: number;
            yesterday: number;
            added: number;
          },
          [string, number, string, string, number]
        >(
          `SELECT s.id, s.name, s.spec, u.username, s.owner_id IS NULL AS ours,
             (SELECT COUNT(DISTINCT h.user_id) FROM user_habits h
               WHERE h.shared_id = s.id AND h.removed_on IS NULL AND h.private = 0) AS users,
             (SELECT COUNT(DISTINCT h.user_id) FROM user_habits h
               JOIN entries e ON e.habit_id = h.id AND e.date = ?
               WHERE h.shared_id = s.id AND h.removed_on IS NULL AND h.private = 0) AS yesterday,
             EXISTS (SELECT 1 FROM user_habits h WHERE h.shared_id = s.id
               AND h.user_id = ? AND h.removed_on IS NULL) AS added
           FROM shared_habits s LEFT JOIN users u
             ON u.id = s.owner_id AND u.find_by = 'everyone'
           WHERE s.listed = 1
             AND (s.name LIKE ? ESCAPE '\\' OR u.username LIKE ? ESCAPE '\\')
           ORDER BY users DESC, yesterday DESC, s.name COLLATE NOCASE, s.id LIMIT ?`,
        )
        .all(shiftDate(today, -1), userId, like, like, limit)
        .map((r) => ({
          id: r.id,
          name: r.name,
          spec: JSON.parse(r.spec),
          owner: r.username,
          ours: r.ours === 1,
          users: r.users,
          yesterday: r.yesterday,
          added: r.added === 1,
        }));
    },

    entry: (habitId: number, date: string): Entry | undefined => {
      const r = db
        .query<{ data: string }, [number, string]>(
          'SELECT data FROM entries WHERE habit_id = ? AND date = ?',
        )
        .get(habitId, date);
      return r ? JSON.parse(r.data) : undefined;
    },

    /** Saves one entry, and acknowledges the day. An empty entry has no row. */
    putEntry: db.transaction(
      (
        userId: number,
        habitId: number,
        date: string,
        e: Entry,
        now = Date.now(),
      ) => {
        if (isEmptyEntry(e)) {
          db.query('DELETE FROM entries WHERE habit_id = ? AND date = ?').run(
            habitId,
            date,
          );
        } else {
          putRow(habitId, date, JSON.stringify(e), now);
        }
        acknowledge(userId, date);
      },
    ),

    /** True when followers can see a habit of the user that counts on `date`. */
    hasShared: (userId: number, date: string) =>
      habits(userId).some((h) => !h.private && isActive(h, date)),

    /**
     * Each habit that followers can see, with its state on each day that has
     * an entry (REQ-HABITS-039). No private habit, and no value.
     */
    sharedHabits: (userId: number, from: string, to: string): WeekHabit[] => {
      const rows = days(userId, from, to);
      return habits(userId)
        .filter((h) => !h.private)
        .map((h) => ({
          name: h.name,
          role: h.role,
          week: h.spec.week ?? null,
          addedOn: h.addedOn,
          removedOn: h.removedOn,
          states: Object.fromEntries(
            rows.flatMap((d) => {
              const state = habitState(h.spec, d.entries[h.slug]);
              return state === 'none' ? [] : [[d.date, state]];
            }),
          ),
        }));
    },

    /**
     * What followers see (REQ-HABITS-008). The private habits go out before
     * the colour, so the colour does not show that one was logged.
     */
    sharedDays: (
      userId: number,
      from: string,
      to: string,
    ): { date: string; day: SharedDay }[] => {
      const open = habits(userId).filter((h) => !h.private);
      return days(userId, from, to)
        .map((d) => ({
          date: d.date,
          day: {
            status: dayStatus(open, d.entries, d.date),
            chips: open.flatMap((h): Chip[] => {
              const e = d.entries[h.slug];
              const state = habitState(h.spec, e);
              if (state === 'none') return [];
              if (state === 'rest')
                return [{ text: `${h.name} rest`, rest: true }];
              const text = entryParts(h.spec, e).join(' · ');
              return [
                {
                  text: text === 'Done' ? h.name : `${h.name} ${text}`,
                  rest: false,
                },
              ];
            }),
          },
        }))
        .filter((d) => d.day.status !== 'empty');
    },
  };
};

type WeekHabit = Pick<UserHabit, 'name' | 'role' | 'addedOn' | 'removedOn'> & {
  /** The goal of days each week, or null (REQ-HABITS-040). */
  week: number | null;
  states: Record<string, Exclude<HabitState, 'none'>>;
};

type Store = ReturnType<typeof createStore>;

export { createStore, slugOf };
export type {
  Day,
  HabitInput,
  NewEntry,
  VaultKey,
  SharedDay,
  SharedHabit,
  Store,
  UserHabit,
};
