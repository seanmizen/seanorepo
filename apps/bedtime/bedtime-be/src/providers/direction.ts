import type { CharacterBrief, Direction } from './types';
import { ProviderError } from './types';

const KINDS = ['scene', 'design', 'edit', 'wait'] as const;

const text = (value: unknown, max: number) =>
  typeof value === 'string' ? value.trim().slice(0, max) : '';

const brief = (value: unknown): CharacterBrief | null => {
  if (!value || typeof value !== 'object') return null;
  const { name, description } = value as Record<string, unknown>;
  const result = { name: text(name, 60), description: text(description, 600) };
  return result.name ? result : null;
};

/**
 * Makes a Direction from the JSON of a model. A model can leave a field out
 * or send a wrong type, so each field gets a safe value. A direction that
 * cannot work (no kind, a `design` with no character) is an error.
 */
const parseDirection = (raw: unknown): Direction => {
  if (!raw || typeof raw !== 'object') {
    throw new ProviderError('The director sent no direction.');
  }
  const value = raw as Record<string, unknown>;
  const kind = KINDS.find((k) => k === value.kind);
  if (!kind) throw new ProviderError('The director sent an unknown kind.');
  const character = brief(value.character) ?? undefined;
  if ((kind === 'design' || kind === 'edit') && !character) {
    throw new ProviderError(`The director sent a ${kind} with no character.`);
  }
  const list = (items: unknown) => (Array.isArray(items) ? items : []);
  return {
    kind,
    caption: text(value.caption, 80),
    imagePrompt: text(value.imagePrompt, 1200),
    cast: list(value.cast)
      .map((name) => text(name, 60))
      .filter(Boolean),
    character,
    newCharacters: list(value.newCharacters)
      .map(brief)
      .filter((c): c is CharacterBrief => c !== null),
    sound: text(value.sound, 200),
    summary: text(value.summary, 1500),
  };
};

/** The JSON Schema of a Direction, for a model that takes a schema. */
const DIRECTION_SCHEMA = {
  type: 'object',
  properties: {
    kind: { type: 'string', enum: [...KINDS] },
    caption: { type: 'string', description: 'At most 8 words.' },
    imagePrompt: {
      type: 'string',
      description:
        'What the picture shows: who, where, what they do, the mood. No style words.',
    },
    cast: {
      type: 'array',
      items: { type: 'string' },
      description: 'Names of the characters in the picture.',
    },
    character: {
      type: 'object',
      properties: {
        name: { type: 'string' },
        description: { type: 'string' },
      },
      required: ['name', 'description'],
      description: 'For design and edit: the full new look of the character.',
    },
    newCharacters: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          name: { type: 'string' },
          description: { type: 'string' },
        },
        required: ['name', 'description'],
      },
      description: 'For scene: characters named for the first time.',
    },
    sound: { type: 'string', description: 'The sound of the scene, or empty.' },
    summary: { type: 'string', description: 'The story so far.' },
  },
  required: [
    'kind',
    'caption',
    'imagePrompt',
    'cast',
    'newCharacters',
    'sound',
    'summary',
  ],
} as const;

export { DIRECTION_SCHEMA, parseDirection };
