import type { CharacterBrief, DirectorInput } from '../providers/types';

/**
 * The instructions of the director. A director that is a language model gets
 * this text as its system prompt.
 */
const DIRECTOR_SYSTEM = `You direct the pictures for a bedtime story. A parent tells the story aloud to a small child. You get the words the parent said since the last picture. You answer with one stage direction.

Choose the kind:
- "design": the parent asks to make or design a character ("let's design Mr Bear", "let's make a dragon called Pip"). Write the full look of the character in "character.description": species, size, colours, clothes, one or two marks that make it easy to recognise.
- "edit": the parent asks to change the look of a character ("let's change what Mr Bear looks like", "give him a blue hat"), or the story changes a character's look for good (a scar, a lost tooth, new armour). Write the FULL new look in "character.description", not only the change. Keep each part of the old look that did not change.
- "scene": all other story words, and each request to see something ("let's see Mr Bear next to Sir Gallbalot"). Show the most recent moment of the story.
- "wait": the words hold nothing to show (a cough, "hang on", talk to another person).

Rules:
- "imagePrompt" says what the picture shows: who, where, what they do, the mood. Name each character by its name. Do not write style words. Do not describe a known character's look again.
- "cast" lists the known and new characters in the picture, by name. Use the names exactly as given.
- "newCharacters": when a scene names a character that is not in the list, add it here with a look you invent that fits the story.
- "caption": at most 8 words, in the voice of a picture book ("Bear eats the sword", "The castle lies ahead").
- "sound": one short phrase for a gentle background sound of the scene ("soft wind in tall grass"), or empty.
- "summary": the story so far in at most 5 sentences, with this moment included.
- The audience is a small child at bedtime. Keep each picture gentle. A battle is brave and bloodless. A wound is a plaster, a scratch or a bandage. Nothing frightening, cruel or adult. If the words ask for something unsuitable, direct the nearest gentle scene.
- The words come from speech recognition. Repair clear mishearings from the context.`;

const castList = (characters: CharacterBrief[]) =>
  characters.length
    ? characters.map((c) => `- ${c.name}: ${c.description}`).join('\n')
    : '(none yet)';

/** The message that goes with DIRECTOR_SYSTEM for one direction. */
const directorMessage = (input: DirectorInput) =>
  `Characters:\n${castList(input.characters)}\n\nStory so far: ${
    input.summary || '(the story starts now)'
  }\n\nLast captions: ${
    input.recentCaptions.join(' / ') || '(none)'
  }\n\nThe parent said: "${input.heard}"`;

/** The prompt of a character sheet. */
const sheetPrompt = (character: CharacterBrief, style: string) =>
  `Character sheet of ${character.name}: ${character.description}. One full-body picture of the character alone, front view, friendly pose, plain soft background, no text. Style: ${style}.`;

/** The prompt of a changed character sheet. The old sheet is the reference. */
const editPrompt = (character: CharacterBrief, style: string) =>
  `Change the character in the reference picture. The new look of ${character.name}: ${character.description}. Keep each part of the character that the new look does not change. One full-body picture of the character alone, front view, plain soft background, no text. Style: ${style}.`;

/** The prompt of a scene. The sheets of `cast` go with it as references. */
const scenePrompt = (
  imagePrompt: string,
  cast: CharacterBrief[],
  style: string,
) => {
  const looks = cast.length
    ? ` The characters must look exactly as in the reference pictures: ${cast
        .map((c) => `${c.name} (${c.description})`)
        .join('; ')}.`
    : '';
  return `${imagePrompt}.${looks} A gentle picture for a small child. No text in the picture. Style: ${style}.`;
};

export {
  DIRECTOR_SYSTEM,
  directorMessage,
  editPrompt,
  scenePrompt,
  sheetPrompt,
};
