import type { ReactNode } from 'react';
import type { Habit, HabitState } from './day';

/** The name of each habit. */
export const HABIT_INFO: Record<Habit, { name: string }> = {
  gym: { name: 'Gym' },
  run: { name: 'Run' },
  minoxidil: { name: 'Minoxidil' },
  floss: { name: 'Flossing' },
  creatine: { name: 'Creatine' },
  guitar: { name: 'Guitar' },
  singing: { name: 'Singing' },
};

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

export const Stepper = ({
  value,
  onDown,
  onUp,
  labelDown,
  labelUp,
}: {
  value: string;
  onDown: () => void;
  onUp: () => void;
  labelDown: string;
  labelUp: string;
}) => (
  <span className="stepper-wrap">
    <span className="muted">{value}</span>
    <span className="stepper">
      <button type="button" onClick={onDown} aria-label={labelDown}>
        −
      </button>
      <button type="button" onClick={onUp} aria-label={labelUp}>
        +
      </button>
    </span>
  </span>
);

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
