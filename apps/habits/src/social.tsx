import { useState } from 'react';
import {
  type BotherResult,
  bother,
  type PublicUser,
  type SharedDay,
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

/** The pop-up after a press on "Bother" (REQ-HABITS-027). */
const botherText = (result: BotherResult, name: string) =>
  ({
    sent: `You bothered ${name}.`,
    green:
      "Nice try - can't bother them! they have completed yesterday's daily habits.",
    rest: `Can't bother ${name}. Yesterday was a rest day.`,
    already: `You already bothered ${name} today.`,
    paused: `Can't bother ${name}. They paused their habits.`,
    'no-habits': `Can't bother ${name}. ${name} had no public habits yesterday.`,
    'not-friends': `Can't bother ${name}. They don't follow you.`,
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
