import { useState } from 'react';
import {
  type Entry,
  entryParts,
  type Field,
  habitState,
  type Spec,
  type Value,
} from '../habits-be/src/habit';
import { Chevron, HabitIcon, NumberInput, Stepper, Switch } from './habits';

/** The text at the right of a row. `long`: each part of the entry. */
export const entryText = (
  spec: Spec,
  entry: Entry | undefined,
  { long = false, none = 'Not done' } = {},
): string => {
  const state = habitState(spec, entry);
  if (state === 'none') return none;
  if (state === 'rest') return 'Rest day';
  const parts = entryParts(spec, entry);
  return long ? parts.join(', ') : parts[0];
};

const Eye = ({ closed }: { closed: boolean }) => (
  <svg width="22" height="22" viewBox="0 0 24 24" aria-hidden="true">
    <path
      d={`M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7-10-7-10-7zM12 9a3 3 0 1 0 0 6 3 3 0 0 0 0-6z${closed ? 'M4 20L20 4' : ''}`}
      fill="none"
      stroke="currentColor"
      strokeWidth="1.8"
      strokeLinecap="round"
      strokeLinejoin="round"
    />
  </svg>
);

/** A habit with one tick and no more: a tap on the row is the tick. */
const isOneTick = (spec: Spec) =>
  spec.fields.length === 1 && spec.fields[0].kind === 'check' && !spec.rest;

const Input = ({
  field: f,
  name,
  value,
  set,
}: {
  field: Field;
  name: string;
  value: Value | undefined;
  set: (v: Value) => void;
}) => {
  if (f.kind === 'check')
    return (
      <div className="sub-row">
        <span>{f.label}</span>
        <Switch
          on={value === true}
          label={`${name}, ${f.label}`}
          onChange={set}
        />
      </div>
    );
  if (f.kind === 'number') {
    const n = typeof value === 'number' ? value : 0;
    return (
      <div className="sub-row">
        <span>
          {f.label}
          {f.goal !== null && (
            <span className="muted small goal">
              Goal {f.goal} {f.unit}
            </span>
          )}
        </span>
        <Stepper
          value={n}
          unit={f.unit}
          step={f.step}
          label={`${name}, ${f.label}`}
          onChange={set}
        />
      </div>
    );
  }
  const chosen = Array.isArray(value) ? value : [];
  // An option that the user removed later still shows on the old days.
  const options = [...new Set([...f.options, ...chosen])];
  return (
    <fieldset className="chips choice">
      <legend className="caption">{f.label}</legend>
      {options.map((o) => {
        const on = chosen.includes(o);
        return (
          <button
            type="button"
            key={o}
            aria-pressed={on}
            className={on ? 'chip on' : 'chip'}
            onClick={() =>
              set(
                on
                  ? chosen.filter((x) => x !== o)
                  : options.filter((x) => x === o || chosen.includes(x)),
              )
            }
          >
            {o}
          </button>
        );
      })}
    </fieldset>
  );
};

/**
 * One habit of the log: a row that opens. The form of a habit shows it too,
 * so the preview is the real thing (REQ-HABITS-018).
 */
export const HabitRow = ({
  name,
  spec,
  entry,
  note,
  disabled = false,
  startOpen = false,
  onChange,
  hidden = false,
  onHide,
}: {
  name: string;
  spec: Spec;
  entry: Entry | undefined;
  /** For a weekly goal: "2 of 3 days this week". */
  note?: string;
  disabled?: boolean;
  startOpen?: boolean;
  onChange: (change: (e: Entry) => Entry) => void;
  /** Only the words "hidden habit", and nothing of the entry (REQ-HABITS-043). */
  hidden?: boolean;
  /** The eye: hides the habit, or shows it again. */
  onHide?: () => void;
}) => {
  const [open, setOpen] = useState(startOpen);
  const oneTick = isOneTick(spec);
  const state = habitState(spec, entry);
  const extras = spec.fields.filter((f) => f.extra && f.kind === 'number');

  const set = (id: string, value: Value) =>
    onChange((e) => {
      const values = { ...e.values, [id]: value };
      const on = Array.isArray(value) ? value.length > 0 : Boolean(value);
      const extra = spec.fields.find((f) => f.id === id)?.extra;
      // Something done ends the rest day.
      return { rest: on && !extra ? false : e.rest, values };
    });
  const setRest = (rest: boolean) =>
    onChange((e) => {
      if (!rest) return { ...e, rest };
      const extra = spec.fields.filter((f) => f.extra).map((f) => f.id);
      const values = Object.fromEntries(
        Object.entries(e.values).filter(([id]) => extra.includes(id)),
      );
      return { rest, values };
    });

  const eye = onHide && (
    <button
      type="button"
      className="eye"
      aria-label={`${hidden ? 'Show' : 'Hide'} ${name}`}
      onClick={onHide}
    >
      <Eye closed={hidden} />
    </button>
  );
  if (hidden)
    return (
      <div className="row-wrap">
        <div className="row-head">
          <span className="muted hidden-habit">hidden habit</span>
          {eye}
        </div>
      </div>
    );

  return (
    <div className="row-wrap">
      <div className="row-head">
        <button
          type="button"
          className="row"
          disabled={disabled}
          aria-expanded={oneTick ? undefined : open}
          aria-pressed={oneTick ? state === 'done' : undefined}
          onClick={() =>
            oneTick
              ? set(spec.fields[0].id, state !== 'done')
              : setOpen((o) => !o)
          }
        >
          <HabitIcon state={state} />
          <span className="grow name">
            {name}
            {note && <span className="muted small goal">{note}</span>}
          </span>
          <span className="muted value">{entryText(spec, entry)}</span>
          {!oneTick && (
            <span className="chev">
              <Chevron dir={open ? 'down' : 'right'} />
            </span>
          )}
        </button>
        {eye}
      </div>
      {open && !oneTick && (
        <div className="row-body">
          {spec.rest && (
            <div className="sub-row">
              <span>Rest day</span>
              <Switch
                on={entry?.rest ?? false}
                label={`${name}, rest day`}
                onChange={setRest}
              />
            </div>
          )}
          {spec.fields
            .filter((f) => !extras.includes(f))
            .map((f) => (
              <Input
                key={f.id}
                field={f}
                name={name}
                value={entry?.values[f.id]}
                set={(v) => set(f.id, v)}
              />
            ))}
          {extras.length > 0 && (
            <>
              <span className="caption">Optional</span>
              <div className="lifts">
                {extras.map((f) => {
                  const v = entry?.values[f.id];
                  return (
                    <div className="lift" key={f.id}>
                      {f.label}
                      <span className="lift-box">
                        <NumberInput
                          label={`${name}, ${f.label}`}
                          placeholder="–"
                          value={typeof v === 'number' ? v : null}
                          onChange={(n) => set(f.id, n ?? 0)}
                        />
                        <span className="muted">
                          {f.kind === 'number' && f.unit}
                        </span>
                      </span>
                    </div>
                  );
                })}
              </div>
            </>
          )}
        </div>
      )}
    </div>
  );
};
