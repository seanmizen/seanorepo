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
- **Statement:** The calendar shall colour each past day green when each
  needed habit is done or at rest, one or more of the habits in the set
  "one of" is done, and something is done, yellow when the day has some other
  entry, and show an outline when the day has no entry. REQ-HABITS-016 is the
  rule for a rest day.
- **Rationale:** Sean wants to see gaps at a glance. He trains each day, gym
  or run, so these two are a set. A bonus habit (guitar, singing) does not
  change green. A habit counts from the day it was added to the day it was
  removed, so a new habit does not make old days yellow.
- **Verification:** Test — `apps/habits/src/route.test.ts`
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

## REQ-HABITS-008 — A private habit has no effect on what followers see

- **Status:** active
- **Source:** sean
- **Origin:** #1526
- **Type:** constraint
- **Priority:** P1
- **Statement:** The feed and the user page shall give only the habits that
  are not private, and a colour for each day from those habits only, and
  never the email address.
- **Rationale:** Sean wants to choose what followers see. A colour from all
  the habits shows that a private one was logged.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-009 — A missed day gives a notification and an email

- **Status:** active
- **Source:** sean
- **Origin:** #1526
- **Type:** functional
- **Priority:** P2
- **Statement:** At the noon reminder, the habits backend shall give each
  user with no entry for yesterday, and with an entry in the 30 days before
  it, one item in the notif tray and one email for that day.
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
- **Rationale:** With emails off, the reminder still goes to the notif tray and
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
- **Statement:** With no search, the page `/users` shall show only who the user
  follows and who follows the user.
- **Rationale:** Sean wants `/users` to be useful for each user. The log holds
  personal data, so a list of all accounts would show strangers to each other.
  The search is in REQ-HABITS-036.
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

## REQ-HABITS-017 — Each user has their own habits

- **Status:** active
- **Source:** sean
- **Origin:** #1537
- **Type:** functional
- **Priority:** P1
- **Statement:** The habits backend shall keep the habits of each user as
  data: a name, a list of ticks, numbers and choices, and a role in the
  colour of the day.
- **Rationale:** Sean wants users to define arbitrary habits. The seven
  habits from before this rule are all possible with these three kinds. The
  page and the backend use one file for the rules.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-018 — The log has an edit mode, and the form has a live preview

- **Status:** active
- **Source:** sean
- **Origin:** #1537
- **Type:** functional
- **Priority:** P1
- **Statement:** The log shall have an edit mode to add, change, order and
  remove habits and make each one private, with a form that shows the habit
  as its row in the log.
- **Rationale:** Sean wants the form to be really good. A user sees what they
  make before they save it. The first question is what to log, and the name
  gives a first guess.
- **Verification:** Inspection — `apps/habits/src/EditPage.tsx`,
  `apps/habits/src/HabitForm.tsx`
- **Relations:** none

## REQ-HABITS-019 — The public list has the most used habits first

- **Status:** active
- **Source:** sean
- **Origin:** #1537
- **Type:** functional
- **Priority:** P2
- **Statement:** The habits backend shall give each user the public habits,
  the most used first, with a search by habit name and username, the username
  of the owner, and the number of people who use each one and logged it
  yesterday, without private use.
- **Rationale:** Gym, Running and Flossing are the only ones at the start. A
  small count with private use in it can show who has the habit. A user who
  adds a habit gets a copy, so nobody can change the log of another user.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-020 — A removed habit keeps its entries

- **Status:** active
- **Source:** claude
- **Origin:** #1537
- **Type:** functional
- **Priority:** P1
- **Statement:** The habits backend shall keep the entries of a removed habit
  until the user deletes it for good, and give them back with the habit.
- **Rationale:** One wrong tap must not delete months of a log.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-021 — The move to the new tables loses nothing

