import { type ReactNode, useContext, useEffect, useState } from 'react';
import {
  addDays,
  type Day,
  dayStatus,
  emptyDay,
  fromKey,
  GROUPS,
  HABITS,
  type Habit,
  habitDone,
  habitLogged,
  habitRest,
  habitState,
  LIFTS,
  STATUS_WORDS,
  todayKey,
} from './day';
import { Chevron, HABIT_INFO, HabitIcon, Stepper, Switch } from './habits';
import { LiftInput } from './LiftInput';
import { PausedContext } from './paused';
import { Link, logPath } from './route';
import type { SaveState } from './useDays';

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
const LIFT_NAMES = { bench: 'Bench', squat: 'Squat', deadlift: 'Deadlift' };

const ticksText = (t: { am: boolean; pm: boolean }) =>
  t.am && t.pm ? 'Both' : t.am ? 'Morning' : t.pm ? 'Evening' : 'Not done';

const summary = (d: Day, h: Habit): string => {
  if (habitRest(d, h) && !habitDone(d, h)) return 'Rest day';
  if (!habitDone(d, h)) return 'Not done';
  switch (h) {
    case 'gym':
      return d.gym.minutes > 0
        ? `${d.gym.minutes} min`
        : d.gym.groups.join(', ');
    case 'run':
      return `${d.runKm.toFixed(1)} km`;
    case 'minoxidil':
      return ticksText(d.minoxidil);
    case 'floss':
      return ticksText(d.floss);
    case 'creatine':
      return `${d.creatineScoops} scoop${d.creatineScoops === 1 ? '' : 's'}`;
    case 'guitar':
      return `${d.guitarMinutes} min`;
    case 'singing':
      return `${d.singingMinutes} min`;
  }
};

const saveText: Record<SaveState, string> = {
  saved: 'Saved',
  saving: 'Saving…',
  error: 'Not saved. Check the connection.',
};

type Props = {
  date: string;
  days: Record<string, Day>;
  load: (from: string, to: string) => void;
  update: (date: string, change: (d: Day) => Day) => void;
  saveState: SaveState;
};

