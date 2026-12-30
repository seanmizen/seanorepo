# habits

A daily habit log at [habits.seanmizen.com](https://habits.seanmizen.com),
for Sean and his friends. Use it from the iPhone home screen: open the page
in Safari, then Share → Add to Home Screen. Requirements:
`requirements/habits.md` (REQ-HABITS-*).

| Part | What it is |
|---|---|
| `habits-be/` | Bun + Fastify API on port 4141. SQLite on a named volume (REQ-HABITS-001). |
| `src/`, `public/` | The page on port 4140 (RSBuild, React, no UI library). It looks like a native iOS grouped list, light and dark (REQ-HABITS-003). |

The page has four tabs:

- **Log**: one day. Each habit is a row that opens. Its square shows the
  state of the habit for that day. The arrows and the week strip move to
  other days. A change saves 0.5 s after
  the last tap.
- **Calendar**: one month. Green: a gym session or a run, creatine, and
  both ticks for minoxidil and flossing. Orange: some other entry. Grey: none
  (REQ-HABITS-004). An unset day and a day with nothing done look the same.
  A dashed ghost outline: tracking off (REQ-HABITS-011). Guitar and singing
  do not change green. A rest
  day for one of gym and run keeps the day green. A day with only a rest entry
  is purple, and a day with no entry is an outline (REQ-HABITS-016).
- **Feed**: you first, then the people that you follow, each with the last
  7 days (today is the big square) and the latest shared day
  (REQ-HABITS-008).
- **Inbox**: the noon reminders, with "Go to →" and "Dismiss", and "Dismiss
  all days". New followers, with Follow back (REQ-HABITS-009).

Your own page (Feed → My page) has the settings (REQ-HABITS-011): "Send
emails", and "Stop tracking my habits", which is also holiday mode. With
tracking off, a date field turns tracking on again on that date. Neither
setting changes the other. The review emails: week (off by default), month
and year (on by default). The year review goes out on the Spotify Wrapped
day, the Wednesday after US Thanksgiving, for the 12 months before
(REQ-HABITS-012).

Each view has a URL (REQ-HABITS-013). `src/route.tsx` reads it:

| URL | View |
|---|---|
| `/log`, `/log/YYYY-MM-DD` | Log: today, or that day. `/` and `/?date=` go here. |
| `/calendar`, `/calendar/YYYY-MM` | Calendar: this month, or that month. `?habits=gym,creatine` colours the days for only those habits: green when each one is done, yellow for some, purple for a rest day (REQ-HABITS-015). |
| `/feed`, `/inbox` | Feed, Inbox. |
| `/users` | People: who you follow, who follows you, and a search by username (REQ-HABITS-014). |
| `/users/<username>` | The page of a user. |

Another path shows "Not found", with a link to today.

`/users/<username>` is the page of a user: the colour of each day for 6
weeks, the recent shared days, and Follow. `/users/<username>?add` also asks
"Add X as a friend?" (REQ-HABITS-007). A follow goes one way.

The habits: gym (minutes, muscle groups, and a 1RM attempt in kg for bench,
squat or deadlift on a day with an attempt, or a rest day), run (km, or a
rest day), minoxidil (morning, evening), flossing (morning, evening),
creatine (scoops), and guitar and singing practice (minutes).

## Sign-in

A user types an email address and gets a 6-digit code by email, with no
password (REQ-HABITS-006). The code works once, for 15 minutes, and stops
after 5 wrong tries. The home-screen app on an iPhone keeps its own cookies,
apart from Safari, so the user types the code in the app. The link in the
email signs in the browser that opens it. The session is an HttpOnly cookie,
and lasts a year from its last use.

After the first sign-in the user picks a username (3 to 20 characters: a to
z, 0 to 9 and _).

Followers see training, practice and the colour of each day. Minoxidil,
flossing and creatine stay private (REQ-HABITS-008). No route gives the
email of another user.

## The reminder

The cron job `habits-reminder` (`apps/cron`) runs at 12:00 London time. It
calls `POST /internal/remind` on habits-be, on the Docker network `edge`.
habits-be finds each user with no entry for yesterday and an entry in the
30 days before it, and tracking on. Each one gets an inbox item, and an
email with a link to that day when "Send emails" is on.

The user acknowledges a day (`acknowledged` in the day) with a change to any
value of it, also back to nothing, or when they dismiss its reminder
(REQ-HABITS-010). It is like "dirty" on a form. An acknowledged day gets no
reminder, and has a row even with nothing in it. The flag does not change
the colour: not done is the same as unset.

## API

All routes start with `/api/habits`. "Session": the cookie from sign-in.
"Username": a session, and a username.

| Route | Who | What |
|---|---|---|
| `GET /health` | anyone | `{ ok: true }` |
| `POST /auth/code` | anyone | `{ email }`. Emails a code. One code each minute for an address. |
| `POST /auth/verify` | anyone | `{ email, code }`. Sets the session cookie. |
| `POST /auth/sign-out` | anyone | Ends the session. |
| `GET /me` | anyone | `{ user, unread }`. `user` is null when signed out. |
| `PUT /me` | session | `{ username, name }`. |
| `GET /days?from=&to=` | session | Each day of the user from `from` to `to` (YYYY-MM-DD, both included, at most 400 days) that has an entry: `{ days: [{ date, day }] }`. |
| `GET /days/:date` | session | One day. A day with no entry gives the empty day. |
| `PUT /days/:date` | session | Saves the day (the whole object), and sets `acknowledged`. |
| `GET /users` | username | `{ following, followers }`, each `{ username, name, mutual }`. Never a person with no connection to the user. |
| `GET /users/:username?from=&to=` | username | The page of a user: counts, follow state, shared days. |
| `PUT`, `DELETE /users/:username/follow` | username | Follow, stop. |
| `GET /feed?to=` | username | The shared days of each followed user, for 14 days. |
| `GET /notifications` | session | The inbox. |
| `POST /notifications/read` | session | Marks all as read. |
| `POST /notifications/:id/dismiss` | session | Takes one item out of the inbox. For a reminder, acknowledges its day. |
| `POST /notifications/dismiss-all` | session | Takes each reminder out of the inbox, and acknowledges their days. |
| `GET /settings` | session | `{ sendEmails, reviews: { week, month, year }, tracking, resumeOn, pauses }`. |
| `PUT /settings` | session | Any of `{ sendEmails, reviews, tracking, resumeOn }`. `tracking: false` starts a pause today. `resumeOn` is a later date, or null. |
| `POST /internal/review` | the Docker network | `{ period, date }`. Emails the review of `period` (week, month, year) to each user with it on (REQ-HABITS-012). |
| `POST /internal/remind` | the Docker network | `{ date }`. Reminds each user who missed the day. A request through the tunnel gets 404 (REQ-HABITS-005). |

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
  "singingMinutes": 0,
  "acknowledged": true
}
```

## Run it

```bash
yarn habits                   # page on :4140, API on :4141. The code shows on the page.
yarn workspace habits test    # the backend tests
```

## Env (habits-be)

| Variable | Default | Use |
|---|---|---|
| `PORT` | `4141` | The HTTP port. |
| `DB_PATH` | `./db/habits.sqlite` | The SQLite file. Docker sets `/app/db/habits.sqlite`, on the volume `habits_data`. |
| `LOG_LEVEL` | `info` | `error`, `warn`, `info` or `debug`. |
| `SMTP_PASS`, `SMTP_USER`, `SMTP_HOST`, `SMTP_PORT` | unset, unset, `smtp.gmail.com`, `587` | The email sender, as in `apps/cron`. Production does not start without it. |
| `HABITS_SITE_URL` | `https://habits.seanmizen.com` | The start of each link in an email. |
| `HABITS_OWNER_EMAIL` | unset | The first sign-in of this address gets the log from before the accounts. |
| `HABITS_DEV_CODES` | `0` | `1`: `POST /auth/code` gives the code in the answer, and sends no email. Local only. Refused with `NODE_ENV=production`. |

In prod, the `SMTP_*` values and `HABITS_OWNER_EMAIL` come from
`/etc/seanorepo/habits.env`. The debbie README, "Server secrets", has the row.

## After the release

1. The release applies `infra/cloudflare`, and deletes the Access
   application of habits.seanmizen.com.
2. On the tunnel machine, write `/etc/seanorepo/habits.env` with
   `HABITS_OWNER_EMAIL=<your address>` and the four `SMTP_*` values. Then run `deploy.sh --force`.
3. Open habits.seanmizen.com, and sign in with that address. The log from
   before the accounts moves to your account.
