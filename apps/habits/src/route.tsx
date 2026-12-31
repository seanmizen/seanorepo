import {
  type AnchorHTMLAttributes,
  type MouseEvent,
  useSyncExternalStore,
} from 'react';
import { dateKey, fromKey, todayKey } from './day';

/**
 * The URL of each view (REQ-HABITS-013). The URL decides what shows, so a
 * reload, Back, Forward and a copied link all give the same view.
 */
export type Route =
  /** date null: today, also after midnight. */
  | { view: 'log'; date: string | null }
  /** The edit mode of the log (REQ-HABITS-018). */
  | { view: 'edit' }
  | { view: 'habit'; slug: string }
  /** The public list. Its search is in the history state (go()). */
  | { view: 'add' }
  /** The form for a new habit. */
  | { view: 'new' }
  /** Set up or unlock the private habits (REQ-HABITS-023). */
  | { view: 'private' }
  /** Get a new recovery code (REQ-HABITS-024). */
  | { view: 'code' }
  /** month YYYY-MM. Null: this month. habits: the slugs of the chosen ones (REQ-HABITS-015). */
  | { view: 'calendar'; month: string | null; habits: string[] }
  | { view: 'feed' }
  | { view: 'notifs' }
  /** q: the search for friends. Null: no search (REQ-HABITS-036). */
  | { view: 'people'; q: string | null }
  /** The privacy policy. It opens with no sign-in (REQ-HABITS-030). */
  | { view: 'privacy' }
  /** add: the link was shared, and offers a follow (REQ-HABITS-007). */
  /** week: a day of the week to show, not checked. Null: this week. */
  | { view: 'user'; username: string; add: boolean; week: string | null }
  | { view: 'missing' };

/** A real calendar date that is not in the future. */
const isPastDay = (s: string) =>
  /^\d{4}-\d{2}-\d{2}$/.test(s) && dateKey(fromKey(s)) === s && s <= todayKey();

const isPastMonth = (s: string) =>
  /^\d{4}-(0[1-9]|1[0-2])$/.test(s) && s <= todayKey().slice(0, 7);

export const parseRoute = (path: string, search: string): Route => {
  const query = new URLSearchParams(search);
  const [head = '', arg, ...rest] = path.split('/').filter(Boolean);
  if (head === 'log' && arg === 'edit' && rest.length === 1)
    return /^[a-z0-9-]+$/.test(rest[0])
      ? { view: 'habit', slug: rest[0] }
      : { view: 'missing' };
  if (rest.length > 0) return { view: 'missing' };
  switch (head) {
    // The emails from before REQ-HABITS-013 link to /?date=YYYY-MM-DD.
    case '': {
      const date = query.get('date');
      return { view: 'log', date: date && isPastDay(date) ? date : null };
    }
    case 'log':
      if (arg === undefined) return { view: 'log', date: null };
      if (arg === 'edit') return { view: 'edit' };
      if (arg === 'add') return { view: 'add' };
      if (arg === 'new') return { view: 'new' };
      return isPastDay(arg) ? { view: 'log', date: arg } : { view: 'missing' };
    case 'calendar': {
      const habits = (query.get('habits') ?? '').split(',').filter(Boolean);
      if (arg === undefined) return { view: 'calendar', month: null, habits };
      return isPastMonth(arg)
        ? { view: 'calendar', month: arg, habits }
        : { view: 'missing' };
    }
    case 'private':
      if (arg === 'code') return { view: 'code' };
      return arg === undefined ? { view: head } : { view: 'missing' };
    case 'feed':
    case 'notifs':
    case 'privacy':
      return arg === undefined ? { view: head } : { view: 'missing' };
    // The address from before the name "Notif tray".
    case 'inbox':
      return arg === undefined ? { view: 'notifs' } : { view: 'missing' };
    case 'users': {
      if (arg === undefined) return { view: 'people', q: query.get('q') };
      const username = arg.toLowerCase();
      return /^[a-z0-9_]{3,20}$/.test(username)
        ? {
            view: 'user',
            username,
            add: query.has('add'),
            week: query.get('week'),
          }
        : { view: 'missing' };
    }
    default:
      return { view: 'missing' };
  }
};

export const logPath = (date: string) =>
  date === todayKey() ? '/log' : `/log/${date}`;

