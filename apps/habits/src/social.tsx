import { useState } from 'react';
import type { SharedDay } from './api';
import { LIFTS } from './day';
import { userPath } from './route';

/** The short lines that show a shared day in the feed and on a profile page. */
export const chips = (d: SharedDay): string[] => {
  const out: string[] = [];
  if (d.gym.minutes > 0 || d.gym.groups.length > 0) {
    const parts = [
      d.gym.minutes > 0 ? `${d.gym.minutes} min` : '',
      d.gym.groups.join(', '),
    ];
    out.push(`Gym ${parts.filter(Boolean).join(' · ')}`);
  } else if (d.gym.rest) out.push('Gym rest');
  if (d.runKm > 0) out.push(`Run ${d.runKm} km`);
  else if (d.runRest) out.push('Run rest');
  for (const l of LIFTS) {
    const kg = d.oneRepMax[l];
    if (kg !== null) out.push(`1RM ${l} ${kg} kg`);
  }
  if (d.guitarMinutes > 0) out.push(`Guitar ${d.guitarMinutes} min`);
  if (d.singingMinutes > 0) out.push(`Singing ${d.singingMinutes} min`);
  return out;
};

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

export const Chips = ({ day }: { day: SharedDay }) => {
  const list = chips(day);
  if (list.length === 0)
    return <span className="muted small">Private habits only</span>;
  return (
    <span className="chips">
      {list.map((c) => (
        <span className={c.endsWith(' rest') ? 'chip rest' : 'chip'} key={c}>
          {c}
        </span>
      ))}
    </span>
  );
};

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

/** Sends the invite link with the share sheet of the phone, or copies it. */
export const InviteButton = ({ username }: { username: string }) => {
  const [note, setNote] = useState('');
  const invite = async () => {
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
    </>
  );
};
