import {
  isStoredEntry,
  parseName,
  parseSpec,
  ROLES,
  type Role,
  type Spec,
} from '../habits-be/src/habit';
import {
  changeSealed,
  createSealed,
  getEntries,
  type Habit,
  type HabitInput,
  postSeal,
  postUnseal,
  type StoredEntry,
} from './api';
import {
  at,
  ENTRY_SIZE,
  HABIT_SIZE,
  newSealedSlug,
  seal,
  unseal,
} from './crypto';

/** The private habits and their entries, to and from ciphertext (REQ-HABITS-023). */

/** What the ciphertext of a habit has. `from`: the public habit it is a copy of. */
type Content = { name: string; spec: Spec; role: Role; from: number | null };

const sealContent = (key: CryptoKey, slug: string, c: Content) =>
  seal(key, c, at.habit(slug), HABIT_SIZE);

const contentOf = (h: HabitInput, from: number | null): Content => ({
  name: h.name,
  spec: h.spec,
  role: h.role,
  from,
});

/** Throws when the habit does not decrypt, or is not a habit. */
export const readHabit = async (key: CryptoKey, h: Habit): Promise<Habit> => {
  const c = (await unseal(
    key,
    h.sealed as string,
    at.habit(h.slug),
  )) as Content;
  const name = parseName(c.name);
  const spec = parseSpec(c.spec);
  if (!name || typeof spec === 'string' || !ROLES.includes(c.role))
    throw new Error('A private habit has a bad form.');
  return { ...h, name, spec, role: c.role, from: c.from ?? null };
};

export const sealEntry = (
  key: CryptoKey,
  slug: string,
  date: string,
  entry: unknown,
) => seal(key, entry, at.entry(slug, date), ENTRY_SIZE);

/** Throws when the entry does not decrypt. It is not an empty entry then. */
export const readEntry = async (
  key: CryptoKey,
  slug: string,
  date: string,
  text: string,
) => {
  const e = await unseal(key, text, at.entry(slug, date));
  if (!isStoredEntry(e)) throw new Error('A private entry has a bad form.');
  return e;
};

export const createPrivate = (key: CryptoKey, h: HabitInput) => {
  const slug = newSealedSlug();
  return sealContent(key, slug, contentOf(h, null)).then((s) =>
    createSealed(slug, s),
  );
};

export const changePrivate = async (
  key: CryptoKey,
  old: Habit,
  h: HabitInput,
) =>
  changeSealed(
    old.slug,
    await sealContent(key, old.slug, contentOf(h, old.from ?? null)),
  );

/**
 * Makes an open habit private. The server replaces each row in one step, or
 * changes nothing.
 */
export const makePrivate = async (
  key: CryptoKey,
  old: Habit,
  h: HabitInput,
) => {
  const slug = newSealedSlug();
  const from = old.shared && !old.shared.mine ? old.shared.id : null;
  const entries: StoredEntry[] = [];
  for (const r of await getEntries(old.slug))
    entries.push({
      date: r.date,
      updatedAt: r.updatedAt,
      sealed: await sealEntry(key, slug, r.date, r.entry),
    });
  await postSeal(old.slug, {
    slug,
    sealed: await sealContent(key, slug, contentOf(h, from)),
    entries,
  });
};

/** Makes a private habit open. This sends its plain text to the server. */
export const makeOpen = async (key: CryptoKey, old: Habit, h: HabitInput) => {
  const entries: StoredEntry[] = [];
  for (const r of await getEntries(old.slug))
    entries.push({
      date: r.date,
      updatedAt: r.updatedAt,
      entry: await readEntry(key, old.slug, r.date, r.sealed as string),
    });
  await postUnseal(old.slug, {
    name: h.name,
    spec: h.spec,
    role: h.role,
    share: h.share,
    from: old.from ?? null,
    entries,
  });
};
