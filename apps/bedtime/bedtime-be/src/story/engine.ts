import type { CharacterRow, Line, SceneRow, Store, StoryRow } from '../db';
import {
  CADENCE_MAX_SEC,
  CADENCE_MIN_SEC,
  COSTS,
  CUE,
  FIRST_WORDS_MS,
  MAX_REFERENCES,
  STYLES,
  type StorySettings,
} from '../ideas';
import type { MediaStore } from '../media';
import type { Registry } from '../providers/registry';
import {
  type CharacterBrief,
  type Direction,
  ProviderError,
} from '../providers/types';
import { editPrompt, scenePrompt, sheetPrompt } from './prompt';

type SceneView = {
  id: number;
  kind: SceneRow['kind'];
  caption: string;
  image: string;
  audio: string | null;
};

type CharacterView = {
  name: string;
  description: string;
  image: string | null;
};

type StoryEvent =
  | { type: 'heard'; line: Line }
  | { type: 'working'; kind: Direction['kind'] | 'listen' }
  | { type: 'scene'; scene: SceneView }
  | { type: 'character'; character: CharacterView }
  | { type: 'balance'; tokens: number }
  | { type: 'settings'; settings: StorySettings }
  | { type: 'title'; title: string }
  | { type: 'notice'; level: 'info' | 'error'; message: string }
  | { type: 'paused'; reason: 'tokens' }
  | { type: 'beat' };

type Listener = (event: StoryEvent) => void;

type Live = {
  /** The words since the last direction. */
  buffer: string;
  /** When the last direction started (ms). */
  lastStart: number;
  timer: ReturnType<typeof setTimeout> | null;
  busy: Promise<void> | null;
  listeners: Set<Listener>;
};

type EngineOptions = {
  store: Store;
  media: MediaStore;
  registry: Registry;
  log?: {
    warn: (o: object, m: string) => void;
    debug: (o: object, m: string) => void;
  };
  now?: () => number;
};

const DEFAULT_TITLE = 'A new story';

/** Not enough tokens for the next picture. */
class OutOfTokens extends Error {}

/**
 * Makes one story's settings from the stored ones and a change from the
 * page. An unknown provider, style or a wrong type keeps the stored value.
 */
const mergeSettings = (
  current: StorySettings,
  patch: Record<string, unknown>,
  registry: Registry,
): StorySettings => {
  const next = { ...current };
  const flag = (key: 'captions' | 'sound' | 'drift' | 'autoSheets') => {
    if (typeof patch[key] === 'boolean') next[key] = patch[key];
  };
  flag('captions');
  flag('sound');
  flag('drift');
  flag('autoSheets');
  if (
    typeof patch.cadenceSec === 'number' &&
    Number.isFinite(patch.cadenceSec)
  ) {
    next.cadenceSec = Math.min(
      CADENCE_MAX_SEC,
      Math.max(CADENCE_MIN_SEC, Math.round(patch.cadenceSec)),
    );
  }
  if (typeof patch.style === 'string' && patch.style in STYLES) {
    next.style = patch.style as StorySettings['style'];
  }
  const provider = (
    key: 'director' | 'image' | 'audio',
    map: Map<string, unknown>,
  ) => {
    const id = patch[key];
    if (typeof id === 'string' && map.has(id)) next[key] = id;
  };
  provider('director', registry.directors);
  provider('image', registry.images);
  provider('audio', registry.audios);
  const listen = patch.listen;
  if (
    typeof listen === 'string' &&
    (listen === 'typed' ||
      listen === 'browser' ||
      registry.transcribers.has(listen))
  ) {
    next.listen = listen;
  }
  return next;
};

