# REQ-HABITS — the daily habit log

Sean and his friends log their daily habits at habits.seanmizen.com, from
the home screen of an iPhone. The log holds health data, so each user can
read and change only their own log, and followers see only a part of it.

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

## REQ-HABITS-002 — A user can read and change only their own log

- **Status:** active
- **Source:** sean
- **Origin:** #1500
- **Type:** constraint
- **Priority:** P1
- **Statement:** Each data route of the habits backend shall read and
  change only the log of the user of the session.
- **Rationale:** The log holds health data. More than one person uses the
  app (REQ-HABITS-006). Before the accounts, Cloudflare Access let only Sean
  in.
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
  flossing, yellow when the day has some other entry, and show an outline
  when the day has no entry. REQ-HABITS-016 is the rule for a rest day.
- **Rationale:** Sean wants to see gaps at a glance. He trains each day, gym
  or run. One rest day keeps a day green. A rest day for both does
  not. Guitar and singing practice are entries, and they do not change
  green.
- **Verification:** Inspection — `apps/habits/src/day.ts` (`dayStatus`)
- **Relations:** none

## REQ-HABITS-005 — Only the cron job can start the reminder

- **Status:** active
- **Source:** sean
- **Origin:** #1500
- **Type:** functional
- **Priority:** P2
- **Statement:** The habits backend shall accept the reminder call only from
  a caller on the Docker network, and give no user data on that route.
- **Rationale:** At 12:00 London time the cron job `habits-reminder`
  (`apps/cron/src/jobs/habits-reminder.ts`) calls the route. A call through
  the tunnel could send emails to each user.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-006 — Sign-in with an emailed code, and no password

- **Status:** active
- **Source:** sean
- **Origin:** #1526
- **Type:** functional
- **Priority:** P1
- **Statement:** The habits backend shall sign a user in with a 6-digit code
  that it emails, and keep the session for a year from its last use.
- **Rationale:** Sean wants email sign-in as in `inside`, with "remember
  me" on. The home-screen app on an iPhone does not share cookies with
  Safari, so a link alone cannot sign it in. The user types the code. A code
  works once, for 15 minutes, and stops after 5 wrong tries.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-007 — A shared link offers a follow

- **Status:** active
- **Source:** sean
- **Origin:** #1526
- **Type:** functional
- **Priority:** P2
- **Statement:** The page `/users/<username>?add` shall ask a signed-in user
  who does not follow that user "Add <name> as a friend?".
- **Rationale:** Friends add each other with a link. A follow goes one way,
  so the other user follows back separately.
- **Verification:** Inspection — `apps/habits/src/ProfilePage.tsx`
- **Relations:** none

## REQ-HABITS-008 — Followers see only training, practice and the colour

- **Status:** active
- **Source:** claude
- **Origin:** #1526
- **Type:** constraint
- **Priority:** P1
- **Statement:** The feed and the user page shall give only gym, run, 1RM,
  guitar, singing and the colour of each day, and never the email address.
- **Rationale:** Minoxidil, flossing and creatine are personal care, not
  something to share with friends. Sean can change this choice.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-009 — A missed day gives an inbox item and an email

- **Status:** active
- **Source:** sean
- **Origin:** #1526
- **Type:** functional
- **Priority:** P2
- **Statement:** At the noon reminder, the habits backend shall give each
  user with no entry for yesterday, and with an entry in the 30 days before
  it, one inbox item and one email for that day.
- **Rationale:** Sean wants the late reminders and the follows in a
  notifications tab. A user who stopped logging gets no more emails.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-010 — A touched day gets no reminder

- **Status:** active
- **Source:** sean
- **Origin:** #1526
- **Type:** functional
- **Priority:** P2
- **Statement:** The noon reminder shall skip each day that the user
  acknowledged, by a change to any value of that day or by a dismissed
  reminder.
- **Rationale:** Sean wants "not done" to stay the same as unset. The
  acknowledged flag is like "dirty" on a form: a change back to nothing
  still sets it. So a user gets a reminder only when they did not open the
  app and change that day.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-011 — Send emails and stop tracking are separate settings

- **Status:** active
- **Source:** sean
- **Origin:** #1526
- **Type:** functional
- **Priority:** P2
- **Statement:** The habits backend shall keep "send emails" and "stop
  tracking" as two settings, each with no effect on the value of the other.
- **Rationale:** With emails off, the reminder still goes to the inbox and
  still marks the day "not done". Stop tracking is also holiday mode: no
  reminders, and a ghost look on the calendar. It can end by itself on a
  date that the user picks.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-012 — Week, month and year in review emails

- **Status:** active
- **Source:** sean
- **Origin:** #1526
- **Type:** functional
- **Priority:** P3
- **Statement:** The habits backend shall email each user the review of each
  period that the user has on, with month and year on by default.
- **Rationale:** Sean asked for week, month and year in review emails. The
  year review goes out on the Spotify Wrapped day (the Wednesday after US
  Thanksgiving, early December), and covers the 12 months before it.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-013 — Each view has its own URL

- **Status:** active
- **Source:** sean
- **Origin:** #1534
- **Type:** functional
- **Priority:** P1
- **Statement:** The page shall take the view, the open day and the open month
  from the URL, and show a page with a working link for an unknown path.
- **Rationale:** Sean wants a URL for each view and no dead links on each of
  his sites. A reload, Back, and a copied link then give the same view. The
  links in the emails from before this rule (`/?date=`) continue to work.
- **Verification:** Test — `apps/habits/src/route.test.ts`
- **Relations:** none

## REQ-HABITS-014 — The people page shows only the user's own connections

- **Status:** active
- **Source:** claude
- **Origin:** #1534
- **Type:** constraint
- **Priority:** P1
- **Statement:** The page `/users` shall show the user, who they follow and
  who follows them, and open a page by its exact username, and never list a
  person with no connection to the user.
- **Rationale:** Sean wants `/users` to be useful for each user. The log holds
  health data, so a list of all accounts would show strangers to each other.
  Sean can change this choice.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-015 — The calendar can show only the chosen habits

- **Status:** active
- **Source:** sean
- **Origin:** #1534
- **Type:** functional
- **Priority:** P2
- **Statement:** When the user chooses one or more habits on the calendar, the
  calendar shall colour a day green when each chosen habit is done, yellow
  when only some are done, and in the rest colour when none is done and one
  is a rest day.
- **Rationale:** Sean wants to see, for example, only the gym days. With no choice, REQ-HABITS-004 applies. The choice
  is in the URL (REQ-HABITS-013).
- **Verification:** Test — `apps/habits/src/route.test.ts`
- **Relations:** none

## REQ-HABITS-016 — A rest day and an empty day look different

- **Status:** active
- **Source:** sean
- **Origin:** #1534
- **Type:** functional
- **Priority:** P2
- **Statement:** Each view that shows days or habits shall show a rest day in
  its own colour, different from done, partly done and no entry. A day with a
  rest entry and no other entry is a rest day.
- **Rationale:** A rest day says "I chose not to". An empty day says "I did not
  log anything". The log, the calendar, the feed and the profile use the same
  colours.
- **Verification:** Test — `apps/habits/src/route.test.ts`,
  `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none
