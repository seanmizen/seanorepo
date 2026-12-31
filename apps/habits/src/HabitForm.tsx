import { useEffect, useRef, useState } from 'react';
import {
  emptyEntry,
  type Field,
  habitState,
  LIMITS,
  parseName,
  parseSpec,
  type Role,
  type Spec,
} from '../habits-be/src/habit';
import { changeHabit, createHabit, type Habit, type HabitInput } from './api';
import { HabitRow } from './HabitRow';
import { NumberInput, Segments, Switch } from './habits';
import { SaveBox } from './loaders';
import { useFind } from './me';
import { NewVaultNote, VaultGate } from './PrivatePage';
import { go, Link, stateText } from './route';
import {
  changePrivate,
  confirmOpen,
  createPrivate,
  makeOpen,
  makePrivate,
  saveOrder,
} from './sealed';
import { LeaveSheet, useUnsaved } from './unsaved';
import { useHabits } from './useHabits';
import { useVault } from './useVault';
import { goalText } from './week';

/** An id that no other field had: an old entry can still have its value. */
const newId = () => `f${Math.random().toString(36).slice(2, 10)}`;

const tick = (label: string): Field => ({
  id: newId(),
  label,
  kind: 'check',
  extra: false,
});
const number = (
  label: string,
  unit: string,
  step: number,
  goal: number | null = null,
): Field => ({
  id: newId(),
  label,
  kind: 'number',
  unit,
  step,
  goal,
  extra: false,
});
const choice = (): Field => ({
  id: newId(),
  label: 'Type',
  kind: 'choice',
  options: [],
  extra: false,
});

/** How long the tick on the button shows. */
const TICK_MS = 600;

type Kind = 'tick' | 'twice' | 'time' | 'amount' | 'list';

/** What the user can log. The first question of the form. */
const KINDS: {
  kind: Kind;
  name: string;
  example: string;
  make: () => Field[];
}[] = [
  {
    kind: 'tick',
    name: 'Did it',
    example: 'Make the bed',
    make: () => [tick('Done')],
  },
  {
    kind: 'twice',
    name: 'More than once a day',
    example: 'Floss, morning and evening',
    make: () => [tick('Morning'), tick('Evening')],
  },
  {
    kind: 'time',
    name: 'Time',
    example: 'Guitar, 20 min',
    make: () => [number('Time', 'min', 10)],
  },
  {
    kind: 'amount',
    name: 'Amount',
    example: 'Run 5 km, 2 scoops, 20 pages',
    make: () => [number('Amount', 'times', 1)],
  },
  {
    kind: 'list',
    name: 'Pick from a list',
    example: 'Gym: Legs, Push, Pull',
    make: () => [choice()],
  },
];

/** The first guess from the name. The user can change it. */
const GUESSES: [RegExp, Kind, (() => Field[])?][] = [
  [
    /\b(run|jog|walk|hike|cycl|bike|swim|row)/i,
    'amount',
    () => [number('Distance', 'km', 0.5)],
  ],
  [/\bread/i, 'amount', () => [number('Pages', 'pages', 5)]],
  [/\bwater\b|\bhydrat/i, 'amount', () => [number('Water', 'glasses', 1, 8)]],
  [/\bsteps?\b/i, 'amount', () => [number('Steps', 'steps', 1000, 10000)]],
  [
    /\b(press|push)-?ups?\b|\bpull-?ups?\b|\bsquats?\b/i,
    'amount',
    () => [number('Reps', 'reps', 5)],
  ],
  [/\bsleep/i, 'amount', () => [number('Sleep', 'hours', 0.5, 8)]],
  [/\b(floss|teeth|minoxidil|moisturi|skincare)/i, 'twice'],
  [
    /\b(guitar|piano|sing|practi|medit|yoga|stretch|study|draw|write|language)/i,
    'time',
  ],
];

const guess = (name: string) => {
  const hit = GUESSES.find(([re]) => re.test(name));
  const kind = hit?.[1] ?? 'tick';
  const make = hit?.[2] ?? KINDS.find((k) => k.kind === kind)?.make;
  return { kind, fields: make?.() ?? [] };
};

const EACH: Record<Field['kind'], string> = {
  check: 'Tick',
  number: 'Number',
  choice: 'List',
};