/** month: YYYY-MM. */
export const calendarPath = (month: string, habits: readonly string[] = []) =>
  (month === todayKey().slice(0, 7) ? '/calendar' : `/calendar/${month}`) +
  (habits.length > 0 ? `?habits=${habits.join(',')}` : '');

export const userPath = (username: string) => `/users/${username}`;

const changed = () => window.dispatchEvent(new PopStateEvent('popstate'));

/**
 * `state` stays with the page over a reload, and does not go to the server.
 * The name of a new habit and the search are there: the habit can become a
 * private one.
 */
export const go = (path: string, state: unknown = null, keepScroll = false) =>
  ask(() => {
    // The extra step of block() goes away with the page.
    if (hasStep()) window.history.replaceState(state, '', path);
    else window.history.pushState(state, '', path);
    held = '';
    if (!keepScroll) window.scrollTo(0, 0);
    changed();
  });

/**
 * Pages with unsaved changes (REQ-HABITS-038). A page cannot stop the Back
 * button, so block() adds one step with the same address. Back then takes
 * only that step, and the page stays and asks.
 */
type Blocker = { ask: (leave: () => void) => void; fallback: string };
const blockers: Blocker[] = [];
const hasStep = () =>
  Boolean((window.history.state as { step?: true } | null)?.step);
/** The page is on the extra step, at this address. */
let held = '';

const addStep = () => {
  if (!hasStep()) {
    const state = window.history.state as object | null;
    window.history.pushState({ ...state, step: true }, '');
  }
  held = window.location.href;
};

const remove = (b: Blocker) => {
  const i = blockers.indexOf(b);
  if (i >= 0) blockers.splice(i, 1);
};

/** Asks each page that holds the user, the last one first, then leaves. */
const ask = (leave: () => void) => {
  const top = blockers.at(-1);
  if (!top) return leave();
  top.ask(() => {
    remove(top);
    ask(leave);
  });
};

const onBack = () => {
  const was = held;
  held = hasStep() ? window.location.href : '';
  if (held || was !== window.location.href) return;
  // Back took the extra step. With no changes now, go on to the real one.
  const top = blockers.at(-1);
  if (!top) return window.history.back();
  addStep();
  const here = window.location.href;
  ask(() => {
    held = '';
    window.history.go(-2);
    // The app opened on this page, so there is no page before it.
    setTimeout(() => {
      if (window.location.href === here) go(top.fallback);
    }, 300);
  });
};

/** A reload, or a closed tab. The browser shows its own question. */
const onUnload = (e: BeforeUnloadEvent) => {
  if (blockers.length > 0) e.preventDefault();
};

if (typeof window !== 'undefined') {
  held = hasStep() ? window.location.href : '';
  window.addEventListener('popstate', onBack);
  window.addEventListener('beforeunload', onUnload);
}

/** Holds the user on this page. The result stops the hold. */
export const block = (question: Blocker['ask'], fallback: string) => {
  const b = { ask: question, fallback };
  blockers.push(b);
  addStep();
  return () => remove(b);
};

/** Changes the URL with no new step for the Back button. */
export const replace = (path: string, state: unknown = null) => {
  window.history.replaceState(state, '', path);
  changed();
};

const subscribe = (onChange: () => void) => {
  window.addEventListener('popstate', onChange);
  return () => window.removeEventListener('popstate', onChange);
};

/** A text from the history state of the page. */
export const stateText = (name: string) => {
  const v = (window.history.state as Record<string, unknown> | null)?.[name];
  return typeof v === 'string' ? v : '';
};

/** The path and the query of the page, live. */
export const useUrl = () =>
  useSyncExternalStore(
    subscribe,
    () => window.location.pathname + window.location.search,
  );

/**
 * A real link to a view, with no page load on a plain click. A click with a
 * modifier key opens a new tab, as for each other link.
 */
export const Link = ({
  href,
  state,
  onClick,
  keepScroll,
  ...rest
}: AnchorHTMLAttributes<HTMLAnchorElement> & {
  href: string;
  state?: unknown;
  /** The next view is the same page with one part changed. */
  keepScroll?: boolean;
}) => (
  <a
    {...rest}
    href={href}
    onClick={(e: MouseEvent<HTMLAnchorElement>) => {
      onClick?.(e);
      if (
        e.defaultPrevented ||
        e.button !== 0 ||
        e.metaKey ||
        e.ctrlKey ||
        e.shiftKey ||
        e.altKey
      )
        return;
      e.preventDefault();
      go(href, state, keepScroll);
    }}
  />
);
