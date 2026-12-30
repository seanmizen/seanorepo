import { type ReactNode, useEffect, useState } from 'react';
import { type HabitState, LIMITS } from '../habits-be/src/habit';

/**
 * The square at the left of a habit. It uses the colours of the calendar:
 * green with a tick when done, yellow with a dash when half done (one of two
 * ticks), indigo with a moon on a rest day, and an outline when not logged.
 */
const LOOK: Record<HabitState, { bg: string; border: string; mark: string }> = {
  done: { bg: 'var(--green)', border: 'var(--green)', mark: '#fff' },
  partial: {
    bg: 'var(--partial-bg)',
    border: 'var(--orange)',
    mark: 'var(--partial-fg)',
  },
  rest: { bg: 'var(--rest)', border: 'var(--rest)', mark: '#fff' },
  none: { bg: 'transparent', border: 'var(--outline)', mark: 'transparent' },
};

const MARK: Record<HabitState, ReactNode> = {
  done: (
    <path
      d="M5 12l5 5 9-10"
      fill="none"
      stroke="currentColor"
      strokeWidth="3"
      strokeLinecap="round"
      strokeLinejoin="round"
    />
  ),
  partial: (
    <path
      d="M6 12h12"
      fill="none"
      stroke="currentColor"
      strokeWidth="3"
      strokeLinecap="round"
    />
  ),
  rest: (
    <path
      d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"
      fill="currentColor"
    />
  ),
  none: null,
};

export const HabitIcon = ({
  state,
  size = 30,
}: {
  state: HabitState;
  size?: number;
}) => (
  <span
    className="habit-icon"
    style={{
      width: size,
      height: size,
      background: LOOK[state].bg,
      borderColor: LOOK[state].border,
      color: LOOK[state].mark,
    }}
  >
    {state !== 'none' && (
      <svg
        width={size * 0.53}
        height={size * 0.53}
        viewBox="0 0 24 24"
        aria-hidden="true"
      >
        {MARK[state]}
      </svg>
    )}
  </span>
);

export const Chevron = ({ dir }: { dir: 'left' | 'right' | 'down' }) => (
  <svg
    width="12"
    height="18"
    viewBox="0 0 12 18"
    aria-hidden="true"
    style={{ transform: dir === 'down' ? 'rotate(90deg)' : undefined }}
  >
    <path
      d={dir === 'left' ? 'M9 2L3 9l6 7' : 'M3 2l6 7-6 7'}
      fill="none"
      stroke="currentColor"
      strokeWidth="2.5"
      strokeLinecap="round"
      strokeLinejoin="round"
    />
  </svg>
);

/**
 * A number that the user types. Empty means none. The text stays as typed
 * (for example "102.") until it is a number.
 */
export const NumberInput = ({
  value,
  label,
  placeholder = '0',
  onChange,
}: {
  value: number | null;
  label: string;
  placeholder?: string;
  onChange: (v: number | null) => void;
}) => {
  const [text, setText] = useState(value === null ? '' : String(value));
  useEffect(() => {
    setText((t) =>
      t !== '' && Number(t) === value ? t : value === null ? '' : String(value),
    );
  }, [value]);
  return (
    <input
      type="text"
      inputMode="decimal"
      className="number"
      aria-label={label}
      placeholder={placeholder}
      value={text}
      onFocus={(e) => e.target.select()}
      onChange={(e) => {
        const t = e.target.value.replace(',', '.');
        if (!/^\d{0,6}(\.\d{0,2})?$/.test(t)) return;
        setText(t);
        if (t === '' || t === '.') onChange(null);
        else if (!t.endsWith('.')) onChange(Number(t));
      }}
    />
  );
};

/** Tap − and +, or tap the number and type. */
export const Stepper = ({
  value,
  unit,
  step,
  label,
  onChange,
}: {
  value: number;
  unit: string;
  step: number;
  label: string;
  onChange: (v: number) => void;
}) => {
  const move = (n: number) =>
    onChange(
      Math.min(LIMITS.number, Math.max(0, Number((value + n).toFixed(2)))),
    );
  return (
    <span className="stepper-wrap">
      <span className="muted stepper-value">
        <NumberInput
          label={label}
          value={value === 0 ? null : value}
          onChange={(v) => onChange(v ?? 0)}
        />
        {unit}
      </span>
      <span className="stepper">
        <button
          type="button"
          onClick={() => move(-step)}
          aria-label={`${label}: ${step} ${unit} less`}
        >
          −
        </button>
        <button
          type="button"
          onClick={() => move(step)}
          aria-label={`${label}: ${step} ${unit} more`}
        >
          +
        </button>
      </span>
    </span>
  );
};

export const Switch = ({
  on,
  onChange,
  label,
}: {
  on: boolean;
  onChange: (v: boolean) => void;
  label: string;
}) => (
  <button
    type="button"
    role="switch"
    aria-checked={on}
    aria-label={label}
    className="switch"
    onClick={() => onChange(!on)}
  >
    <span />
  </button>
);

/** One of some options, as iOS shows them. */
export const Segments = <T extends string>({
  label,
  options,
  value,
  onChange,
}: {
  label: string;
  options: { value: T; label: string }[];
  value: T;
  onChange: (v: T) => void;
}) => (
  <fieldset className="segments">
    <legend className="hidden">{label}</legend>
    {options.map((o) => (
      <button
        type="button"
        key={o.value}
        aria-pressed={o.value === value}
        onClick={() => onChange(o.value)}
      >
        {o.label}
      </button>
    ))}
  </fieldset>
);