/** The options of a list: chips, and a box to add one. */
const Options = ({
  options,
  onChange,
  onTyping,
}: {
  options: string[];
  onChange: (o: string[]) => void;
  /** The box has a text that is not an option yet. */
  onTyping: (typing: boolean) => void;
}) => {
  const [text, setText] = useState('');
  const typing = text.trim() !== '';
  useEffect(() => {
    onTyping(typing);
    return () => onTyping(false);
  }, [typing, onTyping]);
  const add = () => {
    // "Legs, Push, Pull" adds three.
    const more = text
      .split(',')
      .map((o) => o.trim().slice(0, LIMITS.option))
      .filter(Boolean);
    onChange([...new Set([...options, ...more])].slice(0, LIMITS.options));
    setText('');
  };
  return (
    <>
      {options.length > 0 && (
        <div className="chips">
          {options.map((o) => (
            <button
              type="button"
              className="chip"
              key={o}
              aria-label={`Remove ${o}`}
              onClick={() => onChange(options.filter((x) => x !== o))}
            >
              {o} ×
            </button>
          ))}
        </div>
      )}
      <form
        className="sub-row"
        onSubmit={(e) => {
          e.preventDefault();
          add();
        }}
      >
        <input
          className="text"
          aria-label="New option"
          placeholder="Legs, Push, Pull"
          value={text}
          onChange={(e) => setText(e.target.value)}
          onBlur={add}
        />
        <button type="submit" className="pill" disabled={!text.trim()}>
          Add
        </button>
      </form>
    </>
  );
};

/** One thing to log. */
const FieldCard = ({
  field: f,
  alone,
  onChange,
  onRemove,
  onTyping,
}: {
  field: Field;
  alone: boolean;
  onChange: (f: Field) => void;
  onRemove: () => void;
  onTyping: (typing: boolean) => void;
}) => (
  <div className="group form thing">
    <label className="sub-row">
      <span>{EACH[f.kind]}</span>
      <input
        className="text end"
        aria-label={`Name of the ${EACH[f.kind].toLowerCase()}`}
        maxLength={LIMITS.label}
        placeholder="Name"
        value={f.label}
        onChange={(e) => onChange({ ...f, label: e.target.value })}
      />
    </label>
    {f.kind === 'number' && (
      <>
        <label className="sub-row">
          <span>Unit</span>
          <input
            className="text end"
            maxLength={LIMITS.unit}
            placeholder="km, pages, min…"
            autoCapitalize="none"
            value={f.unit}
            onChange={(e) => onChange({ ...f, unit: e.target.value })}
          />
        </label>
        <div className="sub-row">
          <span>Each tap adds</span>
          <span className="muted stepper-value">
            <NumberInput
              label={`${f.label}: each tap adds`}
              value={f.step || null}
              onChange={(v) => onChange({ ...f, step: v ?? 0 })}
            />
            {f.unit}
          </span>
        </div>
        <div className="sub-row">
          <span>
            Daily goal
            <span className="muted small goal">Yellow until you reach it</span>
          </span>
          <span className="muted stepper-value">
            <NumberInput
              label={`${f.label}: daily goal`}
              placeholder="None"
              value={f.goal}
              onChange={(v) => onChange({ ...f, goal: v || null })}
            />
            {f.goal !== null && f.unit}
          </span>
        </div>
      </>
    )}
    {f.kind === 'choice' && (
      <Options
        options={f.options}
        onChange={(options) => onChange({ ...f, options })}
        onTyping={onTyping}
      />
    )}
    {!alone && (
      <>
        <div className="sub-row">
          <span>
            Optional
            <span className="muted small goal">
              Does not count towards done
            </span>
          </span>
          <Switch
            on={f.extra}
            label={`${f.label}: optional`}
            onChange={(extra) => onChange({ ...f, extra })}
          />
        </div>
        <button type="button" className="sub-row red" onClick={onRemove}>
          Remove {f.label || 'this'}
        </button>
      </>
    )}
  </div>
);

const ROLE_TEXT: { role: Role; name: string; text: string }[] = [
  {
    role: 'needed',
    name: 'Needed',
    text: 'To get a green day, do this or log a rest day.',
  },
  {
    role: 'either',
    name: 'One of a set',
    text: 'A green day needs one or more of the habits in the set.',
  },
  { role: 'bonus', name: 'Bonus', text: 'You can get a green day without it.' },
];

