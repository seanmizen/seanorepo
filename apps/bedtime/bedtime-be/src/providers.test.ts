import { describe, expect, test } from 'bun:test';
import { readConfig } from './config';
import { anthropicDirector } from './providers/anthropic';
import { falAudio, falImage, falTranscriber } from './providers/fal';
import type { Fetch } from './providers/http';
import { openaiCompatDirector } from './providers/openai-compat';
import { buildRegistry } from './providers/registry';
import { ProviderError } from './providers/types';

/**
 * These tests check the request that each provider sends, against the API
 * pages of the provider. They do not call the provider. No test here proves
 * that a live key works.
 */
type Call = {
  url: string;
  headers: Record<string, string>;
  body: Record<string, unknown> | null;
};

const fakeFetch = (answers: (Response | (() => Response))[]) => {
  const calls: Call[] = [];
  const fetcher = (async (url: string, init?: RequestInit) => {
    calls.push({
      url,
      headers: (init?.headers ?? {}) as Record<string, string>,
      body: init?.body ? JSON.parse(init.body as string) : null,
    });
    const next = answers.shift();
    if (!next) throw new Error(`no answer for ${url}`);
    return typeof next === 'function' ? next() : next;
  }) as unknown as Fetch;
  return { fetcher, calls };
};

const input = {
  style: 's',
  characters: [],
  summary: '',
  recentCaptions: [],
  heard: 'Mr Bear set off.',
};
const direction = {
  kind: 'scene',
  caption: 'Bear sets off',
  imagePrompt: 'a bear on a path',
  cast: [],
  newCharacters: [],
  sound: '',
  summary: 'x',
};
const reference = {
  name: 'Mr Bear',
  url: 'https://stories.example/api/media/abc',
  dataUri: async () => 'data:image/png;base64,AAAA',
};

describe('the fal providers', () => {
  const fal = (env: Record<string, string> = {}) =>
    readConfig({ FAL_KEY: 'k', PUBLIC_URL: 'https://stories.example', ...env })
      .fal;
  const picture = () => [
    Response.json({
      images: [{ url: 'https://fal.media/x.jpg', content_type: 'image/jpeg' }],
    }),
    new Response(new Uint8Array([1, 2, 3]), {
      headers: { 'content-type': 'image/jpeg' },
    }),
  ];

  test('a picture with no reference uses the text model', async () => {
    const { fetcher, calls } = fakeFetch(picture());
    const media = await falImage(fal(), fetcher).generate({
      prompt: 'a bear',
      references: [],
      purpose: 'sheet',
    });
    expect(calls[0].url).toBe('https://fal.run/fal-ai/nano-banana-2');
    expect(calls[0].headers.authorization).toBe('Key k');
    expect(calls[0].body).toMatchObject({
      prompt: 'a bear',
      num_images: 1,
      output_format: 'jpeg',
    });
    expect(calls[0].body).not.toHaveProperty('image_urls');
    expect(media).toEqual({
      bytes: new Uint8Array([1, 2, 3]),
      contentType: 'image/jpeg',
    });
  });

  test('a picture with references uses the edit model and sends the URLs', async () => {
    const { fetcher, calls } = fakeFetch(picture());
    await falImage(fal(), fetcher).generate({
      prompt: 'a bear',
      references: [reference],
      purpose: 'scene',
    });
    expect(calls[0].url).toBe('https://fal.run/google/nano-banana-2.1/edit');
    expect(calls[0].body).toMatchObject({
      image_urls: ['https://stories.example/api/media/abc'],
      thinking_level: 'minimal',
    });
  });

  test('on localhost the references go as data URIs', async () => {
    const { fetcher, calls } = fakeFetch(picture());
    await falImage(
      fal({ PUBLIC_URL: 'http://localhost:4150' }),
      fetcher,
    ).generate({
      prompt: 'a bear',
      references: [reference],
      purpose: 'scene',
    });
    expect(calls[0].body?.image_urls).toEqual(['data:image/png;base64,AAAA']);
  });

  test('a model id and its extra fields come from the environment', async () => {
    const { fetcher, calls } = fakeFetch(picture());
    const config = fal({
      FAL_IMAGE_EDIT_MODEL: 'fal-ai/other/edit',
      FAL_IMAGE_EDIT_EXTRA: '{"seed":7}',
    });
    await falImage(config, fetcher).generate({
      prompt: 'p',
      references: [reference],
      purpose: 'scene',
    });
    expect(calls[0].url).toBe('https://fal.run/fal-ai/other/edit');
    expect(calls[0].body).toMatchObject({ seed: 7 });
    expect(calls[0].body).not.toHaveProperty('thinking_level');
  });

  test('an error answer becomes a ProviderError with the status', async () => {
    const { fetcher } = fakeFetch([
      new Response('{"detail":"bad"}', { status: 422 }),
    ]);
    const failed = falImage(fal(), fetcher).generate({
      prompt: 'p',
      references: [],
      purpose: 'scene',
    });
    expect(failed).rejects.toBeInstanceOf(ProviderError);
    expect(failed).rejects.toThrow('fal answered 422');
  });

  test('a sound is a loop of 8 seconds', async () => {
    const { fetcher, calls } = fakeFetch([
      Response.json({ audio: { url: 'https://fal.media/x.mp3' } }),
      new Response(new Uint8Array([9]), {
        headers: { 'content-type': 'audio/mpeg' },
      }),
    ]);
    const media = await falAudio(fal(), fetcher).generate('soft wind');
    expect(calls[0].url).toBe('https://fal.run/elevenlabs/sound-effects/v3');
    expect(calls[0].body).toEqual({
      text: 'soft wind',
      duration_seconds: 8,
      loop: true,
    });
    expect(media.contentType).toBe('audio/mpeg');
  });

  test('speech-to-text sends the URL of the recording', async () => {
    const { fetcher, calls } = fakeFetch([
      Response.json({ text: ' Mr Bear set off. ' }),
    ]);
    const text = await falTranscriber(fal(), fetcher).transcribe(
      { bytes: new Uint8Array([1]), contentType: 'audio/mp4' },
      'https://stories.example/api/media/rec',
    );
    expect(calls[0].url).toBe('https://fal.run/fal-ai/wizper');
    expect(calls[0].body).toMatchObject({
      audio_url: 'https://stories.example/api/media/rec',
    });
    expect(text).toBe('Mr Bear set off.');
  });
});

