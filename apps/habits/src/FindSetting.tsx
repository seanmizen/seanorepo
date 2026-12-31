import { useEffect, useRef, useState } from 'react';
import { type FindBy, putSettings } from './api';
import { useFind } from './me';
import { Link, useUrl } from './route';
import { findSettingPath } from './social';
import { toast } from './toast';

/** Each text says exactly what happens (REQ-HABITS-034). */
const CHOICES: { findBy: FindBy; name: string; text: string }[] = [
  {
    findBy: 'everyone',
    name: 'Everyone',
    text: 'You come up when someone searches for your name or username. Anyone on Habits can open your page and follow you.',
  },
  {
    findBy: 'username',
    name: 'People with my username',
    text: 'You don’t come up in search. Anyone who types your exact username or has your invite link can open your page and follow you. Habits you share don’t show your username.',
  },
  {
    findBy: 'private',
    name: 'Private profile',
    text: 'Nobody new can find you, open your page or follow you. Your followers still see you until you remove them. People you follow can see your name. Habits you share don’t show your username.',
  },
];

export const FindSetting = () => {
  const { findBy, changed } = useFind();
  const [busy, setBusy] = useState(false);
  const top = useRef<HTMLDivElement>(null);
  // /users/<me>?find comes from the note and from the invite of a private user.
  const wanted = new URLSearchParams(useUrl().split('?')[1]).has('find');
  useEffect(() => {
    if (wanted) top.current?.scrollIntoView();
  }, [wanted]);

  const choose = async (next: FindBy) => {
    setBusy(true);
    try {
      changed((await putSettings({ findBy: next })).findBy);
    } catch {
      toast('Could not save the setting. Try again.');
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      <div className="section-label" ref={top}>
        WHO CAN FIND ME
      </div>
      <div className="group">
        {CHOICES.map((c) => (
          <button
            type="button"
            className="row-wrap pick"
            key={c.findBy}
            aria-pressed={findBy === c.findBy}
            disabled={busy}
            onClick={() => choose(c.findBy)}
          >
            <span className="grow">
              {c.name}
              <span className="muted small">{c.text}</span>
            </span>
            <span className="tick" aria-hidden="true">
              {findBy === c.findBy && '✓'}
            </span>
          </button>
        ))}
      </div>
    </>
  );
};

/** One time, for each user from before the search. */
export const FindNote = ({ username }: { username: string }) => {
  const { findBy, note, changed } = useFind();
  if (!note) return null;
  const close = () => {
    changed(findBy);
    putSettings({ findNote: false }).catch(() => undefined);
  };
  return (
    <section className="group ask">
      <b>People can now search for you</b>
      <p className="muted small">
        Anyone on Habits can find you by your name or username. You can turn
        this off, or make your profile private.
      </p>
      <button type="button" className="btn" onClick={close}>
        OK
      </button>
      <Link
        className="link center-link"
        href={findSettingPath(username)}
        onClick={close}
      >
        Change who can find me
      </Link>
    </section>
  );
};
