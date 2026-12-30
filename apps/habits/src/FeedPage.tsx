import { useEffect, useState } from 'react';
import { type Feed, getFeed } from './api';
import { addDays, fromKey, inPause, todayKey } from './day';
import { Avatar, Chips, dayLabel, share } from './social';

/**
 * The people that the user follows, with their last 7 days and their latest
 * day that has a shared entry (REQ-HABITS-008).
 */
export const FeedPage = ({
  username,
  openUser,
}: {
  username: string;
  openUser: (u: string) => void;
}) => {
  const [feed, setFeed] = useState<Feed | null>(null);
  const [error, setError] = useState(false);
  const [shared, setShared] = useState('');
  const today = todayKey();
  const yesterday = addDays(today, -1);

  useEffect(() => {
    getFeed(today)
      .then((f) => {
        setFeed(f);
        setError(false);
      })
      .catch(() => setError(true));
  }, [today]);

  const week = Array.from({ length: 7 }, (_, i) => addDays(today, i - 6));
  // You first, always. Then the people with the newest entries.
  const people = (feed?.people ?? [])
    .map((p) => ({
      ...p,
      latest: p.days.filter((d) => d.day.status !== 'missed').at(-1),
    }))
    .sort(
      (a, b) =>
        Number(b.isYou) - Number(a.isYou) ||
        (b.latest?.date ?? '').localeCompare(a.latest?.date ?? ''),
    );
  const following = Math.max(0, (feed?.people.length ?? 1) - 1);

  return (
    <main className="page">
      <header className="head">
        <div>
          <div className="small muted">Following {feed ? following : '…'}</div>
          <h1>Feed</h1>
        </div>
        <div className="nav-buttons">
          <button
            type="button"
            className="pill"
            onClick={() => openUser(username)}
          >
            My page
          </button>
        </div>
      </header>
      {error && <p className="error small hint">Could not load the feed.</p>}
      {feed && following === 0 && (
        <p className="muted hint">
          You follow no one yet. Send your link to a friend. When they open it,
          they can follow you, and you can follow them back.
        </p>
      )}
      {people.length > 0 && (
        <div className="group">
          {people.map((p) => {
            const byDate = new Map(p.days.map((d) => [d.date, d.day.status]));
            return (
              <button
                type="button"
                className="row-wrap feed-item"
                key={p.user.username}
                onClick={() => openUser(p.user.username)}
              >
                <Avatar user={p.user} />
                <span className="grow feed-body">
                  <span>
                    <b>{p.isYou ? 'You' : p.user.name}</b>
                    <span className="muted small">
                      {' '}
                      ·{' '}
                      {p.latest
                        ? dayLabel(p.latest.date, today, yesterday)
                        : 'No entries in 2 weeks'}
                    </span>
                  </span>
                  {p.latest && <Chips day={p.latest.day} />}
                  <span
                    className="week"
                    role="img"
                    aria-label="The last 7 days. Today is the big one."
                  >
                    {week.map((d) => {
                      const st =
                        byDate.get(d) ??
                        (inPause(p.pauses, d) ? 'paused' : 'empty');
                      return (
                        <span key={d} className="week-day">
                          <span className="week-wd">
                            {'SMTWTFS'[fromKey(d).getDay()]}
                          </span>
                          <span
                            className={`dot ${d === today ? 'week-today' : 'tiny'} ${st}`}
                          />
                        </span>
                      );
                    })}
                  </span>
                </span>
              </button>
            );
          })}
        </div>
      )}
      <button
        type="button"
        className="btn light"
        onClick={async () => {
          const r = await share(username);
          setShared(
            r === 'copied'
              ? 'Link copied.'
              : r === 'failed'
                ? 'Could not share the link.'
                : '',
          );
        }}
      >
        Share my link
      </button>
      {shared && <output className="muted small center">{shared}</output>}
    </main>
  );
};
