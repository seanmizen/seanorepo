import type { Habit } from './day';

/** The name and the colour of each habit. The colours are the iOS system colours. */
export const HABIT_INFO: Record<Habit, { name: string; color: string }> = {
  gym: { name: 'Gym', color: 'var(--red)' },
  run: { name: 'Run', color: 'var(--green)' },
  minoxidil: { name: 'Minoxidil', color: 'var(--orange)' },
  floss: { name: 'Flossing', color: 'var(--teal)' },
  creatine: { name: 'Creatine', color: 'var(--purple)' },
};

/**
 * The square at the left of a habit: its colour with a tick when done, grey
 * with a moon on a rest day, an outline when not logged.
 */
export const HabitIcon = ({
  habit,
  done,
  rest = false,
  size = 30,
}: {
  habit: Habit;
  done: boolean;
  rest?: boolean;
  size?: number;
}) => (
  <span
    className="habit-icon"
    style={{
      width: size,
      height: size,
      background: done
        ? HABIT_INFO[habit].color
        : rest
          ? 'var(--rest)'
          : 'transparent',
      borderColor: done
        ? HABIT_INFO[habit].color
        : rest
          ? 'var(--rest)'
          : 'var(--outline)',
    }}
  >
    {!done && rest && (
      <svg
        width={size * 0.53}
        height={size * 0.53}
        viewBox="0 0 24 24"
        aria-hidden="true"
      >
        <path
          d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"
          fill="#fff"
        />
      </svg>
    )}
    {done && (
      <svg
        width={size * 0.53}
        height={size * 0.53}
        viewBox="0 0 24 24"
        aria-hidden="true"
      >
        <path
          d="M5 12l5 5 9-10"
          fill="none"
          stroke="#fff"
          strokeWidth="3"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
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
