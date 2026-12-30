/**
 * The four parts of a story that a provider can supply. Each part has a mock
 * that needs no API key, so the app runs on a fresh clone.
 */

/** What the director knows about a character. */
type CharacterBrief = { name: string; description: string };

type DirectorInput = {
  /** The style text of the story (ideas.ts). */
  style: string;
  characters: CharacterBrief[];
  /** The story so far, in a few sentences. The director keeps it current. */
  summary: string;
  /** The captions of the last scenes, oldest first. */
  recentCaptions: string[];
  /** The words the storyteller said since the last direction. */
  heard: string;
};

/**
 * One stage direction.
 * - `scene`: show a new picture.
 * - `design`: make a character, and show its sheet.
 * - `edit`: change the look of a character, and show the new sheet.
 * - `wait`: the words held nothing to show.
 */
type Direction = {
  kind: 'scene' | 'design' | 'edit' | 'wait';
  /** At most about 8 words. The page shows it when captions are on. */
  caption: string;
  /** What the picture shows. No style words: the engine adds the style. */
  imagePrompt: string;
  /** The names of the characters in the picture. */
  cast: string[];
  /** `design` and `edit`: the character, with its full new description. */
  character?: CharacterBrief;
  /** `scene`: characters the story named for the first time. */
  newCharacters: CharacterBrief[];
  /** A short description of the sound of the scene, or ''. */
  sound: string;
  /** The story so far, with this direction included. */
  summary: string;
};

type Director = {
  id: string;
  label: string;
  direct: (input: DirectorInput) => Promise<Direction>;
};

/** A stored picture that a provider can use as a reference. */
type Reference = {
  name: string;
  /** A public URL of the picture. */
  url: string;
  /** The picture as a data URI. */
  dataUri: () => Promise<string>;
};

type Media = { bytes: Uint8Array; contentType: string };

type ImageRequest = {
  prompt: string;
  /** Character sheets. The picture must keep each character's look. */
  references: Reference[];
  /** 'sheet' is one character on a plain background. */
  purpose: 'scene' | 'sheet';
};

type ImageProvider = {
  id: string;
  label: string;
  generate: (request: ImageRequest) => Promise<Media>;
};

type AudioProvider = {
  id: string;
  label: string;
  /** A short sound that loops while the scene shows. */
  generate: (prompt: string) => Promise<Media>;
};

type Transcriber = {
  id: string;
  label: string;
  /** `url` is a public URL of the same audio. */
  transcribe: (audio: Media, url: string) => Promise<string>;
};

/** A provider answered with an error. The message is safe to show. */
class ProviderError extends Error {}

export { ProviderError };
export type {
  AudioProvider,
  CharacterBrief,
  Direction,
  Director,
  DirectorInput,
  ImageProvider,
  ImageRequest,
  Media,
  Reference,
  Transcriber,
};