const createEngine = ({
  store,
  media,
  registry,
  log,
  now = Date.now,
}: EngineOptions) => {
  const lives = new Map<string, Live>();

  const live = (storyId: string) => {
    let state = lives.get(storyId);
    if (!state) {
      state = {
        buffer: '',
        lastStart: 0,
        timer: null,
        busy: null,
        listeners: new Set(),
      };
      lives.set(storyId, state);
    }
    return state;
  };

  const emit = (storyId: string, event: StoryEvent) => {
    for (const listener of lives.get(storyId)?.listeners ?? []) listener(event);
  };

  const forget = (storyId: string) => {
    const state = lives.get(storyId);
    if (
      state &&
      !state.listeners.size &&
      !state.busy &&
      !state.buffer &&
      !state.timer
    ) {
      lives.delete(storyId);
    }
  };

  const sceneView = (row: SceneRow): SceneView => ({
    id: row.id,
    kind: row.kind,
    caption: row.caption,
    image: media.path(row.mediaId),
    audio: row.audioMediaId ? media.path(row.audioMediaId) : null,
  });

  const characterView = (
    row: Pick<CharacterRow, 'name' | 'description' | 'mediaId'>,
  ): CharacterView => ({
    name: row.name,
    description: row.description,
    image: row.mediaId ? media.path(row.mediaId) : null,
  });

  /**
   * Takes the tokens, then does the work. When the work fails, the tokens
   * go back. The tokens go first so that two pictures at the same time
   * cannot both use the last token.
   */
  const paid = async <T>(
    story: StoryRow,
    tokens: number,
    reason: string,
    work: () => Promise<T>,
  ) => {
    if (!store.debit(story.userId, tokens, reason, story.id))
      throw new OutOfTokens();
    try {
      return await work();
    } catch (err) {
      if (tokens > 0) store.credit(story.userId, tokens, `refund: ${reason}`);
      throw err;
    }
  };

  const makeSheet = async (
    story: StoryRow,
    character: CharacterBrief,
    previous: CharacterRow | undefined,
  ) => {
    const image =
      registry.images.get(story.settings.image) ??
      [...registry.images.values()][0];
    const style = STYLES[story.settings.style];
    const references = previous?.mediaId
      ? [media.reference(previous.name, previous.mediaId)]
      : [];
    const prompt = references.length
      ? editPrompt(character, style)
      : sheetPrompt(character, style);
    const mediaId = await paid(
      story,
      COSTS.picture,
      'character sheet',
      async () =>
        media.save(
          await image.generate({ prompt, references, purpose: 'sheet' }),
        ),
    );
    // The stored name keeps its first spelling.
    const name = previous?.name ?? character.name;
    store.saveCharacter(story.id, name, character.description, mediaId);
    emit(story.id, {
      type: 'character',
      character: characterView({
        name,
        description: character.description,
        mediaId,
      }),
    });
    return { mediaId, prompt, name };
  };

  const sameName = (a: string, b: string) =>
    a.trim().toLowerCase() === b.trim().toLowerCase();

  /** Does one direction. The return value is the caption of the new scene, or ''. */
  const perform = async (story: StoryRow, direction: Direction) => {
    const { settings } = story;
    const known = store.characters(story.id);
    const find = (name: string) => known.find((c) => sameName(c.name, name));

    if (direction.kind === 'wait') return '';

    if (
      (direction.kind === 'design' || direction.kind === 'edit') &&
      direction.character
    ) {
      const previous = find(direction.character.name);
      const sheet = await makeSheet(story, direction.character, previous);
      const row = store.addScene(
        story.id,
        previous ? 'edit' : 'design',
        direction.caption || `Meet ${sheet.name}`,
        sheet.prompt,
        sheet.mediaId,
        null,
      );
      emit(story.id, { type: 'scene', scene: sceneView(row) });
      return row.caption;
    }

    // A scene. First the characters that the story named for the first time.
    const fresh = direction.newCharacters.filter((c) => !find(c.name));
    if (settings.autoSheets) {
      await Promise.all(fresh.map((c) => makeSheet(story, c, undefined)));
    } else {
      for (const c of fresh)
        store.saveCharacter(story.id, c.name, c.description, null);
    }

    const all = store.characters(story.id);
    const wanted = [
      ...direction.cast,
      ...direction.newCharacters.map((c) => c.name),
    ];
    const cast = all.filter(
      (c) =>
        wanted.some((name) => sameName(name, c.name)) ||
        direction.imagePrompt.toLowerCase().includes(c.name.toLowerCase()),
    );
    const references = cast
      .filter((c) => c.mediaId)
      .slice(0, MAX_REFERENCES)
      .map((c) => media.reference(c.name, c.mediaId as string));
    const prompt = scenePrompt(
      direction.imagePrompt,
      cast,
      STYLES[settings.style],
    );
    const image =
      registry.images.get(settings.image) ?? [...registry.images.values()][0];
    const audio =
      registry.audios.get(settings.audio) ?? [...registry.audios.values()][0];

    const picture = paid(story, COSTS.picture, 'scene', async () =>
      media.save(
        await image.generate({ prompt, references, purpose: 'scene' }),
      ),
    );
    // A sound that fails must not stop the picture.
    const sound =
      settings.sound && direction.sound && audio
        ? paid(story, COSTS.sound, 'sound', async () =>
            media.save(await audio.generate(direction.sound)),
          ).catch((err) => {
            if (err instanceof OutOfTokens) return null;
            log?.warn({ err, story: story.id }, 'the sound failed');
            emit(story.id, {
              type: 'notice',
              level: 'info',
              message: 'The sound for this scene failed.',
            });
            return null;
          })
        : Promise.resolve(null);
    const [mediaId, audioMediaId] = await Promise.all([picture, sound]);
    const row = store.addScene(
      story.id,
      'scene',
      direction.caption,
      prompt,
      mediaId,
      audioMediaId,
    );
    emit(story.id, { type: 'scene', scene: sceneView(row) });
    return row.caption;
  };

  /** One turn: the director reads `heard`, and the engine does the direction. */
  const turn = async (storyId: string, heard: string) => {
    const story = store.story(storyId);
    if (!story) return;
    try {
      if (store.balance(story.userId) < COSTS.picture) throw new OutOfTokens();
      emit(storyId, { type: 'working', kind: 'listen' });
      const director =
        registry.directors.get(story.settings.director) ??
        [...registry.directors.values()][0];
      const direction = await director.direct({
        style: STYLES[story.settings.style],
        characters: store
          .characters(storyId)
          .map(({ name, description }) => ({ name, description })),
        summary: story.summary,
        recentCaptions: store
          .scenes(storyId)
          .slice(-4)
          .map((s) => s.caption),
        heard,
      });
      log?.debug(
        { story: storyId, kind: direction.kind, caption: direction.caption },
        'direction',
      );
      if (direction.kind !== 'wait')
        emit(storyId, { type: 'working', kind: direction.kind });
      const caption = await perform(story, direction);
      if (caption) {
        const title = story.title === DEFAULT_TITLE ? caption : story.title;
        store.saveStoryProgress(
          storyId,
          direction.summary || story.summary,
          title,
        );
        if (title !== story.title) emit(storyId, { type: 'title', title });
      }
    } catch (err) {
      if (err instanceof OutOfTokens) {
        emit(storyId, { type: 'paused', reason: 'tokens' });
      } else {
        const message =
          err instanceof ProviderError
            ? err.message
            : 'The picture failed. The story continues.';
        log?.warn({ err, story: storyId }, 'the turn failed');
        emit(storyId, { type: 'notice', level: 'error', message });
      }
    } finally {
      emit(storyId, { type: 'balance', tokens: store.balance(story.userId) });
    }
  };

  const schedule = (storyId: string, cue: boolean) => {
    const state = live(storyId);
    if (state.busy || !state.buffer.trim()) return;
    const story = store.story(storyId);
    if (!story) return;
    const due = state.lastStart + story.settings.cadenceSec * 1000 - now();
    const delay = cue ? 0 : Math.max(due, state.lastStart ? 0 : FIRST_WORDS_MS);
    if (state.timer) {
      if (!cue) return;
      clearTimeout(state.timer);
    }
    state.timer = setTimeout(() => {
      state.timer = null;
      run(storyId);
    }, delay);
  };

  const run = (storyId: string) => {
    const state = live(storyId);
    if (state.busy) return;
    const heard = state.buffer.trim();
    if (!heard) return;
    state.buffer = '';
    state.lastStart = now();
    state.busy = turn(storyId, heard).finally(() => {
      state.busy = null;
      // Words that came during the turn get the next picture.
      schedule(storyId, CUE.test(state.buffer));
      forget(storyId);
    });
  };

  return {
    mergeSettings: (current: StorySettings, patch: Record<string, unknown>) =>
      mergeSettings(current, patch, registry),
    /** The words of the storyteller. Returns the line that the story keeps. */
    say: (storyId: string, text: string): Line | null => {
      const words = text.replace(/\s+/g, ' ').trim().slice(0, 2000);
      if (!words) return null;
      const line = store.addLine(storyId, words);
      const state = live(storyId);
      // The buffer keeps the most recent words when a turn takes a long time.
      state.buffer = `${state.buffer} ${words}`.trim().slice(-4000);
      emit(storyId, { type: 'heard', line });
      schedule(storyId, CUE.test(words));
      return line;
    },
    emit,
    subscribe: (storyId: string, listener: Listener) => {
      live(storyId).listeners.add(listener);
      return () => {
        lives.get(storyId)?.listeners.delete(listener);
        forget(storyId);
      };
    },
    /** Makes the picture for the waiting words now. The tests use it. */
    flush: async (storyId: string) => {
      const state = lives.get(storyId);
      if (!state) return;
      if (state.timer) {
        clearTimeout(state.timer);
        state.timer = null;
      }
      while (state.busy || state.buffer.trim()) {
        if (!state.busy) run(storyId);
        await state.busy;
        if (state.timer) {
          clearTimeout(state.timer);
          state.timer = null;
        }
      }
      forget(storyId);
    },
    sceneView,
    characterView,
  };
};

type Engine = ReturnType<typeof createEngine>;

export { createEngine, DEFAULT_TITLE, mergeSettings };
export type { CharacterView, Engine, SceneView, StoryEvent };
