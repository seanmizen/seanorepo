/**
 * The ideas: each value here is one decision about how a story runs. Change a
 * default here, or change it for one story from the lab panel on the page
 * (POST /api/stories/:id/settings). Nothing else holds a copy.
 */

/** The look of every picture in a story. The text goes into each image prompt. */
const STYLES = {
  storybook:
    "soft watercolour children's storybook illustration, warm gentle colours, rounded friendly shapes",
  crayon:
    "child's wax crayon drawing on textured paper, bold simple shapes, bright colours",
  papercut:
    'layered paper cut-out diorama, soft shadows between the layers, muted pastel colours',
  claymation:
    'stop-motion clay figures on a handmade miniature set, soft studio light',
  night:
    'calm night-time picture book illustration, deep blues, small warm lights, soft glow',
} as const;

type StyleId = keyof typeof STYLES;

/** One story's settings. The page can change each of them during a story. */
type StorySettings = {
  /** Seconds between two pictures while the storyteller speaks. */
  cadenceSec: number;
  style: StyleId;
  /** Show the caption of each picture. */
  captions: boolean;
  /** Make a sound for each scene. */
  sound: boolean;
  /** Move the picture slowly while it shows (Ken Burns). */
  drift: boolean;
  /** Make a character sheet when the story first names a character. */
  autoSheets: boolean;
  director: string;
  image: string;
  audio: string;
  /** 'typed', 'browser' or the id of a server transcriber. */
  listen: string;
};

const DEFAULT_SETTINGS: Omit<
  StorySettings,
  'director' | 'image' | 'audio' | 'listen'
> = {
  cadenceSec: 10,
  style: 'storybook',
  captions: true,
  sound: false,
  drift: true,
  autoSheets: true,
};

const CADENCE_MIN_SEC = 4;
const CADENCE_MAX_SEC = 60;

/** Tokens for each thing a story makes. A sound comes with its picture. */
const COSTS = { picture: 1, sound: 0 } as const;

/** Tokens a new account gets, so a person can try a story before they pay. */
const WELCOME_TOKENS = 20;

/** The packs on sale. `pence` is the price in GBP pence. */
const PACKS = [
  { id: 'small', tokens: 100, pence: 500, label: '100 pictures' },
  { id: 'medium', tokens: 500, pence: 2000, label: '500 pictures' },
  { id: 'large', tokens: 1500, pence: 5000, label: '1,500 pictures' },
] as const;

type Pack = (typeof PACKS)[number];

/** Character sheets sent with one scene. Image models accept only a few. */
const MAX_REFERENCES = 4;

/** The first picture of a story waits this long for more words. */
const FIRST_WORDS_MS = 2500;

/** Words that ask for a picture now. The engine does not wait for the cadence. */
const CUE = /\blet'?s (?:see|design|create|make|invent|draw|change|give)\b/i;

export {
  CADENCE_MAX_SEC,
  CADENCE_MIN_SEC,
  COSTS,
  DEFAULT_SETTINGS,
  CUE,
  FIRST_WORDS_MS,
  MAX_REFERENCES,
  PACKS,
  STYLES,
  WELCOME_TOKENS,
};
export type { Pack, StorySettings, StyleId };