/** One day: each habit is a row that opens (REQ-HABITS-003). */
export const LogPage = ({ date, days, load, update, saveState }: Props) => {
  const today = todayKey();
  const paused = useContext(PausedContext);
  const [open, setOpen] = useState<Record<Habit, boolean>>({
    gym: false,
    run: false,
    minoxidil: false,
    floss: false,
    creatine: false,
    guitar: false,
    singing: false,
  });
  // The strip shows 7 days. It ends 3 days after the open day, or today.
  const stripEnd = addDays(date, 3) > today ? today : addDays(date, 3);
  const stripStart = addDays(stripEnd, -6);
  useEffect(() => {
    load(stripStart, stripEnd);
  }, [load, stripStart, stripEnd]);

  const day = days[date] ?? emptyDay();
  const set = (change: (d: Day) => Day) => update(date, change);
  const dt = fromKey(date);
  const title =
    date === today
      ? 'Today'
      : date === addDays(today, -1)
        ? 'Yesterday'
        : DAY_NAMES[dt.getDay()];
  const doneCount = HABITS.filter((h) => habitLogged(day, h)).length;

  const body: Record<Habit, ReactNode> = {
    gym: (
      <>
        <div className="sub-row">
          <span>Rest day</span>
          <Switch
            on={day.gym.rest}
            label="Gym rest day"
            onChange={(v) =>
              set((d) => ({
                ...d,
                gym: v
                  ? { minutes: 0, groups: [], rest: true }
                  : { ...d.gym, rest: false },
              }))
            }
          />
        </div>
        <div className="sub-row">
          <span>Time</span>
          <Stepper
            value={`${day.gym.minutes} min`}
            onDown={() =>
              set((d) => ({
                ...d,
                gym: { ...d.gym, minutes: Math.max(0, d.gym.minutes - 15) },
              }))
            }
            onUp={() =>
              set((d) => ({
                ...d,
                gym: {
                  ...d.gym,
                  rest: false,
                  minutes: Math.min(600, d.gym.minutes + 15),
                },
              }))
            }
            labelDown="15 minutes less"
            labelUp="15 minutes more"
          />
        </div>
        <div className="chips">
          {GROUPS.map((g) => {
            const on = day.gym.groups.includes(g);
            return (
              <button
                type="button"
                key={g}
                aria-pressed={on}
                className={on ? 'chip on' : 'chip'}
                onClick={() =>
                  set((d) => ({
                    ...d,
                    gym: {
                      ...d.gym,
                      rest: on ? d.gym.rest : false,
                      groups: on
                        ? d.gym.groups.filter((x) => x !== g)
                        : GROUPS.filter(
                            (x) => x === g || d.gym.groups.includes(x),
                          ),
                    },
                  }))
                }
              >
                {g}
              </button>
            );
          })}
        </div>
        <span className="caption">
          1RM ATTEMPT, KG. ONLY ON A DAY YOU TESTED.
        </span>
        <div className="lifts">
          {LIFTS.map((l) => (
            <LiftInput
              key={l}
              label={LIFT_NAMES[l]}
              value={day.oneRepMax[l]}
              onChange={(v) =>
                set((d) => ({ ...d, oneRepMax: { ...d.oneRepMax, [l]: v } }))
              }
            />
          ))}
        </div>
      </>
    ),
    run: (
      <>
        <div className="sub-row">
          <span>Rest day</span>
          <Switch
            on={day.runRest}
            label="Run rest day"
            onChange={(v) =>
              set((d) => ({ ...d, runRest: v, runKm: v ? 0 : d.runKm }))
            }
          />
        </div>
        <div className="sub-row">
          <span>Distance</span>
          <Stepper
            value={`${day.runKm.toFixed(1)} km`}
            onDown={() =>
              set((d) => ({ ...d, runKm: Math.max(0, d.runKm - 0.5) }))
            }
            onUp={() =>
              set((d) => ({
                ...d,
                runRest: false,
                runKm: Math.min(500, d.runKm + 0.5),
              }))
            }
            labelDown="0.5 km less"
            labelUp="0.5 km more"
          />
        </div>
      </>
    ),
    minoxidil: (['am', 'pm'] as const).map((k) => (
      <div className="sub-row" key={k}>
        <span>{k === 'am' ? 'Morning' : 'Evening'}</span>
        <Switch
          on={day.minoxidil[k]}
          label={`Minoxidil, ${k === 'am' ? 'morning' : 'evening'}`}
          onChange={(v) =>
            set((d) => ({ ...d, minoxidil: { ...d.minoxidil, [k]: v } }))
          }
        />
      </div>
    )),
    floss: (['am', 'pm'] as const).map((k) => (
      <div className="sub-row" key={k}>
        <span>{k === 'am' ? 'Morning' : 'Evening'}</span>
        <Switch
          on={day.floss[k]}
          label={`Flossing, ${k === 'am' ? 'morning' : 'evening'}`}
          onChange={(v) =>
            set((d) => ({ ...d, floss: { ...d.floss, [k]: v } }))
          }
        />
      </div>
    )),
    creatine: (
      <div className="sub-row">
        <span>Scoops</span>
        <Stepper
          value={String(day.creatineScoops)}
          onDown={() =>
            set((d) => ({
              ...d,
              creatineScoops: Math.max(0, d.creatineScoops - 1),
            }))
          }
          onUp={() =>
            set((d) => ({
              ...d,
              creatineScoops: Math.min(50, d.creatineScoops + 1),
            }))
          }
          labelDown="1 scoop less"
          labelUp="1 scoop more"
        />
      </div>
    ),
    guitar: (
      <div className="sub-row">
        <span>Time</span>
        <Stepper
          value={`${day.guitarMinutes} min`}
          onDown={() =>
            set((d) => ({
              ...d,
              guitarMinutes: Math.max(0, d.guitarMinutes - 10),
            }))
          }
          onUp={() =>
            set((d) => ({
              ...d,
              guitarMinutes: Math.min(600, d.guitarMinutes + 10),
            }))
          }
          labelDown="Guitar: 10 minutes less"
          labelUp="Guitar: 10 minutes more"
        />
      </div>
    ),
    singing: (
      <div className="sub-row">
        <span>Time</span>
        <Stepper
          value={`${day.singingMinutes} min`}
          onDown={() =>
            set((d) => ({
              ...d,
              singingMinutes: Math.max(0, d.singingMinutes - 10),
            }))
          }
          onUp={() =>
            set((d) => ({
              ...d,
              singingMinutes: Math.min(600, d.singingMinutes + 10),
            }))
          }
          labelDown="Singing: 10 minutes less"
          labelUp="Singing: 10 minutes more"
        />
      </div>
    ),
  };

  const strip = Array.from({ length: 7 }, (_, i) => addDays(stripStart, i));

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
          const st = dayStatus(days[k], paused(k));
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

      <div className="section-label">
        <span>
          {doneCount} OF {HABITS.length} LOGGED
        </span>
        <output className={saveState === 'error' ? 'error' : undefined}>
          {saveText[saveState]}
        </output>
      </div>
      <div className="group">
        {HABITS.map((h) => {
          return (
            <div className="row-wrap" key={h}>
              <button
                type="button"
                className="row"
                aria-expanded={open[h]}
                onClick={() => setOpen((o) => ({ ...o, [h]: !o[h] }))}
              >
                <HabitIcon state={habitState(day, h)} />
                <span className="grow">{HABIT_INFO[h].name}</span>
                <span className="muted">{summary(day, h)}</span>
                <span className="chev">
                  <Chevron dir={open[h] ? 'down' : 'right'} />
                </span>
              </button>
              {open[h] && <div className="row-body">{body[h]}</div>}
            </div>
          );
        })}
      </div>
      <p className="footnote">
        Green means done, yellow means half done, and a grey moon means a rest
        day. Tap a row to log it.
      </p>
    </main>
  );
};
