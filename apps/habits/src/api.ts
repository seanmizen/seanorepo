import type {
  DayStatus,
  Entry,
  Role,
  Rule,
  Spec,
} from '../habits-be/src/habit';
import type { Entries, Pause } from './day';

/**
 * The calls to habits-be. The session is an HttpOnly cookie that the
 * browser sends with each call (REQ-HABITS-006).
 */

export class ApiError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

const call = async <T>(
  path: string,
  init: { method?: string; body?: unknown } = {},
): Promise<T> => {
  const res = await fetch(`/api/habits${path}`, {
    method: init.method ?? 'GET',
    credentials: 'same-origin',
    headers:
      init.body === undefined
        ? undefined
        : { 'content-type': 'application/json' },
    body: init.body === undefined ? undefined : JSON.stringify(init.body),
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) {
    throw new ApiError(res.status, json.error ?? `HTTP ${res.status}`);
  }
  return json as T;
};

/** Who can find a user (REQ-HABITS-034). */
export type FindBy = 'everyone' | 'username' | 'private';

export type Me = {
  email: string;
  username: string | null;
  name: string | null;
  findBy: FindBy;
  findNote: boolean;
};
export type PublicUser = { username: string; name: string };

/** What followers see of a day (REQ-HABITS-008). */
export type SharedDay = {
  status: DayStatus;
  chips: { text: string; rest: boolean }[];
};

/** A habit that is not private, and its state on each day with an entry. */
export type SharedWeekHabit = {
  name: string;
  role: Role;
  /** The goal of days each week, or null (REQ-HABITS-040). */
  week: number | null;
  addedOn: string | null;
  removedOn: string | null;
  states: Record<string, 'done' | 'partial' | 'rest'>;
};

export type Profile = {
  user: PublicUser;
  isPrivate: boolean;
  followers: number;
  following: number;
  isYou: boolean;
  youFollow: boolean;
  followsYou: boolean;
  days: { date: string; day: SharedDay }[];
  habits: SharedWeekHabit[];
  pauses: Pause[];
};

export type Feed = {
  from: string;
  to: string;
  people: {
    user: PublicUser;
    isYou: boolean;
    days: { date: string; day: SharedDay }[];
    pauses: Pause[];
  }[];
};

export type Notification = {
  id: number;
  kind: 'reminder' | 'follow' | 'bother';
  actor: (PublicUser & { followedBack: boolean; open: boolean }) | null;
  date: string | null;
  createdAt: number;
  read: boolean;
};

/** One habit of the user (REQ-HABITS-017). */
export type Habit = Rule & {
  name: string;
  private: boolean;
  /** Ciphertext from the server, or null. name, spec and role are decrypted. */
  sealed: string | null;
  /** The public habit that an encrypted habit comes from. */
  from?: number | null;
  shared: { id: number; mine: boolean; listed: boolean } | null;
};

/** A key that opens the data key of the user (REQ-HABITS-023). */
export type VaultKey = {
  id: string;
  kind: 'passkey' | 'recovery';
  credential: string | null;
  salt: string;
  wrapped: string;
};
export type Vault = { id: string; keys: VaultKey[] };

/** One saved entry, in plain text or as ciphertext. */
export type StoredEntry = {
  date: string;
  updatedAt: number;
  entry?: Entry;
  sealed?: string;
};

/** What the form of a habit saves. */
export type HabitInput = {
  name: string;
  spec: Spec;
  role: Role;
  private: boolean;
  share: boolean;
};

/** A habit on the public list (REQ-HABITS-019). */
export type SharedHabit = {
  id: number;
  name: string;
  spec: Spec;
  owner: string | null;
  /** It comes with the app. */
  ours: boolean;
  users: number;
  yesterday: number;
  added: boolean;
};

const one = (slug: string) => `/mine/${encodeURIComponent(slug)}`;

/** `order`: the order of all the habits, as ciphertext, or null. */
export const getHabits = () =>
  call<{ habits: Habit[]; order: string | null }>('/mine');

export const createHabit = async (body: HabitInput) =>
  (await call<{ habit: Habit }>('/mine', { method: 'POST', body })).habit;

export const changeHabit = async (slug: string, body: Partial<HabitInput>) =>
  (await call<{ habit: Habit }>(one(slug), { method: 'PUT', body })).habit;

export const orderHabits = (slugs: string[]) =>
  call('/mine', { method: 'PUT', body: { slugs } });

export const removeHabit = (slug: string) =>
  call(one(slug), { method: 'DELETE' });

export const deleteHabit = (slug: string) =>
  call(`${one(slug)}?forever=1`, { method: 'DELETE' });

export const restoreHabit = (slug: string) =>
  call(`${one(slug)}/restore`, { method: 'POST' });

/** All of the list. The page searches in it, so no search word goes out. */
export const getShared = async () =>
  (await call<{ habits: SharedHabit[] }>('/shared')).habits;

export const addShared = async (id: number) =>
  (await call<{ habit: Habit }>(`/shared/${id}/add`, { method: 'POST' })).habit;

type LogDay = {
  date: string;
  entries: Entries;
  sealed: Record<string, string>;
};

export const fetchLog = async (from: string, to: string): Promise<LogDay[]> =>
  (await call<{ days: LogDay[] }>(`/log?from=${from}&to=${to}`)).days;

export const saveEntry = async (
  date: string,
  slug: string,
  entry: Entry | { vault: string; sealed: string },
) => {
  await call(`/log/${date}/${encodeURIComponent(slug)}`, {
    method: 'PUT',
    body: entry,
  });
};

export const getVault = async () =>
  (await call<{ vault: Vault | null }>('/vault')).vault;

export const createVault = (vault: Vault) =>
  call('/vault', { method: 'POST', body: vault });

export const addVaultKey = (vault: string, key: VaultKey) =>
  call('/vault/keys', { method: 'POST', body: { vault, key } });

export const putSealedOrder = (vault: string, sealed: string) =>
  call('/vault/order', { method: 'PUT', body: { vault, sealed } });

/** Deletes each encrypted habit too. */
export const deleteVault = (vault: string) =>
  call(`/vault?vault=${vault}`, { method: 'DELETE' });

/** The server refuses this while an encrypted habit is left. */
export const discardVault = (vault: string) =>
  call(`/vault?vault=${vault}&empty=1`, { method: 'DELETE' });

export const createSealed = (vault: string, slug: string, sealed: string) =>
  call('/sealed', { method: 'POST', body: { vault, slug, sealed } });

export const changeSealed = (vault: string, slug: string, sealed: string) =>
  call(`/sealed/${slug}`, { method: 'PUT', body: { vault, sealed } });

export const getEntries = async (slug: string) =>
  (await call<{ entries: StoredEntry[] }>(`${one(slug)}/entries`)).entries;

export const postSeal = (
  slug: string,
  body: {
    vault: string;
    slug: string;
    sealed: string;
    entries: StoredEntry[];
  },
) => call(`${one(slug)}/seal`, { method: 'POST', body });

export const postUnseal = async (
  slug: string,
  body: Omit<HabitInput, 'private'> & {
    from: number | null;
    addedOn: string | null;
    entries: StoredEntry[];
  },
) =>
  (
    await call<{ habit: Habit }>(`${one(slug)}/unseal`, {
      method: 'POST',
      body,
    })
  ).habit;

export const getMe = () => call<{ user: Me | null; unread: number }>('/me');

export const askCode = (email: string) =>
  call<{ sent: true; devCode?: string }>('/auth/code', {
    method: 'POST',
    body: { email },
  });

export const verifyCode = (email: string, code: string) =>
  call<{ user: Me }>('/auth/verify', { method: 'POST', body: { email, code } });

export const signOut = () => call('/auth/sign-out', { method: 'POST' });

export const setProfile = (username: string, name: string) =>
  call<{ user: Me }>('/me', { method: 'PUT', body: { username, name } });

export const getProfile = (username: string, from: string, to: string) =>
  call<Profile>(`/users/${encodeURIComponent(username)}?from=${from}&to=${to}`);

/** `mutual`: the follow goes both ways. `open`: the user can open the page. */
export type Person = PublicUser & { mutual: boolean; open: boolean };
export type People = { following: Person[]; followers: Person[] };

export const getPeople = () => call<People>('/users');

export const setFollow = (username: string, on: boolean) =>
  call<{ following: boolean }>(
    `/users/${encodeURIComponent(username)}/follow`,
    { method: on ? 'PUT' : 'DELETE' },
  );

/** A person in the search for friends (REQ-HABITS-036). */
export type Found = PublicUser & { youFollow: boolean; followsYou: boolean };

export const findPeople = async (q: string) =>
  (await call<{ people: Found[] }>(`/find?q=${encodeURIComponent(q)}`)).people;

export const removeFollower = (username: string) =>
  call(`/followers/${encodeURIComponent(username)}`, { method: 'DELETE' });

/** What a bother did (REQ-HABITS-027). */
export type BotherResult =
  | 'sent'
  | 'green'
  | 'rest'
  | 'already'
  | 'paused'
  | 'no-habits'
  | 'new-habits'
  | 'not-friends';

export const bother = async (username: string) =>
  (
    await call<{ result: BotherResult }>(
      `/users/${encodeURIComponent(username)}/bother`,
      { method: 'POST' },
    )
  ).result;

export const getFeed = (to: string) => call<Feed>(`/feed?to=${to}`);

export const getNotifications = () =>
  call<{ notifications: Notification[] }>('/notifications');

export const markRead = () => call('/notifications/read', { method: 'POST' });

export const dismiss = (id: number) =>
  call(`/notifications/${id}/dismiss`, { method: 'POST' });

export const dismissAll = () =>
  call<{ dismissed: number }>('/notifications/dismiss-all', { method: 'POST' });

/** REQ-HABITS-011. tracking false: holiday mode. resumeOn: the day it ends by itself. */
export type Reviews = { week: boolean; month: boolean; year: boolean };

export type Settings = {
  sendEmails: boolean;
  botherEmails: boolean;
  findBy: FindBy;
  reviews: Reviews;
  tracking: boolean;
  resumeOn: string | null;
  pauses: Pause[];
};

export const getSettings = () => call<Settings>('/settings');

export const putSettings = (change: {
  sendEmails?: boolean;
  botherEmails?: boolean;
  tracking?: boolean;
  resumeOn?: string | null;
  reviews?: Partial<Reviews>;
  findBy?: FindBy;
  findNote?: false;
}) => call<Settings>('/settings', { method: 'PUT', body: change });

/** Notifications on this device (REQ-HABITS-031). */
export const getPushKey = () => call<{ key: string }>('/push');
export const addDevice = (s: PushSubscriptionJSON) =>
  call('/push', { method: 'PUT', body: s });
export const removeDevice = (endpoint: string) =>
  call('/push', { method: 'DELETE', body: { endpoint } });
