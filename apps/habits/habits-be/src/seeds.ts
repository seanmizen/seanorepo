import type { Field, Role, Spec } from './habit';

/** The habits that come with the app, and the seven from before REQ-HABITS-017. */

const check = (id: string, label: string): Field => ({
  id,
  label,
  kind: 'check',
  extra: false,
});

const number = (
  id: string,
  label: string,
  unit: string,
  step: number,
  extra = false,
): Field => ({ id, label, kind: 'number', unit, step, goal: null, extra });

const twice: Spec = {
  fields: [check('am', 'Morning'), check('pm', 'Evening')],
  need: 'all',
  rest: false,
};

const gym: Spec = {
  fields: [
    number('time', 'Time', 'min', 15),
    {
      id: 'groups',
      label: 'Focus',
      kind: 'choice',
      options: ['Chest', 'Core', 'Push', 'Pull', 'Legs', 'CrossFit'],
      extra: false,
    },
    number('bench', 'Bench 1RM', 'kg', 2.5, true),
    number('squat', 'Squat 1RM', 'kg', 2.5, true),
    number('deadlift', 'Deadlift 1RM', 'kg', 2.5, true),
  ],
  need: 'any',
  rest: true,
};

const run: Spec = {
  fields: [number('distance', 'Distance', 'km', 0.5)],
  need: 'all',
  rest: true,
};

const practice: Spec = {
  fields: [number('time', 'Time', 'min', 10)],
  need: 'all',
  rest: false,
};

/** The public habits at the start (REQ-HABITS-019). */
const PUBLIC_SEEDS: { key: string; name: string; spec: Spec }[] = [
  { key: 'gym', name: 'Gym', spec: gym },
  { key: 'run', name: 'Running', spec: run },
  { key: 'floss', name: 'Flossing', spec: twice },
];

/**
 * The seven habits of a user from before REQ-HABITS-017, in the old order.
 * The private ones are the ones that followers did not see (REQ-HABITS-008).
 */
const LEGACY_HABITS: {
  slug: string;
  name: string;
  spec: Spec;
  role: Role;
  private: boolean;
  seed: string | null;
}[] = [
  {
    slug: 'gym',
    name: 'Gym',
    spec: gym,
    role: 'either',
    private: false,
    seed: 'gym',
  },
  {
    slug: 'run',
    name: 'Run',
    spec: run,
    role: 'either',
    private: false,
    seed: 'run',
  },
  {
    slug: 'minoxidil',
    name: 'Minoxidil',
    spec: twice,
    role: 'needed',
    private: true,
    seed: null,
  },
  {
    slug: 'floss',
    name: 'Flossing',
    spec: twice,
    role: 'needed',
    private: true,
    seed: 'floss',
  },
  {
    slug: 'creatine',
    name: 'Creatine',
    spec: {
      fields: [number('scoops', 'Scoops', 'scoops', 1)],
      need: 'all',
      rest: false,
    },
    role: 'needed',
    private: true,
    seed: null,
  },
  {
    slug: 'guitar',
    name: 'Guitar',
    spec: practice,
    role: 'bonus',
    private: false,
    seed: null,
  },
  {
    slug: 'singing',
    name: 'Singing',
    spec: practice,
    role: 'bonus',
    private: false,
    seed: null,
  },
];

export { LEGACY_HABITS, PUBLIC_SEEDS };
