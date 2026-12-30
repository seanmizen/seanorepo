import { ProviderError } from './types';

type Fetch = typeof fetch;

/**
 * POSTs JSON and returns the JSON of the answer. An HTTP error or a timeout
 * becomes a ProviderError that names the provider. The body of an error
 * answer goes in the message, cut to 300 characters, and never the key.
 */
const postJson = async (
  fetcher: Fetch,
  provider: string,
  url: string,
  headers: Record<string, string>,
  body: unknown,
  timeoutMs = 60_000,
): Promise<unknown> => {
  let response: Response;
  try {
    response = await fetcher(url, {
      method: 'POST',
      headers: { 'content-type': 'application/json', ...headers },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (err) {
    const reason =
      err instanceof Error && err.name === 'TimeoutError'
        ? 'gave no answer in time'
        : 'could not be reached';
    throw new ProviderError(`${provider} ${reason}.`);
  }
  const text = await response.text();
  if (!response.ok) {
    throw new ProviderError(
      `${provider} answered ${response.status}: ${text.slice(0, 300)}`,
    );
  }
  try {
    return JSON.parse(text);
  } catch {
    throw new ProviderError(`${provider} sent an answer that is not JSON.`);
  }
};

/** Downloads a file that a provider made. */
const download = async (
  fetcher: Fetch,
  provider: string,
  url: string,
  fallbackType: string,
) => {
  if (url.startsWith('data:')) {
    const match = /^data:([^;,]+)[^,]*;base64,(.*)$/s.exec(url);
    if (!match)
      throw new ProviderError(
        `${provider} sent a data URI that cannot be read.`,
      );
    return {
      bytes: new Uint8Array(Buffer.from(match[2], 'base64')),
      contentType: match[1],
    };
  }
  let response: Response;
  try {
    response = await fetcher(url, { signal: AbortSignal.timeout(60_000) });
  } catch {
    throw new ProviderError(
      `The file from ${provider} could not be downloaded.`,
    );
  }
  if (!response.ok) {
    throw new ProviderError(
      `The file from ${provider} answered ${response.status}.`,
    );
  }
  return {
    bytes: new Uint8Array(await response.arrayBuffer()),
    contentType:
      response.headers.get('content-type')?.split(';')[0] || fallbackType,
  };
};

export { download, postJson };
export type { Fetch };
