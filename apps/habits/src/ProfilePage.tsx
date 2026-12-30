import { useCallback, useEffect, useState } from 'react';
import {
  ApiError,
  getProfile,
  type Profile,
  type Settings,
  setFollow,
  signOut,
} from './api';
import { addDays, dateKey, fromKey, inPause, todayKey } from './day';
import { SettingsGroup } from './Settings';
import { Avatar, Chips, dayLabel, share } from './social';

/** The weeks of day squares on the page. */
const WEEKS = 6;

/**
 * The page /users/<username> (REQ-HABITS-007). With ?add, a user who does
 * not follow this person yet gets the prompt "Add X as a friend?".
 */
export const ProfilePage = ({
  username,
  ask,
  back,
  onSignedOut,
  onSettings,
}: {
  username: string;
  ask: boolean;
  back: () => void;
  onSignedOut: () => void;
  onSettings: (s: Settings) => void;
}) => {
  const [profile, setProfile] = useState<Profile | null>(null);
  const [error, setError] = useState('');
  const [prompt, setPrompt] = useState(ask);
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

  const follow = async (on: boolean) => {
    setBusy(true);
    try {
      await setFollow(username, on);
      setPrompt(false);
      load();
    } catch {
      setNote('Could not change the follow. Try again.');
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
      <button type="button" className="link back" onClick={back}>
        ‹ Back
      </button>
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
      {error && <p className="error hint">{error}</p>}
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
      {profile?.isYou && (
        <button
          type="button"
          className="btn light"
          onClick={async () => {
            const r = await share(username);
            setNote(
              r === 'copied'
                ? 'Link copied.'
                : r === 'failed'
                  ? 'Could not share the link.'
                  : '',
            );
          }}
        >
          Share my link
        </button>
      )}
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
            Followers see training, practice and the colour of each day.
            Minoxidil, flossing and creatine stay private.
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
      {prompt && profile && !profile.isYou && !profile.youFollow && (
        <div className="dim">
          <div
            className="sheet"
            role="dialog"
            aria-modal="true"
            aria-labelledby="add-title"
          >
            <h2 id="add-title">Add {name} as a friend?</h2>
            <p className="muted small">
              You will see {name} in your feed. {name} sees you only after a
              follow back.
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
              onClick={() => setPrompt(false)}
            >
              Not now
            </button>
          </div>
        </div>
      )}
    </main>
  );
};
