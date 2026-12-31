import { useEffect, useState } from 'react';
import { NotifsSetting } from './AskNotifs';
import { getSettings, putSettings, type Settings } from './api';
import { addDays, todayKey } from './day';
import { FindSetting } from './FindSetting';
import { Switch } from './habits';
import { getTheme, saveTheme, THEMES } from './theme';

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
              At noon, if you logged nothing the day before. Off: the reminder
              still goes to your notif tray.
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
              Off: it still goes to your notif tray.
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
          </span>
          <Switch
            on={!s.tracking}
            label="Stop tracking my habits"
            onChange={(v) => save({ tracking: !v })}
          />
        </div>
        {!s.tracking && (
          <label className="row static setting">
            <span className="grow">Re-activate your habits on this date:</span>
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
              Auto follows your phone. This is for this device only.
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
            ['week', 'Week in review', 'Each Monday.'],
            ['month', 'Month in review', 'On the 1st of each month.'],
            [
              'year',
              'Year in review',
              'On the Spotify Wrapped day, early December.',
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
      {error && <p className="error small hint">{error}</p>}
    </>
  );
};
