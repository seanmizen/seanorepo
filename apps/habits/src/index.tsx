import { StrictMode, useCallback, useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { getMe, getSettings, type Me, verifyCode } from './api';
import { CalendarPage } from './CalendarPage';
import { inPause, type Pause, todayKey } from './day';
import { FeedPage } from './FeedPage';
import { InboxPage } from './InboxPage';
import { LogPage } from './LogPage';
import { ProfilePage } from './ProfilePage';
import { PausedContext } from './paused';
import { PickName, SignIn } from './SignIn';
import { useDays } from './useDays';
import './index.css';

type View = 'log' | 'calendar' | 'feed' | 'inbox';

/** ?date=YYYY-MM-DD opens that day. The reminder email links to it. */
const startDate = () => {
  const q = new URLSearchParams(window.location.search).get('date');
  return q && /^\d{4}-\d{2}-\d{2}$/.test(q) && q <= todayKey() ? q : todayKey();
};

/** /users/<username>: the profile page (REQ-HABITS-007). */
const userInPath = () =>
  window.location.pathname.match(/^\/users\/([a-z0-9_]{3,20})\/?$/)?.[1] ??
  null;

const go = (path: string) => {
  window.history.pushState(null, '', path);
  window.dispatchEvent(new PopStateEvent('popstate'));
};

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

const TABS: { view: View; label: string; icon: string }[] = [
  {
    view: 'log',
    label: 'Log',
    icon: 'M9 11l3 3 8-8M20 12v6a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h9',
  },
  {
    view: 'calendar',
    label: 'Calendar',
    icon: 'M6 5h12a3 3 0 0 1 3 3v10a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3V8a3 3 0 0 1 3-3zM3 10h18M8 3v4M16 3v4',
  },
  {
    view: 'feed',
    label: 'Feed',
    icon: 'M16 19v-1a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v1M9 10a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM22 19v-1a4 4 0 0 0-3-3.9M16 4.1a3 3 0 0 1 0 5.8',
  },
  {
    view: 'inbox',
    label: 'Inbox',
    icon: 'M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9M13.7 21a2 2 0 0 1-3.4 0',
  },
];

/** The four tabs of a signed-in user with a username. */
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
  const [view, setView] = useState<View>('log');
  const [date, setDate] = useState(startDate);
  const [user, setUser] = useState(userInPath);
  const [ask, setAsk] = useState(() =>
    new URLSearchParams(window.location.search).has('add'),
  );
  const { days, load, update, saveState, loadError } = useDays();
  const [pauses, setPauses] = useState<Pause[]>([]);
  useEffect(() => {
    getSettings().then(
      (s) => setPauses(s.pauses),
      () => undefined,
    );
  }, []);
  const paused = useCallback((d: string) => inPause(pauses, d), [pauses]);

  useEffect(() => {
    const onPop = () => {
      setUser(userInPath());
      setAsk(new URLSearchParams(window.location.search).has('add'));
    };
    window.addEventListener('popstate', onPop);
    return () => window.removeEventListener('popstate', onPop);
  }, []);

  // The app can stay open overnight on the home screen. When it comes back,
  // "today" moves to the new day if the open day was today.
  useEffect(() => {
    let last = todayKey();
    const onShow = () => {
      const now = todayKey();
      if (document.visibilityState === 'visible' && now !== last) {
        setDate((d) => (d === last ? now : d));
        last = now;
      }
    };
    document.addEventListener('visibilitychange', onShow);
    return () => document.removeEventListener('visibilitychange', onShow);
  }, []);

  const openUser = (u: string) => go(`/users/${u}`);
  const toTab = (v: View) => {
    if (user) go('/');
    setView(v);
  };
  const onRead = useCallback(() => setUnread(0), [setUnread]);

  return (
    <PausedContext.Provider value={paused}>
      <div className="app">
        {loadError && (
          <div className="banner" role="alert">
            Could not load the log. Check the connection and open the app again.
          </div>
        )}
        {user ? (
          <ProfilePage
            key={user}
            username={user}
            ask={ask}
            back={() =>
              window.history.length > 1 ? window.history.back() : go('/')
            }
            onSignedOut={onSignedOut}
            onSettings={(s) => setPauses(s.pauses)}
          />
        ) : view === 'log' ? (
          <LogPage
            date={date}
            setDate={setDate}
            days={days}
            load={load}
            update={update}
            saveState={saveState}
          />
        ) : view === 'calendar' ? (
          <CalendarPage
            date={date}
            days={days}
            load={load}
            openDay={(d) => {
              setDate(d);
              setView('log');
            }}
          />
        ) : view === 'feed' ? (
          <FeedPage username={me.username} openUser={openUser} />
        ) : (
          <InboxPage
            openDay={(d) => {
              setDate(d);
              setView('log');
            }}
            openUser={openUser}
            onRead={onRead}
          />
        )}
        <nav className="tabs">
          {TABS.map((t) => {
            const on = !user && view === t.view;
            return (
              <button
                key={t.view}
                type="button"
                className={on ? 'tab on' : 'tab'}
                aria-current={on ? 'page' : undefined}
                onClick={() => toTab(t.view)}
              >
                <Icon d={t.icon} />
                {t.label}
                {t.view === 'inbox' && unread > 0 && (
                  <output className="badge" aria-label={`${unread} new`}>
                    {unread > 9 ? '9+' : unread}
                  </output>
                )}
              </button>
            );
          })}
        </nav>
      </div>
    </PausedContext.Provider>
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
      verifyCode(email, code).then(refresh, refresh);
    } else refresh();
    const onShow = () => document.visibilityState === 'visible' && refresh();
    document.addEventListener('visibilitychange', onShow);
    return () => document.removeEventListener('visibilitychange', onShow);
  }, [refresh]);

  if (me === undefined) {
    return failed ? (
      <div className="banner" role="alert">
        Could not reach the server. Check the connection and open the app again.
      </div>
    ) : null;
  }
  if (me === null) return <SignIn onSignedIn={(m) => setMe(m)} />;
  if (!me.username) return <PickName me={me} onDone={(m) => setMe(m)} />;
  return (
    <Main
      me={{ ...me, username: me.username }}
      unread={unread}
      setUnread={setUnread}
      onSignedOut={() => {
        go('/');
        setMe(null);
      }}
    />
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
