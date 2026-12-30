# habits

Sean's daily habit log at [habits.seanmizen.com](https://habits.seanmizen.com).
Sean uses it from the iPhone home screen: open the page in Safari, then
Share → Add to Home Screen. Requirements: `requirements/habits.md`
(REQ-HABITS-*).

| Part | What it is |
|---|---|
| `habits-be/` | Bun + Fastify API on port 4141. SQLite on a named volume (REQ-HABITS-001). |
| `src/`, `public/` | The page on port 4140 (RSBuild, React, no UI library). It looks like a native iOS grouped list, light and dark (REQ-HABITS-003). |

The page has two tabs:

- **Log**: one day. Each habit is a row that opens. Its square fills with
  the habit's colour when the habit has an entry for that day. The arrows
  and the week strip move to other days. `?date=YYYY-MM-DD` opens that day.
  A change saves 0.5 s after the last tap.
- **Calendar**: one month. Green: a gym session or a run, creatine, and
  both ticks for minoxidil and flossing. Orange: some other entry. Grey: none
  (REQ-HABITS-004). Guitar and singing do not change green. A rest day for
  gym or for run is an entry, so a rest day
  for one keeps the day green, and a rest day for both makes it orange.

The habits: gym (minutes, muscle groups, and a 1RM attempt in kg for bench,
squat or deadlift on a day with an attempt, or a rest day), run (km, or a
rest day), minoxidil (morning,
evening), flossing (morning, evening), creatine (scoops), and guitar and singing
practice (minutes).

## Who can use it

Cloudflare Access covers all of habits.seanmizen.com, for Sean only
(`infra/cloudflare/access.tf`). habits-be also checks the Access JWT on each
data route (REQ-HABITS-002). The session is 30 days.

## The reminder email

The cron job `habits-reminder` (`apps/cron`) runs at 12:00 London time. It
asks habits-be on the Docker network `edge` whether yesterday has an entry.
When it has none, it sends one email to `CRON_EMAIL_TO` with a link to that
day. The address is in `/etc/seanorepo/cron.env` on the server, not in git.

## API

All routes start with `/api/habits`.

| Route | Who | What |
|---|---|---|
| `GET /health` | anyone | `{ ok: true }` |
| `GET /days?from=&to=` | Access | Each day from `from` to `to` (YYYY-MM-DD, both included, at most 400 days) that has an entry: `{ days: [{ date, day }] }`. |
| `GET /days/:date` | Access | One day. A day with no entry gives the empty day. |
| `PUT /days/:date` | Access | Saves the day (the whole object). An empty day deletes the row. |
| `GET /internal/logged?date=` | the Docker network | `{ date, logged }`. A request through the tunnel gets 404 (REQ-HABITS-005). |

A day:

```json
{
  "gym": { "minutes": 45, "groups": ["Chest", "Push"], "rest": false },
  "oneRepMax": { "bench": 100, "squat": null, "deadlift": null },
  "runKm": 0,
  "runRest": true,
  "minoxidil": { "am": true, "pm": false },
  "floss": { "am": false, "pm": false },
  "creatineScoops": 1,
  "guitarMinutes": 20,
  "singingMinutes": 0
}
```

## Run it

```bash
yarn habits                   # page on :4140, API on :4141, no Access
yarn workspace habits test    # the backend tests
```

## Env (habits-be)

| Variable | Default | Use |
|---|---|---|
| `PORT` | `4141` | The HTTP port. |
| `DB_PATH` | `./db/habits.sqlite` | The SQLite file. Docker sets `/app/db/habits.sqlite`, on the volume `habits_data`. |
| `LOG_LEVEL` | `info` | `error`, `warn`, `info` or `debug`. |
| `HABITS_ACCESS_TEAM_DOMAIN` | unset | The Zero Trust team domain, for example `<team>.cloudflareaccess.com`. |
| `HABITS_ACCESS_AUD` | unset | The output `habits_access_aud` of `infra/cloudflare`. Without the two values, the data routes answer 503. |
| `HABITS_DEV_AUTH` | `0` | `1`: the data routes need no Access. Local only. Refused with Access set, or with `NODE_ENV=production`. |

In prod, the two Access values come from `/etc/seanorepo/habits.env`.
The debbie README, "Server secrets", has the row.

## After the first release

1. The release applies `infra/cloudflare`: the DNS record and the Access
   application. Get the AUD: `./tofu output habits_access_aud` in
   `infra/cloudflare`.
2. On the tunnel machine, write `/etc/seanorepo/habits.env` with
   `HABITS_ACCESS_TEAM_DOMAIN` and `HABITS_ACCESS_AUD` (the team domain is
   the same as in `house.env`). Then run `deploy.sh --force`.
3. Open habits.seanmizen.com in Safari, sign in, and add it to the home
   screen.
