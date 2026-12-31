import { StrictMode, useCallback, useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { AddPage } from './AddPage';
import { getMe, getSettings, type Me, verifyCode } from './api';
import { CalendarPage } from './CalendarPage';
import { inPause, type Pause, todayKey } from './day';
import { EditPage } from './EditPage';
import { FeedPage } from './FeedPage';
import { EditHabitPage, NewHabitPage } from './HabitForm';
import { forgetKeys } from './keyStore';
import { LogPage } from './LogPage';
import { LoadPage } from './loaders';
import { FindContext } from './me';
import { NotifsPage } from './NotifsPage';
import { PeoplePage } from './PeoplePage';
import { PrivacyPage } from './PrivacyPage';
import { CodePage, PrivatePage } from './PrivatePage';
import { ProfilePage } from './ProfilePage';
import { PausedContext } from './paused';
import { forgetDevice, setBadge, syncDevice } from './push';
import {
  go,
  Link,
  logPath,
  parseRoute,
  type Route,
  replace,
  userPath,
  useUrl,
} from './route';
import { PickName, SignIn } from './SignIn';
import { Toast } from './toast';
import { useDays } from './useDays';
import { HabitsContext, useLoadHabits } from './useHabits';
import { useLoadVault, VaultContext } from './useVault';
import './index.css';

const Icon = ({ d }: { d: string }) => (
  <svg width="26" height="26" viewBox="0 0 24 24" aria-hidden="true">
    <path
      d={d}
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
    />
  </svg>
);

const TABS = [
  {
    view: 'log',
    href: '/log',
    label: 'Log',
    icon: 'M9 11l3 3 8-8M20 12v6a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h9',
  },
  {
    view: 'calendar',
    href: '/calendar',
    label: 'Calendar',
    icon: 'M6 5h12a3 3 0 0 1 3 3v10a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3V8a3 3 0 0 1 3-3zM3 10h18M8 3v4M16 3v4',
  },
  {
    view: 'feed',
    href: '/feed',
    label: 'Feed',
    icon: 'M16 19v-1a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v1M9 10a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM22 19v-1a4 4 0 0 0-3-3.9M16 4.1a3 3 0 0 1 0 5.8',
  },
  {
    view: 'profile',
    label: 'Profile',
    icon: 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21v-1a5 5 0 0 1 5-5h6a5 5 0 0 1 5 5v1',
  },
  {
    view: 'notifs',
    href: '/notifs',
    label: 'Notif tray',
    icon: 'M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9M13.7 21a2 2 0 0 1-3.4 0',
  },
] as const;

const TITLES: Record<Route['view'], string> = {
  log: 'Log',
  edit: 'Edit habits',
  habit: 'Edit habit',
  add: 'Add a habit',
  new: 'New habit',
  private: 'Private habits',
  code: 'Recovery code',
  calendar: 'Calendar',
  feed: 'Feed',
  notifs: 'Notif tray',
  people: 'Friends',
  privacy: 'Privacy policy',
  user: 'People',
  missing: 'Not found',
};

/** An unknown path (REQ-HABITS-013). The tabs below it work too. */
const MissingPage = () => (
  <main className="page">
    <header className="head">
      <h1>Not found</h1>
    </header>
    <p className="muted hint">There is nothing at this address.</p>
    <Link className="link" href="/log">
      Go to today
    </Link>
  </main>
);

/** The tabs of a signed-in user with a username. */
const Main = ({
  me,
  unread,
  setUnread,
  onSignedOut,
}: {
  me: Me & { username: string };
  unread: number;
  setUnread: (n: number) => void;
  onSignedOut: () => void;
}) => {
  const url = useUrl();
  const [path, search] = url.split('?');
  const route = parseRoute(path, search ?? '');
  // "Today" of the open page. It changes when the page comes back to the
  // screen on a new day.
  const [today, setToday] = useState(todayKey);
  const vault = useLoadVault(me.username);
  const { state } = vault;
  const { loaded, refresh, failed } = useLoadHabits(state);
  const refreshVault = vault.refresh;
  const reloadAll = useCallback(() => {
    refreshVault();
    refresh();
  }, [refreshVault, refresh]);
  const { days, damaged, load, update, flush, saveState, loadError } = useDays(
    state?.status === 'open' ? state : null,
    [...(loaded?.order ?? [])].sort().join(),
    reloadAll,
  );
  const item = loaded?.unreadable ? 'item' : 'entry';
  const unreadable = damaged.size + (loaded?.unreadable ?? 0);
  const [pauses, setPauses] = useState<Pause[]>([]);
  useEffect(() => {
    getSettings().then(
      (s) => setPauses(s.pauses),
      () => undefined,
    );
  }, []);
  const paused = useCallback((d: string) => inPause(pauses, d), [pauses]);

  // The app can stay open overnight on the home screen. /log and /calendar
  // have no date, so they move to the new day.
  useEffect(() => {
    const onShow = () => {
      setToday(todayKey());
      // Another device can have changed the habits or the vault.
      if (document.visibilityState === 'visible') reloadAll();
    };
    document.addEventListener('visibilitychange', onShow);
    return () => document.removeEventListener('visibilitychange', onShow);
  }, [reloadAll]);

  // One address for each view: / and /?date= become /log and /log/<date>.
  const isRoot = path === '/';
  const rootDate = route.view === 'log' ? route.date : null;
  useEffect(() => {
    if (isRoot) replace(rootDate ? logPath(rootDate) : '/log');
  }, [isRoot, rootDate]);

  // The address from before the name "Notif tray".
  const isInbox = path === '/inbox';
  useEffect(() => {
    if (isInbox) replace('/notifs');
  }, [isInbox]);

  const isMe = route.view === 'user' && route.username === me.username;
  const title = isMe
    ? 'Profile'
    : route.view === 'user'
      ? `@${route.username}`
      : TITLES[route.view];
  useEffect(() => {
    document.title = `${title} · Habits`;
  }, [title]);

  const month =
    route.view === 'calendar' ? (route.month ?? today.slice(0, 7)) : '';
  const onRead = useCallback(() => setUnread(0), [setUnread]);

  return (
    <HabitsContext.Provider
      value={{
        habits: loaded?.habits ?? [],
        locked: loaded?.locked ?? 0,
        order: loaded?.order ?? [],
        refresh,
        flush,
        damaged,
      }}
    >
      <VaultContext.Provider value={state && { ...vault, state }}>
        <PausedContext.Provider value={paused}>
          <div className="app">
            {(loadError || failed || vault.failed) && (
              <div className="banner" role="alert">
                Could not load the log. Check the connection and open the app
                again.
              </div>
            )}
            {unreadable > 0 && (
              <div className="banner" role="alert">
                {unreadable === 1
                  ? `1 private ${item} can’t be read.`
                  : `${unreadable} private ${item === 'entry' ? 'entries' : 'items'} can’t be read.`}{' '}
                Nothing was changed.
              </div>
            )}
            {route.view === 'user' ? (
              <ProfilePage
                key={route.username}
                username={route.username}
                isMe={isMe}
                ask={route.add}
                week={route.week}
                onSignedOut={onSignedOut}
                onSettings={(s) => setPauses(s.pauses)}
              />
            ) : route.view === 'people' ? (
              <PeoplePage username={me.username} q={route.q} />
            ) : route.view === 'feed' ? (
              <FeedPage username={me.username} />
            ) : route.view === 'notifs' ? (
              <NotifsPage onRead={onRead} />
            ) : route.view === 'privacy' ? (
              <PrivacyPage
                back={
                  <Link className="link back" href={userPath(me.username)}>
                    ‹ Profile
                  </Link>
                }
              />
            ) : route.view === 'missing' ? (
              <MissingPage />
            ) : loaded === null ? (
              !failed && !vault.failed && <LoadPage />
            ) : route.view === 'private' ? (
              <PrivatePage />
            ) : route.view === 'code' ? (
              <CodePage />
            ) : route.view === 'edit' ? (
              <EditPage />
            ) : route.view === 'habit' ? (
              <EditHabitPage key={route.slug} slug={route.slug} />
            ) : route.view === 'add' ? (
              <AddPage />
            ) : route.view === 'new' ? (
              <NewHabitPage />
            ) : route.view === 'log' ? (
              <LogPage
                username={me.username}
                date={route.date ?? today}
                days={days}
                load={load}
                update={update}
                saveState={saveState}
                failed={Boolean(loadError)}
              />
            ) : (
              <CalendarPage
                key={month}
                month={month}
                chosen={route.habits}
                days={days}
                load={load}
                failed={Boolean(loadError)}
              />
            )}
            <Toast />
            <nav className="tabs">
              {TABS.map((t) => {
                const on =
                  route.view === t.view ||
                  (t.view === 'feed' && route.view === 'people') ||
                  (t.view === 'profile' &&
                    (isMe ||
                      ['private', 'code', 'privacy'].includes(route.view))) ||
                  (t.view === 'log' &&
                    ['edit', 'habit', 'add', 'new'].includes(route.view));
                return (
                  <Link
                    key={t.view}
                    className={on ? 'tab on' : 'tab'}
                    aria-current={on ? 'page' : undefined}
                    href={t.view === 'profile' ? userPath(me.username) : t.href}
                  >
                    <Icon d={t.icon} />
                    {t.label}
                    {t.view === 'notifs' && unread > 0 && (
                      <output className="badge" aria-label={`${unread} new`}>
                        {unread > 9 ? '9+' : unread}
                      </output>
                    )}
                  </Link>
                );
              })}
            </nav>
          </div>
        </PausedContext.Provider>
      </VaultContext.Provider>
    </HabitsContext.Provider>
  );
};

/**
 * Who is signed in decides the screen (REQ-HABITS-006): the sign-in form,
 * the username form, or the app. The link /verify?email=&code= from the
 * email signs in the browser that opens it.
 */
const App = () => {
  const [me, setMe] = useState<Me | null | undefined>(undefined);
  const [unread, setUnread] = useState(0);
  const [failed, setFailed] = useState(false);
  const [oldLink, setOldLink] = useState(false);
  const isPolicy = useUrl().split('?')[0] === '/privacy';
  useEffect(() => {
    if (isPolicy) document.title = 'Privacy policy · Habits';
  }, [isPolicy]);

  const refresh = useCallback(() => {
    getMe()
      .then((r) => {
        setMe(r.user);
        setUnread(r.unread);
        setFailed(false);
      })
      .catch(() => setFailed(true));
  }, []);

  useEffect(() => {
    const q = new URLSearchParams(window.location.search);
    if (window.location.pathname === '/verify') {
      const email = q.get('email') ?? '';
      const code = q.get('code') ?? '';
      window.history.replaceState(null, '', '/');
      verifyCode(email, code).then(refresh, () => {
        setOldLink(true);
        refresh();
      });
    } else refresh();
    const onShow = () => document.visibilityState === 'visible' && refresh();
    document.addEventListener('visibilitychange', onShow);
    return () => document.removeEventListener('visibilitychange', onShow);
  }, [refresh]);

  // Signed out, also when the session ended by itself.
  const signedOut = me === null;
  useEffect(() => {
    if (signedOut) {
      forgetKeys();
      forgetDevice();
    }
  }, [signedOut]);

  // The notifications of this device (REQ-HABITS-031).
  const username = me?.username;
  useEffect(() => {
    if (!username) return;
    syncDevice();
    const onMessage = (e: MessageEvent) => {
      if (e.data?.habits === 'new') refresh();
      if (e.data?.habits === 'open') go(String(e.data.path));
    };
    navigator.serviceWorker?.addEventListener('message', onMessage);
    return () =>
      navigator.serviceWorker?.removeEventListener('message', onMessage);
  }, [username, refresh]);
  useEffect(() => {
    if (username) setBadge(unread);
  }, [username, unread]);

  // Before the sign-in too, and when the server does not answer.
  if (isPolicy && (me === undefined ? failed : !me?.username))
    return (
      <PrivacyPage
        back={
          <Link className="link back" href="/">
            ‹ Habits
          </Link>
        }
      />
    );
  if (me === undefined) {
    return failed ? (
      <div className="banner" role="alert">
        Could not reach the server. Check the connection and open the app again.
      </div>
    ) : (
      <LoadPage />
    );
  }
  if (me === null)
    return <SignIn oldLink={oldLink} onSignedIn={(m) => setMe(m)} />;
  if (!me.username) return <PickName me={me} onDone={(m) => setMe(m)} />;
  return (
    <FindContext.Provider
      value={{
        findBy: me.findBy,
        note: me.findNote,
        changed: (findBy) => setMe({ ...me, findBy, findNote: false }),
      }}
    >
      <Main
        // Another user can sign in from another tab. Nothing of the first stays.
        key={me.email}
        me={{ ...me, username: me.username }}
        unread={unread}
        setUnread={setUnread}
        onSignedOut={() => {
          go('/');
          setMe(null);
        }}
      />
    </FindContext.Provider>
  );
};

const root = document.getElementById('root');
if (root) {
  createRoot(root).render(
    <StrictMode>
      <App />
    </StrictMode>,
  );
}