- **Status:** active
- **Source:** sean
- **Origin:** #1537
- **Type:** constraint
- **Priority:** P1
- **Statement:** The move of the old log shall give each day the same values
  and the same colour, keep the old table, write a copy of the file first,
  and change nothing when one day fails.
- **Rationale:** Sean has live data in the old table.
- **Verification:** Test — `apps/habits/habits-be/src/migrate.test.ts`
- **Relations:** none

## REQ-HABITS-022 — An invite link has a preview card with the name

- **Status:** active
- **Source:** sean
- **Origin:** #1538
- **Type:** functional
- **Priority:** P2
- **Statement:** The page server shall put the title "Add <name> on Habits" and
  a subtext in the HTML of `/users/<username>?add`, with at most 20
  characters of the name and no link in it.
- **Rationale:** A chat app does not run JavaScript, so the text must be in
  the HTML. A tap makes the reader follow the user, so "wants to add you" is
  not correct. A user can type any name, and the card is on our domain. The
  card shows the display name to a person with no account, and nothing else.
- **Verification:** Test — `apps/habits/server.test.mjs`
- **Relations:** none

## REQ-HABITS-023 — The server cannot read a private habit

- **Status:** active
- **Source:** sean
- **Origin:** #1539
- **Type:** constraint
- **Priority:** P1
- **Statement:** The page shall encrypt the name, the form, the role and the
  entries of a private habit before they leave the browser, with a key that
  the server never gets.
- **Rationale:** Sean wants that an admin with the database cannot see the
  private habits. A key on the server does not give this. An entry that does
  not decrypt shows as an error, and never as an empty day. A habit that was
  private before this rule stays as it is until the user encrypts it. The
  README lists what this does not hide.
- **Verification:** Test — `apps/habits/src/crypto.test.ts`,
  `apps/habits/habits-be/src/private.test.ts`, `apps/habits/e2e/private.mjs`
- **Relations:** none

## REQ-HABITS-024 — A passkey or a recovery code opens the private habits

- **Status:** active
- **Source:** claude
- **Origin:** #1539
- **Type:** functional
- **Priority:** P1
- **Statement:** The page shall open the private habits on a new device with a
  passkey or with a recovery code, and save a recovery code only after the user
  says that they saved it.
- **Rationale:** Sign-in is an emailed code, and the server knows it, so it
  cannot make a key. With no passkey, the code is the only key, so the
  user also types a part of it. The page never sends the code: the share menu
  of the phone does that, and an email from the server would show us the code.
  A user with a passkey who opens the habits with the code gets an offer to make
  a passkey on that device. A user who wants no passkey can use only a code, and
  add a passkey later. And `/private/code` replaces a lost code.
- **Verification:** Test — `apps/habits/e2e/private.mjs`
- **Relations:** none

## REQ-HABITS-025 — The user picks light, dark or auto colours

- **Status:** active
- **Source:** sean
- **Origin:** #1545
- **Type:** functional
- **Priority:** P3
- **Statement:** The page shall show light colours by default, and let the user
  pick light, dark, or the mode of the phone.
- **Rationale:** Sean wants light as the default, also on a phone in dark mode.
  The browser keeps the choice, so the first paint and the sign-in page have
  the right colours with no answer from the server.
- **Verification:** Inspection — `apps/habits/public/index.html`,
  `apps/habits/src/theme.ts`
- **Relations:** none

## REQ-HABITS-026 — The page warns a user who has only a passkey

- **Status:** active
- **Source:** sean
- **Origin:** #1547
- **Type:** functional
- **Priority:** P1
- **Statement:** While a user has no recovery code, the page of the private
  habits shall say that the loss of the passkey loses them for good, and offer
  a recovery code.
- **Rationale:** Sean wants one simple step, and a passkey is enough for most
  people, because the phone syncs it. It usually does not go from iPhone to
  Android, so the user must know the risk just after the setup.
- **Verification:** Test — `apps/habits/e2e/private.mjs`
- **Relations:** none

