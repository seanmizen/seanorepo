# habits

A daily habit log at [habits.seanmizen.com](https://habits.seanmizen.com),
for Sean and his friends. Use it from the iPhone home screen: open the page
in Safari, then Share → Add to Home Screen. Requirements:
`requirements/habits.md` (REQ-HABITS-*).

| Part | What it is |
|---|---|
| `habits-be/` | Bun + Fastify API on port 4141. SQLite on a named volume (REQ-HABITS-001). |
| `server.mjs` | Serves the page in production, and writes the preview card of an invite link (REQ-HABITS-022). |
| `src/`, `public/` | The page on port 4140 (RSBuild, React, no UI library). It looks like a native iOS grouped list, light and dark (REQ-HABITS-003). |

The page has four tabs:

- **Log**: one day. Each habit is a row that opens. Its square shows the
  state of the habit for that day. A habit with one tick has no form: a tap on
  the row is the tick. The arrows and the week strip move to other days. A
  change saves 0.5 s after the last tap, and a save that fails goes again.
  "Edit" opens the edit mode (REQ-HABITS-018).
- **Calendar**: one month. Green, yellow, purple (rest) or an outline (no
  entry), by the rule in "The colour of a day". A dashed ghost outline:
  tracking off (REQ-HABITS-011).
- **Feed**: you first, then the people that you follow, each with the last
  7 days (today is the big circle), the latest shared day (REQ-HABITS-008) and
  a button to bother the friend (REQ-HABITS-027).
- **Profile**: your own page, with the settings.
- **Notif tray**: the noon reminders, with "Go to →" and "Dismiss", and "Dismiss
  all days". New followers, with Follow back (REQ-HABITS-009). Bothers from
  friends (REQ-HABITS-027).

Your own page (the tab Profile) has the settings (REQ-HABITS-011): "Send me
reminder emails", "Email me when someone bothers me" (REQ-HABITS-027), and "Stop
tracking my habits", which is also holiday mode. With
tracking off, a date field turns tracking on again on that date. No
setting changes another. The review emails: week (off by default), month
and year (on by default). The year review goes out on the Spotify Wrapped
day, the Wednesday after US Thanksgiving, for the 12 months before
(REQ-HABITS-012).

The colours are light, dark or auto, and light is the default
(REQ-HABITS-025). The browser keeps the choice, so each device has its own.

Each view has a URL (REQ-HABITS-013). `src/route.tsx` reads it:

| URL | View |
|---|---|
| `/log`, `/log/YYYY-MM-DD` | Log: today, or that day. `/` and `/?date=` go here. |
| `/log/edit` | The edit mode: order, remove, private, and a link to each habit. |
| `/log/edit/<habit>` | The form of one habit. |
| `/log/add` | The public habits, with a search, and the removed habits. The search runs in the page and is in the history state (REQ-HABITS-023). |
| `/log/new` | The form for a new habit. The name from the search is in the history state, not in the URL (REQ-HABITS-023). |
| `/private` | Set up, unlock and encrypt the private habits (REQ-HABITS-024). |
| `/private/code` | Get a new recovery code (REQ-HABITS-024). |
| `/calendar`, `/calendar/YYYY-MM` | Calendar: this month, or that month. `?habits=gym,creatine` colours the days for only those habits: green when each one is done, yellow for some, purple for a rest day (REQ-HABITS-015). |
| `/feed`, `/notifs` | Feed, Notif tray. The old address `/inbox` goes to `/notifs`. |
| `/privacy` | The privacy policy, with no sign-in too (REQ-HABITS-030). |
| `/users`, `/users?q=sam` | Friends: who you follow and who follows you (REQ-HABITS-014), or a search by name and username (REQ-HABITS-036). "Add friend" opens `/users?q=`. |
| `/users/<username>` | The page of a user. A private profile, a deleted one and an unknown username give the same text (REQ-HABITS-034). `?find` on the user's own page goes to the setting. `?week=YYYY-MM-DD` shows the week of that day (REQ-HABITS-039). |

Another path shows "Not found", with a link to today.

`/users/<username>` is the page of a user: one week, habit by
habit, the colours of the weeks before, the recent shared days, Follow, and Bother (REQ-HABITS-027). `/users/<username>?add` also asks
"Add X as a friend?" (REQ-HABITS-007). A follow goes one way. In a chat app
this link has the card "Add X on Habits".

## Habits

A user makes their own habits, or adds one from the public list
(REQ-HABITS-017). A habit is a list of 1 to 8 fields. The rules are in
`habits-be/src/habit.ts`, and the page imports that file too.

| Field | Has | Example |
|---|---|---|
| `check` | a label | flossing, morning |
| `number` | a label, a unit, a step for each tap, a daily goal or null | run, 0.5 km for each tap |
| `choice` | a label, 1 to 20 options | gym: Legs, Push |

- `extra: true` on a field: the user can log it, and it does not make the
  habit done (a 1RM attempt).
- `need`: `all` or `any` of the other fields make the habit done.
- `rest: true`: the user can log a rest day.

```json
{
  "fields": [
    { "id": "time", "label": "Time", "kind": "number", "unit": "min", "step": 15, "goal": null, "extra": false },
    { "id": "groups", "label": "Focus", "kind": "choice", "options": ["Legs", "Push"], "extra": false }
  ],
  "need": "any",
  "rest": true
}
```

An entry is one habit on one day: `{ "rest": false, "values": { "time": 45,
"groups": ["Legs"] } }`.

### The colour of a day

Each habit has a role (REQ-HABITS-004): `needed`, `either` (one of a set) or
`bonus`. A day is green when each `needed` habit is done or at rest, one or
more of the `either` habits is done, and something is done. Gym and run in
the set `either` give "gym or run". With only `bonus` habits, one is
sufficient. A habit counts from the day it was added to the day it was
removed.

### Private, public and removed

- A **private** habit has no effect on what followers see: not its name, not
  its entries, and not the colour of the day (REQ-HABITS-008).
- A **public** habit is on the list that each user can add from
  (REQ-HABITS-019). The user who adds it gets a copy, so a later change by the
  owner changes no log. The list has the most used first. The counts do not
  include private use.
- A **removed** habit keeps its entries (REQ-HABITS-020). Put it back, or
  delete it for good, at the end of `/log/add`.

### Encryption of private habits

The page encrypts a private habit before it sends it (REQ-HABITS-023). The
server and the database have only ciphertext. The code is in `src/crypto.ts`
(no other file calls WebCrypto), `src/sealed.ts` and `src/useVault.ts`.

- One random **data key** for each user encrypts the name, the form, the role
  and each entry, with AES-256-GCM. The slug and the date are in the
  authenticated data, so a row does not decrypt in a different place.
- A **passkey** (its PRF secret) and a **recovery code** (160 random bits,
  optional when there is a passkey) each encrypt the data key, through HKDF-SHA-256. The server keeps these
  copies, and cannot open them.
- An unlocked device keeps the data key in IndexedDB until sign-out, as a key
  that no script can export.
- The slug of an encrypted habit is random, and the ciphertext has a fixed
  size (or the next power of two).

- Each write of ciphertext, and the delete of the vault, has the id of the
  vault. The server refuses a write with the key
  of a vault that is gone, because nobody could read it.
- The order of the private habits is ciphertext too.

When an open habit becomes private, a new row with a random number replaces
the old one, in one transaction. Then the server removes the old text: the
rows of the user in `user_days`, the copy `.before-custom-habits`, the free
pages and the WAL. While another process reads the file, this can fail. The
server logs a warning, and tries again each minute and at each start.

**What it does not hide:**

- How many private habits a user has, the dates that have an entry, the time
  of each save, and the date that a habit was removed or put back.
- Which of the first seven habits are private, for a user from before
  REQ-HABITS-017. Their names are in this repository, so the ones that are not
  open are the private ones. The rows do not show which is which.
- The name of a public habit that other people added before its owner made it
  private. Their copies stay. The link to the owner goes.
- Old copies: backups from before the encryption, and review emails that went
  out before. These have the names of habits that were private too. Delete the backups. At
  the log level `debug`, the server also writes the URL of each request, and
  the URL of an open habit has its name.
- A change by a page that is still open on another device, and does not know
  yet that the habit is private. The server refuses it and does not save it.

**What it does not stop:** an admin who changes the code of the page, because
that code has the key. It also does not detect an admin who deletes a row, or
puts back an older version of the same row.

The page `/private` can discard the passkey and the recovery code together
(REQ-HABITS-028). First it makes each private habit open. Then it asks the browser
to delete the passkey. The password manager decides, and the page cannot check it.

**A user who loses the passkey, and has no recovery code, loses the private
habits.** Nobody can restore them. The page says this after the setup with a
passkey, and offers a recovery code then and on `/private`. The page gives the
code to the share menu or the clipboard of the device, never to the server. A device can ask for one of them again
before sign-out: Safari can delete the data of a site that nobody uses.

A habit that was private before this version stays hidden and unencrypted,
until the user opens `/private` and encrypts it. The review emails do not
include private habits.

`yarn workspace habits test:private` runs the real page in Chrome, and looks
for marker words in each request, each file and the log.

### The move from the seven fixed habits

At its first start with this version, habits-be copies the table `user_days`
into the new tables (`habits-be/src/migrate.ts`, REQ-HABITS-021). It first
writes a copy of the file, `habits.sqlite.before-custom-habits`, on the same
volume. The table `user_days` stays as it was. When one day does not have the
same colour after the move, nothing changes and the backend does not start.

## Sign-in

A user types an email address and gets a 6-digit code by email, with no
password (REQ-HABITS-006). The code works once, for 15 minutes, and stops
after 5 wrong tries. The home-screen app on an iPhone keeps its own cookies,
apart from Safari, so the user types the code in the app. The link in the
email signs in the browser that opens it. The session is an HttpOnly cookie,
and lasts a year from its last use.

After the first sign-in the user picks a username (3 to 20 characters: a to
z, 0 to 9 and _).

Followers see each habit that is not private, and a colour for each day from
those habits only (REQ-HABITS-008). No route gives the email of another user.

## The reminder

The cron job `habits-reminder` (`apps/cron`) runs at 12:00 London time. It
calls `POST /internal/remind` on habits-be, on the Docker network `edge`.
habits-be finds each user with no entry for yesterday and an entry in the
30 days before it, and tracking on. Each one gets an item in the notif tray, and an
email with a link to that day when "Send emails" is on.

The user acknowledges a day (the table `acknowledged_days`) with a change to
any habit of it, also back to nothing, or when they dismiss its reminder
(REQ-HABITS-010). It is like "dirty" on a form. An acknowledged day gets no
reminder. It does not change the colour: not done is the same as unset. A
user with no habits gets no reminder.

## Notifications

A user can turn on notifications for one device (REQ-HABITS-031). The noon
reminder, a new follower and a bother go to each such device, also when the
emails are off. The message has the number of unread items, and the phone shows
it on the app icon.

- On an iPhone this works only in the app on the home screen, from iOS 16.4.
- The message goes through the company of the browser. `src/push.ts` in
  habits-be encrypts it, and sends only to the hosts in its list.
- habits-be makes its VAPID key at the first start, and keeps it in the
  database. There is no value to set. A new key ends each subscription, so
  restore the database and not only the habits.
- Sign-out, the switch, and an answer 404 or 410 of the push service delete the
  address of the device.
- `public/sw.js` shows the message. It keeps no files, so a release needs no
  extra step.
- A card asks at most two times, before the phone asks (REQ-HABITS-032).

`yarn workspace habits test:notifs` runs this in Chrome with a false push
service.

## API

All routes start with `/api/habits`. "Session": the cookie from sign-in.
"Username": a session, and a username.

| Route | Who | What |
|---|---|---|
| `GET /health` | anyone | `{ ok: true }` |
| `GET /card/:username` | anyone | `{ name }`, for the preview card of an invite. |
| `POST /auth/code` | anyone | `{ email }`. Emails a code. One code each minute for an address. |
| `POST /auth/verify` | anyone | `{ email, code }`. Sets the session cookie. |
| `POST /auth/sign-out` | anyone | Ends the session. |
| `GET /me` | anyone | `{ user, unread }`. `user` is null when signed out. |
| `PUT /me` | session | `{ username, name }`. |
| `GET /mine` | session | `{ habits, order }`: each habit of the user in order, the removed ones too. |
| `POST /mine` | session | `{ name, spec, role, private, share }`. Makes a habit. `spec.week` is the goal of days each week, 1 to 6, or absent (REQ-HABITS-040). |
| `PUT /mine` | session | `{ slugs }`: the new order. |
| `PUT /mine/:slug` | session | Any of the fields of `POST /mine`. |
| `DELETE /mine/:slug` | session | Removes the habit, and keeps its entries. `?forever=1` deletes a removed habit and its entries. |
| `POST /mine/:slug/restore` | session | Puts a removed habit back. |
| `GET /vault` | session | `{ vault: { id, keys } }`, or null. Each key is ciphertext. |
| `POST /vault`, `POST /vault/keys` | session | Makes the vault, or adds a passkey, or replaces the recovery code. |
| `PUT /vault/order` | session | `{ vault, sealed }`. The order of all the habits, as ciphertext. |
| `DELETE /vault?vault=` | session | Deletes the vault and each encrypted habit. With `&empty=1`: 409 while an encrypted habit is left (REQ-HABITS-028). |
| `POST /sealed`, `PUT /sealed/:slug` | session | `{ vault, slug, sealed }`. Makes or changes an encrypted habit. |
| `GET /mine/:slug/entries` | session | Each entry of one habit. |
| `POST /mine/:slug/seal`, `/unseal` | session | Changes a habit to or from encrypted, with each entry, in one step. |
| `GET /shared?q=` | session | The public habits. The page does not send `q`: `{ id, name, spec, owner, users, yesterday, added }`. |
| `POST /shared/:id/add` | session | Adds a copy of a public habit. |
| `GET /log?from=&to=` | session | `{ days: [{ date, acknowledged, entries }] }`, with `entries` by habit slug. YYYY-MM-DD, both included, at most 400 days. |
| `PUT /log/:date/:slug` | session | Saves one entry, and acknowledges the day. |
| `GET /users` | username | `{ following, followers }`, each `{ username, name, mutual }`. Never a person with no connection to the user. |
| `GET /find?q=` | username | `{ people }`: at most 10 people by name or username, that the user can find (REQ-HABITS-036). |
| `GET /users/:username?from=&to=` | username | The page of a user: counts, follow state, shared days, and `habits` with the state of each day. |
| `PUT`, `DELETE /users/:username/follow` | username | Follow, stop. |
| `POST /users/:username/bother` | username | Bothers a friend about yesterday. `{ result }`: `sent`, `green`, `rest`, `already`, `paused`, `no-habits` or `not-friends` (REQ-HABITS-027). |
| `GET /feed?to=` | username | The shared days of each followed user, for 14 days. |
| `DELETE /followers/:username` | session | Removes a follower (REQ-HABITS-033). |
| `GET /notifications` | session | The notif tray. |
| `POST /notifications/read` | session | Marks all as read. |
| `POST /notifications/:id/dismiss` | session | Takes one item out of the notif tray. For a reminder, acknowledges its day. |
| `POST /notifications/dismiss-all` | session | Takes each reminder out of the notif tray, and acknowledges their days. |
| `GET /settings` | session | `{ sendEmails, findBy, reviews: { week, month, year }, tracking, resumeOn, pauses }`. |
| `PUT /settings` | session | Any of `{ sendEmails, findBy, findNote, reviews, tracking, resumeOn }`. `findBy` is `everyone`, `username` or `private` (REQ-HABITS-034). `findNote: false` closes the note about the search. `tracking: false` starts a pause today. `resumeOn` is a later date, or null. |
| `POST /internal/review` | the Docker network | `{ period, date }`. Emails the review of `period` (week, month, year) to each user with it on (REQ-HABITS-012). |
| `GET /push` | session | The public key for a subscription (REQ-HABITS-031). |
| `PUT /push` | session | A `PushSubscription`. Turns notifications on for this device. |
| `DELETE /push` | session | `{ endpoint }`. Turns them off for this device. |
| `POST /internal/remind` | the Docker network | `{ date }`. Reminds each user who missed the day. A request through the tunnel gets 404 (REQ-HABITS-005). |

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
| `HABITS_DEV_CODES` | `0` | `1`: `POST /auth/code` gives the code in the answer, and sends no email. Local only. Refused with `NODE_ENV=production`. |

In prod, the `SMTP_*` values come from `/etc/seanorepo/habits.env`. The debbie README, "Server secrets", has the row.

## The app icon

`icon.svg` is the source of the three PNG files in `public/`. An iPhone keeps the
icon from the day the user added the app to the home screen.
