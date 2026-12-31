import {
  isSealedSlug,
  isStoredEntry,
  parseName,
  parseSpec,
  ROLES,
  type Role,
  type Spec,
} from '../habits-be/src/habit';
import {
  ApiError,
  changeSealed,
  createSealed,
  getEntries,
  type Habit,
  type HabitInput,
  orderHabits,
  postSeal,
  postUnseal,
  putSealedOrder,
  type StoredEntry,
} from './api';
import {
  at,
  ENTRY_SIZE,
  HABIT_SIZE,
  newSealedSlug,
  ORDER_SIZE,
  seal,
  unseal,
} from './crypto';
import { todayKey } from './day';
import type { OpenVault } from './useVault';

/** The private habits and their entries, to and from ciphertext (REQ-HABITS-023). */

/** What the ciphertext of a habit has. `from`: the public habit it is a copy of. */
type Content = {
  name: string;
  spec: Spec;
  role: Role;
  from: number | null;
  /** The server has it only after the user puts the habit back. */
  addedOn: string | null;
};

const sealContent = (key: CryptoKey, slug: string, c: Content) =>
  seal(key, c, at.habit(slug), HABIT_SIZE);

const contentOf = (
  h: HabitInput,
  from: number | null,
  addedOn: string | null,
): Content => ({ name: h.name, spec: h.spec, role: h.role, from, addedOn });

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
  return {
    ...h,
    name,
    spec,
    role: c.role,
    from: c.from ?? null,
    addedOn: h.addedOn ?? c.addedOn ?? null,
  };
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

export const createPrivate = async (open: OpenVault, h: HabitInput) => {
  const slug = newSealedSlug();
  const c = contentOf(h, null, todayKey());
  await createSealed(open.vault.id, slug, await sealContent(open.key, slug, c));
  return slug;
};

export const changePrivate = async (
  open: OpenVault,
  old: Habit,
  h: HabitInput,
) =>
  changeSealed(
    open.vault.id,
    old.slug,
    await sealContent(
      open.key,
      old.slug,
      contentOf(h, old.from ?? null, old.addedOn),
    ),
  );

/**
 * Makes an open habit private, and gives its new slug. The server replaces
 * each row in one step, or changes nothing.
 */
export const makePrivate = async (
  open: OpenVault,
  old: Habit,
  h: HabitInput,
) => {
  const { key, vault } = open;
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
    vault: vault.id,
    slug,
    sealed: await sealContent(key, slug, contentOf(h, from, old.addedOn)),
    entries,
  });
  return slug;
};

/** Makes a private habit open. This sends its plain text to the server. */
export const makeOpen = async (open: OpenVault, old: Habit, h: HabitInput) => {
  const entries: StoredEntry[] = [];
  for (const r of await getEntries(old.slug))
    entries.push({
      date: r.date,
      updatedAt: r.updatedAt,
      entry: await readEntry(open.key, old.slug, r.date, r.sealed as string),
    });
  const made = await postUnseal(old.slug, {
    name: h.name,
    spec: h.spec,
    role: h.role,
    share: h.share,
    from: old.from ?? null,
    addedOn: old.addedOn,
    entries,
  });
  return made.slug;
};

/** The error of a lock. An answer of the server says more, so it stays. */
export const lockError = (name: string, on: boolean, e: unknown): Error =>
  e instanceof ApiError && e.status === 409
    ? e
    : new Error(
        `${name} ${on ? 'isn’t encrypted' : 'is still private'}. Try again.`,
      );

/** The question before a private habit goes to the followers. */
export const confirmOpen = (name: string) =>
  window.confirm(
    `Show ${name} to your followers? They’ll see its old entries too.`,
  );

/**
 * Puts `slugs` in their new order. Each other item of `order` keeps its
 * place, for example a habit that is locked. New items go at the end.
 */
export const reorder = (order: string[], slugs: string[]) => {
  const has = new Set(order);
  const move = new Set(slugs);
  const placed = slugs.filter((x) => has.has(x));
  let i = 0;
  return [
    ...order.map((x) => (move.has(x) ? placed[i++] : x)),
    ...slugs.filter((x) => !has.has(x)),
  ];
};

/**
 * The order of all the habits. The server gives the order of the open ones.
 * The place of the private ones is in the ciphertext.
 */
export const readOrder = async (
  open: OpenVault | null,
  sealed: string | null,
  slugs: string[],
) => {
  let saved: unknown = [];
  if (open && sealed)
    saved = await unseal(open.key, sealed, at.order(open.vault.id)).catch(
      () => [],
    );
  const known = (Array.isArray(saved) ? saved : []).filter((x) =>
    slugs.includes(x),
  );
  const full = reorder(
    known,
    slugs.filter((x) => !isSealedSlug(x)),
  );
  return [...full, ...slugs.filter((x) => !full.includes(x))];
};

export const saveOrder = async (open: OpenVault | null, order: string[]) => {
  await orderHabits(order.filter((x) => !isSealedSlug(x)));
  if (open)
    await putSealedOrder(
      open.vault.id,
      await seal(open.key, order, at.order(open.vault.id), ORDER_SIZE),
    );
};
