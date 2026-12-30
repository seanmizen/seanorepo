# REQ-HABITS — the daily habit log

Sean logs his daily habits at habits.seanmizen.com, from the home screen of
his iPhone. The log holds health data, so only Sean can read it.

---

## REQ-HABITS-001 — The log is in SQLite on a named volume

- **Status:** active
- **Source:** sean
- **Origin:** #1500
- **Type:** constraint
- **Priority:** P1
- **Statement:** The habits backend shall keep the log in one SQLite file on
  a named Docker volume.
- **Rationale:** A redeploy makes a new container. The log must stay
  (`.claude/rules/docker.md`).
- **Verification:** Inspection — `apps/habits/habits-be/src/db.ts`
- **Relations:** none

## REQ-HABITS-002 — Only Sean can read or change the log

- **Status:** active
- **Source:** sean
- **Origin:** #1500
- **Type:** constraint
- **Priority:** P1
- **Statement:** Each data route of the habits backend shall refuse a
  request that has no valid Cloudflare Access JWT.
- **Rationale:** The log holds health data. Cloudflare Access covers all of
  habits.seanmizen.com (`infra/cloudflare/access.tf`), and this check stops
  a request that did not come through Access.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-003 — An iPhone home-screen app in the iOS style

- **Status:** active
- **Source:** sean
- **Origin:** #1500
- **Type:** functional
- **Priority:** P2
- **Statement:** The page shall open full screen from the iPhone home
  screen, look like a native iOS grouped list, and save each change with no
  Save button.
- **Rationale:** Sean chose the native iOS look from four style options.
- **Verification:** Inspection — `apps/habits/public/index.html`,
  `apps/habits/src/index.css`
- **Relations:** none

## REQ-HABITS-004 — The calendar shows full, partial and empty days

- **Status:** active
- **Source:** sean
- **Origin:** #1500
- **Type:** functional
- **Priority:** P2
- **Statement:** The calendar shall colour each past day green when the day
  has a gym session or a run, creatine, and both ticks for minoxidil and
  flossing, orange when the day has some other entry (a rest day too), and
  grey when the day has no entry.
- **Rationale:** Sean wants to see gaps at a glance. He trains each day, gym
  or run. One rest day keeps a day green. A rest day for both makes it
  orange. Guitar and singing practice are entries, and they do not change
  green.
- **Verification:** Inspection — `apps/habits/src/day.ts` (`dayStatus`)
- **Relations:** none

## REQ-HABITS-005 — The cron job can ask if a day has an entry

- **Status:** active
- **Source:** sean
- **Origin:** #1500
- **Type:** functional
- **Priority:** P2
- **Statement:** The habits backend shall tell a caller on the Docker
  network whether a day has an entry, and give no other data on that route.
- **Rationale:** At 12:00 London time the cron job `habits-reminder`
  (`apps/cron/src/jobs/habits-reminder.ts`) emails `CRON_EMAIL_TO` when the
  day before has no entry. The address stays out of git.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none
