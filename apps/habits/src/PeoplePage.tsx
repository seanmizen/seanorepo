import {
  type ReactNode,
  useCallback,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
} from 'react';
import {
  ApiError,
  type Found,
  findPeople,
  getPeople,
  type People,
  type PublicUser,
  removeFollower,
} from './api';
import { LoadBody, LoadLine } from './loaders';
import { useFind } from './me';
import { Link, replace, userPath } from './route';
import { Avatar, FollowPill, InviteButton } from './social';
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

const SEARCH_MIN = 3;
const SEARCH_DELAY_MS = 250;

/** The answers to a search (REQ-HABITS-036). */
const Results = ({ q, username }: { q: string; username: string }) => {
  const [found, setFound] = useState<{ q: string; people: Found[] } | null>(
    null,
  );
  const [error, setError] = useState('');

  useEffect(() => {
    let old = false;
    findPeople(q).then(
      (people) => {
        if (old) return;
        setFound({ q, people });
        setError('');
      },
      (e) => {
        if (old) return;
        setError(
          e instanceof ApiError && e.status === 429
            ? e.message
            : 'Could not search. Check the connection.',
        );
      },
    );
    return () => {
      old = true;
    };
  }, [q]);

  if (error)
    return (
      <p className="error hint" role="alert">
        {error}
      </p>
    );
  if (!found) return <LoadLine />;
  if (found.people.length === 0)
    return (
      <>
        <p className="muted hint">
          No one found for “{found.q}”. Send your friend a link to join you.
        </p>
        <InviteButton username={username} />
      </>
    );
  const followed = (who: string) =>
    setFound({
      ...found,
      people: found.people.map((p) =>
        p.username === who ? { ...p, youFollow: true } : p,
      ),
    });
  return (
    <div className="group">
      {found.people.map((p) => (
        <PersonRow key={p.username} user={p}>
          {p.youFollow ? (
            <span className="muted small">Following</span>
          ) : (
            <FollowPill
              user={p}
              back={p.followsYou}
              onDone={() => followed(p.username)}
            />
          )}
        </PersonRow>
      ))}
    </div>
  );
};

/**
 * The page /users: the search for friends (REQ-HABITS-036), who the user
 * follows, and who follows the user (REQ-HABITS-014).
 */
export const PeoplePage = ({
  username,
  q,
}: {
  username: string;
  q: string | null;
}) => {
  const [people, setPeople] = useState<People | null>(null);
  const [error, setError] = useState(false);
  const [text, setText] = useState(q ?? '');
  const [removing, setRemoving] = useState<PublicUser | null>(null);
  const input = useRef<HTMLInputElement>(null);

  const load = useCallback(() => {
    getPeople().then(setPeople, () => setError(true));
  }, []);
  useEffect(load, [load]);

  // "Add friend" opens /users?q=, ready to type.
  const ready = q === '';
  useLayoutEffect(() => {
    if (ready) input.current?.focus();
  }, [ready]);

  // Each search has an address, and Back leaves the page.
  const words = text.trim();
  useEffect(() => {
    if (words === (q ?? '')) return;
    const t = setTimeout(
      () =>
        replace(words ? `/users?q=${encodeURIComponent(words)}` : '/users?q='),
      SEARCH_DELAY_MS,
    );
    return () => clearTimeout(t);
  }, [words, q]);
  const search = (q ?? '').replace(/^@/, '');

  return (
    <main className="page">
      <Link className="link back" href="/feed">
        ‹ Feed
      </Link>
      <header className="head">
        <h1>Friends</h1>
      </header>
      <div className="group search">
        <input
          ref={input}
          type="search"
          aria-label="Search by name or username"
          placeholder="Search by name or username"
          autoCapitalize="none"
          autoCorrect="off"
          spellCheck={false}
          maxLength={60}
          value={text}
          onChange={(e) => setText(e.target.value)}
        />
      </div>
      {words && search ? (
        search.length < SEARCH_MIN ? (
          <p className="muted hint">Type 3 letters or more.</p>
        ) : (
          <Results q={search} username={username} />
        )
      ) : (
        <>
          {error && <p className="error hint">Could not load your friends.</p>}
          {!people && !error && <LoadBody />}
          {people && (
            <>
              <div className="section-label">
                FOLLOWING · {people.following.length}
              </div>
              {people.following.length === 0 ? (
                <p className="muted hint">You don’t follow anyone yet.</p>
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
                <p className="muted hint">
                  No one follows you yet. Invite a friend to join you.
                </p>
              ) : (
                <div className="group">
                  {people.followers.map((p) => (
                    <PersonRow
                      key={p.username}
                      user={p}
                      note={p.mutual ? 'Following' : p.open ? '' : 'Private'}
                    >
                      <span className="person-do">
                        {!p.mutual && p.open && (
                          <FollowPill user={p} back onDone={load} />
                        )}
                        <button
                          type="button"
                          className="pill quiet"
                          aria-label={`Remove ${p.name}`}
                          onClick={() => setRemoving(p)}
                        >
                          Remove
                        </button>
                      </span>
                    </PersonRow>
                  ))}
                </div>
              )}
            </>
          )}
          {(people || error) && <InviteButton username={username} />}
        </>
      )}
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