## REQ-HABITS-027 — A user can bother a friend about yesterday

- **Status:** active
- **Source:** sean
- **Origin:** #1551
- **Type:** functional
- **Priority:** P2
- **Statement:** When a user bothers a friend whose shared habits were not all
  green yesterday, and not a rest day, the habits backend shall give the friend
  one item in the notif tray, and one email when the friend has that setting on.
- **Rationale:** Sean wants friends to push each other. The button is always
  active, on the page of the friend and on the feed, and a pop-up tells the user
  when the friend was green. Only two
  users who follow each other can bother each other, one time for each day,
  so a stranger cannot send emails. The answer uses only what followers can
  see (REQ-HABITS-008). A user who stopped tracking gets no bother. The email
  setting is separate from the reminder emails.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`
- **Relations:** none

## REQ-HABITS-028 — A user can discard the passkey and the recovery code

- **Status:** active
- **Source:** sean
- **Origin:** #1555
- **Type:** functional
- **Priority:** P2
- **Statement:** The page shall discard the passkeys and the recovery code of the
  user together, only after a dialog that says how many habits followers
  will see, and only after each private habit is decrypted.
- **Rationale:** Sean wants to stop using both in one step. Without the keys
  nobody can read an encrypted habit, so the server refuses the discard while
  one is left. The page asks the browser to delete the passkey, but the
  password manager decides, and the page says that it cannot check this.
- **Verification:** Test — `apps/habits/habits-be/src/private.test.ts`,
  `apps/habits/e2e/private.mjs`
- **Relations:** none

## REQ-HABITS-029 — The name of a private habit shows only on the log

- **Status:** active
- **Source:** sean
- **Origin:** #1558
- **Type:** constraint
- **Priority:** P1
- **Statement:** The page shall show the name and the values of a private habit
  only on the log and on the pages that edit the log.
- **Rationale:** Sean takes screenshots of the app. The calendar shows the
  private habits as one item with a number. The page of the private habits
  and its dialogs give only a number.
- **Verification:** Test — `apps/habits/e2e/private.mjs`
- **Relations:** none

## REQ-HABITS-030 — A privacy policy that opens with no sign-in

- **Status:** active
- **Source:** sean
- **Origin:** #1561
- **Type:** functional
- **Priority:** P1
- **Statement:** The page `/privacy` shall show the privacy policy to signed-in
  and signed-out users, with a link to it on the sign-in page and on the
  user's own page.
- **Rationale:** Sean wants people to read it before they sign up. Each
  statement on it must be true for the code and the server, so a change to
  what habits stores or sends changes this page too.
- **Verification:** Test — `apps/habits/src/route.test.ts`
- **Relations:** none

## REQ-HABITS-031 — Notifications on a phone, with a number on the icon

- **Status:** active
- **Source:** sean
- **Origin:** #1565
- **Type:** functional
- **Priority:** P1
- **Statement:** The backend shall send each new item of the notif tray, with
  the number of unread items, to the devices where the user turned
  notifications on.
- **Rationale:** The user of a home-screen app expects a notification and a red
  number. The switch is for one device, separate from the emails. A device goes
  with its session, so sign-out ends its notifications. The text says only what
  the notif tray says, and never a private habit. The address comes from the
  user, so the backend sends only to the hosts of the known push services. The
  VAPID key is in the database, because a new key ends each subscription.
- **Verification:** Test — `apps/habits/habits-be/src/push.test.ts`,
  `apps/habits/e2e/notifs.mjs`
- **Relations:** none

## REQ-HABITS-032 — The page asks before the phone asks, at most two times

- **Status:** active
- **Source:** sean
- **Origin:** #1565
- **Type:** constraint
- **Priority:** P2
- **Statement:** The page shall offer notifications only with a card, one time on
  the log after an entry and one time in the notif tray with a new item, until
  the user taps "Not now" there.
- **Rationale:** Sean wants people to use notifications, and does not want to
  annoy them. A phone asks one time, and "Don't Allow" is hard to take back, so
  only a tap on "Turn on notifications" opens the question of the phone.
- **Verification:** Test — `apps/habits/e2e/notifs.mjs`
- **Relations:** none

## REQ-HABITS-033 — A user can remove a follower

- **Status:** active
- **Source:** sean
- **Origin:** #1569
- **Type:** functional
- **Priority:** P1
- **Statement:** A user shall be able to remove a follower, with no message to
  the removed person.
- **Rationale:** Sean wants users to control who sees them. The person can
  follow again, and the user then gets a new item in the notif tray. The page
  says this before it removes the follower.
- **Verification:** Test — `apps/habits/habits-be/src/friends.test.ts`,
  `apps/habits/e2e/friends.mjs`
- **Relations:** none

## REQ-HABITS-034 — A user chooses who can find them

- **Status:** active
- **Source:** sean
- **Origin:** #1568
- **Type:** constraint
- **Priority:** P1
- **Statement:** The backend shall apply the choice of each user on each route:
  everyone, people with the exact username, or only present followers.
- **Rationale:** A follow needs no approval, and the log is personal, so the
  search needs a way out. A private profile gives the same answer as an unknown
  username, so nobody learns that it is there. The sign-up still says that the
  username is taken. A user from before the search sees a note one time.
- **Verification:** Test — `apps/habits/habits-be/src/friends.test.ts`,
  `apps/habits/e2e/friends.mjs`
- **Relations:** none

## REQ-HABITS-035 — The invite of a private user says who can use the link

- **Status:** active
- **Source:** sean
- **Origin:** #1568
- **Type:** functional
- **Priority:** P2
- **Statement:** The page shall tell a user with a private profile that the
  invite link works only for present followers, before it copies the link.
- **Rationale:** Sean does not want to stop the copy. The link works for
  followers now, and for others when the profile is not private any more.
- **Verification:** Test — `apps/habits/e2e/friends.mjs`
- **Relations:** none

## REQ-HABITS-036 — A search for friends by name and username

- **Status:** active
- **Source:** sean
- **Origin:** #1567
- **Type:** functional
- **Priority:** P1
- **Statement:** The page `/users?q=` shall show at most 10 people whose name or
  username matches the search, and that the user can find (REQ-HABITS-034).
- **Rationale:** Users ask for a way to find a friend with no link and no exact
  username. A search has 3 letters or more, and each user has 60 searches in a
  minute, so nobody can list all accounts. The button "Add friend" is one
  component, and each page that needs the search uses it.
- **Verification:** Test — `apps/habits/habits-be/src/friends.test.ts`,
  `apps/habits/e2e/friends.mjs`
- **Relations:** none

## REQ-HABITS-037 — Each setting says exactly what it does

- **Status:** active
- **Source:** sean
- **Origin:** #1572
- **Type:** constraint
- **Priority:** P2
- **Statement:** The text of each setting shall say what the app does with the
  setting on, and what stays the same with it off.
- **Rationale:** Sean wants users to trust the settings, so nothing is a
  surprise. A change to the behaviour changes the text in the same PR.
- **Verification:** Inspection — `apps/habits/src/Settings.tsx`,
  `apps/habits/src/FindSetting.tsx`, `apps/habits/src/AskNotifs.tsx`
- **Relations:** none

## REQ-HABITS-038 — A form never loses changes with no question

- **Status:** active
- **Source:** sean
- **Origin:** #1578
- **Type:** functional
- **Priority:** P1
- **Statement:** When the user leaves a page that has unsaved changes, the page
  shall ask before it drops them.
- **Rationale:** The Save button was below the bottom of the screen, and Back
  dropped the changes. The habit form keeps Save on the screen and asks. A new
  recovery code asks too, because it works only after "I've saved it". The log,
  the order of the habits and the settings save each change at once.
- **Verification:** Test — `apps/habits/e2e/unsaved.mjs`
- **Relations:** none

## REQ-HABITS-039 — The page of a user shows a week, habit by habit

- **Status:** active
- **Source:** sean
- **Origin:** #1570
- **Type:** functional
- **Priority:** P2
- **Statement:** The page of a user shall show one row for each habit in the
  chosen week, with the state of each day and the number of days done, and with
  no private habit.
- **Rationale:** Users ask what they did in a week. The week is in the URL
  (`?week=`), and goes back a year. Rest days, paused days and days without the
  habit do not count as misses.
- **Verification:** Test — `apps/habits/src/week.test.ts`,
  `apps/habits/habits-be/src/friends.test.ts`, `apps/habits/e2e/week.mjs`
- **Relations:** none

## REQ-HABITS-040 — A habit can have a goal of days each week

- **Status:** active
- **Source:** sean
- **Origin:** #1571
- **Type:** functional
- **Priority:** P2
- **Statement:** A habit with a goal of 1 to 6 days each week shall never hold
  back the green colour of a day.
- **Rationale:** Not each habit is for every day. On a day without the gym, the
  user did nothing wrong. The log and the page of the user show "2 of 3", and
  the week is from Monday to Sunday. The goal is in the form of the habit, so
  it is encrypted for a private habit. A habit with no weekly goal does not
  change.
- **Verification:** Test — `apps/habits/habits-be/src/habits.test.ts`,
  `apps/habits/src/week.test.ts`, `apps/habits/e2e/week.mjs`
- **Relations:** none

## REQ-HABITS-041 — The app has its own loaders

- **Status:** active
- **Source:** sean
- **Origin:** #1582
- **Type:** functional
- **Priority:** P2
- **Statement:** The page shall show the icon loader when the screen has nothing to
  show yet but its heading, the line loader on the top border of a part that
  loads, and a box that gets a tick on the button that saves a habit.
- **Rationale:** Sean wants the loaders to look like the app: check boxes that
  appear and get their ticks in sequence, as in the icon. The line has seven
  boxes, as a week. A loader waits before it shows, so a short load has no
  flash, and it goes when a load fails.
- **Verification:** Test — `apps/habits/e2e/loaders.mjs`
- **Relations:** none

## REQ-HABITS-042 — A pull down on the feed refreshes it

- **Status:** active
- **Source:** sean
- **Origin:** #1588
- **Type:** functional
- **Priority:** P2
- **Statement:** When a user pulls the feed down by the full distance in the app
  on an iPhone home screen, the page shall load the feed again and show the
  icon loader, whole and at one fixed place, for one full lap or more after the
  finger goes up.
- **Rationale:** Sean wants the refresh of each feed app. The user must see that
  it did a job, also when the answer is instant. The pull draws the four boxes
  and their ticks, so the user sees when it starts. iOS draws nothing above
  the top edge of the page, so the loader is fixed to the screen. The rubber band is the one
  of iOS: a page can read it, but cannot tune it. A browser has its own pull to
  refresh, so the page adds none there.
- **Verification:** Test — `apps/habits/e2e/pull.mjs`. The test sets `scrollY`
  itself, because Chrome has no rubber band. Try a change on an iPhone.
- **Relations:** none

## REQ-HABITS-043 — An eye hides a habit from the log page

- **Status:** active
- **Source:** sean
- **Origin:** #1592
- **Type:** functional
- **Priority:** P2
- **Statement:** When a user taps the eye of a habit on the log, the page shall
  show only the words "hidden habit" in its row, with nothing of its entry, and
  leave it out of the count and of the colours of the days, until the user taps the eye again.
- **Rationale:** Sean takes screenshots of the log. This is not the lock: the
  habit does not change, followers see the same as before, and nothing goes to
  the server. A new start of the app shows all the habits.
- **Verification:** Test — `apps/habits/e2e/hide.mjs`
- **Relations:** none
