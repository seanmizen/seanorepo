import { useContext, useEffect, useState } from 'react';
import { type HabitState, habitState } from '../habits-be/src/habit';
import {
  dateKey,
  type Entries,
  fromKey,
  STATUS_WORDS,
  shownStatus,
  todayKey,
} from './day';
import { entryText } from './HabitRow';
import { Chevron, HabitIcon } from './habits';
import { LoadLine } from './loaders';
import { LockedNote } from './PrivatePage';
import { PausedContext } from './paused';
import { calendarPath, Link, logPath, replace } from './route';
import { isDamaged, useHabits } from './useHabits';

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

type Props = {
  /** YYYY-MM. */
  month: string;
  /** The slugs of the habits that colour the days. None: the normal rule. */
  chosen: string[];
  days: Record<string, Entries>;
  load: (from: string, to: string, dates: string[]) => void;
  /** The log did not load. The app says so. */
  failed: boolean;
};

/** A month. Each day has the colour of its status (REQ-HABITS-004). */
export const CalendarPage = ({
  month: key,
  chosen: slugs,
  days,
  load,
  failed,
}: Props) => {
  const paused = useContext(PausedContext);
  const today = todayKey();
  const month = { y: Number(key.slice(0, 4)), m: Number(key.slice(5)) - 1 };
  const first = new Date(month.y, month.m, 1);
  const count = new Date(month.y, month.m + 1, 0).getDate();
  const from = dateKey(first);
  const to = dateKey(new Date(month.y, month.m, count));
  // Today, or the last day of a past month.
  const [sel, setSel] = useState(to < today ? to : today);
  const lead = (first.getDay() + 6) % 7;
  const keys = Array.from({ length: count }, (_, i) =>
    dateKey(new Date(month.y, month.m, i + 1)),
  );
  useEffect(() => {
    load(from, to, keys);
  }, [load, from, to]);
  // A removed habit shows only in a month with an entry of it.
  const { habits: all, damaged } = useHabits();
  const habits = all.filter(
    (h) => h.removedOn === null || keys.some((k) => days[k]?.[h.slug]),
  );
  // An unknown habit in the URL has no effect.
  const chosen = habits.filter((h) => slugs.includes(h.slug));
  const status = (k: string) =>
    isDamaged(damaged, k)
      ? 'unreadable'
      : shownStatus(all, days[k], k, paused(k), chosen);
  // The private habits are one item here, with no name (REQ-HABITS-029).
  const open = habits.filter((h) => !h.private);
  const hidden = habits.filter((h) => h.private);
  const hiddenOn = hidden.length > 0 && hidden.every((h) => chosen.includes(h));
  const hiddenName = hidden.length === 1 ? 'Private habit' : 'Private habits';
  const atLatest = to >= today;
  const counted = keys.filter((k) => k <= today).map(status);
  const full = counted.filter((s) => s === 'full').length;
  const partial = counted.filter((s) => s === 'partial').length;
  const rest = counted.filter((s) => s === 'rest').length;
  const other = (n: number) =>
    calendarPath(
      dateKey(new Date(month.y, month.m + n, 1)).slice(0, 7),
      chosen.map((h) => h.slug),
    );
  // A choice adds no step for the Back button.
  const choose = (next: string[]) => replace(calendarPath(key, next));
  const selDay = days[sel];
  const sd = fromKey(sel);
  const onDay = (h: (typeof habits)[number]) =>
    h.removedOn === null || (sel < h.removedOn && selDay?.[h.slug]);
  const hiddenStates = hidden.filter(onDay).map((h) => ({
    state: habitState(h.spec, selDay?.[h.slug]),
    damaged: damaged.has(`${sel}/${h.slug}`),
  }));
  const every = (s: HabitState) => hiddenStates.every((x) => x.state === s);
  const hiddenState: HabitState = every('none')
    ? 'none'
    : every('done')
      ? 'done'
      : hiddenStates.every((x) => x.state === 'rest' || x.state === 'none')
        ? 'rest'
        : 'partial';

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

      <LockedNote />
      {habits.length > 0 && (
        <fieldset className="chips choose">
          <legend className="section-label">SHOW ONLY</legend>
          {open.map((h) => {
            const on = chosen.includes(h);
            return (
              <button
                type="button"
                key={h.slug}
                aria-pressed={on}
                className={on ? 'chip on' : 'chip'}
                onClick={() =>
                  choose(
                    habits
                      .filter((x) => (x === h ? !on : chosen.includes(x)))
                      .map((x) => x.slug),
                  )
                }
              >
                {h.name}
              </button>
            );
          })}
          {hidden.length > 0 && (
            <button
              type="button"
              aria-pressed={hiddenOn}
              className={hiddenOn ? 'chip on' : 'chip'}
              onClick={() =>
                choose(
                  habits
                    .filter((x) => (x.private ? !hiddenOn : chosen.includes(x)))
                    .map((x) => x.slug),
                )
              }
            >
              {hiddenName}
            </button>
          )}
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
      )}

      <div className="group cal">
        {!days[from] && !failed && <LoadLine />}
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
            const st = future ? 'future' : status(k);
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
        {open.filter(onDay).map((h) => (
          <div className="row static" key={h.slug}>
            <HabitIcon state={habitState(h.spec, selDay?.[h.slug])} size={22} />
            <span className="grow name">{h.name}</span>
            <span className="muted value">
              {damaged.has(`${sel}/${h.slug}`)
                ? 'Could not be read'
                : entryText(h.spec, selDay?.[h.slug], {
                    long: true,
                    none: '–',
                  })}
            </span>
          </div>
        ))}
        {hiddenStates.length > 0 && (
          <div className="row static">
            <HabitIcon state={hiddenState} size={22} />
            <span className="grow name">
              {hiddenStates.length === 1 ? 'Private habit' : 'Private habits'}
            </span>
            <span className="muted value">
              {hiddenStates.some((x) => x.damaged)
                ? 'Could not be read'
                : hiddenState === 'none'
                  ? '–'
                  : hiddenState === 'rest'
                    ? 'Rest day'
                    : hiddenStates.length === 1
                      ? hiddenState === 'done'
                        ? 'Done'
                        : 'Partly done'
                      : `${hiddenStates.filter((x) => x.state === 'done').length} of ${hiddenStates.length} done`}
            </span>
          </div>
        )}
      </div>
      <Link className="link" href={logPath(sel)}>
        Edit this day
      </Link>
    </main>
  );
};
