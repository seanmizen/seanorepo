import { type FormEvent, useEffect, useState } from 'react';
import { getPeople, type People, type PublicUser } from './api';
import { go, Link, userPath } from './route';
import { Avatar, InviteButton } from './social';

const PersonRow = ({ user, note }: { user: PublicUser; note: string }) => (
  <Link className="row-wrap feed-item person" href={userPath(user.username)}>
    <Avatar user={user} />
    <span className="grow feed-body">
      <b>{user.name}</b>
      <span className="muted small">@{user.username}</span>
    </span>
    <span className="muted small">{note}</span>
  </Link>
);

/**
 * The page /users (REQ-HABITS-014): the people with a connection to the
 * user, and a way to open a page by username. It never lists other people.
 */
export const PeoplePage = ({ me }: { me: PublicUser }) => {
  const [people, setPeople] = useState<People | null>(null);
  const [error, setError] = useState(false);
  const [find, setFind] = useState('');

  useEffect(() => {
    getPeople().then(setPeople, () => setError(true));
  }, []);

  const username = find.trim().replace(/^@/, '').toLowerCase();
  const open = (e: FormEvent) => {
    e.preventDefault();
    go(userPath(username));
  };

  return (
    <main className="page">
      <header className="head">
        <h1>People</h1>
      </header>
      <form onSubmit={open}>
        <label className="section-label" htmlFor="find">
          FIND BY USERNAME
        </label>
        <div className="group find">
          <input
            id="find"
            className="field"
            autoCapitalize="none"
            autoCorrect="off"
            spellCheck={false}
            placeholder="username"
            value={find}
            onChange={(e) => setFind(e.target.value)}
          />
          <button
            type="submit"
            className="pill"
            disabled={!/^[a-z0-9_]{3,20}$/.test(username)}
          >
            Go
          </button>
        </div>
      </form>
      <div className="section-label">YOU</div>
      <div className="group">
        <PersonRow user={me} note="" />
      </div>
      {error && <p className="error hint">Could not load your people.</p>}
      {people && (
        <>
          <div className="section-label">
            FOLLOWING · {people.following.length}
          </div>
          {people.following.length === 0 ? (
            <p className="muted hint">You don't follow anyone yet.</p>
          ) : (
            <div className="group">
              {people.following.map((p) => (
                <PersonRow
                  key={p.username}
                  user={p}
                  note={p.mutual ? 'Follows you' : ''}
                />
              ))}
            </div>
          )}
          <div className="section-label">
            FOLLOWERS · {people.followers.length}
          </div>
          {people.followers.length === 0 ? (
            <p className="muted hint">No one follows you yet.</p>
          ) : (
            <div className="group">
              {people.followers.map((p) => (
                <PersonRow
                  key={p.username}
                  user={p}
                  note={p.mutual ? 'Following' : 'Follow back ›'}
                />
              ))}
            </div>
          )}
        </>
      )}
      <InviteButton username={me.username} />
    </main>
  );
};
