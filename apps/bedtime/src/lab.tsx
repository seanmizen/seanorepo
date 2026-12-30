import type { FC } from 'react';
import type { Config, Option, Settings } from './api';
import { isIos } from './listen';

type Props = {
  config: Config;
  settings: Settings;
  onChange: (patch: Partial<Settings>) => void;
  onClose: () => void;
};

const Select: FC<{
  label: string;
  value: string;
  options: Option[];
  onChange: (value: string) => void;
}> = ({ label, value, options, onChange }) => (
  <label className="field">
    <span>{label}</span>
    <select value={value} onChange={(event) => onChange(event.target.value)}>
      {options.map((option) => (
        <option key={option.id} value={option.id}>
          {option.label}
        </option>
      ))}
    </select>
  </label>
);

const Toggle: FC<{
  label: string;
  hint?: string;
  value: boolean;
  onChange: (value: boolean) => void;
}> = ({ label, hint, value, onChange }) => (
  <label className="field field-toggle">
    <span>
      {label}
      {hint && <small>{hint}</small>}
    </span>
    <input
      type="checkbox"
      checked={value}
      onChange={(event) => onChange(event.target.checked)}
    />
  </label>
);

/** The lab: each setting of the story. A change applies to the next picture. */
const Lab: FC<Props> = ({ config, settings, onChange, onClose }) => (
  <div className="sheet-back">
    <button
      type="button"
      className="sheet-close"
      aria-label="Close the settings"
      onClick={onClose}
    />
    <section className="sheet" aria-label="Story settings">
      <header className="bar">
        <h2>The lab</h2>
        <button type="button" className="link" onClick={onClose}>
          Done
        </button>
      </header>
      <p className="small">A change applies to the next picture.</p>

      <Toggle
        label="Captions"
        value={settings.captions}
        onChange={(captions) => onChange({ captions })}
      />
      <Toggle
        label="Sound"
        hint="A quiet background sound for each scene"
        value={settings.sound}
        onChange={(sound) => onChange({ sound })}
      />
      <Toggle
        label="Slow movement"
        hint="The picture moves slowly while it shows"
        value={settings.drift}
        onChange={(drift) => onChange({ drift })}
      />
      <Toggle
        label="Sheets for new characters"
        hint="One more picture the first time the story names a character. The character then keeps its look."
        value={settings.autoSheets}
        onChange={(autoSheets) => onChange({ autoSheets })}
      />

      <label className="field">
        <span>
          A new picture each <strong>{settings.cadenceSec}</strong> seconds
        </span>
        <input
          type="range"
          min={config.cadence.min}
          max={config.cadence.max}
          step={1}
          value={settings.cadenceSec}
          onChange={(event) =>
            onChange({ cadenceSec: Number(event.target.value) })
          }
        />
      </label>

      <Select
        label="Style"
        value={settings.style}
        options={config.styles.map((id) => ({ id, label: id }))}
        onChange={(style) => onChange({ style })}
      />
      <Select
        label="Words from"
        value={settings.listen}
        options={config.providers.listen}
        onChange={(listen) => onChange({ listen })}
      />
      {settings.listen === 'browser' && settings.sound && isIos() && (
        <p className="notice">
          On an iPhone, the speech recognition of the browser can stop after a
          sound plays. If the words stop, turn the sound off or choose a
          different source of words.
        </p>
      )}
      <Select
        label="Director"
        value={settings.director}
        options={config.providers.directors}
        onChange={(director) => onChange({ director })}
      />
      <Select
        label="Pictures"
        value={settings.image}
        options={config.providers.images}
        onChange={(image) => onChange({ image })}
      />
      <Select
        label="Sounds"
        value={settings.audio}
        options={config.providers.audios}
        onChange={(audio) => onChange({ audio })}
      />
    </section>
  </div>
);

export { Lab };
