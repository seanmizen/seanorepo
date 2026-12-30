import { useContext, useEffect, useState } from 'react';
import {
  chosenStatus,
  type Day,
  dateKey,
  emptyDay,
  fromKey,
  HABITS,
  type Habit,
  habitDone,
  habitRest,
  habitState,
  STATUS_WORDS,
  todayKey,
} from './day';
import { Chevron, HABIT_INFO, HabitIcon } from './habits';
import { PausedContext } from './paused';
import { calendarPath, Link, logPath, replace } from './route';

const MONTHS = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const DAY_NAMES = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
];

const detail = (d: Day, h: Habit): string => {
  if (habitRest(d, h) && !habitDone(d, h)) return 'Rest day';
  if (!habitDone(d, h)) return '–';
  const t = (x: { am: boolean; pm: boolean }) =>
    x.am && x.pm ? 'Both' : x.am ? 'Morning' : 'Evening';
  switch (h) {
    case 'gym': {
      const parts = [
        d.gym.minutes > 0 ? `${d.gym.minutes} min` : '',
        d.gym.groups.join(', '),
      ].filter(Boolean);
      return parts.join(', ');
    }
    case 'run':
      return `${d.runKm.toFixed(1)} km`;
    case 'minoxidil':
      return t(d.minoxidil);
    case 'floss':
      return t(d.floss);
    case 'creatine':
      return `${d.creatineScoops} scoop${d.creatineScoops === 1 ? '' : 's'}`;
    case 'guitar':
      return `${d.guitarMinutes} min`;
    case 'singing':
      return `${d.singingMinutes} min`;
  }
};

type Props = {
  /** YYYY-MM. */
  month: string;
  /** The habits that colour the days. None: the normal rule. */
  chosen: Habit[];
  days: Record<string, Day>;
  load: (from: string, to: string) => void;
};

/** A month. Each day has the colour of its status (REQ-HABITS-004). */
export const CalendarPage = ({ month: key, chosen, days, load }: Props) => {
  const paused = useContext(PausedContext);
  const today = todayKey();
  const month = { y: Number(key.slice(0, 4)), m: Number(key.slice(5)) - 1 };
  const first = new Date(month.y, month.m, 1);
  const count = new Date(month.y, month.m + 1, 0).getDate();
  const from = dateKey(first);
  const to = dateKey(new Date(month.y, month.m, count));
  // Today, or the last day of a past month.
  const [sel, setSel] = useState(to < today ? to : today);
  useEffect(() => {
    load(from, to);
  }, [load, from, to]);

  const lead = (first.getDay() + 6) % 7;
  const keys = Array.from({ length: count }, (_, i) =>
    dateKey(new Date(month.y, month.m, i + 1)),
  );
  const atLatest = to >= today;
  const counted = keys
    .filter((k) => k <= today)
    .map((k) => chosenStatus(days[k], chosen, paused(k)));
  const full = counted.filter((s) => s === 'full').length;
  const partial = counted.filter((s) => s === 'partial').length;
  const rest = counted.filter((s) => s === 'rest').length;
  const other = (n: number) =>
    calendarPath(
      dateKey(new Date(month.y, month.m + n, 1)).slice(0, 7),
      chosen,
    );
  // A choice adds no step for the Back button.
  const choose = (habits: Habit[]) => replace(calendarPath(key, habits));
  const selDay = days[sel] ?? emptyDay();
  const sd = fromKey(sel);

  return (
    <main className="page">
      <header className="head">
        <h1>Calendar</h1>
        <div className="nav-buttons">
          <Link className="round" aria-label="Previous month" href={other(-1)}>
            <Chevron dir="left" />
          </Link>
          {atLatest ? (
            <button
              type="button"
              className="round"
              aria-label="Next month"
              disabled
            >
              <Chevron dir="right" />
            </button>
          ) : (
            <Link className="round" aria-label="Next month" href={other(1)}>
              <Chevron dir="right" />
            </Link>
          )}
        </div>
      </header>

      <fieldset className="chips choose">
        <legend className="section-label">SHOW ONLY</legend>
        {HABITS.map((h) => {
          const on = chosen.includes(h);
          return (
            <button
              type="button"
              key={h}
              aria-pressed={on}
              className={on ? 'chip on' : 'chip'}
              onClick={() =>
                choose(
                  HABITS.filter((x) => (x === h ? !on : chosen.includes(x))),
                )
              }
            >
              {HABIT_INFO[h].name}
            </button>
          );
        })}
        {chosen.length > 0 && (
          <button
            type="button"
            className="chip clear"
            onClick={() => choose([])}
          >
            Clear
          </button>
        )}
      </fieldset>

      <div className="group cal">
        <div className="cal-head">
          <span className="cal-title">
            {MONTHS[month.m]} {month.y}
          </span>
          <span className="muted">
            {full} full, {partial} partial
            {rest > 0 && `, ${rest} rest`}
          </span>
        </div>
        <div className="cal-grid cal-wd" aria-hidden="true">
          {['M', 'T', 'W', 'T', 'F', 'S', 'S'].map((w, i) => (
            // biome-ignore lint/suspicious/noArrayIndexKey: the weekday letters repeat.
            <span key={i}>{w}</span>
          ))}
        </div>
        <div className="cal-grid">
          {Array.from({ length: lead }, (_, i) => (
            // biome-ignore lint/suspicious/noArrayIndexKey: empty cells before day 1.
            <span key={`lead-${i}`} />
          ))}
          {keys.map((k, i) => {
            const future = k > today;
            const st = future
              ? 'future'
              : chosenStatus(days[k], chosen, paused(k));
            return (
              <button
                type="button"
                key={k}
                disabled={future}
                className="cal-cell"
                aria-label={`${i + 1} ${MONTHS[month.m]}, ${STATUS_WORDS[st]}`}
                aria-pressed={k === sel}
                onClick={() => setSel(k)}
              >
                <span
                  className={`dot big ${st}${k === sel ? ' sel' : ''}${k === today ? ' today' : ''}`}
                >
                  {i + 1}
                </span>
              </button>
            );
          })}
        </div>
        <div className="legend">
          <span>
            <span className="dot tiny full" />
            All done
          </span>
          <span>
            <span className="dot tiny partial" />
            Partly
          </span>
          <span>
            <span className="dot tiny rest" />
            Rest
          </span>
          <span>
            <span className="dot tiny empty" />
            Nothing
          </span>
          <span>
            <span className="dot tiny paused" />
            Paused
          </span>
        </div>
      </div>

      <div className="section-label">
        <span>
          {DAY_NAMES[sd.getDay()].toUpperCase()} {sd.getDate()}{' '}
          {MONTHS[sd.getMonth()].toUpperCase()}
        </span>
      </div>
      <div className="group">
        {HABITS.map((h) => (
          <div className="row static" key={h}>
            <HabitIcon state={habitState(selDay, h)} size={22} />
            <span className="grow">{HABIT_INFO[h].name}</span>
            <span className="muted">{detail(selDay, h)}</span>
          </div>
        ))}
      </div>
      <Link className="link" href={logPath(sel)}>
        Edit this day
      </Link>
    </main>
  );
};
