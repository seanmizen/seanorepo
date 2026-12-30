import type { Config } from '../config';
import { download, type Fetch, postJson } from './http';
import {
  type AudioProvider,
  type ImageProvider,
  ProviderError,
  type Transcriber,
} from './types';

/**
 * The fal providers: pictures, sounds and speech-to-text with one key.
 * Each calls the synchronous endpoint `https://fal.run/<model id>`.
 *
 * FAL_IMAGE_MODEL makes a picture from text. FAL_IMAGE_EDIT_MODEL makes a
 * picture from text and reference pictures (`image_urls`): the engine uses
 * it for each picture that has a character sheet. To try another model,
 * change the model id. FAL_IMAGE_EXTRA and FAL_IMAGE_EDIT_EXTRA hold the
 * fields that only one model knows.
 *
 * The fal pages say that a file input is a URL that fal can fetch. So in
 * production the references are media URLs of this site. With a PUBLIC_URL
 * on localhost fal cannot fetch them, and the provider sends data URIs. The
 * fal pages do not say that each model accepts a data URI.
 */
type FalConfig = Config['fal'];

const auth = (config: FalConfig) => ({ authorization: `Key ${config.key}` });

const falImage = (
  config: FalConfig,
  fetcher: Fetch = fetch,
): ImageProvider => ({
  id: 'fal',
  label: `fal (${config.imageEditModel})`,
  generate: async (request) => {
    const withReferences = request.references.length > 0;
    const model = withReferences ? config.imageEditModel : config.imageModel;
    const body: Record<string, unknown> = {
      ...(withReferences ? config.imageEditExtra : config.imageExtra),
      prompt: request.prompt,
      num_images: 1,
      aspect_ratio: '4:3',
    };
    if (withReferences) {
      body.image_urls = await Promise.all(
        request.references.map((ref) =>
          config.referenceMode === 'url' ? ref.url : ref.dataUri(),
        ),
      );
    }
    const answer = (await postJson(
      fetcher,
      'fal',
      `https://fal.run/${model}`,
      auth(config),
      body,
      90_000,
    )) as {
      images?: { url?: string; content_type?: string }[];
    };
    const image = answer.images?.[0];
    if (!image?.url) throw new ProviderError('fal sent no picture.');
    return download(
      fetcher,
      'fal',
      image.url,
      image.content_type ?? 'image/jpeg',
    );
  },
});

const falAudio = (
  config: FalConfig,
  fetcher: Fetch = fetch,
): AudioProvider => ({
  id: 'fal',
  label: `fal (${config.soundModel})`,
  generate: async (prompt) => {
    const answer = (await postJson(
      fetcher,
      'fal',
      `https://fal.run/${config.soundModel}`,
      auth(config),
      { text: prompt.slice(0, 450), duration_seconds: 8, loop: true },
      60_000,
    )) as { audio?: { url?: string } };
    if (!answer.audio?.url) throw new ProviderError('fal sent no sound.');
    return download(fetcher, 'fal', answer.audio.url, 'audio/mpeg');
  },
});

const falTranscriber = (
  config: FalConfig,
  fetcher: Fetch = fetch,
): Transcriber => ({
  id: 'fal',
  label: `fal (${config.sttModel})`,
  transcribe: async (audio, url) => {
    const audioUrl =
      config.referenceMode === 'url'
        ? url
        : `data:${audio.contentType};base64,${Buffer.from(audio.bytes).toString('base64')}`;
    const answer = (await postJson(
      fetcher,
      'fal',
      `https://fal.run/${config.sttModel}`,
      auth(config),
      { audio_url: audioUrl, task: 'transcribe', language: 'en' },
      30_000,
    )) as { text?: string };
    return (answer.text ?? '').trim();
  },
});

export { falAudio, falImage, falTranscriber };
