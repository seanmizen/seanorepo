import { useEffect, useState } from 'react';
import { type Feed, getFeed } from './api';
import { addDays, fromKey, inPause, todayKey } from './day';
import { LoadBody } from './loaders';
import { Pull } from './Pull';
import { Link, userPath } from './route';
import {
  AddFriend,
  Avatar,
  BotherButton,
  Chips,
  dayLabel,
  InviteButton,
} from './social';
import { toast } from './toast';

/**
 * The people that the user follows, with their last 7 days and their latest
 * day that has a shared entry (REQ-HABITS-008).
 */
export const FeedPage = ({ username }: { username: string }) => {
  const [feed, setFeed] = useState<Feed | null>(null);
  const [error, setError] = useState(false);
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

  const refresh = () =>
    getFeed(todayKey()).then(
      (f) => {
        setFeed(f);
        setError(false);
        return true;
      },
      () => {
        toast('Could not refresh the feed. Try again.');
        return false;
      },
    );

  const week = Array.from({ length: 7 }, (_, i) => addDays(today, i - 6));
  // You first, always. Then the people with the newest entries.
  const people = (feed?.people ?? [])
    .map((p) => ({
      ...p,
      latest: p.days.filter((d) => d.day.status !== 'empty').at(-1),
    }))
    .sort(
      (a, b) =>
        Number(b.isYou) - Number(a.isYou) ||
        (b.latest?.date ?? '').localeCompare(a.latest?.date ?? ''),
    );
  const following = Math.max(0, (feed?.people.length ?? 1) - 1);

  return (
    <Pull refresh={refresh}>
      <main className="page">
        <header className="head">
          <div>
            <Link className="small muted" href="/users">
              Following {feed ? following : '…'} ›
            </Link>
            <h1>Feed</h1>
          </div>
          <div className="nav-buttons">
            <AddFriend />
          </div>
        </header>
        {error && <p className="error small hint">Could not load the feed.</p>}
        {!feed && !error && <LoadBody />}
        {feed && following === 0 && (
          <>
            <p className="muted hint">
              You don’t follow anyone yet. Search for a friend, or invite one.
            </p>
            <AddFriend className="btn" />
          </>
        )}
        {people.length > 0 && (
          <div className="group">
            {people.map((p) => {
              const byDate = new Map(p.days.map((d) => [d.date, d.day.status]));
              return (
                <div className="row-wrap feed-person" key={p.user.username}>
                  <Link className="feed-link" href={userPath(p.user.username)}>
                    <Avatar user={p.user} />
                    <span className="grow feed-body">
                      <span>
                        <b>{p.isYou ? 'You' : p.user.name}</b>
                        {p.latest ? (
                          <span className="muted small">
                            {' '}
                            · {dayLabel(p.latest.date, today, yesterday)}
                          </span>
                        ) : (
                          <span className="muted small sub">
                            No entries in 2 weeks
                          </span>
                        )}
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
                  </Link>
                  {!p.isYou && (
                    <BotherButton user={p.user} className="bother" />
                  )}
                </div>
              );
            })}
          </div>
        )}
        {(feed || error) && <InviteButton username={username} />}
      </main>
    </Pull>
  );
};
