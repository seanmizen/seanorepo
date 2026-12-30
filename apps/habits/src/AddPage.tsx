import { useCallback, useEffect, useRef, useState } from 'react';
import { type Field, LIMITS } from '../habits-be/src/habit';
import {
  addShared,
  deleteHabit,
  restoreHabit,
  type SharedHabit,
  searchShared,
} from './api';
import { Link, replace } from './route';
import { useHabits } from './useHabits';

const SEARCH_DELAY_MS = 250;

const people = (n: number) => `${n} ${n === 1 ? 'person' : 'people'}`;

/** "Time, Focus", or "Twice a day" for two ticks. */
export const fieldsText = (fields: Field[]) => {
  if (fields.length === 1 && fields[0].kind === 'check') return 'One tick';
  const main = fields.filter((f) => !f.extra).map((f) => f.label);
  const rest = fields.length - main.length;
  return main.join(', ') + (rest > 0 ? ` + ${rest} optional` : '');
};

/**
 * The public list with its search (REQ-HABITS-019). `q` comes from the URL
 * on the page /log/add.
 */
export const AddHabits = ({
  q = '',
  onSearch,
}: {
  q?: string;
  onSearch?: (q: string) => void;
}) => {
  const { habits: mine, refresh } = useHabits();
  const [text, setText] = useState(q);
  const [found, setFound] = useState<SharedHabit[] | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const last = useRef('');

  const search = useCallback((s: string) => {
    last.current = s;
    return searchShared(s).then(
      (h) => {
        // A slow old answer does not replace a new one.
        if (last.current !== s) return;
        setFound(h);
        setError('');
      },
      () => setError('Could not load the list. Check the connection.'),
    );
  }, []);

  const first = useRef(true);
  useEffect(() => {
    const wait = first.current ? 0 : SEARCH_DELAY_MS;
    first.current = false;
    const t = setTimeout(() => {
      search(text);
      onSearch?.(text);
    }, wait);
    return () => clearTimeout(t);
  }, [text, search, onSearch]);

  const act = async (work: () => Promise<unknown>) => {
    setBusy(true);
    try {
      await work();
      await Promise.all([refresh(), search(text)]);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'That did not work.');
    } finally {
      setBusy(false);
    }
  };

  const name = text.trim();
  const removed = mine.filter((h) => h.removedOn !== null);

  return (
    <>
      <div className="group search">
        <input
          type="search"
          aria-label="Search by habit or username"
          placeholder="Search by habit or username"
          maxLength={LIMITS.name}
          autoCapitalize="none"
          value={text}
          onChange={(e) => setText(e.target.value)}
        />
      </div>
      <div className="group">
        <Link className="row row-link" href="/log/new" state={{ name }}>
          <span className="plus" aria-hidden="true">
            +
          </span>
          <span className="grow name">
            {name ? `Make “${name}”` : 'Make your own habit'}
          </span>
        </Link>
      </div>
      {error && (
        <p className="error small hint" role="alert">
          {error}
        </p>
      )}
      <div className="section-label">
        {name ? 'PUBLIC HABITS' : 'POPULAR HABITS'}
      </div>
      {found?.length === 0 && (
        <p className="muted hint">No public habit matches “{name}”.</p>
      )}
      {found && found.length > 0 && (
        <div className="group">
          {found
            .map((f) => ({
              ...f,
              // The server does not know where a private habit comes from.
              added:
                f.added ||
                mine.some((m) => m.from === f.id && m.removedOn === null),
            }))
            .map((h) => (
              <div className="row-wrap shared" key={h.id}>
                <span className="grow">
                  <b>{h.name}</b>
                  <span className="muted small">
                    {fieldsText(h.spec.fields)}
                  </span>
                  <span className="muted small">
                    {h.owner ? (
                      <Link className="text-link" href={`/users/${h.owner}`}>
                        @{h.owner}
                      </Link>
                    ) : (
                      'by Habits'
                    )}{' '}
                    ·{' '}
                    {h.users === 0
                      ? 'New'
                      : `${people(h.users)}${h.yesterday > 0 ? `, ${h.yesterday} yesterday` : ''}`}
                  </span>
                </span>
                <button
                  type="button"
                  className="pill"
                  aria-label={h.added ? `${h.name} is added` : `Add ${h.name}`}
                  disabled={h.added || busy}
                  onClick={() => act(() => addShared(h.id))}
                >
                  {h.added ? 'Added' : 'Add'}
                </button>
              </div>
            ))}
        </div>
      )}
      {removed.length > 0 && !name && (
        <>
          <div className="section-label">REMOVED</div>
          <div className="group">
            {removed.map((h) => (
              <div className="row-wrap shared" key={h.slug}>
                <span className="grow">
                  <b>{h.name}</b>
                  <span className="muted small">Its entries are kept.</span>
                </span>
                <button
                  type="button"
                  className="pill danger"
                  aria-label={`Delete ${h.name} for good`}
                  disabled={busy}
                  onClick={() => {
                    if (
                      window.confirm(
                        `Delete ${h.name} and all its entries for good? This cannot be undone.`,
                      )
                    )
                      act(() => deleteHabit(h.slug));
                  }}
                >
                  Delete
                </button>
                <button
                  type="button"
                  className="pill"
                  aria-label={`Put ${h.name} back`}
                  disabled={busy}
                  onClick={() => act(() => restoreHabit(h.slug))}
                >
                  Put back
                </button>
              </div>
            ))}
          </div>
        </>
      )}
    </>
  );
};

/** /log/add?q= */
export const AddPage = ({ q }: { q: string }) => {
  // The search is in the URL, so Back from the form gives it again.
  const onSearch = useCallback(
    (s: string) =>
      replace(s.trim() ? `/log/add?q=${encodeURIComponent(s)}` : '/log/add'),
    [],
  );
  return (
    <main className="page">
      <Link className="link back" href="/log/edit">
        ‹ Edit habits
      </Link>
      <header className="head">
        <h1>Add a habit</h1>
        <div className="nav-buttons">
          <Link className="pill" href="/log">
            Done
          </Link>
        </div>
      </header>
      <AddHabits q={q} onSearch={onSearch} />
    </main>
  );
};
