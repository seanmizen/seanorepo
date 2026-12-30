# bedtime

`bedtime.seanmizen.com`. A parent tells a bedtime story aloud. The phone shows
a new picture for the story about each 10 seconds, and the characters keep
their look from picture to picture.

The design, the model choices and the costs are in
[docs/design.md](docs/design.md).

## Run it

```bash
yarn                 # from the repo root, one time
yarn bedtime         # frontend on :4150, backend on :4151
yarn workspace bedtime test
yarn workspace bedtime test:types
```

With no API key, each part uses its mock provider. The mock pictures are SVG
drawings, the mock director reads the words with fixed rules, and a pack of
tokens is free. So the whole flow works on a fresh clone: sign in (the page
shows the link), start a story, choose "Typed words" in the lab, and type.

Things to say or type:

- "Let's design Mr Bear, a big brown bear with a red scarf."
- "Let's see Mr Bear next to Sir Gallbalot."
- "Let's change what Mr Bear looks like, he has a blue hat."
- Any story sentence. A picture comes about each 10 seconds while you speak.

## The parts

| Part | Mock | Real providers | Key |
|---|---|---|---|
| Director (words to stage directions) | fixed rules | Anthropic. Any OpenAI-compatible server (OpenRouter, Ollama). | `ANTHROPIC_API_KEY`, or `OPENAI_COMPAT_*` |
| Pictures | SVG drawings | fal (any image model there) | `FAL_KEY` |
| Sounds | a soft tone | fal (ElevenLabs sound effects) | `FAL_KEY` |
| Words | typed words. The speech recognition of the browser. | fal (Wizper) | `FAL_KEY` |

A provider is in the lab panel when its key is set. A story can change
provider between two pictures. To add a provider, write one object that fits
the type in `bedtime-be/src/providers/types.ts` and add it in
`providers/registry.ts`.

The other ideas (cadence, styles, token costs, packs, the welcome tokens) are
in `bedtime-be/src/ideas.ts`.

## Environment

`bedtime-be/.env.example` has each variable with a comment. In development,
copy it to `bedtime-be/.env`. In production the file is
`/etc/seanorepo/bedtime.env`.

| Variable | Default | Use |
|---|---|---|
| `PORT` | `4151` | The port of the backend. |
| `LOG_LEVEL` | `info` | `error`, `warn`, `info` or `debug`. One line for each request is at `debug`. |
| `PUBLIC_URL` | `http://localhost:4150` | The site origin. Sign-in links and media URLs start with it. |
| `SESSION_SECRET` | a dev value | The key for the token hashes. Production needs a real value. |
| `ALLOWED_EMAILS` | empty | Comma-separated. When set, only these addresses can sign in. |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `SMTP_FROM` | empty | The sign-in mail. Production needs them. |
| `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET` | empty | Payments. Without them, production sells nothing. |
| `ANTHROPIC_API_KEY`, `ANTHROPIC_MODEL` | empty, `claude-haiku-5-5` | The Anthropic director. |
| `OPENAI_COMPAT_BASE_URL`, `OPENAI_COMPAT_API_KEY`, `OPENAI_COMPAT_MODEL` | empty | A director on an OpenAI-compatible server. |
| `FAL_KEY` | empty | Pictures, sounds and speech-to-text. |
| `FAL_IMAGE_MODEL`, `FAL_IMAGE_EDIT_MODEL` | `fal-ai/nano-banana-2`, `google/nano-banana-2.1/edit` | The model for a picture with no reference, and with references. |
| `FAL_IMAGE_EXTRA`, `FAL_IMAGE_EDIT_EXTRA` | see `.env.example` | A JSON object of fields that only one model knows. |
| `FAL_SOUND_MODEL`, `FAL_STT_MODEL` | `elevenlabs/sound-effects/v3`, `fal-ai/wizper` | The sound model and the speech-to-text model. |
| `FAL_REFERENCE_MODE` | `url`, or `data` on localhost | How a character sheet goes to fal. |
| `DEFAULT_DIRECTOR`, `DEFAULT_IMAGE`, `DEFAULT_AUDIO`, `DEFAULT_LISTEN` | the first real provider | The provider of each part for a new story. |
| `DB_PATH`, `MEDIA_PATH` | `./data/db`, `./data/media` | Docker sets them to the named volumes. |

## Put it on the internet

The code is ready for the usual deploy. These steps need Sean.

1. Make `/etc/seanorepo/bedtime.env` on asus (`root:srv`, mode 0640) with:
   `PUBLIC_URL=https://bedtime.seanmizen.com`, `SESSION_SECRET` (for example
   `openssl rand -hex 32`), the `SMTP_*` values, `FAL_KEY`,
   `ANTHROPIC_API_KEY`, and the two Stripe values.
2. In Stripe, add a webhook endpoint:
   `https://bedtime.seanmizen.com/api/billing/webhook`, with the events
   `checkout.session.completed` and
   `checkout.session.async_payment_succeeded`. Its signing secret is
   `STRIPE_WEBHOOK_SECRET`. Use the test keys first.
3. Set `ALLOWED_EMAILS` to your own address for the first days. Each new
   account gets free pictures, and each picture costs real money.
4. Merge, then `yarn release`. The release applies the DNS record
   (`infra/cloudflare`) and the deploy starts the containers.

With no API keys in the file, the site runs with the mock providers, and
payments are off. Add the keys later, then run `deploy.sh --force`.

Production with payments on and no `FAL_KEY` answers 503 too, so nobody
pays for a mock picture.

Without the file in step 1, the backend answers 503 to each request except
`/api/health`. It does not stop the deploy of the other apps, and it is not
in `server-secrets.list`.

## What the tests prove, and what they do not

`yarn workspace bedtime test` runs 48 tests with the mock providers: sign-in,
the token ledger, the Stripe webhook signature, the story engine, and the
request that each real provider sends.

No test calls Anthropic, fal or Stripe. The real providers follow the API
pages of each service, but nobody has run them with a live key. The first run
with keys is the test. Read "First run with real keys" in the design
document before that run.