/**
 * The form that makes or changes a habit (REQ-HABITS-018). The preview is
 * the real row of the log. Try it: it saves nothing.
 */
const HabitForm = ({
  habit,
  firstName = '',
}: {
  habit?: Habit;
  firstName?: string;
}) => {
  const { habits, order, refresh, flush } = useHabits();
  const { state } = useVault();
  const { findBy } = useFind();
  const [name, setName] = useState(habit?.name ?? firstName);
  const [start] = useState(() => guess(firstName));
  const [kind, setKind] = useState<Kind>(start.kind);
  const [spec, setSpec] = useState<Spec>(
    habit?.spec ?? { fields: start.fields, need: 'all', rest: false },
  );
  const [role, setRole] = useState<Role>(habit?.role ?? 'needed');
  const [isPrivate, setPrivate] = useState(habit?.private ?? false);
  const [share, setShare] = useState(
    Boolean(habit?.shared?.mine && habit.shared.listed),
  );
  const [entry, setEntry] = useState(emptyEntry);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);
  const here = useRef(true);
  useEffect(() => {
    here.current = true;
    return () => {
      here.current = false;
    };
  }, []);
  // After the user changes the fields, the name does not change them.
  const touched = useRef(Boolean(habit));

  const setFields = (fields: Field[]) => {
    touched.current = true;
    setSpec((s) => ({ ...s, fields }));
  };
  const rename = (next: string) => {
    setName(next);
    if (touched.current) return;
    const g = guess(next);
    if (g.kind === kind && g.fields[0].label === spec.fields[0].label) return;
    setKind(g.kind);
    setSpec((s) => ({ ...s, fields: g.fields }));
    setEntry(emptyEntry());
  };

  const { fields } = spec;
  const counting = fields.filter((f) => !f.extra);
  const checked = parseSpec(spec);
  const problem = !parseName(name)
    ? 'Give the habit a name.'
    : typeof checked === 'string'
      ? checked
      : '';
  const set = habits.filter(
    (h) =>
      h.role === 'either' &&
      !h.spec.week &&
      h.removedOn === null &&
      h.slug !== habit?.slug,
  );
  // A copy of the habit of another person does not go on the list again.
  const canShare =
    !isPrivate && !habit?.from && (!habit?.shared || habit.shared.mine);
  // A private habit from before the encryption can stay as it is.
  const needsKey =
    (isPrivate && !(habit?.private && habit.sealed === null)) ||
    Boolean(habit?.sealed);

  // Any change since the page opened, and a half-typed option.
  const [typing, setTyping] = useState(false);
  const now = JSON.stringify([name.trim(), spec, role, isPrivate, share]);
  const [first] = useState(now);
  const dirty = typing || now !== first;
  const back = habit ? '/log/edit' : '/log/add';
  const { leave, stay, release } = useUnsaved(dirty, back);

  const save = async (then: () => void) => {
    if (problem || typeof checked === 'string') {
      setError(problem);
      return;
    }
    const body: HabitInput = {
      name,
      spec: checked,
      role,
      private: isPrivate,
      share: canShare && share,
    };
    if (habit?.sealed && !isPrivate && !confirmOpen(name)) return;
    setBusy(true);
    try {
      if (needsKey && state.status !== 'open')
        throw new Error(
          state.status === 'none'
            ? 'Set up private habits first.'
            : 'Unlock your private habits first.',
        );
      const open = state.status === 'open' ? state : null;
      if (!(await flush()))
        throw new Error('A change in the log is not saved yet. Try again.');
      let slug = habit?.slug;
      if (!open || (!isPrivate && !habit?.sealed)) {
        if (habit) await changeHabit(habit.slug, body);
        else await createHabit(body);
      } else if (!habit) slug = await createPrivate(open, body);
      else if (!habit.sealed) slug = await makePrivate(open, habit, body);
      else if (isPrivate) await changePrivate(open, habit, body);
      else slug = await makeOpen(open, habit, body);
      // The habit keeps its place with its new slug. A new one goes last.
      if (slug && slug !== habit?.slug) {
        const next = slug;
        await saveOrder(
          open,
          habit
            ? order.map((x) => (x === habit.slug ? next : x))
            : [...order, next],
        ).catch(() => undefined);
      }
      // The user sees the tick, then the page goes on.
      release();
      setSaved(true);
      await new Promise((r) => setTimeout(r, TICK_MS));
      const stayed = here.current;
      await refresh();
      if (stayed) then();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Not saved. Try again.');
      setBusy(false);
    }
  };
  const latest = useRef(save);
  latest.current = save;
  /** First the keyboard closes, and that adds a half-typed option. */
  const press = (then: () => void) => {
    if (document.activeElement instanceof HTMLElement)
      document.activeElement.blur();
    setTimeout(() => latest.current(then));
  };

  return (
    <main className="page">
      <Link className="link back" href={back}>
        ‹ {habit ? 'Edit habits' : 'Add a habit'}
      </Link>
      <header className="head">
        <h1>{habit ? 'Edit habit' : 'New habit'}</h1>
      </header>

      <div className="group form">
        <input
          className="text big"
          aria-label="Name of the habit"
          placeholder="Name, for example Cold shower"
          maxLength={LIMITS.name}
          value={name}
          onChange={(e) => rename(e.target.value)}
        />
      </div>

      {!habit && (
        <>
          <div className="section-label">WHAT DO YOU LOG?</div>
          <div className="group">
            {KINDS.map((k) => (
              <button
                type="button"
                className="row-wrap pick"
                key={k.kind}
                aria-pressed={kind === k.kind}
                onClick={() => {
                  setKind(k.kind);
                  setFields(k.make());
                  setEntry(emptyEntry());
                }}
              >
                <span className="grow">
                  {k.name}
                  <span className="muted small">{k.example}</span>
                </span>
                <span className="tick" aria-hidden="true">
                  {kind === k.kind && '✓'}
                </span>
              </button>
            ))}
          </div>
        </>
      )}

      <div className="section-label">TRY IT</div>
      <div className="group preview">
        <HabitRow
          name={name.trim() || 'Your habit'}
          spec={spec}
          entry={entry}
          note={
            spec.week
              ? goalText(
                  habitState(spec, entry) === 'done' ? 1 : 0,
                  spec.week,
                  true,
                )
              : undefined
          }
          startOpen
          onChange={(change) => setEntry(change)}
        />
      </div>
      <p className="footnote">
        This is how it will look in your log. Try it out. Your taps here aren’t
        saved.
      </p>

      <div className="section-label">DETAILS</div>
      {fields.map((f) => (
        <FieldCard
          key={f.id}
          field={f}
          alone={fields.length === 1}
          onChange={(next) =>
            setFields(fields.map((x) => (x.id === f.id ? next : x)))
          }
          onRemove={() => setFields(fields.filter((x) => x.id !== f.id))}
          onTyping={setTyping}
        />
      ))}
      {fields.length < LIMITS.fields && (
        <div className="chips more">
          <span className="muted small">Also log:</span>
          <button
            type="button"
            className="chip"
            onClick={() => setFields([...fields, tick('')])}
          >
            + Tick
          </button>
          <button
            type="button"
            className="chip"
            onClick={() => setFields([...fields, number('', '', 1)])}
          >
            + Number
          </button>
          <button
            type="button"
            className="chip"
            onClick={() => setFields([...fields, choice()])}
          >
            + List
          </button>
        </div>
      )}

      <div className="group form">
        {counting.length > 1 && (
          <div className="sub-row">
            <span>Done when</span>
            <Segments
              label="Done when"
              value={spec.need}
              options={[
                { value: 'all', label: 'All are done' },
                { value: 'any', label: 'Any is done' },
              ]}
              onChange={(need) => {
                touched.current = true;
                setSpec((s) => ({ ...s, need }));
              }}
            />
          </div>
        )}
        <div className="sub-row">
          <span>
            Rest days
            <span className="muted small goal">
              You can log “I chose not to today”
            </span>
          </span>
          <Switch
            on={spec.rest}
            label="Rest days"
            onChange={(rest) => setSpec((s) => ({ ...s, rest }))}
          />
        </div>
      </div>

      <div className="section-label">HOW OFTEN?</div>
      <div className="group">
        {[
          {
            on: !spec.week,
            name: 'Every day',
            text: 'You choose below if a green day needs it.',
            week: undefined,
          },
          {
            on: Boolean(spec.week),
            name: 'Some days each week',
            text: 'Any days you like, from Monday to Sunday. You can get a green day without it.',
            week: spec.week ?? 3,
          },
        ].map((o) => (
          <button
            type="button"
            className="row-wrap pick"
            key={o.name}
            aria-pressed={o.on}
            onClick={() => setSpec((s) => ({ ...s, week: o.week }))}
          >
            <span className="grow">
              {o.name}
              <span className="muted small">{o.text}</span>
            </span>
            <span className="tick" aria-hidden="true">
              {o.on && '✓'}
            </span>
          </button>
        ))}
        {spec.week && (
          <div className="sub-row week-goal">
            <span>Days a week</span>
            <Segments
              label="Days a week"
              value={String(spec.week)}
              options={Array.from({ length: LIMITS.week }, (_, i) => ({
                value: String(i + 1),
                label: String(i + 1),
              }))}
              onChange={(n) => setSpec((s) => ({ ...s, week: Number(n) }))}
            />
          </div>
        )}
      </div>

      {!spec.week && (
        <>
          <div className="section-label">FOR A GREEN DAY</div>
          <div className="group">
            {ROLE_TEXT.map((r) => (
              <button
                type="button"
                className="row-wrap pick"
                key={r.role}
                aria-pressed={role === r.role}
                onClick={() => setRole(r.role)}
              >
                <span className="grow">
                  {r.name}
                  <span className="muted small">
                    {r.text}
                    {r.role === 'either' &&
                      set.length > 0 &&
                      ` Now in it: ${set.map((h) => h.name).join(', ')}.`}
                  </span>
                </span>
                <span className="tick" aria-hidden="true">
                  {role === r.role && '✓'}
                </span>
              </button>
            ))}
          </div>
        </>
      )}

      <div className="section-label">WHO SEES IT</div>
      <div className="group form">
        <div className="sub-row">
          <span>
            Private
            <span className="muted small goal">Only you can read it.</span>
          </span>
          <Switch on={isPrivate} label="Private" onChange={setPrivate} />
        </div>
        {canShare && (
          <div className="sub-row">
            <span>
              Let others use this habit
              <span className="muted small goal">
                Other people can add this habit, but can’t see your log.{' '}
                {findBy === 'everyone'
                  ? 'They’ll see your username.'
                  : 'They won’t see your username, because of your setting “Who can find me”.'}
              </span>
            </span>
            <Switch
              on={share}
              label="Let others use this habit"
              onChange={setShare}
            />
          </div>
        )}
      </div>

      {isPrivate && needsKey && <VaultGate />}
      <NewVaultNote />

      <div className="save-bar">
        {error && (
          <p className="error small hint" role="alert">
            {error}
          </p>
        )}
        <button
          type="button"
          className={busy ? 'btn working' : 'btn'}
          disabled={busy || (Boolean(habit) && !dirty)}
          onClick={() => press(() => go(habit ? '/log/edit' : '/log'))}
        >
          {busy ? (
            <SaveBox
              done={saved}
              busyText={habit ? 'Saving…' : 'Adding…'}
              doneText={habit ? 'Saved' : 'Added'}
            />
          ) : habit ? (
            'Save'
          ) : (
            'Add to my log'
          )}
        </button>
      </div>
      {leave && (
        <LeaveSheet
          title={habit ? 'Save your changes?' : 'Add this habit?'}
          text={
            habit
              ? `You changed ${habit.name}, but didn’t save it.`
              : 'You started a new habit, but didn’t add it to your log.'
          }
          save={{
            text: habit ? 'Save' : 'Add to my log',
            onSave: () => {
              stay();
              press(leave);
            },
          }}
          leaveText={habit ? 'Discard changes' : 'Discard habit'}
          onLeave={leave}
          onStay={stay}
        />
      )}
    </main>
  );
};

/** /log/new. The name from the search is in the state of the page (go()). */
export const NewHabitPage = () => (
  <HabitForm firstName={stateText('name').slice(0, LIMITS.name)} />
);

/** /log/edit/<slug> */
export const EditHabitPage = ({ slug }: { slug: string }) => {
  const { habits } = useHabits();
  const habit = habits.find((h) => h.slug === slug && h.removedOn === null);
  if (habit) return <HabitForm habit={habit} />;
  return (
    <main className="page">
      <header className="head">
        <h1>Not found</h1>
      </header>
      <p className="muted hint">You have no habit at this address.</p>
      <Link className="link" href="/log/edit">
        See your habits
      </Link>
    </main>
  );
};
