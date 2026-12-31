import type { ReactNode } from 'react';
import type { Profile } from './api';
import { addDays, inPause, STATUS_WORDS } from './day';
import { Chevron } from './habits';
import { LoadLine } from './loaders';
import { Link, userPath } from './route';
import {
  habitDots,
  mondayOf,
  WEEKS_BACK,
  type WeekDot,
  weekCount,
  weekDays,
  weekHabits,
  weekName,
} from './week';

/** The rows of "Past weeks". The arrows go back further. */
export const PAST_WEEKS = 5;

const weekPath = (username: string, monday: string, today: string) =>
  userPath(username) + (monday === mondayOf(today) ? '' : `?week=${monday}`);

const Head = () => (
  <div className="week-row week-head" aria-hidden="true">
    <span />
    {['M', 'T', 'W', 'T', 'F', 'S', 'S'].map((d, i) => (
      // biome-ignore lint/suspicious/noArrayIndexKey: fixed weekday labels
      <span key={i}>{d}</span>
    ))}
    <span />
  </div>
);

const Dots = ({ dots, days }: { dots: WeekDot[]; days: string[] }) =>
  dots.map((d, i) => (
    <span
      key={days[i]}
      className={`dot mini ${d}`}
      role="img"
      aria-label={`${'MTWTFSS'[i]}: ${d === 'off' ? 'not a habit yet' : STATUS_WORDS[d]}`}
    />
  ));

const Arrow = ({
  dir,
  label,
  href,
}: {
  dir: 'left' | 'right';
  label: string;
  href: string | null;
}): ReactNode =>
  href ? (
    <Link className="week-arrow" aria-label={label} href={href} keepScroll>
      <Chevron dir={dir} />
    </Link>
  ) : (
    <button type="button" className="week-arrow" aria-label={label} disabled>
      <Chevron dir={dir} />
    </button>
  );

/** One week, habit by habit, then the weeks before (REQ-HABITS-039). */
export const WeekCard = ({
  profile,
  monday,
  today,
  loading,
}: {
  profile: Profile;
  monday: string;
  today: string;
  /** The days of this week are not here yet. */
  loading: boolean;
}) => {
  const { username } = profile.user;
  const now = mondayOf(today);
  const days = weekDays(monday);
  const rows = weekHabits(profile.habits, days, today);
  const status = new Map(profile.days.map((d) => [d.date, d.day.status]));
  const dayDot = (d: string): WeekDot =>
    d > today
      ? 'future'
      : (status.get(d) ?? (inPause(profile.pauses, d) ? 'paused' : 'empty'));
  // The weeks before the first entry say nothing.
  const past = Array.from({ length: PAST_WEEKS }, (_, i) =>
    addDays(now, -(i + 1) * 7),
  );
  while (
    past.length > 0 &&
    !weekDays(past[past.length - 1]).some((d) => status.has(d))
  )
    past.pop();
  const path = (m: string) => weekPath(username, m, today);

  return (
    <>
      <div className="section-label week-label">
        <span>
          {monday === now
            ? 'THIS WEEK'
            : monday === addDays(now, -7)
              ? 'LAST WEEK'
              : weekName(monday).toUpperCase()}
        </span>
        <span className="week-arrows">
          <Arrow
            dir="left"
            label="Previous week"
            href={
              monday > addDays(now, -WEEKS_BACK * 7)
                ? path(addDays(monday, -7))
                : null
            }
          />
          <Arrow
            dir="right"
            label="Next week"
            href={monday < now ? path(addDays(monday, 7)) : null}
          />
        </span>
      </div>
      {loading ? (
        <div className="group week-card loading">
          <LoadLine />
          <Head />
        </div>
      ) : rows.length === 0 ? (
        <p className="muted hint">No habits to show for this week.</p>
      ) : (
        <div className="group week-card">
          <Head />
          {rows.map((h, i) => {
            const { text, met } = weekCount(h, days, profile.pauses);
            return (
              // biome-ignore lint/suspicious/noArrayIndexKey: two habits can have one name
              <div className="week-row" key={i}>
                <b className="week-name">{h.name}</b>
                <Dots
                  dots={habitDots(h, days, profile.pauses, today)}
                  days={days}
                />
                <span className={met ? 'week-count met' : 'week-count'}>
                  {text}
                </span>
              </div>
            );
          })}
        </div>
      )}
      {past.length > 0 && (
        <>
          <div className="section-label">PAST WEEKS</div>
          <div className="group week-card">
            <Head />
            {past.map((m) => {
              const dots = weekDays(m).map(dayDot);
              return (
                <Link className="week-row" key={m} href={path(m)}>
                  <span className="week-name muted">{weekName(m)}</span>
                  <Dots dots={dots} days={weekDays(m)} />
                  <span className="week-count">
                    {dots.filter((d) => d === 'full').length} green
                  </span>
                </Link>
              );
            })}
          </div>
        </>
      )}
    </>
  );
};
