import {
  type FormEvent,
  type ReactNode,
  useCallback,
  useEffect,
  useState,
} from 'react';
import { getPeople, type People, type PublicUser, removeFollower } from './api';
import { useFind } from './me';
import { go, Link, userPath } from './route';
import { Avatar, InviteButton } from './social';
import { toast } from './toast';

const PersonRow = ({
  user,
  note,
  children,
}: {
  user: PublicUser & { open?: boolean };
  note?: string;
  children?: ReactNode;
}) => {
  const who = (
    <>
      <Avatar user={user} />
      <span className="grow feed-body">
        <b>{user.name}</b>
        <span className="muted small">
          @{user.username}
          {note && ` · ${note}`}
        </span>
      </span>
    </>
  );
  return (
    <div className="row-wrap feed-item person">
      {user.open === false ? (
        <span className="person-link">{who}</span>
      ) : (
        <Link className="person-link" href={userPath(user.username)}>
          {who}
        </Link>
      )}
      {children}
    </div>
  );
};

/** Asks before it removes a follower, and says what happens (REQ-HABITS-033). */
const RemoveSheet = ({
  user,
  onClose,
  onDone,
}: {
  user: PublicUser;
  onClose: () => void;
  onDone: () => void;
}) => {
  const [busy, setBusy] = useState(false);
  const { findBy } = useFind();
  const remove = async () => {
    setBusy(true);
    try {
      await removeFollower(user.username);
      toast(`${user.name} doesn’t follow you any more.`);
      onDone();
    } catch {
      toast(`Could not remove ${user.name}. Try again.`);
    }
    onClose();
  };
  return (
    <div className="dim">
      <div
        className="sheet"
        role="dialog"
        aria-modal="true"
        aria-labelledby="remove-title"
      >
        <h2 id="remove-title">Remove {user.name} from your followers?</h2>
        <p className="muted small">
          You’ll disappear from {user.name}’s feed, and they won’t be able to
          bother you. We won’t tell them.{' '}
          {findBy === 'private'
            ? 'Your profile is private, so they can’t follow you again.'
            : 'They can follow you again, and we’ll let you know if they do.'}
        </p>
        <button
          type="button"
          className="btn danger"
          disabled={busy}
          onClick={remove}
        >
          Remove follower
        </button>
        <button
          type="button"
          className="link center-link"
          disabled={busy}
          onClick={onClose}
        >
          Cancel
        </button>
      </div>
    </div>
  );
};

/**
 * The page /users (REQ-HABITS-014): the people with a connection to the
 * user, and a way to open a page by username. It never lists other people.
 */
export const PeoplePage = ({ me }: { me: PublicUser }) => {
  const [people, setPeople] = useState<People | null>(null);
  const [error, setError] = useState(false);
  const [find, setFind] = useState('');
  const [removing, setRemoving] = useState<PublicUser | null>(null);

  const load = useCallback(() => {
    getPeople().then(setPeople, () => setError(true));
  }, []);
  useEffect(load, [load]);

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
        <PersonRow user={me} />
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
                  note={p.mutual ? 'Following' : p.open ? undefined : 'Private'}
                >
                  <button
                    type="button"
                    className="pill quiet"
                    aria-label={`Remove ${p.name}`}
                    onClick={() => setRemoving(p)}
                  >
                    Remove
                  </button>
                </PersonRow>
              ))}
            </div>
          )}
        </>
      )}
      <InviteButton username={me.username} />
      {removing && (
        <RemoveSheet
          user={removing}
          onClose={() => setRemoving(null)}
          onDone={load}
        />
      )}
    </main>
  );
};
