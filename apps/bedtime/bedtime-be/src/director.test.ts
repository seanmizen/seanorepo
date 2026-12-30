import { describe, expect, test } from 'bun:test';
import { parseDirection } from './providers/direction';
import { mockDirect } from './providers/mock';

const input = (
  heard: string,
  characters = [{ name: 'Mr Bear', description: 'a big brown bear' }],
) => ({
  style: 'storybook',
  characters,
  summary: '',
  recentCaptions: [],
  heard,
});

describe('the mock director', () => {
  test('a design command makes a character with a name and a look', () => {
    const d = mockDirect(
      input("Let's design Mr Bear, a big brown bear with a red scarf", []),
    );
    expect(d.kind).toBe('design');
    expect(d.character).toEqual({
      name: 'Mr Bear',
      description: 'a big brown bear with a red scarf',
    });
  });

  test('"called" gives the name', () => {
    const d = mockDirect(
      input("let's make a small green dragon called Pip", []),
    );
    expect(d.kind).toBe('design');
    expect(d.character).toEqual({
      name: 'Pip',
      description: 'small green dragon',
    });
  });

  test('a change command edits a known character and keeps the old look', () => {
    const d = mockDirect(
      input("let's change what mr bear looks like, he has a blue hat"),
    );
    expect(d.kind).toBe('edit');
    expect(d.character?.name).toBe('Mr Bear');
    expect(d.character?.description).toContain('a big brown bear');
    expect(d.character?.description).toContain('blue hat');
  });

  test('a wound in the story edits the character', () => {
    const d = mockDirect(
      input('In the battle Mr Bear got a scratch on his cheek.'),
    );
    expect(d.kind).toBe('edit');
    expect(d.character?.description).toContain('a scratch on his cheek');
  });

  test('"let\'s see" is a scene with the known cast and each new name', () => {
    const d = mockDirect(input("Let's see Mr Bear next to Sir Gallbalot"));
    expect(d.kind).toBe('scene');
    expect(d.cast).toEqual(['Mr Bear', 'Sir Gallbalot']);
    expect(d.newCharacters.map((c) => c.name)).toEqual(['Sir Gallbalot']);
    expect(d.imagePrompt).toBe('Mr Bear next to Sir Gallbalot');
  });

  test('story words are a scene with a short caption', () => {
    const d = mockDirect(
      input(
        'Mr Bear walked for a long time. Then the castle lay ahead of him in the mist.',
      ),
    );
    expect(d.kind).toBe('scene');
    expect(d.caption.split(' ').length).toBeLessThanOrEqual(8);
    expect(d.cast).toEqual(['Mr Bear']);
    expect(d.sound).not.toBe('');
  });

  test('a noise is a wait', () => {
    expect(mockDirect(input('um')).kind).toBe('wait');
  });
});

describe('parseDirection', () => {
  test('gives each missing field a safe value', () => {
    const d = parseDirection({
      kind: 'scene',
      caption: 'The castle lies ahead',
    });
    expect(d).toMatchObject({
      kind: 'scene',
      cast: [],
      newCharacters: [],
      sound: '',
      imagePrompt: '',
    });
  });

  test('refuses an unknown kind, and a design with no character', () => {
    expect(() => parseDirection({ kind: 'explode' })).toThrow();
    expect(() => parseDirection({ kind: 'design', caption: 'x' })).toThrow();
    expect(() => parseDirection(null)).toThrow();
  });
});
