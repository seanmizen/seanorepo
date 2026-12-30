import type { Config } from '../config';
import { DIRECTOR_SYSTEM, directorMessage } from '../story/prompt';
import { DIRECTION_SCHEMA, parseDirection } from './direction';
import { type Fetch, postJson } from './http';
import { type Director, ProviderError } from './types';

/**
 * The director on the Anthropic Messages API. The model must call one tool,
 * and the input of that call is the direction.
 */
const anthropicDirector = (
  config: Config['anthropic'],
  fetcher: Fetch = fetch,
): Director => ({
  id: 'anthropic',
  label: `Anthropic (${config.model})`,
  direct: async (input) => {
    const answer = (await postJson(
      fetcher,
      'Anthropic',
      'https://api.anthropic.com/v1/messages',
      { 'x-api-key': config.apiKey, 'anthropic-version': '2023-06-01' },
      {
        model: config.model,
        max_tokens: 1024,
        system: DIRECTOR_SYSTEM,
        messages: [{ role: 'user', content: directorMessage(input) }],
        tools: [
          {
            name: 'direct',
            description:
              'Give the one stage direction for the words the parent said.',
            input_schema: DIRECTION_SCHEMA,
          },
        ],
        tool_choice: { type: 'tool', name: 'direct' },
      },
      30_000,
    )) as { content?: { type: string; input?: unknown }[] };
    const call = answer.content?.find((block) => block.type === 'tool_use');
    if (!call) throw new ProviderError('Anthropic sent no direction.');
    return parseDirection(call.input);
  },
});

export { anthropicDirector };
