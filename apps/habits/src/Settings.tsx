import { useEffect, useState } from 'react';
import { NotifsSetting } from './AskNotifs';
import { getSettings, putSettings, type Settings } from './api';
import { addDays, todayKey } from './day';
import { FindSetting } from './FindSetting';
import { Switch } from './habits';
import { getTheme, saveTheme, THEMES } from './theme';
import { deviceName } from './toast';

/**
 * Send emails, and stop tracking (holiday mode), on the user's own page
 * (REQ-HABITS-011, REQ-HABITS-027). The settings are separate: a change to
 * one never changes another.
 */
export const SettingsGroup = ({
  onChange,
}: {
  onChange: (s: Settings) => void;
}) => {
  const [s, setS] = useState<Settings | null>(null);
  const [error, setError] = useState('');
  const [theme, setTheme] = useState(getTheme);

  useEffect(() => {
    getSettings().then(setS, () => setError('Could not load the settings.'));
  }, []);

  const save = async (change: Parameters<typeof putSettings>[0]) => {
    setError('');
    try {
      const next = await putSettings(change);
      setS(next);
      onChange(next);
    } catch {
      setError('Could not save the setting. Try again.');
    }
  };

  if (!s) return error ? <p className="error hint">{error}</p> : null;
  const tomorrow = addDays(todayKey(), 1);

  return (
    <>
      <div className="section-label">SETTINGS</div>
      <div className="group">
        <NotifsSetting />
        <div className="row static setting">
          <span className="grow">
            Send me reminder emails
            <span className="muted small sub">
              When this is on, we email you at noon if you logged nothing the
              day before. When it’s off, the reminder still goes to your notif
              tray. Reminders stop if you log nothing for 30 days.
            </span>
          </span>
          <Switch
            on={s.sendEmails}
            label="Send me reminder emails"
            onChange={(v) => save({ sendEmails: v })}
          />
        </div>
        <div className="row static setting">
          <span className="grow">
            Email me when someone bothers me
            <span className="muted small sub">
              Only friends who follow you, and who you follow back, can bother
              you: once each, for each day. When this is off, it still goes to
              your notif tray.
            </span>
          </span>
          <Switch
            on={s.botherEmails}
            label="Email me when someone bothers me"
            onChange={(v) => save({ botherEmails: v })}
          />
        </div>
        <div className="row static setting">
          <span className="grow">
            Stop tracking my habits
            <span className="muted small sub">
              (this also works as holiday mode)
            </span>
            <span className="muted small sub">
              When this is on, you get no reminders and friends can’t bother
              you. Days with nothing logged show as paused on your calendar and
              to people who can open your page. You can still log.
            </span>
          </span>
          <Switch
            on={!s.tracking}
            label="Stop tracking my habits"
            onChange={(v) => save({ tracking: !v })}
          />
        </div>
        {!s.tracking && (
          <label className="row static setting">
            <span className="grow">
              Re-activate your habits on this date:
              <span className="muted small sub">
                With no date, tracking stays off until you switch it back.
              </span>
            </span>
            <input
              type="date"
              className="inline date"
              min={tomorrow}
              value={s.resumeOn ?? ''}
              onChange={(e) => save({ resumeOn: e.target.value || null })}
            />
          </label>
        )}
      </div>
      <FindSetting />
      <div className="section-label">APPEARANCE</div>
      <div className="group">
        <div className="row static setting">
          <span className="grow">
            Colours
            <span className="muted small sub">
              {`Auto follows your ${deviceName()}. This changes only this ${deviceName()}.`}
            </span>
          </span>
          <fieldset className="segments" aria-label="Colours">
            {THEMES.map((t) => (
              <button
                type="button"
                key={t}
                aria-pressed={t === theme}
                onClick={() => {
                  saveTheme(t);
                  setTheme(getTheme());
                }}
              >
                {{ light: 'Light', dark: 'Dark', auto: 'Auto' }[t]}
              </button>
            ))}
          </fieldset>
        </div>
      </div>
      <div className="section-label">REVIEW EMAILS</div>
      <div className="group">
        {(
          [
            ['week', 'Week in review', 'Each Monday, about the 7 days before.'],
            [
              'month',
              'Month in review',
              'On the 1st of each month, about the month before.',
            ],
            [
              'year',
              'Year in review',
              'On the Spotify Wrapped day, early December, about the 12 months before.',
            ],
          ] as const
        ).map(([k, name, when]) => (
          <div className="row static setting" key={k}>
            <span className="grow">
              {name}
              <span className="muted small sub">{when}</span>
            </span>
            <Switch
              on={s.reviews[k]}
              label={name}
              onChange={(v) => save({ reviews: { [k]: v } })}
            />
          </div>
        ))}
      </div>
      <p className="muted small hint">
        Each one counts your green, yellow and rest days, and adds up what you
        logged. Private habits aren’t in them. We don’t send one if you saved
        nothing in that time.
      </p>
      {error && <p className="error small hint">{error}</p>}
    </>
  );
};
