import type { Config } from '../config';
import { anthropicDirector } from './anthropic';
import { falAudio, falImage, falTranscriber } from './fal';
import type { Fetch } from './http';
import { mockAudio, mockDirector, mockImage } from './mock';
import { openaiCompatDirector } from './openai-compat';
import type {
  AudioProvider,
  Director,
  ImageProvider,
  Transcriber,
} from './types';

/**
 * The providers that this server can use. A provider is in the list only
 * when its key is set. The mocks are in the list always, except in
 * production with a real provider for the same part: a customer must not
 * pay a token for a mock picture.
 */
type Registry = {
  directors: Map<string, Director>;
  images: Map<string, ImageProvider>;
  audios: Map<string, AudioProvider>;
  transcribers: Map<string, Transcriber>;
  /** The provider of a new story for each part. */
  defaults: { director: string; image: string; audio: string; listen: string };
};

const byId = <T extends { id: string }>(items: T[]) =>
  new Map(items.map((item) => [item.id, item]));

const buildRegistry = (config: Config, fetcher: Fetch = fetch): Registry => {
  const real = {
    directors: [
      ...(config.anthropic.apiKey
        ? [anthropicDirector(config.anthropic, fetcher)]
        : []),
      ...(config.openaiCompat.baseUrl && config.openaiCompat.model
        ? [openaiCompatDirector(config.openaiCompat, fetcher)]
        : []),
    ],
    images: config.fal.key ? [falImage(config.fal, fetcher)] : [],
    audios: config.fal.key ? [falAudio(config.fal, fetcher)] : [],
    transcribers: config.fal.key ? [falTranscriber(config.fal, fetcher)] : [],
  };
  const withMock = <T>(items: T[], mock: T) =>
    config.production && items.length ? items : [...items, mock];

  const directors = byId(withMock(real.directors, mockDirector));
  const images = byId(withMock(real.images, mockImage));
  const audios = byId(withMock(real.audios, mockAudio));
  const transcribers = byId(real.transcribers);

  const pick = (wanted: string, map: Map<string, unknown>) =>
    map.has(wanted) ? wanted : ([...map.keys()][0] ?? '');
  const listen = ['typed', 'browser', ...transcribers.keys()];
  return {
    directors,
    images,
    audios,
    transcribers,
    defaults: {
      director: pick(config.defaults.director, directors),
      image: pick(config.defaults.image, images),
      audio: pick(config.defaults.audio, audios),
      // The page chooses between the browser and typed words when this is ''.
      listen: listen.includes(config.defaults.listen)
        ? config.defaults.listen
        : '',
    },
  };
};

const describe = (registry: Registry) => {
  const list = (map: Map<string, { id: string; label: string }>) =>
    [...map.values()].map(({ id, label }) => ({ id, label }));
  return {
    directors: list(registry.directors),
    images: list(registry.images),
    audios: list(registry.audios),
    listen: [
      { id: 'browser', label: 'Speech recognition of the browser' },
      { id: 'typed', label: 'Typed words' },
      ...list(registry.transcribers),
    ],
  };
};

export { buildRegistry, describe };
export type { Registry };
