import { useContext, useEffect } from 'react';
import { type Entry, habitState } from '../habits-be/src/habit';
import { AddHabits } from './AddPage';
import { AskNotifs } from './AskNotifs';
import type { Habit } from './api';
import {
  addDays,
  type Entries,
  fromKey,
  STATUS_WORDS,
  shownStatus,
  todayKey,
} from './day';
import { FindNote } from './FindSetting';
import { HabitRow } from './HabitRow';
import { Chevron } from './habits';
import { hideHabit, showHabits, useHidden } from './hidden';
import { LoadLine } from './loaders';
import { LockedNote } from './PrivatePage';
import { PausedContext } from './paused';
import { Link, logPath } from './route';
import type { SaveState } from './useDays';
import { isDamaged, useHabits } from './useHabits';
import { goalText, mondayOf, weekDays } from './week';

const DAY_NAMES = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
];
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
const saveText: Record<SaveState, string> = {
  saved: 'Saved',
  saving: 'Saving…',
  error: 'Not saved. Trying again…',
  refused: 'Not saved. The habit changed.',
};

type Props = {
  username: string;
  date: string;
  days: Record<string, Entries>;
  load: (from: string, to: string, dates: string[]) => void;
  update: (date: string, slug: string, change: (e: Entry) => Entry) => void;
  saveState: SaveState;
  /** The log did not load. The app says so. */
  failed: boolean;
};

/** One day: each habit is a row that opens (REQ-HABITS-003). */
export const LogPage = ({
  username,
  date,
  days,
  load,
  update,
  saveState,
  failed,
}: Props) => {
  const today = todayKey();
  const paused = useContext(PausedContext);
  const { habits, locked, damaged } = useHabits();
  const hidden = useHidden();
  // The strip shows 7 days. It ends 3 days after the open day, or today.
  const stripEnd = addDays(date, 3) > today ? today : addDays(date, 3);
  const stripStart = addDays(stripEnd, -6);
  const strip = Array.from({ length: 7 }, (_, i) => addDays(stripStart, i));
  // A weekly goal needs the week of the open day too.
  const monday = mondayOf(date);
  const sunday = addDays(monday, 6);
  const from = monday < stripStart ? monday : stripStart;
  const last = sunday > today ? today : sunday;
  const to = last > stripEnd ? last : stripEnd;
  useEffect(() => {
    const dates: string[] = [];
    for (let d = from; d <= to; d = addDays(d, 1)) dates.push(d);
    load(from, to, dates);
  }, [load, from, to]);
  const goalNote = (h: Habit) => {
    if (!h.spec.week) return undefined;
    const done = weekDays(monday).filter(
      (d) => habitState(h.spec, days[d]?.[h.slug]) === 'done',
    ).length;
    return goalText(done, h.spec.week, sunday >= today);
  };

  const day = days[date];
  // A removed habit shows only on an old day with an entry.
  const all = habits.filter(
    (h) => h.removedOn === null || (date < h.removedOn && day?.[h.slug]),
  );
  const hideKey = (h: Habit) => `${username}/${h.slug}`;
  const rows = all.filter((h) => !hidden.has(hideKey(h)));
  const gone = all.length - rows.length;
  const dt = fromKey(date);
  const title =
    date === today
      ? 'Today'
      : date === addDays(today, -1)
        ? 'Yesterday'
        : DAY_NAMES[dt.getDay()];
  const logged = rows.filter(
    (h) => habitState(h.spec, day?.[h.slug]) !== 'none',
  ).length;

  return (
    <main className="page">
      <header className="head">
        <div>
          <div className="muted small">
            {DAY_NAMES[dt.getDay()]} {dt.getDate()} {MONTHS[dt.getMonth()]}
          </div>
          <h1>{title}</h1>
        </div>
        <div className="nav-buttons">
          <Link
            className="round"
            aria-label="Previous day"
            href={logPath(addDays(date, -1))}
          >
            <Chevron dir="left" />
          </Link>
          {date >= today ? (
            <button
              type="button"
              className="round"
              aria-label="Next day"
              disabled
            >
              <Chevron dir="right" />
            </button>
          ) : (
            <Link
              className="round"
              aria-label="Next day"
              href={logPath(addDays(date, 1))}
            >
              <Chevron dir="right" />
            </Link>
          )}
        </div>
      </header>

      <div className="strip">
        {strip.map((k) => {
          const st = isDamaged(damaged, k)
            ? 'unreadable'
            : shownStatus(habits, days[k], k, paused(k));
          const d = fromKey(k);
          return (
            <Link
              key={k}
              className={k === date ? 'strip-day sel' : 'strip-day'}
              aria-label={`${DAY_NAMES[d.getDay()]} ${d.getDate()}, ${STATUS_WORDS[st]}`}
              aria-current={k === date ? 'date' : undefined}
              href={logPath(k)}
            >
              <span className="strip-wd">{DAY_NAMES[d.getDay()][0]}</span>
              <span className={`dot ${st}`}>{d.getDate()}</span>
            </Link>
          );
        })}
      </div>

      <FindNote username={username} />
      <LockedNote />
      {all.length === 0 && locked === 0 ? (
        <>
          <p className="muted hint">
            Add your first habit. Pick one here, or make your own.
          </p>
          <AddHabits />
        </>
      ) : (
        <>
          <div className="section-label">
            <span>
              {logged} OF {rows.length} LOGGED
            </span>
            <span className="label-end">
              <output
                className={
                  saveState === 'error' || saveState === 'refused'
                    ? 'error'
                    : undefined
                }
              >
                {saveText[saveState]}
              </output>
              <Link className="text-link edit" href="/log/edit">
                Edit
              </Link>
            </span>
          </div>
          {/* With each habit hidden there is no card. */}
          {rows.length > 0 && (
            <div className="group">
              {!day && !failed && <LoadLine />}
              {rows.map((h) => (
                <HabitRow
                  // A new day starts with closed rows.
                  key={`${date}/${h.slug}`}
                  name={h.name}
                  spec={h.spec}
                  entry={day?.[h.slug]}
                  note={goalNote(h)}
                  disabled={!day || damaged.has(`${date}/${h.slug}`)}
                  onChange={(change) => update(date, h.slug, change)}
                  onHide={() => hideHabit(hideKey(h))}
                />
              ))}
            </div>
          )}
          {gone > 0 && (
            <p className="footnote">
              {gone === 1 ? '1 habit is' : `${gone} habits are`} hidden, on this
              screen only.{' '}
              <button type="button" className="text-link" onClick={showHabits}>
                {gone === 1 ? 'Show it' : 'Show them'}
              </button>
            </p>
          )}
          {logged > 0 && <AskNotifs place="log" />}
          <p className="footnote">
            Green means done, yellow means partly done, and purple means a rest
            day. Tap a row to log it. Tap an eye to hide a habit from this
            screen, for a screenshot.
          </p>
        </>
      )}
    </main>
  );
};
