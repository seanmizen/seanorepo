import { describe, expect, test } from 'bun:test';
import { DEFAULT_SETTINGS } from './ideas';
import { ProviderError } from './providers/types';
import type { StoryEvent } from './story/engine';
import { makeBackend } from './test-helpers';

const start = (tokens = 20) => {
  const backend = makeBackend();
  const { user } = backend.store.findOrCreateUser('parent@example.com');
  backend.store.credit(user.id, tokens, 'test');
  const settings = {
    ...DEFAULT_SETTINGS,
    ...backend.registry.defaults,
    listen: 'typed',
  };
  backend.store.addStory('s1', user.id, 'A new story', settings);
  const events: StoryEvent[] = [];
  backend.engine.subscribe('s1', (event) => events.push(event));
  const say = async (text: string) => {
    backend.engine.say('s1', text);
    await backend.engine.flush('s1');
  };
  const svg = async (path: string) => {
    const file = await backend.media.read(path.replace('/api/media/', ''));
    return new TextDecoder().decode(file?.bytes);
  };
  return { ...backend, user, events, say, svg };
};

describe('the story engine', () => {
  test('a design command makes a sheet, shows it, and takes one token', async () => {
    const t = start();
    await t.say("Let's design Mr Bear, a big brown bear with a red scarf");
    const [bear] = t.store.characters('s1');
    expect(bear).toMatchObject({
      name: 'Mr Bear',
      description: 'a big brown bear with a red scarf',
    });
    expect(bear.mediaId).toBeString();
    const scenes = t.store.scenes('s1');
    expect(scenes).toHaveLength(1);
    expect(scenes[0]).toMatchObject({
      kind: 'design',
      caption: 'Meet Mr Bear',
      mediaId: bear.mediaId,
    });
    expect(t.store.balance(t.user.id)).toBe(19);
    expect(t.events.map((e) => e.type)).toContain('character');
    expect(t.store.story('s1')?.title).toBe('Meet Mr Bear');
  });

  test('a scene gets the sheet of each character in it as a reference', async () => {
    const t = start();
    await t.say("Let's design Mr Bear, a big brown bear");
    await t.say("Let's see Mr Bear next to Sir Gallbalot");
    // The story named Sir Gallbalot for the first time: he gets a sheet too.
    const names = t.store.characters('s1').map((c) => c.name);
    expect(names).toEqual(['Mr Bear', 'Sir Gallbalot']);
    const scene = t.store.scenes('s1').at(-1);
    expect(scene?.kind).toBe('scene');
    // The mock scene draws each reference it got as one <image>.
    const picture = await t.svg(`/api/media/${scene?.mediaId}`);
    expect(picture.match(/<image /g)).toHaveLength(2);
    // The sheet of Mr Bear, the sheet of Sir Gallbalot, and the scene: 3 tokens.
    expect(t.store.balance(t.user.id)).toBe(17);
  });

  test('an edit makes a new sheet from the old sheet, and later scenes use the new sheet', async () => {
    const t = start();
    await t.say("Let's design Mr Bear, a big brown bear");
    const before = t.store.characters('s1')[0];
    await t.say(
      "Let's change what Mr Bear looks like, he has a scar on his nose",
    );
    const after = t.store.characters('s1')[0];
    expect(after.mediaId).not.toBe(before.mediaId);
    expect(after.description).toContain('a big brown bear');
    expect(after.description).toContain('scar on his nose');
    expect(t.store.characters('s1')).toHaveLength(1);
    expect(t.store.scenes('s1').at(-1)?.kind).toBe('edit');

    await t.say('Mr Bear walked to the castle.');
    const scene = t.store.scenes('s1').at(-1);
    const picture = await t.svg(`/api/media/${scene?.mediaId}`);
    const newSheet = Buffer.from(
      (await t.media.read(after.mediaId as string))?.bytes ?? [],
    ).toString('base64');
    expect(picture).toContain(newSheet);
  });

  test('with autoSheets off, a new character gets no sheet and costs no token', async () => {
    const t = start();
    const story = t.store.story('s1');
    if (!story) throw new Error('no story');
    t.store.saveSettings('s1', { ...story.settings, autoSheets: false });
    await t.say('Sir Gallbalot rode over the hill.');
    expect(t.store.characters('s1')).toMatchObject([
      { name: 'Sir Gallbalot', mediaId: null },
    ]);
    expect(t.store.balance(t.user.id)).toBe(19);
  });

  test('sound on: a scene with a sound gets an audio file', async () => {
    const t = start();
    const story = t.store.story('s1');
    if (!story) throw new Error('no story');
    t.store.saveSettings('s1', { ...story.settings, sound: true });
    await t.say('The little boat sailed over the sea.');
    const scene = t.store.scenes('s1')[0];
    expect(scene.audioMediaId).toBeString();
    expect(
      (await t.media.read(scene.audioMediaId as string))?.contentType,
    ).toBe('audio/wav');
  });

  test('no tokens: the story pauses and makes nothing', async () => {
    const t = start(0);
    await t.say('The little boat sailed over the sea.');
    expect(t.store.scenes('s1')).toHaveLength(0);
    expect(t.events).toContainEqual({ type: 'paused', reason: 'tokens' });
  });

  test('the last token makes one picture, not two', async () => {
    const t = start(1);
    // A new character and a scene need 2 tokens. The sheet takes the token.
    await t.say("Let's see Sir Gallbalot on his horse");
    expect(t.store.balance(t.user.id)).toBe(0);
    expect(t.store.scenes('s1')).toHaveLength(0);
    expect(t.events).toContainEqual({ type: 'paused', reason: 'tokens' });
  });

  test('a picture that fails gives the token back and tells the page', async () => {
    const t = start();
    const image = t.registry.images.get('mock');
    if (!image) throw new Error('no mock image');
    // The mock is one object for all the tests, so the test puts it back.
    const generate = image.generate;
    image.generate = async () => {
      throw new ProviderError('The image provider answered 500.');
    };
    try {
      await t.say('The little boat sailed over the sea.');
    } finally {
      image.generate = generate;
    }
    expect(t.store.balance(t.user.id)).toBe(20);
    expect(t.events).toContainEqual({
      type: 'notice',
      level: 'error',
      message: 'The image provider answered 500.',
    });
  });

  test('words that come while a picture is in work go into the next picture', async () => {
    const t = start();
    t.engine.say('s1', 'Mr Bear set off.');
    const done = t.engine.flush('s1');
    t.engine.say('s1', 'He found a river.');
    await done;
    await t.engine.flush('s1');
    expect(t.store.scenes('s1').map((s) => s.caption)).toEqual([
      'Mr Bear set off',
      'He found a river',
    ]);
  });

  test('settings: a change keeps valid values and ignores the others', () => {
    const t = start();
    const story = t.store.story('s1');
    if (!story) throw new Error('no story');
    const next = t.engine.mergeSettings(story.settings, {
      cadenceSec: 1,
      style: 'crayon',
      captions: false,
      image: 'no-such-provider',
      director: 'mock',
      sound: 'yes',
    });
    expect(next).toMatchObject({
      cadenceSec: 4,
      style: 'crayon',
      captions: false,
      image: 'mock',
      director: 'mock',
      sound: false,
    });
  });
});