describe('the directors', () => {
  test('Anthropic: the model must call the tool, and the tool input is the direction', async () => {
    const { fetcher, calls } = fakeFetch([
      Response.json({
        content: [{ type: 'tool_use', name: 'direct', input: direction }],
      }),
    ]);
    const config = readConfig({ ANTHROPIC_API_KEY: 'sk' }).anthropic;
    const result = await anthropicDirector(config, fetcher).direct(input);
    expect(calls[0].url).toBe('https://api.anthropic.com/v1/messages');
    expect(calls[0].headers).toMatchObject({
      'x-api-key': 'sk',
      'anthropic-version': '2023-06-01',
    });
    expect(calls[0].body).toMatchObject({
      model: 'claude-haiku-5-5',
      tool_choice: { type: 'tool', name: 'direct' },
    });
    expect(result).toMatchObject({ kind: 'scene', caption: 'Bear sets off' });
  });

  test('OpenAI-compatible: the answer is a JSON object, also in a code fence', async () => {
    const { fetcher, calls } = fakeFetch([
      Response.json({
        choices: [
          {
            message: {
              content: `\`\`\`json\n${JSON.stringify(direction)}\n\`\`\``,
            },
          },
        ],
      }),
    ]);
    const config = readConfig({
      OPENAI_COMPAT_BASE_URL: 'http://ollama:11434/v1/',
      OPENAI_COMPAT_MODEL: 'llama',
    }).openaiCompat;
    const result = await openaiCompatDirector(config, fetcher).direct(input);
    expect(calls[0].url).toBe('http://ollama:11434/v1/chat/completions');
    expect(calls[0].headers).not.toHaveProperty('authorization');
    expect(result.kind).toBe('scene');
  });
});

describe('the registry', () => {
  test('with no key, each part has its mock', () => {
    const registry = buildRegistry(readConfig({}));
    expect(registry.defaults).toMatchObject({
      director: 'mock',
      image: 'mock',
      audio: 'mock',
    });
    expect([...registry.transcribers.keys()]).toEqual([]);
  });

  test('with keys, the real provider is the default, and the mock stays for development', () => {
    const registry = buildRegistry(
      readConfig({ FAL_KEY: 'k', ANTHROPIC_API_KEY: 'sk' }),
    );
    expect(registry.defaults).toMatchObject({
      director: 'anthropic',
      image: 'fal',
      audio: 'fal',
    });
    expect([...registry.images.keys()]).toEqual(['fal', 'mock']);
  });

  test('production with a real provider has no mock: a customer does not pay for a mock picture', () => {
    const registry = buildRegistry(
      readConfig({ NODE_ENV: 'production', FAL_KEY: 'k' }),
    );
    expect([...registry.images.keys()]).toEqual(['fal']);
    // No key for a director: the mock is the only director.
    expect([...registry.directors.keys()]).toEqual(['mock']);
  });
});
