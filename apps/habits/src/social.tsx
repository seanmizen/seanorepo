import { useState } from 'react';
import {
  type BotherResult,
  bother,
  type PublicUser,
  type SharedDay,
  setFollow,
} from './api';
import { useFind } from './me';
import { Link, userPath } from './route';
import { toast } from './toast';

/** A round badge with the first letter of the name. The colour comes from the username. */
export const Avatar = ({
  user,
}: {
  user: { username: string; name: string };
}) => {
  let h = 0;
  for (const c of user.username) h = (h * 31 + c.charCodeAt(0)) % 360;
  return (
    <span
      className="avatar"
      style={{ background: `hsl(${h} 55% 55%)` }}
      aria-hidden="true"
    >
      {(user.name || user.username).slice(0, 1).toUpperCase()}
    </span>
  );
};

export const Chips = ({ day }: { day: SharedDay }) => (
  <span className="chips">
    {day.chips.map((c) => (
      <span className={c.rest ? 'chip rest' : 'chip'} key={c.text}>
        {c.text}
      </span>
    ))}
  </span>
);

/** "Today", "Yesterday" or a short date, for a YYYY-MM-DD key. */
export const dayLabel = (date: string, today: string, yesterday: string) =>
  date === today
    ? 'Today'
    : date === yesterday
      ? 'Yesterday'
      : new Date(`${date}T12:00:00`).toLocaleDateString('en-GB', {
          weekday: 'short',
          day: 'numeric',
          month: 'short',
        });

/** The link that opens the page of the user and offers a follow (REQ-HABITS-007). */
const inviteLink = (username: string) =>
  `${window.location.origin}${userPath(username)}?add`;

/** The setting "Who can find me" on the user's own page. */
export const findSettingPath = (username: string) =>
  `${userPath(username)}?find`;

/** The link of a private profile works only for followers (REQ-HABITS-035). */
const PrivateLinkSheet = ({
  username,
  onClose,
}: {
  username: string;
  onClose: () => void;
}) => {
  const url = inviteLink(username);
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(url);
      toast('Link copied.');
    } catch {
      toast(`Copy this link: ${url}`);
    }
    onClose();
  };
  return (
    <div className="dim">
      <div
        className="sheet"
        role="dialog"
        aria-modal="true"
        aria-labelledby="private-link"
      >
        <h2 id="private-link">Your profile is private</h2>
        <p className="muted small">
          This link only works for people who already follow you. Anyone else
          will see that the profile isn’t available.
        </p>
        <button type="button" className="btn" onClick={copy}>
          Copy link anyway
        </button>
        <Link
          className="link center-link"
          href={findSettingPath(username)}
          onClick={onClose}
        >
          Change who can find me
        </Link>
        <button type="button" className="link center-link" onClick={onClose}>
          Cancel
        </button>
      </div>
    </div>
  );
};

/** Sends the invite link with the share sheet of the phone, or copies it. */
export const InviteButton = ({ username }: { username: string }) => {
  const [note, setNote] = useState('');
  const [warn, setWarn] = useState(false);
  const { findBy } = useFind();
  const invite = async () => {
    if (findBy === 'private') {
      setWarn(true);
      return;
    }
    const url = inviteLink(username);
    setNote('');
    try {
      if (navigator.share) {
        await navigator.share({ title: 'Follow me on Habits', url });
      } else {
        await navigator.clipboard.writeText(url);
        setNote('Link copied. Send it to a friend.');
      }
    } catch (e) {
      // The user closed the share sheet. That is not an error.
      if (e instanceof DOMException && e.name === 'AbortError') return;
      setNote(`Copy this link: ${url}`);
    }
  };
  return (
    <>
      <button type="button" className="btn light" onClick={invite}>
        Invite a friend
      </button>
      {note && <output className="muted small center">{note}</output>}
      {warn && (
        <PrivateLinkSheet username={username} onClose={() => setWarn(false)} />
      )}
    </>
  );
};

/** Opens the search for friends. It is the same on each page (REQ-HABITS-036). */
export const AddFriend = ({ className = 'pill' }: { className?: string }) => (
  <Link className={`add-friend ${className}`} href="/users?q=">
    <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden="true">
      <path
        d="M16 20v-1a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v1M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM19 8v6M22 11h-6"
        fill="none"
        stroke="currentColor"
        strokeWidth="2"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
    Add friend
  </Link>
);

/** Follows a person from a list. */
export const FollowPill = ({
  user,
  back,
  onDone,
}: {
  user: PublicUser;
  /** The person follows the user already. */
  back: boolean;
  onDone: () => void;
}) => {
  const [busy, setBusy] = useState(false);
  const text = back ? 'Follow back' : 'Add';
  const press = async () => {
    setBusy(true);
    try {
      await setFollow(user.username, true);
      onDone();
    } catch {
      toast(`Could not add ${user.name}. Try again.`);
    } finally {
      setBusy(false);
    }
  };
  return (
    <button
      type="button"
      className="pill"
      aria-label={`${text}: ${user.name}`}
      disabled={busy}
      onClick={press}
    >
      {text}
    </button>
  );
};

/** The pop-up after a press on "Bother" (REQ-HABITS-027). */
const botherText = (result: BotherResult, name: string) =>
  ({
    sent: `You bothered ${name}.`,
    green:
      "Nice try - can't bother them! they have completed yesterday's daily habits.",
    rest: `${name} had a rest day yesterday. Leave them to it!`,
    already: `You already bothered ${name} today. You can bother them again tomorrow.`,
    paused: `${name} paused their habits. You can bother them when they're back.`,
    'no-habits': `${name} needs public habits before you can bother them.`,
    'new-habits': `${name}'s public habits are new today. You can bother them from tomorrow.`,
    'not-friends': `${name} needs to follow you back before you can bother them.`,
  })[result];

/** Bothers a friend about yesterday. A pop-up says what happened. */
export const BotherButton = ({
  user: { username, name },
  className,
}: {
  user: PublicUser;
  className: string;
}) => {
  const [busy, setBusy] = useState(false);
  const press = async () => {
    setBusy(true);
    try {
      toast(botherText(await bother(username), name));
    } catch {
      toast(`Could not bother ${name}. Try again.`);
    } finally {
      setBusy(false);
    }
  };
  return (
    <button
      type="button"
      className={className}
      aria-label={`Bother ${name}`}
      disabled={busy}
      onClick={press}
    >
      Bother
    </button>
  );
};
