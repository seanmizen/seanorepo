import type { Config } from '../config';
import { DIRECTOR_SYSTEM, directorMessage } from '../story/prompt';
import { DIRECTION_SCHEMA, parseDirection } from './direction';
import { type Fetch, postJson } from './http';
import { type Director, ProviderError } from './types';

/**
 * The director on any server that has the OpenAI chat completions API:
 * OpenRouter, a local Ollama (`http://host:11434/v1`), and others. The model
 * answers with one JSON object.
 */
const openaiCompatDirector = (
  config: Config['openaiCompat'],
  fetcher: Fetch = fetch,
): Director => ({
  id: 'openai-compat',
  label: `OpenAI-compatible (${config.model})`,
  direct: async (input) => {
    const answer = (await postJson(
      fetcher,
      'The OpenAI-compatible director',
      `${config.baseUrl}/chat/completions`,
      config.apiKey ? { authorization: `Bearer ${config.apiKey}` } : {},
      {
        model: config.model,
        response_format: { type: 'json_object' },
        messages: [
          {
            role: 'system',
            content: `${DIRECTOR_SYSTEM}\n\nAnswer with one JSON object and nothing else. Its JSON Schema:\n${JSON.stringify(DIRECTION_SCHEMA)}`,
          },
          { role: 'user', content: directorMessage(input) },
        ],
      },
      30_000,
    )) as { choices?: { message?: { content?: string } }[] };
    const content = answer.choices?.[0]?.message?.content;
    if (!content)
      throw new ProviderError(
        'The OpenAI-compatible director sent no direction.',
      );
    let parsed: unknown;
    try {
      // Some models put the object in a code fence.
      parsed = JSON.parse(
        content.replace(/^\s*```(?:json)?\s*|\s*```\s*$/g, ''),
      );
    } catch {
      throw new ProviderError(
        'The OpenAI-compatible director sent text that is not JSON.',
      );
    }
    return parseDirection(parsed);
  },
});

export { openaiCompatDirector };
