import { type PointerEvent, useEffect, useRef, useState } from 'react';
import type { Role } from '../habits-be/src/habit';
import { type Habit, removeHabit, restoreHabit } from './api';
import { LockedNote } from './PrivatePage';
import { go, Link } from './route';
import {
  confirmOpen,
  lockError,
  makeOpen,
  makePrivate,
  reorder,
  saveOrder,
} from './sealed';
import { useHabits } from './useHabits';
import { useVault } from './useVault';

export const ROLE_NAMES: Record<Role, string> = {
  needed: 'Needed for green',
  either: 'One of a set',
  bonus: 'Bonus',
};

const Lock = ({ closed }: { closed: boolean }) => (
  <svg width="20" height="20" viewBox="0 0 24 24" aria-hidden="true">
    <path
      d={`M6 11h12a1 1 0 0 1 1 1v8a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1v-8a1 1 0 0 1 1-1z${closed ? 'M8 11V7a4 4 0 0 1 8 0v4' : 'M8 11V7a4 4 0 0 1 7.5-2'}`}
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
    />
  </svg>
);

const moved = (list: Habit[], from: number, to: number) => {
  const next = [...list];
  next.splice(to, 0, ...next.splice(from, 1));
  return next;
};

/** The edit mode of the log: /log/edit (REQ-HABITS-018). Each change saves at once. */
export const EditPage = () => {
  const { habits, order, refresh, flush } = useHabits();
  const { state } = useVault();
  const open = state.status === 'open' ? state : null;
  const [list, setList] = useState<Habit[]>([]);
  const [note, setNote] = useState<{ text: string; undo?: string } | null>(
    null,
  );
  const [dragged, setDragged] = useState<string | null>(null);
  const busy = useRef(false);
  const drag = useRef<{ y: number; height: number } | null>(null);
  useEffect(() => {
    setList(habits.filter((h) => h.removedOn === null));
  }, [habits]);

  const act = async (
    work: () => Promise<unknown>,
    done: typeof note = null,
  ) => {
    try {
      await work();
      setNote(done);
    } catch {
      setNote({ text: 'Not saved. Check the connection, then try again.' });
    }
    await refresh();
  };

  /** The lock: to and from encrypted (REQ-HABITS-023). */
  const setPrivate = async (h: Habit, on: boolean) => {
    if (busy.current) return;
    // That page encrypts this habit after the setup.
    if (!open) return go('/private', { lock: h.slug });
    if (!on && !confirmOpen(h.name)) return;
    busy.current = true;
    setNote({ text: on ? 'Encrypting…' : 'Saving…' });
    try {
      if (!(await flush())) throw new Error('A change is not saved yet.');
      const input = { ...h, private: on, share: false };
      const slug = await (on ? makePrivate : makeOpen)(open, h, input);
      // The place is not worth an error: the habit is saved.
      await saveOrder(
        open,
        order.map((x) => (x === h.slug ? slug : x)),
      ).catch(() => undefined);
      setNote({
        text: on
          ? `${h.name} is private. Only you can read it.`
          : `Your followers can see ${h.name}.`,
      });
    } catch (e) {
      setNote({
        text: lockError(h.name, on, e).message,
      });
    }
    await refresh();
    busy.current = false;
  };

  const saveList = (next: Habit[]) =>
    act(() =>
      saveOrder(
        open,
        reorder(
          order,
          next.map((h) => h.slug),
        ),
      ),
    );

  const handle = (h: Habit, i: number) => ({
    onPointerDown: (e: PointerEvent<HTMLButtonElement>) => {
      const row = e.currentTarget.closest('.edit-row');
      if (!row) return;
      e.currentTarget.setPointerCapture(e.pointerId);
      drag.current = {
        y: e.clientY,
        height: row.getBoundingClientRect().height,
      };
      setDragged(h.slug);
    },
    onPointerMove: (e: PointerEvent<HTMLButtonElement>) => {
      const d = drag.current;
      if (!d) return;
      const steps = Math.round((e.clientY - d.y) / d.height);
      const to = Math.min(list.length - 1, Math.max(0, i + steps));
      if (to === i) return;
      d.y += (to - i) * d.height;
      setList(moved(list, i, to));
    },
    onPointerUp: () => {
      if (!drag.current) return;
      drag.current = null;
      setDragged(null);
      saveList(list);
    },
    onPointerCancel: () => {
      drag.current = null;
      setDragged(null);
      refresh();
    },
    onKeyDown: (e: { key: string; preventDefault: () => void }) => {
      const to =
        e.key === 'ArrowUp' ? i - 1 : e.key === 'ArrowDown' ? i + 1 : -1;
      if (to < 0 || to >= list.length) return;
      e.preventDefault();
      const next = moved(list, i, to);
      setList(next);
      saveList(next);
    },
  });

  return (
    <main className="page">
      <header className="head">
        <h1>Edit habits</h1>
        <div className="nav-buttons">
          <Link className="pill" href="/log">
            Done
          </Link>
        </div>
      </header>
      <LockedNote />
      {note && (
        <output className="hint small">
          {note.text}{' '}
          {note.undo && (
            <button
              type="button"
              className="text-link"
              onClick={() => {
                const slug = note.undo as string;
                act(() => restoreHabit(slug));
              }}
            >
              Undo
            </button>
          )}
        </output>
      )}
      <div className="group">
        {list.map((h, i) => (
          <div
            className={
              dragged === h.slug
                ? 'row-wrap edit-row dragged'
                : 'row-wrap edit-row'
            }
            key={h.slug}
          >
            <button
              type="button"
              className="minus"
              aria-label={`Remove ${h.name}`}
              onClick={() =>
                act(() => removeHabit(h.slug), {
                  text: `${h.name} is removed. Its entries are kept.`,
                  undo: h.slug,
                })
              }
            >
              <span aria-hidden="true">−</span>
            </button>
            <Link className="grow edit-name" href={`/log/edit/${h.slug}`}>
              <span className="name">{h.name}</span>
              <span className="muted small">
                {h.spec.week
                  ? `${h.spec.week} ${h.spec.week === 1 ? 'day' : 'days'} a week`
                  : ROLE_NAMES[h.role]}
                {h.shared?.mine && h.shared.listed && ' · Public habit'}
              </span>
            </Link>
            <button
              type="button"
              className={h.private ? 'lock on' : 'lock'}
              aria-pressed={h.private}
              aria-label={`${h.name}: private`}
              // A private habit from before the encryption encrypts here.
              onClick={() => setPrivate(h, h.sealed === null)}
            >
              <Lock closed={h.private} />
            </button>
            <button
              type="button"
              className="handle"
              aria-label={`Move ${h.name}. Use the up and down arrow keys.`}
              {...handle(h, i)}
            >
              <span aria-hidden="true">≡</span>
            </button>
          </div>
        ))}
        <Link className="row row-link" href="/log/add">
          <span className="plus" aria-hidden="true">
            +
          </span>
          <span className="grow">Add a habit</span>
        </Link>
      </div>
      <p className="footnote">
        Tap a habit to change it. A closed lock means only you can read it. Drag
        ≡ to change the order.
      </p>
    </main>
  );
};
