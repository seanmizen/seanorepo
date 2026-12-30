# Bedtime: the design

Written on 2026-12-30. Model names, prices and limits come from the pages in
"Sources" on that date. They change quickly. Check them before a decision
that costs money.

## The idea

A parent tells a bedtime story aloud. The phone lies next to the child and
shows a picture for the story, and a new picture about each 10 seconds. The
parent can also speak to the app: "let's design this character", "let's see
Mr Bear next to Sir Gallbalot". Those commands change the scene in the same
way that the story does.

Live video was the first idea. It costs about $0.08 for each second on the
best model for the job, so about $48 for a story of 10 minutes. Still
pictures cost about $2.50 for the same story, and a character sheet solves the
consistency problem that live video has.

## The pipeline

```
microphone ──► words ──► director ──► stage direction ──► picture (+ sound)
   page        browser      LLM         scene / design /     image model with
               or STT                   edit / wait          character sheets
                                                                   │
   page  ◄──────────────── server-sent events ◄───────────────────┘
```

1. **Words.** The page sends each final piece of speech to
   `POST /api/stories/:id/say`. The words come from the speech recognition
   of the browser, from a server transcriber, or from the keyboard.
2. **Cadence.** The engine (`bedtime-be/src/story/engine.ts`) collects the
   words. Each `cadenceSec` seconds (10 by default) it gives the collected
   words to the director. A command ("let's see", "let's design",
   "let's change", ...) does not wait: it goes to the director at once.
   One direction runs at a time for one story. Words that come during a
   direction go into the next one. With no new words, nothing runs and
   nothing costs.
3. **Director.** A language model reads the words, the list of characters,
   the story so far and the last captions. It answers with one stage
   direction as JSON (`providers/types.ts`, `Direction`). The instructions
   are in `story/prompt.ts`.
4. **Picture.** The engine does the direction with the image provider, and
   with the sound provider when sound is on.
5. **Page.** The page gets each event on one long connection
   (`GET /api/stories/:id/events`) and shows the new picture with a fade.
   It also shows all the words of the story. They fade away at the top, and
   a scroll shows them from the start.

## How the bear keeps its look

No current image model remembers a character between two calls. Each model
that is good at this takes reference pictures with the prompt. So the app
keeps one **character sheet** for each character: one picture of the
character alone on a plain background, and a text description.

| Direction | What the engine does |
|---|---|
| `design` | Makes the sheet from the description. Shows the sheet as the scene ("Meet Mr Bear"). |
| `edit` | Sends the old sheet as the reference, with the full new description. The result is the new sheet. Shows it as the scene. |
| `scene` | Sends the sheet of each character in the scene (4 at most) with the scene prompt and the descriptions. |

Three rules follow from this.

- A change to a character changes the sheet, not one scene. A facial wound
  from scene 12 is then in each later scene, because each later scene gets
  the new sheet.
- The director writes the *full* new description for an edit, not only the
  change. The description and the sheet must say the same thing.
