import { useCallback, useEffect, useState } from 'react';
import {
  ApiError,
  type BotherResult,
  bother,
  getProfile,
  type Profile,
  type Settings,
  setFollow,
  signOut,
} from './api';
import { addDays, dateKey, fromKey, inPause, todayKey } from './day';
import { PrivacyLink } from './PrivacyPage';
import { Link, replace, userPath } from './route';
import { SettingsGroup } from './Settings';
import { Avatar, Chips, dayLabel, InviteButton } from './social';
import { toast } from './toast';

/** The weeks of day squares on the page. */
const WEEKS = 6;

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

/**
 * The page /users/<username> (REQ-HABITS-007). With ?add, a user who does
 * not follow this person yet gets the prompt "Add X as a friend?".
 */
export const ProfilePage = ({
  username,
  isMe,
  ask,
  onSignedOut,
  onSettings,
}: {
  username: string;
  /** Your own page is a tab, so it has no way back to People. */
  isMe: boolean;
  ask: boolean;
  onSignedOut: () => void;
  onSettings: (s: Settings) => void;
}) => {
  const [profile, setProfile] = useState<Profile | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState('');
  const today = todayKey();

  // The grid starts on a Monday, WEEKS weeks back.
  const end = fromKey(today);
  const start = new Date(end);
  start.setDate(end.getDate() - ((end.getDay() + 6) % 7) - (WEEKS - 1) * 7);
  const from = dateKey(start);

  const load = useCallback(() => {
    getProfile(username, from, today)
      .then((p) => {
        setProfile(p);
        setError('');
      })
      .catch((e) =>
        setError(
          e instanceof ApiError && e.status === 404
            ? 'No one has this username.'
            : 'Could not load the page.',
        ),
      );
  }, [username, from, today]);

  useEffect(load, [load]);

  // The prompt is the ?add of the URL, so a reload does not ask again.
  const closePrompt = () => {
    if (ask) replace(userPath(username));
  };

  const follow = async (on: boolean) => {
    setBusy(true);
    try {
      await setFollow(username, on);
      closePrompt();
      load();
    } catch {
      setNote('Could not change the follow. Try again.');
    } finally {
      setBusy(false);
    }
  };

  const pressBother = async () => {
    setBusy(true);
    try {
      toast(botherText(await bother(username), name));
    } catch {
      toast(`Could not bother ${name}. Try again.`);
    } finally {
      setBusy(false);
    }
  };

  const status = new Map(profile?.days.map((d) => [d.date, d.day.status]));
  const cells = Array.from({ length: WEEKS * 7 }, (_, i) => addDays(from, i));
  const recent = [...(profile?.days ?? [])].reverse().slice(0, 7);
  const name = profile?.user.name ?? username;

  return (
    <main className="page">
      {!isMe && (
        <Link className="link back" href="/users">
          ‹ People
        </Link>
      )}
      <header className="head profile-head">
        {profile && <Avatar user={profile.user} />}
        <div className="grow">
          <h1>{name}</h1>
          {profile && (
            <div className="small muted">
              @{profile.user.username} · {profile.followers}{' '}
              {profile.followers === 1 ? 'follower' : 'followers'} ·{' '}
              {profile.following} following
              {profile.followsYou && ' · Follows you'}
            </div>
          )}
        </div>
      </header>
      {error && (
        <p className="hint">
          <span className="error">{error}</span>{' '}
          <Link className="text-link" href="/users">
            Find someone else
          </Link>
        </p>
      )}
      {profile && !profile.isYou && (
        <button
          type="button"
          className={profile.youFollow ? 'btn light' : 'btn'}
          disabled={busy}
          onClick={() => follow(!profile.youFollow)}
        >
          {profile.youFollow
            ? 'Following · tap to stop'
            : profile.followsYou
              ? 'Follow back'
              : `Add ${name}`}
        </button>
      )}
      {profile?.youFollow && (
        <button
          type="button"
          className="btn"
          disabled={busy}
          onClick={pressBother}
        >
          Bother
        </button>
      )}
      {profile?.isYou && <InviteButton username={username} />}
      {note && <output className="muted small center">{note}</output>}
      {profile && (
        <>
          <div className="section-label">LAST {WEEKS} WEEKS</div>
          <div className="group cal">
            <div className="cal-grid cal-wd" aria-hidden="true">
              {['M', 'T', 'W', 'T', 'F', 'S', 'S'].map((d, i) => (
                // biome-ignore lint/suspicious/noArrayIndexKey: fixed weekday labels
                <span key={i}>{d}</span>
              ))}
            </div>
            <div className="cal-grid">
              {cells.map((d) => (
                <span className="cal-cell" key={d}>
                  <span
                    className={`dot ${d > today ? 'future' : (status.get(d) ?? (inPause(profile.pauses, d) ? 'paused' : 'empty'))}`}
                    title={d}
                  >
                    {fromKey(d).getDate()}
                  </span>
                </span>
              ))}
            </div>
          </div>
          <div className="section-label">RECENT</div>
          {recent.length === 0 ? (
            <p className="muted hint">No entries in the last {WEEKS} weeks.</p>
          ) : (
            <div className="group">
              {recent.map((r) => (
                <div className="row static recent" key={r.date}>
                  <span className={`dot tiny ${r.day.status}`} />
                  <span className="recent-date">
                    {dayLabel(r.date, today, addDays(today, -1))}
                  </span>
                  <Chips day={r.day} />
                </div>
              ))}
            </div>
          )}
          <p className="muted small hint">
            {profile.isYou ? (
              <>
                This is what your followers see. Private habits aren’t included.{' '}
                <Link className="text-link" href="/log/edit">
                  Choose what is private
                </Link>
              </>
            ) : (
              `${name} can keep some habits private.`
            )}
          </p>
          {profile.isYou && (
            <SettingsGroup
              onChange={(s) => {
                onSettings(s);
                load();
              }}
            />
          )}
          {profile.isYou && (
            <Link className="link" href="/private">
              Private habits
            </Link>
          )}
          {profile.isYou && <PrivacyLink />}
          {profile.isYou && (
            <button
              type="button"
              className="link"
              onClick={async () => {
                await signOut().catch(() => undefined);
                onSignedOut();
              }}
            >
              Sign out
            </button>
          )}
        </>
      )}
      {ask && profile && !profile.isYou && !profile.youFollow && (
        <div className="dim">
          <div
            className="sheet"
            role="dialog"
            aria-modal="true"
            aria-labelledby="add-title"
          >
            <h2 id="add-title">Add {name} as a friend?</h2>
            <p className="muted small">
              You will see {name} in your feed. {name} will see you in their
              feed if they follow you back.
            </p>
            <button
              type="button"
              className="btn"
              disabled={busy}
              onClick={() => follow(true)}
            >
              Add {name}
            </button>
            <button
              type="button"
              className="link center-link"
              onClick={closePrompt}
            >
              Not now
            </button>
          </div>
        </div>
      )}
    </main>
  );
};
