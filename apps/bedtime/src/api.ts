/** The types and calls of the bedtime API (bedtime-be/src/app.ts). */

type Settings = {
  cadenceSec: number;
  style: string;
  captions: boolean;
  sound: boolean;
  drift: boolean;
  autoSheets: boolean;
  director: string;
  image: string;
  audio: string;
  listen: string;
};

type Scene = {
  id: number;
  kind: 'scene' | 'design' | 'edit';
  caption: string;
  image: string;
  audio: string | null;
};

/** One piece of the words of the storyteller. */
type Line = { id: number; text: string };

type Character = { name: string; description: string; image: string | null };

type Story = {
  id: string;
  title: string;
  settings: Settings;
  characters: Character[];
  scenes: Scene[];
  /** All the words of the story, the oldest first. */
  lines: Line[];
};

type StorySummary = {
  id: string;
  title: string;
  updatedAt: string;
  scenes: number;
  cover: string | null;
};

type Option = { id: string; label: string };

type Config = {
  packs: { id: string; tokens: number; pence: number; label: string }[];
  costs: { picture: number; sound: number };
  styles: string[];
  cadence: { min: number; max: number };
  providers: {
    directors: Option[];
    images: Option[];
    audios: Option[];
    listen: Option[];
  };
  payments: 'stripe' | 'dev' | 'off';
};

type Me = { user: { email: string } | null; tokens: number };

type StoryEvent =
  | { type: 'heard'; line: Line }
  | { type: 'working'; kind: string }
  | { type: 'scene'; scene: Scene }
  | { type: 'character'; character: Character }
  | { type: 'balance'; tokens: number }
  | { type: 'settings'; settings: Settings }
  | { type: 'title'; title: string }
  | { type: 'notice'; level: 'info' | 'error'; message: string }
  | { type: 'paused'; reason: 'tokens' }
  /** Each 15 seconds: the connection works. */
  | { type: 'beat' };

/** The server gave an error. `message` is the text for the person. */
class ApiError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

const call = async <T>(path: string, init?: RequestInit): Promise<T> => {
  let response: Response;
  try {
    response = await fetch(`/api${path}`, init);
  } catch {
    throw new ApiError(
      0,
      'The server cannot be reached. Check the connection.',
    );
  }
  const body = await response.json().catch(() => null);
  if (!response.ok) {
    throw new ApiError(
      response.status,
      body?.error ?? `The server answered ${response.status}.`,
    );
  }
  return body as T;
};

const post = <T>(path: string, body: unknown = {}) =>
  call<T>(path, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  });

const api = {
  config: () => call<Config>('/config'),
  me: () => call<Me>('/auth/me'),
  requestLink: (email: string) =>
    post<{ sent: true; devLink?: string }>('/auth/request', { email }),
  verify: (token: string) => post<{ ok: true }>('/auth/verify', { token }),
  logout: () => post<{ ok: true }>('/auth/logout'),
  checkout: (packId: string) =>
    post<{ url: string | null; tokens?: number }>('/billing/checkout', {
      packId,
    }),
  stories: () => call<{ stories: StorySummary[] }>('/stories'),
  createStory: (settings: Partial<Settings>) =>
    post<Story>('/stories', { settings }),
  story: (id: string) => call<Story>(`/stories/${id}`),
  say: (id: string, text: string) =>
    post<{ line: Line | null }>(`/stories/${id}/say`, { text }),
  listen: (id: string, recording: Blob) =>
    call<{ line: Line | null }>(`/stories/${id}/listen`, {
      method: 'POST',
      headers: { 'content-type': recording.type.split(';')[0] || 'audio/mp4' },
      body: recording,
    }),
  saveSettings: (id: string, patch: Partial<Settings>) =>
    post<{ settings: Settings }>(`/stories/${id}/settings`, patch),
  events: (id: string) => new EventSource(`/api/stories/${id}/events`),
};

export { ApiError, api };
export type {
  Character,
  Config,
  Line,
  Me,
  Option,
  Scene,
  Settings,
  Story,
  StoryEvent,
  StorySummary,
};
