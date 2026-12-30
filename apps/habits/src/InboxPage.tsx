import { useEffect, useState } from 'react';
import {
  dismiss,
  dismissAll,
  getNotifications,
  markRead,
  type Notification,
  setFollow,
} from './api';
import { Avatar } from './social';

const when = (t: number) => {
  const d = new Date(t);
  const today = new Date();
  return d.toDateString() === today.toDateString()
    ? `Today ${d.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })}`
    : d.toLocaleDateString('en-GB', {
        weekday: 'short',
        day: 'numeric',
        month: 'short',
      });
};

const longDate = (date: string) =>
  new Date(`${date}T12:00:00`).toLocaleDateString('en-GB', {
    weekday: 'short',
    day: 'numeric',
    month: 'short',
  });

/** The noon reminders and the new followers (REQ-HABITS-009). */
export const InboxPage = ({
  openDay,
  openUser,
  onRead,
}: {
  openDay: (date: string) => void;
  openUser: (u: string) => void;
  onRead: () => void;
}) => {
  const [items, setItems] = useState<Notification[] | null>(null);
  const [error, setError] = useState(false);

  useEffect(() => {
    getNotifications()
      .then((r) => {
        setItems(r.notifications);
        if (r.notifications.some((n) => !n.read)) {
          markRead().then(onRead, () => undefined);
        }
      })
      .catch(() => setError(true));
  }, [onRead]);

  const followBack = async (username: string) => {
    await setFollow(username, true).catch(() => undefined);
    setItems((list) =>
      (list ?? []).map((n) =>
        n.actor?.username === username
          ? { ...n, actor: { ...n.actor, followedBack: true } }
          : n,
      ),
    );
  };

  /** Takes a reminder out of the inbox. The day stays "not done". */
  const drop = async (id: number) => {
    setItems((list) => (list ?? []).filter((n) => n.id !== id));
    await dismiss(id).catch(() => undefined);
  };

  const dropAll = async () => {
    setItems((list) => (list ?? []).filter((n) => n.kind !== 'reminder'));
    await dismissAll().catch(() => undefined);
  };

  const reminders = items?.filter((n) => n.kind === 'reminder').length ?? 0;
  const fresh = items?.filter((n) => !n.read) ?? [];
  const old = items?.filter((n) => n.read) ?? [];

  const row = (n: Notification) =>
    n.kind === 'reminder' && n.date ? (
      <div className="row-wrap feed-item" key={n.id}>
        <span className="avatar alert" aria-hidden="true">
          !
        </span>
        <span className="grow feed-body">
          <b>Nothing logged for {longDate(n.date)}</b>
          <span className="muted small">{when(n.createdAt)}</span>
          <span className="actions">
            <button
              type="button"
              className="pill"
              onClick={() => openDay(n.date as string)}
            >
              Go to →
            </button>
            <button
              type="button"
              className="pill quiet"
              onClick={() => drop(n.id)}
            >
              Dismiss
            </button>
          </span>
        </span>
      </div>
    ) : n.actor ? (
      <div className="row-wrap feed-item" key={n.id}>
        <button
          type="button"
          className="plain"
          onClick={() => openUser(n.actor?.username ?? '')}
        >
          <Avatar user={n.actor} />
        </button>
        <span className="grow feed-body">
          <span>
            <b>{n.actor.name}</b> followed you
          </span>
          <span className="muted small">{when(n.createdAt)}</span>
        </span>
        {n.actor.followedBack ? (
          <span className="muted small">Following</span>
        ) : (
          <button
            type="button"
            className="pill"
            onClick={() => followBack(n.actor?.username ?? '')}
          >
            Follow back
          </button>
        )}
      </div>
    ) : null;

  return (
    <main className="page">
      <header className="head">
        <h1>Inbox</h1>
        {reminders > 1 && (
          <div className="nav-buttons">
            <button type="button" className="pill quiet" onClick={dropAll}>
              Dismiss all days
            </button>
          </div>
        )}
      </header>
      {error && <p className="error hint">Could not load the inbox.</p>}
      {items && items.length === 0 && (
        <p className="muted hint">
          Nothing here yet. Reminders and new followers show here.
        </p>
      )}
      {fresh.length > 0 && (
        <>
          <div className="section-label">NEW</div>
          <div className="group">{fresh.map(row)}</div>
        </>
      )}
      {old.length > 0 && (
        <>
          <div className="section-label">EARLIER</div>
          <div className="group">{old.map(row)}</div>
        </>
      )}
    </main>
  );
};
