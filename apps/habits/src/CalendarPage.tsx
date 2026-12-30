import { useContext, useEffect, useState } from 'react';
import {
  type Day,
  dateKey,
  dayStatus,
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
  date: string;
  days: Record<string, Day>;
  load: (from: string, to: string) => void;
  openDay: (date: string) => void;
};

/** A month. Each day has the colour of its status (REQ-HABITS-004). */
export const CalendarPage = ({ date, days, load, openDay }: Props) => {
  const paused = useContext(PausedContext);
  const today = todayKey();
  const [month, setMonth] = useState(() => {
    const d = fromKey(date);
    return { y: d.getFullYear(), m: d.getMonth() };
  });
  const [sel, setSel] = useState(date);
  const first = new Date(month.y, month.m, 1);
  const count = new Date(month.y, month.m + 1, 0).getDate();
  const from = dateKey(first);
  const to = dateKey(new Date(month.y, month.m, count));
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
    .map((k) => dayStatus(days[k], paused(k)));
  const full = counted.filter((s) => s === 'full').length;
  const partial = counted.filter((s) => s === 'partial').length;
  const move = (n: number) => {
    const d = new Date(month.y, month.m + n, 1);
    setMonth({ y: d.getFullYear(), m: d.getMonth() });
  };
  const selDay = days[sel] ?? emptyDay();
  const sd = fromKey(sel);

  return (
    <main className="page">
      <header className="head">
        <h1>Calendar</h1>
        <div className="nav-buttons">
          <button
            type="button"
            className="round"
            aria-label="Previous month"
            onClick={() => move(-1)}
          >
            <Chevron dir="left" />
          </button>
          <button
            type="button"
            className="round"
            aria-label="Next month"
            disabled={atLatest}
            onClick={() => move(1)}
          >
            <Chevron dir="right" />
          </button>
        </div>
      </header>

      <div className="group cal">
        <div className="cal-head">
          <span className="cal-title">
            {MONTHS[month.m]} {month.y}
          </span>
          <span className="muted">
            {full} full, {partial} partial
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
            const st = future ? 'future' : dayStatus(days[k], paused(k));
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
            <span className="dot tiny missed" />
            Not done
          </span>
          <span>
            <span className="dot tiny paused" />
            Paused
          </span>
          <span>
            <span className="dot tiny empty" />
            Nothing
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
      <button type="button" className="link" onClick={() => openDay(sel)}>
        Edit this day
      </button>
    </main>
  );
};