- A story can name a character with no design command ("then Sir Gallbalot
  rode in"). The director invents a look, and the engine makes a sheet
  before the scene. This costs one more picture one time. The lab toggle
  "Sheets for new characters" turns it off.

The style of the story (`ideas.ts`, `STYLES`) goes into each prompt, so the
sheets and the scenes have one look.

## The models

### Pictures

The app calls fal, because one key reaches most image models, and a change
of model is a change of one environment variable. The models that matter:

| Model | Why | Price on that page |
|---|---|---|
| Nano Banana 2.1 edit (`google/nano-banana-2.1/edit`) | The default for a picture with references. Google's line is the usual choice for several characters in one scene. It has a `thinking_level`, and the app asks for `minimal` for speed. | By token: $35.29 for 1M image output tokens. The page gives no price for one picture. |
| Nano Banana (`fal-ai/nano-banana/edit`) | Older, with a fixed price. A good baseline for cost. | $0.039 for one picture |
| FLUX.3 | Up to 10 reference pictures. Cheap at low resolution. | From $0.007 for one picture |
| Kling Image O1 | Up to 10 reference pictures. | About $0.036 for one picture |
| GPT Image 2.6 | Strong at an edit from an instruction. Billed by token, and usually slower. | By token |

Nobody has measured the latency of these for this app. Latency decides how
the app feels: a picture that takes 8 seconds fits a cadence of 10 seconds,
and a picture that takes 20 seconds does not. See "First run with real
keys".

### Director

Anthropic `claude-haiku-5-5` by default: the job is small, and speed matters
more than depth. The model must call one tool, and the tool input is the
direction, so the answer is always the JSON that the engine needs. The
second director talks to any OpenAI-compatible server, for example a local
Ollama or OpenRouter.

### Words

- **The browser** (`webkitSpeechRecognition`): free, and it gives words that
  are not final yet, so the page can show them. On iOS Safari the support
  is partial. WebKit bug 321436 says that the recognition can stop for good
  after an `<audio>` element plays. So on an iPhone, sound and browser
  recognition do not go together. The lab panel says so.
- **A server transcriber** (fal Wizper): the page records pieces of 6
  seconds and sends each piece. Each piece is one complete file, because
  each piece has its own recorder. A piece with no speech in it is not
  sent. The server deletes the recording when the words are there. This
  path works with sound, and it costs money for each piece.
- **Typed words**: for a desktop, for a test, and for a browser with no
  speech recognition.

### Sound

Sound is possible, and it is in the app as a toggle. The director writes
one short phrase for the scene ("soft wind in tall grass"). The sound
provider makes a loop of 8 seconds, and the page plays it quietly while
the scene shows. On fal, ElevenLabs sound effects v3 costs $0.002 for each
second, so about $0.016 for one scene.

Sound is off by default, for three reasons: the parent's voice is the
story, the microphone hears the sound, and the iOS bug above. Narration by
a synthetic voice is not in the app: the parent is the narrator.

## Tokens and money

- One token is one picture: a scene or a character sheet. A sound is free
  with its picture (`ideas.ts`, `COSTS`).
- The ledger (`db.ts`) only gets new rows. The balance is the sum. The
  engine takes the token before the work and gives it back when the work
  fails, so two pictures at the same time cannot both use the last token.
- Stripe Checkout sells packs. The tokens come only from the signed
  webhook, and the id of the checkout is unique in the ledger, so one
  payment adds tokens one time.
- A new account gets 20 tokens.

The numbers in `ideas.ts` are a first guess, not a price list. A story of
10 minutes at a cadence of 10 seconds is about 60 scenes and a few sheets.
At about $0.04 for one picture that is about $2.50 of pictures, and about
$1 more with sound on. The director adds a small amount. The pack "100
pictures for £5" leaves a margin on pictures only, and almost none with
sound. Measure the real cost for each picture first. Then set the packs,
and decide whether a sound costs a token.

A cadence of 10 seconds is the largest cost lever. At 20 seconds the story
costs half.

## The ideas that can change during a story

The lab panel on the page (the gear) sets these for one story. The
defaults are in `ideas.ts`.

| Idea | Values |
|---|---|
| Captions | on, off |
| Sound | on, off |
| Slow movement of the picture | on, off |
| Sheets for new characters | on, off |
| Cadence | 4 to 60 seconds |
| Style | storybook, crayon, papercut, claymation, night |
| Words from | browser, typed, a server transcriber |
| Director, pictures, sounds | each provider that has a key, and the mock |

A change applies to the next picture.

## Safety

- The director's instructions keep each picture gentle: a battle is
  bloodless, a wound is a plaster. The image models have their own filters
  too. Neither is a guarantee. Nothing in the app checks a finished
  picture before the child sees it.
- A picture file has a URL with 32 random bytes and no session, because
  the image provider must fetch a character sheet. The URL is the
  permission.
- The server keeps no recording of a voice. It keeps all the words that it
  hears, with the story, so the page can show them again. This includes talk
  that is not part of the story. Only the owner of the story can read them on
  the site. They are not encrypted, and there is no way to delete them yet.
- An app that records speech near a child needs a privacy notice and terms
  before it is open to the public. They are not written.

## First run with real keys

Nobody has run the real providers with a live key. Do these in order, with
`ALLOWED_EMAILS` set to one address.

1. `FAL_KEY` only. Design a character, then a scene. This proves the two
   image endpoints, and that fal can fetch a sheet from `PUBLIC_URL`.
   On localhost the sheet goes as a data URI. The fal pages do not say
   that each model accepts a data URI, so this can fail on localhost and
   work in production.
2. If the text model id is wrong, the error in the page names the status.
   `fal-ai/nano-banana-2` is the id from the fal reference page. The 2.1
   page names only the edit endpoint.
3. Add `ANTHROPIC_API_KEY`. Tell a real story and read the captions.
4. Time a picture. If it is slower than the cadence, try a faster model in
   `FAL_IMAGE_EDIT_MODEL`, or a longer cadence.
5. Stripe test keys and the webhook. Buy a pack with a test card.
6. An iPhone, with the browser recognition, then with `DEFAULT_LISTEN=fal`.

## What is not built

- A check of each finished picture before it shows.
- A privacy notice and terms.
- A replay of a finished story as a picture book, and a share link.
- Portrait pictures. Each picture is 4:3, so a phone on its side shows it
  best.
- A cleanup of old media files.

## Sources

- fal, Nano Banana 2.1 edit: https://fal.ai/models/google/nano-banana-2.1/edit/llms.txt
- fal, Nano Banana edit: https://fal.ai/models/fal-ai/nano-banana/edit/llms.txt
- fal, Nano Banana 2 reference: https://fal.ai/docs/model-api-reference/image-generation-api/nano-banana-2.md
- fal, ElevenLabs sound effects v3: https://fal.ai/models/elevenlabs/sound-effects/v3/llms.txt
- fal, Wizper: https://fal.ai/models/fal-ai/wizper/llms.txt
- fal, H3 Max Director (live video price): https://fal.ai/h3-max-director
- ZenMux, image models and prices: https://zenmux.ai/blog/ai-image-generation-models
- Kling Image O1: https://aimlapi.com/models/kling-image-o1
- WebKit bug 321436: https://bugs.webkit.org/show_bug.cgi?id=321436
