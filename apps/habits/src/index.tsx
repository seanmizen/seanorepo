import { StrictMode, useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { CalendarPage } from './CalendarPage';
import { todayKey } from './day';
import { LogPage } from './LogPage';
import { useDays } from './useDays';
import './index.css';

type View = 'log' | 'calendar';

/** ?date=YYYY-MM-DD opens that day. The reminder email links to it. */
const startDate = () => {
  const q = new URLSearchParams(window.location.search).get('date');
  return q && /^\d{4}-\d{2}-\d{2}$/.test(q) && q <= todayKey() ? q : todayKey();
};

const App = () => {
  const [view, setView] = useState<View>('log');
  const [date, setDate] = useState(startDate);
  const { days, load, update, saveState, loadError } = useDays();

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

  return (
    <div className="app">
      {loadError && (
        <div className="banner" role="alert">
          Could not load the log. Check the connection and open the app again.
        </div>
      )}
      {view === 'log' ? (
        <LogPage
          date={date}
          setDate={setDate}
          days={days}
          load={load}
          update={update}
          saveState={saveState}
        />
      ) : (
        <CalendarPage
          date={date}
          days={days}
          load={load}
          openDay={(d) => {
            setDate(d);
            setView('log');
          }}
        />
      )}
      <nav className="tabs">
        <button
          type="button"
          className={view === 'log' ? 'tab on' : 'tab'}
          aria-current={view === 'log' ? 'page' : undefined}
          onClick={() => setView('log')}
        >
          <svg width="26" height="26" viewBox="0 0 24 24" aria-hidden="true">
            <path
              d="M9 11l3 3 8-8M20 12v6a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h9"
              fill="none"
              stroke="currentColor"
              strokeWidth="2"
              strokeLinecap="round"
              strokeLinejoin="round"
            />
          </svg>
          Log
        </button>
        <button
          type="button"
          className={view === 'calendar' ? 'tab on' : 'tab'}
          aria-current={view === 'calendar' ? 'page' : undefined}
          onClick={() => setView('calendar')}
        >
          <svg width="26" height="26" viewBox="0 0 24 24" aria-hidden="true">
            <rect
              x="3"
              y="5"
              width="18"
              height="16"
              rx="3"
              fill="none"
              stroke="currentColor"
              strokeWidth="2"
            />
            <path
              d="M3 10h18M8 3v4M16 3v4"
              fill="none"
              stroke="currentColor"
              strokeWidth="2"
              strokeLinecap="round"
            />
          </svg>
          Calendar
        </button>
      </nav>
    </div>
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
