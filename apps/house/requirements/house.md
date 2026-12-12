# REQ-HOUSE — the house panel backend

The house panel shows room readings, the weather and the trains on a wall
tablet and on home.seanmizen.com. `house-be` keeps the readings and the
devices in SQLite, and serves the dashboard JSON. Room readings show when
the house is empty, so they need a token. The weather and the trains are
the same for each house in the area, so they do not.

---

## REQ-HOUSE-001 — The data is in SQLite on a named volume

- **Status:** active
- **Source:** sean
- **Origin:** #1282
- **Type:** constraint
- **Priority:** P2
- **Statement:** The house backend shall keep its readings and devices in one
  SQLite file on a named Docker volume.
- **Rationale:** A redeploy makes a new container. The readings must stay
  for 10 years, so the file cannot be in the container or in the checkout
  (`.claude/rules/docker.md`).
- **Verification:** Inspection — `apps/house/house-be/src/db.ts`
- **Relations:** none

## REQ-HOUSE-002 — Raw readings for 30 days, then 15-minute buckets

- **Status:** active
- **Source:** sean
- **Origin:** #1282
- **Type:** functional
- **Priority:** P2
- **Statement:** When a raw reading is older than 30 days, the house backend
  shall replace it with its 15-minute bucket of mean, minimum, maximum and
  count.
- **Rationale:** A sensor posts about once a minute. Ten years of raw
  readings is too much data for a small server. The bucket keeps the shape
  of each day. The count lets a late reading merge into its bucket with the
  correct weight.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "old raw readings become 15-minute buckets"
  - Test — `apps/house/house-be/src/house.test.ts` › "a late reading merges into its bucket by count"
- **Relations:** none

## REQ-HOUSE-003 — Ten years of data

- **Status:** active
- **Source:** sean
- **Origin:** #1282
- **Type:** functional
- **Priority:** P3
- **Statement:** When a 15-minute bucket is older than 10 years, the house
  backend shall delete it.
- **Rationale:** Sean asked to keep 10 years. Without a limit, the file
  grows for ever.
- **Verification:** Test — `apps/house/house-be/src/house.test.ts` › "buckets older than 10 years are deleted"
- **Relations:** depends-on REQ-HOUSE-002

## REQ-HOUSE-004 — Only a hash of each token and code

- **Status:** active
- **Source:** sean
- **Origin:** #1282
- **Type:** constraint
- **Priority:** P1
- **Statement:** The house backend shall store a SHA-256 hash of each device
  token and pairing code, and never the token or code itself.
- **Rationale:** A copy of the database (a backup, a stolen disk) must not
  let a person read the rooms or post false readings. The tokens are 32
  random bytes, so a hash with no salt is enough.
- **Verification:** Test — `apps/house/house-be/src/house.test.ts` › "the database keeps a hash of the token, not the token"
- **Relations:** none

## REQ-HOUSE-005 — Each token does one job

- **Status:** active
- **Source:** sean
- **Origin:** #1282
- **Type:** functional
- **Priority:** P1
- **Statement:** If a request to the dashboard or to the readings route has
  no token of the correct role, house and room, then the house backend shall
  refuse it with 401 or 403.
- **Rationale:** A sensor token posts readings for its own room only. A
  kiosk token reads its own house's dashboard only. A lost sensor cannot
  read the house, and a lost tablet cannot write false readings. Room data
  shows when the house is empty, so the dashboard needs a token.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "the dashboard needs a kiosk token"
  - Test — `apps/house/house-be/src/house.test.ts` › "a sensor token cannot read the dashboard"
  - Test — `apps/house/house-be/src/house.test.ts` › "a kiosk token cannot post readings"
  - Test — `apps/house/house-be/src/house.test.ts` › "a sensor posts for its own room only"
  - Test — `apps/house/house-be/src/house.test.ts` › "a revoked token stops at once"
  - Test — `apps/house/house-be/src/house.test.ts` › "a token of another house cannot read this house"
- **Relations:** none

## REQ-HOUSE-006 — A pairing code works once, for 15 minutes

- **Status:** active
- **Source:** sean
- **Origin:** #1282
- **Type:** functional
- **Priority:** P2
- **Statement:** When a device sends a pairing code that is not used and is
  less than 15 minutes old, the house backend shall give the device a new
  token and mark the code as used.
- **Rationale:** The admin makes the code. The device gets its long token
  with no person typing it. A short code is easy to guess, so it is good
  once, for a short time, with 10 attempts a minute for each address.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "a code works once"
  - Test — `apps/house/house-be/src/house.test.ts` › "a code stops after its time"
  - Test — `apps/house/house-be/src/house.test.ts` › "too many attempts get 429"
- **Relations:** depends-on REQ-HOUSE-004

## REQ-HOUSE-007 — The admin routes need Cloudflare Access

- **Status:** active
- **Source:** sean
- **Origin:** #1282
- **Type:** constraint
- **Priority:** P1
- **Statement:** If a request to an `/api/house/admin` route has no valid
  Cloudflare Access JWT for the house application, then the house backend
  shall refuse it.
- **Rationale:** The admin routes make pairing codes and revoke devices.
  Cloudflare Access signs Sean in. The backend checks the signature, the
  application's AUD, the issuer and the time itself, so a request that does
  not come through Access (the LAN, a wrong tunnel rule) also fails. With no
  Access settings the routes answer 503. `HOUSE_DEV_ADMIN` is for local
  development and cannot be on with Access or in production.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "the Access JWT must have a good signature, aud, issuer and time"
  - Test — `apps/house/house-be/src/house.test.ts` › "with no Access and no dev flag, the admin routes answer 503"
- **Relations:** none

## REQ-HOUSE-008 — Mock data for a room with no sensor

- **Status:** active
- **Source:** sean
- **Origin:** #1282
- **Type:** functional
- **Priority:** P3
- **Statement:** While mock mode is on, the house backend shall show mock
  readings for each room that has no real reading in the history window.
- **Rationale:** Dummy data shows the panel with no sensors. Mock mode is
  on in local dev (`backend-dev`) and off in production, where a room with
  no sensor shows no readings. The mock data is in memory only, so it never
  mixes with the real readings. A room changes to real data when its sensor
  posts, one room at a time.
- **Verification:** Test — `apps/house/house-be/src/house.test.ts` › "a room with no real data shows the mock data"
- **Relations:** none

## REQ-HOUSE-009 — The public data needs no token

- **Status:** active
- **Source:** sean
- **Origin:** #1282
- **Type:** functional
- **Priority:** P2
- **Statement:** The house backend shall serve the time, the weather and the
  trains at `/api/house/public` with no token and with no room data.
- **Rationale:** Sean wants one generic tablet image, also for the
  neighbours. It shows the area's data with no key. Pairing a tablet to a
  house adds the rooms.
- **Verification:** Test — `apps/house/house-be/src/house.test.ts` › "needs no token and has no room data"
- **Relations:** none

## REQ-HOUSE-010 — The web page shows the tablet's pixels

- **Status:** active
- **Source:** sean
- **Origin:** #1283
- **Type:** constraint
- **Priority:** P2
- **Statement:** The house panel view of the web page shall draw the panel
  with the tablet's `view.zig`, compiled to WebAssembly, into an 800x480
  canvas.
- **Rationale:** Sean wants the panel view to look the same as the tablet,
  pixel for pixel. A second layout in HTML would drift from the tablet. The
  canvas scales by whole device pixels when it can, with no smoothing. The
  panel view is at `/panel` and in the popup of the dashboard
  (REQ-HOUSE-016).
- **Verification:** Inspection — `apps/house/panel/src/wasm.zig`
- **Relations:** none

## REQ-HOUSE-011 — A tap turns the District box

- **Status:** active
- **Source:** sean
- **Origin:** #1300
- **Type:** functional
- **Priority:** P2
- **Statement:** When a person taps the District box, the house panel shall
  show the next page of the District box only, and stop auto mode.
- **Rationale:** Sean wants each box on the panel to work the same way as a
  room card. Page 0 is the line status and the reason. Each direction has a
  page with more trains than the one-line summary. Dots in the title bar
  show the page. The tablet and the web page use the same rules.
- **Verification:** Inspection — `apps/house/panel/src/view.zig` (`district`), `apps/house/panel/src/main.zig` (`runPanel`), `apps/house/src/PanelView.tsx`
- **Relations:** amended-by REQ-HOUSE-013

## REQ-HOUSE-012 — The District box turns with the room cards

- **Status:** active
- **Source:** sean
- **Origin:** #1300
- **Type:** functional
- **Priority:** P2
- **Statement:** While the panel is in auto mode, the house panel shall show
  District page `step` modulo the page count, and change it with the room
  cards every 12 s.
- **Rationale:** In auto mode all boxes change page at the same time. When
  auto mode starts again, it starts from page 0, as the room cards do.
- **Verification:** Inspection — `apps/house/panel/src/main.zig` (`runPanel`), `apps/house/src/PanelView.tsx`
- **Relations:**
  - depends-on REQ-HOUSE-011
  - amended-by REQ-HOUSE-013

## REQ-HOUSE-013 — Auto mode is off until a person turns it on

- **Status:** active
- **Source:** sean
- **Origin:** #1310
- **Type:** functional
- **Priority:** P2
- **Statement:** The house panel shall start with auto mode off and each
  room card on its first metric (the temperature), and turn auto mode on
  or off only when a person taps the auto button or a box.
- **Rationale:** Sean wants the screen to stay where he leaves it. Before,
  the pages turned by themselves, and a tap stopped them for 60 s only. Now
  only the auto button starts auto mode. The button or a tap on a box
  stops it. The button shows a play mark (auto) or
  pause bars (pause), with no word (REQ-HOUSE-018). The tablet and the WASM view use the same rules.
- **Verification:** Inspection — `apps/house/panel/src/main.zig` (`runPanel`), `apps/house/panel/src/view.zig` (`header`), `apps/house/src/PanelView.tsx`
- **Relations:**
  - amends REQ-HOUSE-011
  - amends REQ-HOUSE-012
  - amended-by REQ-HOUSE-018

## REQ-HOUSE-014 — The metrics of the Sensirion SEN6x

- **Status:** active
- **Source:** sean
- **Origin:** #1310
- **Type:** functional
- **Priority:** P2
- **Statement:** The house backend shall accept and keep each output of the
  Sensirion SEN6x family: `temp`, `humidity`, `co2`, `voc`, `nox`, `pm1`,
  `pm25`, `pm4`, `pm10` and `hcho`, with VOC and NOx as indexes from 1 to
  500 (unit `idx`), not ppb.
- **Rationale:** The room sensor is a SEN6x, and Sean has not chosen the
  model. SEN66, SEN68 and SEN69C all give PM1.0, PM2.5, PM4.0, PM10,
  humidity, temperature, the VOC index and the NOx index. CO2 is on SEN66
  and SEN69C only. HCHO (ppb) is on SEN68 and SEN69C only, so no room in
  `config.json` lists it, but the backend keeps it when a sensor sends it.
  The Sensirion VOC index is 100 for the mean of the last 24 h. The NOx
  index is 1 for clean air. A room card on the panel has space for six
  metrics (temp, humidity, CO2, VOC, PM2.5, PM10). The web dashboard shows
  each metric of the room.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "the backend knows each SEN6x output"
  - Test — `apps/house/house-be/src/house.test.ts` › "a sensor posts the new metrics"
  - Test — `apps/house/house-be/src/house.test.ts` › "the panel gets its six metrics, the web dashboard gets all"
  - Test — `apps/house/house-be/src/house.test.ts` › "the mock data keeps VOC and NOx in the index range"
- **Relations:** none

## REQ-HOUSE-015 — The web dashboard shows the readings of each room

- **Status:** active
- **Source:** sean
- **Origin:** #1310
- **Type:** functional
- **Priority:** P2
- **Statement:** The house web dashboard shall show a graph and a table of
  each metric of a room over a time range that the person selects, from
  6 h to 1 year, and a table of the devices and their tokens.
- **Rationale:** Sean wants to browse the data, the devices and the tokens.
  The data comes from `/api/house/admin/rooms` and
  `/api/house/admin/readings`, which need Cloudflare Access
  (REQ-HOUSE-007). The server keeps only the hash of each token
  (REQ-HOUSE-004), so the page shows the state of each token, never the
  token. The dashboard uses MUI and MUI X (Data Grid, Charts), the set that
  the other apps of the repository use. A new page is one entry in
  `PAGES` (`apps/house/src/Layout.tsx`).
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "the readings of a room over a time range"
  - Test — `apps/house/house-be/src/house.test.ts` › "a bad room or range gets 404 or 400"
  - Test — `apps/house/house-be/src/house.test.ts` › "the readings route needs Cloudflare Access (REQ-HOUSE-007)"
  - Inspection — `apps/house/src/RoomPage.tsx`
- **Relations:** depends-on REQ-HOUSE-007

## REQ-HOUSE-016 — The panel view opens as a popup of 800x480

- **Status:** active
- **Source:** sean
- **Origin:** #1310
- **Type:** functional
- **Priority:** P3
- **Statement:** When a person presses "Open the panel", the house web
  dashboard shall open the WASM panel view in a popup window of 800x480.
- **Rationale:** Sean wants a normal dashboard as the page, and the panel
  view only as a popup at the tablet's size. So the home page `/` goes to
  the dashboard at `/admin`. A screen
  with a kiosk token, or with no token, uses `/panel`.
- **Verification:** Inspection — `apps/house/src/Layout.tsx` (`openPanel`), `apps/house/src/index.tsx`
- **Relations:** depends-on REQ-HOUSE-010

## REQ-HOUSE-017 — Compact y axes with round steps

- **Status:** active
- **Source:** sean
- **Origin:** #1310
- **Type:** constraint
- **Priority:** P3
- **Statement:** Each graph of the house panel and the web dashboard shall
  put its y labels on a few round steps (1, 2 or 5 x 10^n), right-aligned
  in a gutter as wide as the widest label.
- **Rationale:** Sean said that the y labels looked slapdash, with too much
  margin and unused space. A fixed gutter of four characters left a gap
  for two-digit labels. On the panel, the bounds of the axis are on the
  steps, so the top and bottom lines have labels.
- **Verification:** Inspection — `apps/house/panel/src/view.zig` (`Axis`, `graph`), `apps/house/src/RoomPage.tsx` (`yAxisWidth`)
- **Relations:** none

## REQ-HOUSE-018 — The panel header shows the image version and a settings cog

- **Status:** active
- **Source:** sean
- **Origin:** #1317
- **Type:** functional
- **Priority:** P1
- **Statement:** The house panel shall show the image version (semver) under
  the status in the top-right corner, and a cog at the right end of the
  header that opens the settings.
- **Rationale:** Sean must see which version each tablet runs, to check an
  update from across the room. There is room for 7 characters between the
  auto button (now an icon only) and the cog. The cog replaces the hidden
  long press as the way to the settings (Wi-Fi setup until the settings
  menu exists). A PC run shows the version only with `--version`.
- **Verification:** Test — the versionFrom test in
  `apps/house/panel/src/view.zig`, and a PNG with `--version v0.1.0`
- **Relations:**
  - amends REQ-HOUSE-013
  - amended-by REQ-HOUSE-019

## REQ-HOUSE-019 — The cog opens a settings menu

- **Status:** active
- **Source:** sean
- **Origin:** #1318
- **Type:** functional
- **Priority:** P2
- **Statement:** When a person taps the cog, or presses the status corner
  for 2 s, the house panel shall show a settings menu with one row of at
  least 80 px in height for each item: Wi-Fi, Pong, Snake and About.
- **Rationale:** Sean wants the settings to hold more than Wi-Fi. Device
  pairing and "Add smart meter" (in trains-only mode) come later, so a new
  item is one entry in `entries` (`menu.zig`) and one action in
  `runPanel`. About shows the name, the version and the address, so a
  person can identify a tablet without SSH. The rows are large for a
  finger. With no touch for 2 minutes, the menu goes back to the panel.
- **Verification:**
  - Test — `apps/house/panel/src/menu.zig` › "menu: each row opens its item, Close closes"
  - Demonstration — a PNG with `--screen menu` and `--screen about`
- **Relations:**
  - amends REQ-HOUSE-018
  - amended-by REQ-HOUSE-022
  - amended-by REQ-HOUSE-044

## REQ-HOUSE-020 — Two-player Pong on the panel

- **Status:** active
- **Source:** sean
- **Origin:** #1319
- **Type:** functional
- **Priority:** P3
- **Statement:** While Pong is open, the house panel shall move the left
  paddle with a finger on the left half and the right paddle with a finger
  on the right half, draw at least 30 frames per second, and go back to
  the panel after Exit or after 2 minutes with no touch.
- **Rationale:** Sean wants neighbours to play with guests, one at each
  side of the screen. The silead driver (gsl1680) reports up to 5 fingers
  (multi-touch protocol B), so two players can play at the same time. If a
  device gives one pointer only, a side with no finger for 3 s plays by
  itself, so one person can play alone. The A23 has no GPU in use. So a
  frame draws only the areas that changed (about 1 000 px, not 384 000),
  and the game skips the dashboard fetch, which can stop the loop for
  seconds. The game is original: plain shapes, no art or name of a
  commercial game.
- **Verification:**
  - Test — `apps/house/panel/src/pong.zig` › "pong: a frame draws only the areas that changed"
  - Test — `apps/house/panel/src/pong.zig` › "pong: exit after 2 minutes with no touch"
  - Test — `apps/house/panel/src/pong.zig` › "pong: Exit is a tap on the button, a drag off it does nothing"
  - Demonstration — `house-panel --bench`, and a PNG with `--screen pong`
- **Relations:** depends-on REQ-HOUSE-019

## REQ-HOUSE-021 — Close is at the top right on each panel screen

- **Status:** active
- **Source:** sean
- **Origin:** #1325
- **Type:** constraint
- **Priority:** P1
- **Statement:** Each house panel screen that a person opens from the menu
  shall have one Close button, at the same place at the top right.
- **Rationale:** Sean: the exit buttons of Pong, About and Wi-Fi must be at
  the same place. One place is easy to learn and to find.
- **Verification:** Test — `apps/house/panel/src/menu.zig` (About's Close),
  `apps/house/panel/src/pong.zig` (Close is a tap on the button)
- **Relations:** none

## REQ-HOUSE-022 — Snake on the panel

- **Status:** active
- **Source:** sean
- **Origin:** #1330
- **Type:** functional
- **Priority:** P3
- **Statement:** While Snake is open, the house panel shall turn the snake
  in the direction of each swipe of 30 px or more, and go back to the panel
  after Close or after 2 minutes with no touch.
- **Rationale:** Sean: "snake please." A second game for one player, next
  to Pong. The grid has cells of 24 px below the top bar, so a finger can
  aim. The snake cannot turn back on itself. A hit on a wall or on the
  snake ends the game. Each food adds one cell and one point, and each
  point makes a step 3 ms shorter (160 ms to 70 ms). As in Pong, a frame
  draws only the cells that changed, and the game skips the dashboard
  fetch. The tablet keeps its best score in `--best-file`
  (`/cfg/snake-best`). The panel writes a temp file and renames it, so a
  power cut cannot leave half a file. The game is original: plain shapes,
  no art or name of a commercial game.
- **Verification:**
  - Test — `apps/house/panel/src/snake.zig` › "snake: a swipe of 30 px turns, a shorter one does not, no turn back"
  - Test — `apps/house/panel/src/snake.zig` › "snake: a step draws only the cells that changed"
  - Test — `apps/house/panel/src/snake.zig` › "snake: exit after 2 minutes with no touch"
  - Test — `apps/house/panel/src/snake.zig` › "snake: Close is a tap on the button, a drag off it does nothing"
  - Demonstration — `house-panel --bench`, and a PNG with `--screen snake` and `--screen snake-over`
- **Relations:** amends REQ-HOUSE-019

## REQ-HOUSE-023 — The Snake best score stays on the tablet

- **Status:** active
- **Source:** sean
- **Origin:** #1333
- **Type:** functional
- **Priority:** P3
- **Statement:** The house panel shall keep the Snake best score on the
  tablet only, and send no score to a server.
- **Rationale:** Sean does not want device names or scores on a server, or
  readable by other persons. The tablet keeps its best score in
  `--best-file` (`/cfg/snake-best`). A tablet with no `/cfg` (a tablet
  that starts from SD) forgets its best score when it restarts.
- **Verification:**
  - Inspection — `apps/house/panel/src/main.zig` and `apps/house/panel/src/snake.zig`: Snake makes no HTTP call
  - Test — `apps/house/panel/src/snake.zig` › "snake: a lower score does not change the best score (REQ-HOUSE-023)"
  - Demonstration — a PNG with `--screen snake-over`
- **Relations:** depends-on REQ-HOUSE-022

## REQ-HOUSE-024 — The panel can forget the saved Wi-Fi network

- **Status:** active
- **Source:** sean
- **Origin:** #1335
- **Type:** functional
- **Priority:** P1
- **Statement:** When a person taps Forget on the saved Wi-Fi network and
  then taps Forget to confirm, the house panel shall run `wifi-forget` and
  then show no network in use.
- **Rationale:** Sean: "I'd like a device to be able to forget a wifi
  network, please." The saved network is the first row of the Wi-Fi setup
  list, also when it is not in range, so Forget is always there. The
  Forget button has a tap area of 44 px or more. The confirm step (`Forget
  <name>?`, Cancel and Forget) stops an accidental tap. Close stays at the
  top right (REQ-HOUSE-021). With no saved network, the next start opens
  Wi-Fi setup by itself.
- **Verification:**
  - Test — `apps/house/panel/src/setup.zig` › "forget: the network in use is first, Forget asks to confirm, Cancel goes back (REQ-HOUSE-024)"
  - Test — `apps/house/panel/src/setup.zig` › "forget: a saved network that is not in range has a row with Forget (REQ-HOUSE-024)"
  - Test — `apps/house/panel/src/setup.zig` › "forget: after Forget, no network is in use and no row has Forget (REQ-HOUSE-024)"
  - Demonstration — PNGs with `--setup list`, `--setup list-away` and `--setup forget`
- **Relations:** depends-on REQ-NETTHINGS-012

## REQ-HOUSE-025 — The backend gives the newest tablet image to each tablet

- **Status:** active
- **Source:** sean
- **Origin:** #1286
- **Type:** functional
- **Priority:** P1
- **Statement:** When a client sends `GET /api/house/netthings/latest`, the
  house backend shall send the newest complete `netthings-vX.Y.Z` GitHub
  Release that is not a draft or a pre-release (version, URL, size,
  SHA-256, signature, and the urgent signature of an urgent release),
  with no token, and call GitHub at most once in 10 minutes.
- **Rationale:** Neighbour tablets have no token, and they update too. The
  tablet checks the signature itself (REQ-NETTHINGS-014), so the route
  gives nothing secret. GitHub's "latest release" belongs to another
  project, so the backend filters the list. GitHub allows 60 calls each
  hour with no token, so the backend keeps its answer for 10 minutes, and
  keeps the last answer when GitHub does not answer. `?format=text` gives
  the lines that the tablet's shell reads. The asset
  `kernel.itb.urgent.sig` gives the line `urgent-sig` (REQ-NETTHINGS-023).
  A bad urgent signature does not stop the release: it is then not urgent.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "the newest complete netthings-v* release, with no token"
  - Test — `apps/house/house-be/src/house.test.ts` › "an urgent release gives its urgent-sig line (REQ-NETTHINGS-023)"
  - Test — `apps/house/house-be/src/house.test.ts` › "a bad urgent signature: the release stays, not urgent"
  - Test — `apps/house/house-be/src/house.test.ts` › "GitHub gets one call in each cache time, and an error keeps the last answer"
- **Relations:** depends-on REQ-NETTHINGS-013

## REQ-HOUSE-026 — The devices page shows the image version of each tablet

- **Status:** active
- **Source:** sean
- **Origin:** #1286
- **Type:** functional
- **Priority:** P2
- **Statement:** When a paired tablet sends its image version to
  `/api/house/hello`, the house dashboard shall show that version on the
  devices page.
- **Rationale:** Sean must see which tablets have an update, with no access
  to them. Only a tablet with a token can call `/hello`, so a tablet with
  no token is not listed.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "hello keeps the version, and the devices list shows it"
  - Inspection — `apps/house/src/Devices.tsx`, `apps/house/panel/src/main.zig`
- **Relations:** depends-on REQ-HOUSE-025

## REQ-HOUSE-027 — The panel accepts a renewed site certificate with no restart

- **Status:** active
- **Source:** sean
- **Origin:** #1347
- **Type:** functional
- **Priority:** P1
- **Statement:** When the site certificate is renewed while the panel runs,
  the panel shall go on fetching the dashboard with no restart.
- **Rationale:** Zig's HTTP client reads the clock once, when it loads the
  CA bundle, and checks each later certificate against that time. A tablet
  that runs for days then refuses a certificate that became valid after it
  started, and the panel shows old data. The panel sets the time again
  before each fetch.
- **Verification:**
  - Inspection — `apps/house/panel/src/main.zig` › `refreshTlsTime`
- **Relations:** none

## REQ-HOUSE-028 — The backend keeps a register of the netthings tablets

- **Status:** active
- **Source:** sean
- **Origin:** #1349
- **Type:** functional
- **Priority:** P2
- **Statement:** When a tablet sends its id and image version with its
  update check (`GET /api/house/netthings/latest?id=&version=`), the house
  backend shall keep the id, the first time, the last time and the version
  of that tablet, and no IP address.
- **Rationale:** Some tablets have no token, so `/hello` cannot list
  them (REQ-HOUSE-026). Each tablet checks for updates, so the check is the
  check-in. The id is the end of the MAC address (4 hex digits). It is not
  a secret, so the route needs no token. There are at most 65536 ids, so
  the register cannot grow without limit. An address can tell where a
  tablet is, so the backend does not keep it.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "the update check is a check-in: id, first seen, last seen, version, no IP"
  - Test — `apps/house/house-be/src/house.test.ts` › "a bad id is not kept, a bad version keeps the last one"
- **Relations:**
  - depends-on REQ-NETTHINGS-018
  - refines REQ-HOUSE-026

## REQ-HOUSE-029 — The devices page lists each tablet, with a label and flags

- **Status:** active
- **Source:** sean
- **Origin:** #1349
- **Type:** functional
- **Priority:** P2
- **Statement:** The devices page shall list each tablet in the register,
  with or without a token, with its label, version, last check and flags,
  and let a signed-in admin change the label and the flags.
- **Rationale:** Sean must see each tablet, and turn on a feature for one
  tablet only. A label can tell where a tablet is, and the repo is
  public, so the labels and the flags are in the backend database only,
  never in git. Only the admin routes (Cloudflare Access, REQ-HOUSE-007)
  can change them.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "Sean sets a label and flags, and the config route gives the flags with no token"
  - Test — `apps/house/house-be/src/house.test.ts` › "the backend refuses bad edits, and gives 404 for an id that has not checked in"
  - Test — `apps/house/house-be/src/house.test.ts` › "the tablet routes need Access"
  - Inspection — `apps/house/src/Tablets.tsx`
- **Relations:**
  - depends-on REQ-HOUSE-028
  - depends-on REQ-HOUSE-007

## REQ-HOUSE-030 — The backend gives the flags of one tablet with no token

- **Status:** active
- **Source:** sean
- **Origin:** #1349
- **Type:** functional
- **Priority:** P2
- **Statement:** When a client sends `GET
  /api/house/netthings/config?id=<id>`, the house backend shall send the
  flags of that tablet as JSON, with no token, and no flags for an id that
  is not in the register.
- **Rationale:** A tablet with no token reads its flags too. The flags are
  not secret. A flag only turns on code that is in the signed image
  already, so a person who reads or guesses the flags gets nothing.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "Sean sets a label and flags, and the config route gives the flags with no token"
  - Test — `apps/house/house-be/src/house.test.ts` › "an unknown id gets no flags, a bad id gets 400"
- **Relations:** depends-on REQ-HOUSE-029

## REQ-HOUSE-031 — The panel reads its flags at the start and each hour

- **Status:** active
- **Source:** sean
- **Origin:** #1349
- **Type:** functional
- **Priority:** P2
- **Statement:** The panel shall read the flags of its tablet id from
  `/api/house/netthings/config` at the start and then each hour, with an
  HTTP client that checks the TLS certificate, and keep the last good copy
  in `/cfg/panel-flags.json` for a start with no network.
- **Rationale:** The busybox wget of `nt-update` does not check the TLS
  certificate, so a flag that it read could come from another server. The
  panel's Zig client checks it. The copy in `/cfg` keeps the flags after a
  restart with no network. A failed read keeps the flags that the panel
  has, and tries again after 5 minutes. A flag that the image does not know
  does nothing. The demo flag `show-id` shows the tablet id small at the
  bottom right.
- **Verification:**
  - Test — `apps/house/panel/src/flags.zig` › "parse: the known flags, and an unknown flag does nothing"
  - Test — `apps/house/panel/src/flags.zig` › "parse: a bad or other copy is not a good copy"
  - Test — `apps/house/panel/src/view.zig` › "the tablet id shows at the bottom right only with the flag"
  - Inspection — `apps/house/panel/src/main.zig` › `TabletConfig`
- **Relations:** depends-on REQ-HOUSE-030

## REQ-HOUSE-032 — The panel shows where the sensor pairing button is

- **Status:** active
- **Source:** sean
- **Origin:** #1350
- **Type:** functional
- **Priority:** P2
- **Statement:** When the sensor guide screen opens or gets a tap, the
  house panel shall show an animation from the front of the Shelly H&T
  Gen3 to its pairing button, with the last frame for about 8 s, next to
  a big arrow and a picture of the display that the sensor shows after a
  press.
- **Rationale:** The pairing button is a small black button on the white
  board inside the case, under the back cover. A person does not find it
  with no help. The guide is for a neighbour who does not know the
  device, so it has no jargon, and the art agrees with the real sensor.
  The animation has one camera: the same angle, scale and position in
  each frame, so nothing jumps. The sensor turns over in steps, so the
  direction is clear. The flat tip of a screwdriver goes into the slot at
  the bottom of the back cover and levers it, and the cover lifts from
  that edge and comes off. The cover has the same size and outline as
  the case. The last frame has a red circle and a
  red arrow on the button. Each frame has words, under the animation:
  "Remove the back cover of the sensor. Press the black button once."
  Only the last frame adds "Tap to see the animation again." (Sean's
  words). The picture on the right shows "SEt" and
  "AP", as the real display does after the press: "do this, then you
  see this". The picture is faint until the last frame. The status line
  at the top is a parameter, so a pairing screen can show its state
  there. The art is original flat cartoon art, with no photo, no text
  labels and no brand mark. The panel embeds it as runs of palette
  indexes, so `zig build` needs no SVG tool. The tablet binary grows by
  about 140 KB.
- **Verification:**
  - Test — `apps/house/panel/src/sensor_guide.zig` › "sensor guide: key frames 1.2 s, the frames between them less, the last frame 8 s, then again"
  - Test — `apps/house/panel/src/sensor_guide.zig` › "sensor guide: a tap plays it again from frame 1, Close closes"
  - Test — `apps/house/panel/src/sensor_guide.zig` › "sensor guide: the screen fits, the words show in each frame, and only the last frame has the red marks and the hint"
  - Demonstration — a PNG with `--screen sensor-guide:N`, N from 1 to 11
- **Relations:** depends-on REQ-HOUSE-021

## REQ-HOUSE-033 — The panel sets the screen brightness in 5 steps

- **Status:** active
- **Source:** sean
- **Origin:** #1356
- **Type:** functional
- **Priority:** P2
- **Statement:** When a person sets a brightness step (1 to 5) in the
  settings menu, the house panel shall set the tablet backlight to that
  step, keep the step in `/cfg/panel-brightness`, and set the same step at
  the next start.
- **Rationale:** The lowest step is not dark. A neighbour can make the wall tablet dimmer at night or
  brighter in a sunny room. The backlight is a PWM backlight with values 0
  to 10, and 0 is dark. The steps use 1, 2, 4, 7 and 10, so a person cannot
  make the screen dark and lose the menu. The low steps are close
  together, because the eye sees a small change at a low level. The panel writes `/cfg` (NAND)
  only when the step changes. With no file, the backlight stays at the
  kernel default (8 of 10).
- **Verification:**
  - Test — `apps/house/panel/src/brightness.zig` › "brightness: 5 steps, the lowest step is not dark"
  - Test — `apps/house/panel/src/brightness.zig` › "brightness: the step of a backlight value"
  - Test — `apps/house/panel/src/brightness.zig` › "brightness: the file in /cfg, old and new"
  - Test — `apps/house/panel/src/brightness.zig` › "brightness: each box is a tap target, and the screen fits"
  - Test — `apps/house/panel/src/menu.zig` › "menu: Brightness sets a step, a slide sets it at once, Close goes back"
  - Inspection — `apps/house/panel/src/main.zig` › `startBrightness`, `keepBrightness`
  - Demonstration — a PNG with `--screen brightness:N`, N from 1 to 5
- **Relations:** depends-on REQ-HOUSE-019

## REQ-HOUSE-034 — A neighbour adds a Shelly H&T sensor from the tablet

- **Status:** active
- **Source:** sean
- **Origin:** #1358
- **Type:** functional
- **Priority:** P1
- **Statement:** When a person taps "Add sensor" on the Sensors screen,
  the house panel shall scan for the setup network of a Shelly H&T Gen3,
  give the sensor the home Wi-Fi and the tablet's address, join the home
  Wi-Fi again, ask for a name, and then show the first reading.
- **Rationale:** A neighbour must add a sensor with no help and no app.
  The last screen says "Done. The sensor is paired - you may put it
  back together now." over the reading, with a note that the sensor can
  still show "SET" for a short time.
  The screens use plain words only. The status line says "Scanning for
  your sensor...", over the sensor guide (REQ-HOUSE-032). After 4 minutes
  with no sensor it says "Sensor not found. Press the black button once
  more." and the scan goes on. Close stops it. A failed connection goes
  back to the scan. The last setup request restarts the sensor
  (`Shelly.Reboot`), because the sensor joins the home Wi-Fi only after a
  restart. Without it, a second press of the black button was necessary.
  The name screen asks "Which room is this sensor in?". The default name
  is always "Kitchen". If no reading comes in 30 s, the waiting screen
  also says "Try pressing the black button once more." The Done button
  of the last screen goes to the home screen of the panel.
  A tablet keeps up to 12 sensors. `apps/house/panel/SHELLY.md` gives the requests and the
  sources.
- **Verification:**
  - Test — `apps/house/panel/src/pairing.zig` › "pairing: no sensor in 4 minutes is \"not found\", and the scan goes on"
  - Test — `apps/house/panel/src/pairing.zig` › "pairing: found, set up, named, first reading, done"
  - Test — `apps/house/panel/src/pairing.zig` › "pairing: the sensor fails to connect: back to the scan, and the try again message"
  - Test — `apps/house/panel/src/pairing.zig` › "pairing: the tablet cannot join its Wi-Fi again, or the setup never ends"
  - Test — `apps/house/panel/src/sensors.zig` › "rpc: the pairing requests, one JSON request on each line"
  - Demonstration — PNGs with `--screen pair-scanning`, `pair-not-found`, `pair-connecting`, `pair-name`, `pair-waiting`, `pair-done`, `pair-failed`, `pair-no-wifi`
  - Demonstration — on a tablet with no token, with a real sensor
- **Relations:**
  - depends-on REQ-HOUSE-032
  - depends-on REQ-NETTHINGS-019

## REQ-HOUSE-035 — Sensor readings stay on the tablet

- **Status:** active
- **Source:** sean
- **Origin:** #1358
- **Type:** constraint
- **Priority:** P1
- **Statement:** The house panel shall keep the readings, names and ids of
  its own sensors on the tablet only, with no copy to the house server.
- **Rationale:** Privacy: the readings show when a flat is empty. The
  panel also works with no internet. The sensor sends its readings to
  the tablet on the home network. The panel log has the sensor name, not
  the values.
- **Verification:** Inspection — `apps/house/panel/src/main.zig` › `Hub`
  (no request to the server has sensor data)
- **Relations:** none

## REQ-HOUSE-036 — The tablet receives the readings, and keeps the sensors pointed at it

- **Status:** active
- **Source:** sean
- **Origin:** #1358
- **Type:** functional
- **Priority:** P1
- **Statement:** When the tablet's address is not the address in the
  webhooks of one of its sensors, the house panel shall send the new
  address to that sensor while the sensor is awake.
- **Rationale:** The panel receives the readings at `GET /api/sensor` on
  TCP port 8780. A webhook URL holds an address, and the tablet has no
  mDNS name. After a pairing the tablet asks DHCP for its old address.
  The panel keeps the sensor's address from its last reading. It tries
  that address each 20 s, and at once after a reading. A sleeping sensor
  does not answer. One press of the black button keeps it awake for 3
  minutes. The panel answers 404 to an unknown id.
- **Verification:**
  - Test — `apps/house/panel/src/sensors.zig` › "receiver: a reading from the request line"
  - Test — `apps/house/panel/src/sensors.zig` › "rpc: a visit sends only what the sensor needs"
  - Test — `apps/house/panel/src/pairing.zig` › "pairing: the tablet comes back with another address: the sensor keeps the old one until a visit"
  - Demonstration — on a tablet: change its address, press the black button, and see the next reading
- **Relations:** depends-on REQ-HOUSE-034

## REQ-HOUSE-037 — The Sensors screen adds, renames and removes sensors

- **Status:** active
- **Source:** sean
- **Origin:** #1358
- **Type:** functional
- **Priority:** P1
- **Statement:** The Sensors row of the settings menu shall open a screen
  that lists the tablet's sensors with Change label and Remove, and "Add
  sensor", where Remove asks "Remove <name>?" with Cancel and Remove.
- **Rationale:** The menu has no room for three more rows, so one row
  opens a screen. Remove has a confirm step, as "Forget network" has
  (REQ-HOUSE-024). The panel writes `/cfg/sensors.json` only when it
  changes. One sensor shows as one wide card on the panel. More sensors
  show as cards in a row, as the rooms do, 3 at a time. Dots under the
  cards show the group. A tap on them, or auto mode, shows the next group.
  The list shows 4 sensors on each page.
- **Verification:**
  - Test — `apps/house/panel/src/sensor_screen.zig` › "sensors screen: Add, Change label, Remove with a confirm step, Close"
  - Test — `apps/house/panel/src/view.zig` › "more rooms than fit: groups of 3 cards, a pager, and auto mode shows each group"
  - Test — `apps/house/panel/src/sensor_screen.zig` › "sensors screen: the rows fit, a full store has no Add, idle only on the list"
  - Test — `apps/house/panel/src/sensors.zig` › "store: the file keeps names, ids and addresses; a bad file gives no sensors"
  - Test — `apps/house/panel/src/menu.zig` › "menu: each row opens its item, Close closes"
  - Test — `apps/house/panel/src/sensors.zig` › "cards: one card for each sensor, with a graph of the right length"
  - Demonstration — PNGs with `--screen sensors`, `sensors-empty`, `sensor-rename`, `sensor-remove`, `sensors-many`, `panel-sensors:1`, `panel-sensors:3`, `panel-sensors:5:1`
- **Relations:** depends-on REQ-HOUSE-019

## REQ-HOUSE-038 — Sensor history goes to flash at most once each 5 minutes

- **Status:** active
- **Source:** sean
- **Origin:** #1358
- **Type:** constraint
- **Priority:** P2
- **Statement:** The house panel shall write its sensor history (48 hours
  in RAM, in 15-minute buckets) to `/cfg` at most once each 5 minutes,
  and only after a change.
- **Rationale:** Flash wears with each write. The file is about 0.8 KB for
  each sensor, so with 12 sensors the panel writes at most about 2.8 MB a day to a UBI
  volume of 32 MiB, with wear levelling over the 2 GB UBI partition.
  That is a small part of the NAND life. A power cut loses at most 5
  minutes of readings. The sensor reports only a change, so a gap of less
  than 2.5 hours keeps the last value. The large UBI volume for sensor
  data does not exist yet. When it does, this history can move there.
- **Verification:**
  - Test — `apps/house/panel/src/sensors.zig` › "flush: at most one write each 5 minutes, and only after a change"
  - Test — `apps/house/panel/src/sensors.zig` › "history: buckets, the value holds between reports, gaps stay empty"
  - Test — `apps/house/panel/src/sensors.zig` › "history: the file keeps the buckets and the last reading"
- **Relations:** depends-on REQ-HOUSE-034

## REQ-HOUSE-039 — The panel goes to full brightness for 30 s after a tap

- **Status:** active
- **Source:** sean
- **Origin:** #1364
- **Type:** functional
- **Priority:** P1
- **Statement:** When the tick box "Go to full brightness for 30 seconds
  when the screen is tapped" is on and a person taps the screen, the house
  panel shall set the backlight to full brightness, do the normal action
  of the tap, and set the chosen step again 30 s after the last tap.
- **Rationale:** A dim step is good at night, but it is hard to read the
  screen at that step. A tap makes the screen easy to read for a short
  time. The tick box is on by default, and it is below the 5 steps on the
  Brightness screen. On the Brightness screen the panel shows the chosen
  step and no boost, so that a person can see the step. The panel keeps
  the tick box in `/cfg/panel-brightness` (line 2, `boost on` or `boost
  off`) and writes the file only when it changes. A file with line 1
  only is good: the boost is then on. The panel writes the backlight only
  when the value changes.
- **Verification:**
  - Test — `apps/house/panel/src/brightness.zig` › "brightness: full brightness for 30 s after the last tap"
  - Test — `apps/house/panel/src/brightness.zig` › "brightness: the file in /cfg, old and new"
  - Test — `apps/house/panel/src/menu.zig` › "menu: the tick box turns the boost off and on"
  - Inspection — `apps/house/panel/src/main.zig` › `runPanel` (the boost at the top of the main loop), `Backlight`
  - Demonstration — a PNG with `--screen brightness:N` and `--screen brightness:N:off`
- **Relations:** depends-on REQ-HOUSE-033

## REQ-HOUSE-040 — The tablet serves its live view on the home network

- **Status:** active
- **Source:** sean
- **Origin:** #1362
- **Type:** functional
- **Priority:** P1
- **Statement:** While the house panel runs on a tablet, the house panel
  shall serve a web page on port 80 (plain HTTP) that shows the same view
  as the tablet screen, live, with the WebAssembly view (`wasm.zig`) and
  the dashboard JSON that the panel drew last, with the cards of the
  tablet's own sensors.
- **Rationale:** A neighbour (or Sean) can see the tablet from a phone or
  a laptop on the same home Wi-Fi, at `http://wall-tablet.local/` or at
  the address of the tablet. The page has no access code: each device on
  the home Wi-Fi can open it (Sean's decision). The server runs on its
  own thread and serves one connection at a time. Each wait has a limit
  of 5 s, and each connection a limit of 2 minutes. So a slow or stopped
  phone never stops the drawing, and the fetch of the panel never stops
  the page. The binary embeds the wasm as gzip (about 70 KB), so the
  image needs no more files. The page asks for `/api/view` each 5 s, and
  the header `X-Data-Age` gives the age of the data, so the page shows
  the same status as the tablet. `/api/view` adds the sensor cards with
  `sensors.Cards.merge`, the function that the tablet screen uses, from
  the copy of the sensor store (`sensors.Share`): the sensor cards first,
  then the rooms of the server. A tablet with no server rooms (no token)
  sent `"rooms":[]` before, and the page showed no sensor card. With no
  server data, the view has only the sensor cards, in UK time.
- **Verification:**
  - Test — `apps/house/panel/src/web.zig` › "web: the page has the view, the downloads and the sentence about Not secure"
  - Test — `apps/house/panel/src/web.zig` › "web: the view is the JSON of the panel, with its age"
  - Test — `apps/house/panel/src/web.zig` › "web: the wasm is gzip, HEAD has no body, other methods and paths are refused"
  - Test — `apps/house/panel/src/web.zig` › "web: an added route comes first and gets the body"
  - Test — `apps/house/panel/src/web.zig` › "web: the view has the tablet's own sensor cards, as on the screen"
  - Test — `apps/house/panel/src/web.zig` › "web: a server room stays, after the sensor cards"
  - Inspection — `apps/house/panel/src/main.zig` › `startWeb`, `runPanel`
  - Demonstration — `house-panel --serve-demo --http-port 8089 --url URL`, then the page in a browser
- **Relations:** none

## REQ-HOUSE-041 — The tablet gives the sensor history as CSV

- **Status:** active
- **Source:** sean
- **Origin:** #1362
- **Type:** functional
- **Priority:** P1
- **Statement:** When a person opens the download of one sensor or of all
  sensors on the tablet's web page, the house panel shall send all the
  readings that the tablet keeps for them as CSV, with the time in UK
  time (GMT or BST) as `2026-12-11 10:45`, the temperature in °C and the
  humidity in %.
- **Rationale:** A neighbour can keep or chart the readings of their own
  sensors. `/sensors/<id>.csv` has the header
  `time,temperature_c,humidity_pct`. `/sensors.csv` has a `sensor` column
  first, so the rows of two sensors stay apart. A missing value is an
  empty field. The server reads the history in chunks with a time cursor,
  and writes each chunk to the connection, so a long history needs no
  more memory. The sensor store of the tablet gives the history through
  the interface `History` (`history.zig`), from a copy of the store that
  the main loop puts after each change (`sensors.Share`): one row for each
  hour of the year with a value (the means of the hour, REQ-HOUSE-054),
  up to the start of the 48 h history, then one row for each 15-minute
  bucket with a value (REQ-HOUSE-038). The columns do not change, so one
  file is plainer than two. The page says: "It has up to one year of
  readings: one row for each hour, and one row for each 15 minutes in
  the last 48 hours." With no
  sensors, the page says that there are no sensors. A neighbour reads UK
  time, and Excel, Numbers and Google Sheets read this form as a date and
  time. The tablet has no time zone data, so the panel calculates BST:
  from 01:00 UTC on the last Sunday of March to 01:00 UTC on the last
  Sunday of October. The file of one sensor has the name of its label,
  for example `Kitchen.csv`. A label with a character that is not a
  letter, a digit, a space or a hyphen gives `<id>.csv`, so the name is
  safe in the header and on each phone.
- **Verification:**
  - Test — `apps/house/panel/src/history.zig` › "history: the CSV of one sensor"
  - Test — `apps/house/panel/src/history.zig` › "history: the CSV of all sensors, an empty field for a missing value"
  - Test — `apps/house/panel/src/history.zig` › "history: the CSV reads in chunks, with no reading twice"
  - Test — `apps/house/panel/src/history.zig` › "history: UK times, GMT in winter and BST in summer"
  - Test — `apps/house/panel/src/history.zig` › "history: UK time across the BST switches"
  - Test — `apps/house/panel/src/web.zig` › "web: the file name is the sensor label, else the id"
  - Test — `apps/house/panel/src/web.zig` › "web: the CSV routes"
  - Test — `apps/house/panel/src/sensors.zig` › "share: the web page reads a copy of the store, in chunks, oldest first"
  - Test — `apps/house/panel/src/sensors.zig` › "share: the CSV has the hours of the year before the 15-minute rows"
  - Test — `apps/house/panel/src/sensor_year.zig` › "year: the CSV rows, the hours before the 48 h, oldest first"
- **Relations:**
  - depends-on REQ-HOUSE-040
  - depends-on REQ-HOUSE-038
  - depends-on REQ-HOUSE-054

## REQ-HOUSE-042 — The settings menu shows the page address as a QR code

- **Status:** active
- **Source:** sean
- **Origin:** #1362
- **Type:** functional
- **Priority:** P1
- **Statement:** When a person taps "Open on your phone" in the settings
  menu, the house panel shall show a QR code of `http://<address>/` (the
  address of the tablet), with the `.local` name and the address under
  it.
- **Rationale:** Many Android phones do not open `.local` names, so the
  code has the address. A phone camera opens it with no typing. The name
  comes from the file of the mDNS responder (`/tmp/mdns-names`, then
  `/tmp/mdns-name`). With no file, the name is `wall-tablet.local`. The
  encoder (`qr.zig`) is small and has no dependency: byte mode, level M,
  versions 1 to 5. It picks the mask with the same penalty count as
  Nayuki's qrcodegen, and its modules agree with it. A tablet with no
  Wi-Fi shows "This tablet is not on Wi-Fi." in place of the code. The
  words under the code are plain: "Scan this QR code with your phone",
  "Or type this into your phone's browser:", the name, "or <address>",
  and "Not working? Make sure you are on the Wi-Fi and your phone isn't
  using a VPN."
- **Verification:**
  - Test — `apps/house/panel/src/qr.zig` › "qr: the same modules as a reference encoder, with the same mask"
  - Test — `apps/house/panel/src/qr.zig` › "qr: the mask with the lowest penalty is the mask of the reference encoder"
  - Test — `apps/house/panel/src/qr.zig` › "qr: Reed-Solomon of the standard's example (1-M, HELLO WORLD)"
  - Test — `apps/house/panel/src/phone.zig` › "phone: the code on the screen is the address, and it fits"
  - Test — `apps/house/panel/src/phone.zig` › "phone: the .local name from the names file"
  - Test — `apps/house/panel/src/menu.zig` › "menu: Open on your phone shows the code, Close goes back"
  - Demonstration — a PNG with `--screen phone`, read by a QR decoder
- **Relations:**
  - depends-on REQ-HOUSE-019
  - depends-on REQ-HOUSE-040

## REQ-HOUSE-043 — The tablet's web page sends nothing to the house server

- **Status:** active
- **Source:** sean
- **Origin:** #1362
- **Type:** constraint
- **Priority:** P1
- **Statement:** The tablet's web page shall get all its data and files
  from the tablet only.
- **Rationale:** The page says that the data stays inside the home, so
  that must be true. The page has no external address: no
  font, script or analytics from another server. The routes read only the
  tablet's own data, and no route sends data to the house server. One
  sentence on the page tells why the browser says "Not secure": "This
  website only exists on your Wi-Fi - it, and all the data, stays inside
  your home." The page uses plain words (Sean: one word for one thing:
  Wi-Fi, sensor, tablet).
- **Verification:**
  - Test — `apps/house/panel/src/web.zig` › "web: the page has the view, the downloads and the sentence about Not secure"
  - Inspection — `apps/house/panel/src/web_page.html`
- **Relations:** depends-on REQ-HOUSE-040

## REQ-HOUSE-044 — The settings menu scrolls, and the games are in one Games row

- **Status:** active
- **Source:** sean
- **Origin:** #1368
- **Type:** functional
- **Priority:** P1
- **Statement:** When the rows of the settings menu are longer than the
  screen, the house panel shall scroll the rows with a finger drag, show a
  part of the next row at the bottom edge, and show a thin scrollbar at
  the right edge.
- **Rationale:** Sean: "cog menu should scroll. make it clear to users
  that it can scroll." More rows come (Sensors, Open on your phone). The
  rows are 78 px high and the list is 424 px high, so 5.4 rows show. A
  person sees the cut row at the bottom and knows that there is more
  below. The last row is "Games", with the second line "Pong, Snake". A
  tap on it opens a Games screen with one row for each game. A finger that moves more than 12 px scrolls and opens nothing. A
  smaller move is a tap. The scroll stops at the first row and at the last
  row. The scrollbar shows only when the rows do not fit. Its length shows
  the part of the rows on the screen, and its place shows the scroll. Pong
  and Snake are in one row, so the games do not push the settings down.
  The Games screen has Close at the top right (REQ-HOUSE-021), and Close
  goes back to the menu at the same scroll. The order is Wi-Fi,
  Brightness, the new rows, About, then Games. A new row is one line in
  `entries` (`menu.zig`).
- **Verification:**
  - Test — `apps/house/panel/src/menu.zig` › "menu: a small move is a tap, a drag scrolls and is not a tap (REQ-HOUSE-044)"
  - Test — `apps/house/panel/src/menu.zig` › "menu: the scroll stops at the top and at the bottom (REQ-HOUSE-044)"
  - Test — `apps/house/panel/src/menu.zig` › "menu: the screen shows a part of a row at the bottom edge (REQ-HOUSE-044)"
  - Test — `apps/house/panel/src/menu.zig` › "menu: the scrollbar shows only with more rows than fit, its length and place show the scroll (REQ-HOUSE-044)"
  - Test — `apps/house/panel/src/menu.zig` › "menu: Games is the last row, its hint names each game, and Close goes back (REQ-HOUSE-044)"
  - Demonstration — a PNG with `--screen menu`, `--screen menu-demo` (7 rows), `--screen menu-demo --scroll 9999` and `--screen games`
- **Relations:**
  - amends REQ-HOUSE-019
  - depends-on REQ-HOUSE-021

## REQ-HOUSE-045 — Cards that show the same metric share one y axis

- **Status:** active
- **Source:** sean
- **Origin:** #1370
- **Type:** functional
- **Priority:** P1
- **Statement:** When two or more room cards on the screen show the same
  metric at the same time, the house panel shall draw their graphs with one
  y range: the lowest and highest value of all those graphs, with the same
  minimum span, margin and round steps as one graph.
- **Rationale:** Sean said that the temperature graphs are hard to compare
  when each graph has its own y axis. With one range, a warm room shows
  higher than a cold room. Only the cards on the screen count, with the
  page of each card (a tap or auto mode). A card alone on its metric keeps
  its own range. A card with no data does not change the range. The
  "min and max" line of each card stays the values of that room. The web
  page runs the same `view.zig`, so it draws the same pixels.
- **Verification:**
  - Test — `apps/house/panel/src/view.zig` › "graphRanges: two cards with one metric share the range of both"
  - Test — `apps/house/panel/src/view.zig` › "graphRanges: a card alone on its metric keeps its own range"
  - Test — `apps/house/panel/src/view.zig` › "graphRanges: a card with no data has no range and does not change the others"
  - Test — `apps/house/panel/src/view.zig` › "graphRanges: only the points that the graph shows count"
  - Demonstration — a PNG with `--png` of a dashboard with different temperature spans in each room
- **Relations:** refines REQ-HOUSE-017

## REQ-HOUSE-046 — The Sensors screen deletes all readings on the tablet

- **Status:** active
- **Source:** sean
- **Origin:** #1371
- **Type:** functional
- **Priority:** P2
- **Statement:** When a person taps "Delete all readings on this tablet"
  on the Sensors screen and then Delete, the house panel shall delete the
  history, the hours of the year and the last reading of each sensor in
  RAM, in `/cfg/sensor-history.bin` and in `/cfg/sensor-year.bin`, and
  keep the sensors paired.
- **Rationale:** Sean shows the cards with a history for a demo, and then
  removes it. The confirm screen says "Delete all readings? This cannot
  be undone." with Cancel and Delete, as Remove has. The file write is at
  once, not at the next history write, so a restart does not bring the
  readings back.
- **Verification:**
  - Test — `apps/house/panel/src/sensors.zig` › "store: delete all readings, the sensors stay"
  - Test — `apps/house/panel/src/sensor_year.zig` › "year: Remove drops the hours of the sensor, Delete all drops all hours"
  - Test — `apps/house/panel/src/sensor_screen.zig` › "sensors screen: delete all readings with a confirm step; Done after a pairing goes home"
  - Demonstration — a PNG with `--screen sensor-clear`
- **Relations:** depends-on REQ-HOUSE-037

## REQ-HOUSE-047 — A developer imports a sensor history on the tablet

- **Status:** active
- **Source:** sean
- **Origin:** #1371
- **Type:** functional
- **Priority:** P3
- **Statement:** When a developer runs `house-panel --import-history
  FILE` on the tablet, the house panel shall add each series of the
  file to the history of the paired sensor with its id or its label, and
  skip a series with no paired sensor.
- **Rationale:** A demo needs cards with a real-looking history. The
  points of the last 48 h go into the 15-minute buckets. The points of
  the last 366 days also fill the hours of the year that have no value
  (REQ-HOUSE-054). An hour that the tablet has already keeps its
  values. The
  tool gives the file to the running panel through `/tmp` (RAM), so only
  the panel writes the files in `/cfg`, and the panel does not stop. The
  import adds no sensor (Sean's decision): a skipped series gets a log
  line with its name. Tests use made-up values only.
  No real readings go into git.
- **Verification:**
  - Test — `apps/house/panel/src/sensors.zig` › "import: a paired sensor by its label or its id, no new sensor, 48 h of buckets"
  - Inspection — `apps/house/panel/src/main.zig` › `importHistory`, `Hub.checkImport`
- **Relations:** depends-on REQ-HOUSE-038

## REQ-HOUSE-048 — A sensor that was paired before can be added again with one press

- **Status:** active
- **Source:** sean
- **Origin:** #1379
- **Type:** functional
- **Priority:** P1
- **Statement:** When a sensor that is not in the list sends a reading
  while "Add sensor" scans, or a removed sensor sends a reading in the
  hour after Remove, the house panel shall make that sensor ready to add
  with one press: it adopts the first sensor and shows the name screen,
  and it turns the setup network of the second sensor on again, once.
- **Rationale:** After the first reading the panel turns the setup
  network of the sensor off. One press of the black button opens the
  setup network only when it is on, so a removed sensor (or a sensor
  from another flat) was not found. Such a sensor is still on the Wi-Fi,
  and its webhooks point at this tablet. Its reading is the first
  reading, so Save on the name screen gives Done. The visit after the
  reading turns the setup network off, as after a setup. If a person adds a
  removed sensor again, the adopt path wins, and the setup network
  stays off. Tests use made-up ids and addresses only.
- **Verification:**
  - Test — `apps/house/panel/src/pairing.zig` › "pairing: a reading from a sensor that was paired before: adopted, named, done"
  - Test — `apps/house/panel/src/sensors.zig` › "removed sensor: remembered for 1 h, taken once at its next reading, forgotten when paired again"
  - Inspection — `apps/house/panel/src/main.zig` › `Hub.poll`, `Hub.startReopen`
- **Relations:** depends-on REQ-HOUSE-034

## REQ-HOUSE-049 — The tablet shows the energy usage of a Bright account as cards

- **Status:** active
- **Source:** sean
- **Origin:** #1383
- **Type:** functional
- **Priority:** P1
- **Statement:** While a Bright account with a meter is set up on the
  tablet, the house panel shall show an "Electricity" card (and a "Gas"
  card when the account has a gas meter) after the sensor cards, with
  today's cost in pounds as the big number ("Today so far", and "(plus
  provider charges)": the cost has no standing charge), today's
  usage in kWh as the small line, a graph with one bar for each
  half-hour of the last 48 h (the total of that half-hour, in pence, a
  missing half-hour as a gap, a dotted line at each UK midnight), the
  unit of the graph ("Pence per half hour") and the time of the newest
  half-hour. A tap shows the usage big, with its graph in kWh ("kWh per
  half hour"). With no cost resource, the card shows the usage big and
  has no cost line.
- **Rationale:** A neighbour with a smart meter wants to see the usage
  on the wall tablet. The supplier has no API, but Glow (the Bright app)
  reads each SMETS2 meter. "Today" starts at midnight UK time. The card
  dims when the newest half-hour is more than 26 h old, as a stale sensor
  card does. kWh is not a sensor metric, so the card keeps its own y
  axis. The web page shows the same cards. The CSV files stay sensors
  only.
- **Verification:**
  - Test — `apps/house/panel/src/energy.zig` › "energy: the cards: Electricity and Gas, today's usage and cost, own y axis"
  - Test — `apps/house/panel/src/energy.zig` › "energy: today starts at UK midnight, also on the days that the clocks change"
  - Test — `apps/house/panel/src/energy.zig` › "energy: the big numbers are the sums of today's bars (the demo data)"
  - Demonstration — PNG with `--screen panel-energy:3:1` (the card at one third of the width)
  - Test — `apps/house/panel/src/view.zig` › "graphRanges: an Energy card keeps its own range, next to a card with the same metric (REQ-HOUSE-049)"
  - Test — `apps/house/panel/src/web.zig` › "web: the view has the Energy card after the sensor cards, and no email or password (REQ-HOUSE-049, REQ-HOUSE-051)"
  - Demonstration — PNGs with `--screen panel-energy:2` and `--screen panel-energy:2:0:1`
- **Relations:** depends-on REQ-HOUSE-037

## REQ-HOUSE-050 — A neighbour adds and removes a Bright account from the menu

- **Status:** active
- **Source:** sean
- **Origin:** #1383
- **Type:** functional
- **Priority:** P1
- **Statement:** When a person taps the Energy row of the settings menu,
  the house panel shall show the Energy screen, where the person adds a
  Bright account with its email and password on the on-screen keyboard,
  sees the result of the check in plain words, and removes the account
  after a confirm step.
- **Rationale:** The neighbour adds the account with no app on the
  tablet, as a sensor. The row is above "Open on your phone". The words
  use one word for one thing ("Bright", "meter", "usage") and no jargon.
  A refused login keeps nothing. An account with no meter yet is kept,
  and the tablet checks again each hour. The keyboard is the keyboard of
  the Wi-Fi setup.
- **Verification:**
  - Test — `apps/house/panel/src/energy_screen.zig` › "energy screen: Add, type the email and the password, Add sends them (REQ-HOUSE-050)"
  - Test — `apps/house/panel/src/energy_screen.zig` › "energy screen: Remove asks first, Close is at the top right"
  - Test — `apps/house/panel/src/menu.zig` › "menu: Energy is above Open on your phone and opens the Energy screen (REQ-HOUSE-050)"
  - Demonstration — PNGs with `--screen energy-none`, `energy-add`, `energy-checking`, `energy-wrong`, `energy-no-meter`, `energy-set` and `energy-remove`
- **Relations:**
  - depends-on REQ-HOUSE-019
  - depends-on REQ-HOUSE-021

## REQ-HOUSE-051 — The Bright password stays on the tablet and goes only to Glow

- **Status:** active
- **Source:** sean
- **Origin:** #1383
- **Type:** constraint
- **Priority:** P1
- **Statement:** The house panel shall keep the Bright email, password
  and resource ids only in `/cfg/energy.json` with mode 0600, keep the
  token and the readings in RAM only, and send the password only to
  `https://api.glowmarkt.com` (or to a test server on the tablet itself).
- **Rationale:** The tablet needs the password to log in again when the
  token expires. The password is never in the log, in the web page, in
  `/api/view` or in a CSV file. `--glow-base` accepts no other host, and
  the HTTP client follows no redirect, so the token goes to no other
  host. Remove deletes the file and the readings. Tests use made-up
  addresses (`example.com`) only.
- **Verification:**
  - Test — `apps/house/panel/src/energy.zig` › "energy: the base URL is the Glow API or this machine"
  - Test — `apps/house/panel/src/energy.zig` › "fake Glow: Remove forgets the file, the account and the readings; a restart reads again"
  - Test — `apps/house/panel/src/web.zig` › "web: the view has the Energy card after the sensor cards, and no email or password (REQ-HOUSE-049, REQ-HOUSE-051)"
  - Inspection — `apps/house/panel/src/main.zig` › `EnergyThread.save`
- **Relations:** depends-on REQ-HOUSE-049

## REQ-HOUSE-052 — The tablet reads Glow in the background, at most each 30 minutes

- **Status:** active
- **Source:** sean
- **Origin:** #1383
- **Type:** functional
- **Priority:** P1
- **Statement:** While a Bright account is set up, the house panel shall
  read Glow on its own thread: at once after the setup and after a
  start, then at about :05 and :35 past each hour with up to 2 minutes of
  random delay, never less than 30 minutes after the last read, and
  after a failed read, after 1 h, 2 h, 4 h, then each 6 h.
- **Rationale:** Glow documents no rate limit, and its data is about 30
  minutes late. A read never stops the drawing or the touch. Each read
  calls `catchup`, then `readings` from the newest half-hour held. A 401
  or a 404 (Glow's answer to a bad or expired token) makes the tablet
  log in again once. An account with no meter is
  checked each hour.
- **Verification:**
  - Test — `apps/house/panel/src/energy.zig` › "energy: reads at :05 and :35, never closer than 30 minutes, back off after errors"
  - Test — `apps/house/panel/src/energy.zig` › "fake Glow: a 401 in a session logs in again once"
  - Test — `apps/house/panel/src/energy.zig` › "fake Glow: a token that goes bad in a session (404, as the real API) logs in again once"
  - Test — `apps/house/panel/src/energy.zig` › "fake Glow: a 500 backs off 1 h, then 2 h, and the readings stay"
  - Test — `apps/house/panel/src/energy.zig` › "fake Glow on a socket: std.http.Client logs in, reads, and logs in again after a bad token (404)"
  - Inspection — `apps/house/panel/src/main.zig` › `startEnergy`
- **Relations:** depends-on REQ-HOUSE-049

## REQ-HOUSE-053 — The Energy card shows 48 h, 7 days or 30 days

- **Status:** active
- **Source:** sean
- **Origin:** #1383
- **Type:** functional
- **Priority:** P2
- **Statement:** When a person taps a segment of the range switch "48h |
  7d | 30d" at the top right of an Energy card, the house panel shall
  show that range on the card, until 5 minutes pass with no touch.
- **Rationale:** A neighbour wants to compare days and weeks, not only
  today. On 48h the card shows half-hour bars and "Today so far". On 7d
  it shows bars of 3 hours ("Pence per 3 hours", "kWh per 3 hours") and
  "Last 7 days". On 30d it shows bars of one UK day ("£ per day", "kWh
  per day") and "Last 30 days". After 5 minutes with no touch, the card
  goes back to 48h. Each segment has a touch target of at least 44 by 44 px, and a
  tap there does not change the metric. A thin bar under the segment on
  show shrinks over the 5 minutes, so a person who passes sees that the
  card is not on 48h. The tablet reads 7d (PT1H, summed into 3-hour
  bars) and 30d (P1D, with the offset of UK time) only while that range
  is on show, and at most each 30 minutes. The sensor cards get the
  same switch (REQ-HOUSE-055). All cards with the switch show the same
  range.
- **Verification:**
  - Test — `apps/house/panel/src/energy.zig` › "fake Glow: 7d and 30d are read only while on show, then at most each 30 minutes (REQ-HOUSE-053)"
  - Test — `apps/house/panel/src/energy.zig` › "energy: 30d reads UK days: offset -60 in BST, and the day bars start at UK midnight"
  - Test — `apps/house/panel/src/view.zig` › "rangeHit: each segment of the range switch has a target of 44 by 44 px, and other taps are not on it (REQ-HOUSE-053)"
  - Demonstration — PNGs with `--screen panel-energy:0:0:0:1`, `panel-energy:0:0:0:2` and `panel-energy:3:1:0:1:back`
- **Relations:**
  - depends-on REQ-HOUSE-049
  - amended-by REQ-HOUSE-055

## REQ-HOUSE-054 — The tablet keeps one year of hourly sensor readings

- **Status:** active
- **Source:** sean
- **Origin:** #1304
- **Type:** constraint
- **Priority:** P2
- **Statement:** The house panel shall keep, for each paired sensor and
  each hour of the last 366 days, the mean, the minimum and the maximum
  of the temperature and of the humidity, in RAM and in
  `/cfg/sensor-year.bin`, with at most one append to the file each
  hour.
- **Rationale:** The 7d and 30d graphs (REQ-HOUSE-055) and the CSV
  (REQ-HOUSE-041) need more than the 48 h history (REQ-HOUSE-038). The
  48 h file and its format do not change. The graphs show only the
  hourly means (REQ-HOUSE-055). The file keeps the hourly minimum and
  maximum too, so that its format does not change. The rules of the year
  file:
  - The file is a log of records. Each record is one hour, with all the
    sensors that have a value in that hour, and a CRC-32. The format is
    at the top of `sensor_year.zig`.
  - At the end of each hour, the panel makes the bucket of the hour from
    the four 15-minute values of the 48 h history, and adds one record
    to the end of the file: 13 + 24 bytes for each sensor (85 bytes with
    3 sensors, 301 bytes with 12). After a stop, one append adds all the
    hours that the 48 h history has.
  - A full write of the file removes the hours older than 366 days. It
    runs on its own thread, from a copy of the hours, so the screen does
    not stop. It writes a temp file, syncs it, renames it over the file
    and syncs the directory, so a power cut keeps the old file or the new
    one. While it runs, the panel adds no record. The hours stay in RAM,
    and the next append adds them. It occurs at most once each day, and only
    when the file has more than 7 days of such hours or a bad record. So
    when the year is full, it occurs about once each 7 days. A full year
    with 12 sensors is about 2.6 MB. The free space on `/cfg` is about
    21 MB.
  - Remove and "Delete all readings on this tablet" (REQ-HOUSE-046)
    write the full file at once, without the removed readings.
  - A developer import (REQ-HOUSE-047) fills the hours with no value,
    then writes the full file once.
  - The load skips a record with a bad length or a bad CRC, and finds the
    next record. So a power cut during a write loses at most that record,
    and never stops the panel. The current hour is in the 48 h file, so
    a power cut loses at most the 5 minutes of REQ-HOUSE-038.
  - A tablet with only the 48 h file starts with an empty year. The
    first end of an hour adds the hours of the 48 h history.

  Write rate, with 12 sensors and a full year: 24 appends each day (about
  7 KB of data, and about 400 KB with a UBIFS page of up to 8 KiB and its
  index for each append), and a full write of 2.6 MB about once each 7
  days. That is about 0.8 MB each day, and at most 3 MB on a day with a
  full write. NAND life: the Micron MLC chips of the tablets have about
  3000 erase cycles. If UBI spreads the writes over the 21 MB of free
  space only, 3 MB each day erases each block about 0.15 times each day:
  more than 50 years. With the 48 h file (2.8 MB each day) and a write
  amplification of 2, it is more than 10 years. UBI levels the wear over
  the full 2 GB partition, so the real life is much longer.
- **Verification:**
  - Test — `apps/house/panel/src/sensor_year.zig` › "year: append and load, each hour and each sensor"
  - Test — `apps/house/panel/src/sensor_year.zig` › "year: a torn last record is skipped, and the records before it load"
  - Test — `apps/house/panel/src/sensor_year.zig` › "year: hours older than 366 days are dropped, and compaction writes them out"
  - Test — `apps/house/panel/src/sensor_year.zig` › "year: the end of each hour closes it from the 48 h history, in one append"
  - Test — `apps/house/panel/src/sensor_year.zig` › "year: an upgrade from a tablet with only the 48 h file keeps its history"
  - Test — `apps/house/panel/src/sensor_year.zig` › "year: Remove drops the hours of the sensor, Delete all drops all hours"
  - Test — `apps/house/panel/src/sensors.zig` › "import: the points of the last year fill the hours of the year, the hours of the tablet stay"
  - Test — `apps/house/panel/src/durable.zig` › "durable: the temp file and the rename replace the file, and a failed write keeps the old file"
  - Test — `apps/house/panel/src/durable.zig` › "durable: a full write of the year on its thread, from a copy, loads again"
  - Inspection — `apps/house/panel/src/main.zig` › `Hub.loadYear`, `Hub.tickYear`, `appendYear`
- **Relations:**
  - depends-on REQ-HOUSE-038
  - depends-on REQ-HOUSE-034

## REQ-HOUSE-055 — The sensor cards show 48 h, 7 days or 30 days

- **Status:** active
- **Source:** sean
- **Origin:** #1304
- **Type:** functional
- **Priority:** P2
- **Statement:** When a person taps a segment of the range switch "48h |
  7d | 30d" at the top right of a sensor card on the tablet, the house
  panel shall show that range on the card, until 5 minutes pass with no
  touch.
- **Rationale:** The switch is the switch of the Energy card
  (REQ-HOUSE-053): the same code (`view.rangeHit`, `rangeSwitch`), the
  same 44 by 44 px targets, and the same bar that shrinks over the 5
  minutes before the return to 48h. One range is on show for all cards
  with the switch. 7d and 30d use the line graph of 48h, with its fill:
  7d is a line of the last 168 hourly means, with a faint line at each
  UK midnight. 30d is a line of the last 720 hourly means, with no day
  lines, so the swing of each day and night shows. An hour with no value
  is a gap, with the hatch of the graph from the last point before it to
  the first point after it. So the hatch covers the 24 hours of a day
  with no value. The y axis is that of 48h: the cards on show with the same
  metric share one axis, fitted to the data of all of them
  (REQ-HOUSE-045). The low and high values under the big number are the
  lowest and the highest hourly mean of the graph. The year keeps the
  minimum and the maximum of each hour too (REQ-HOUSE-054), but no graph
  shows them. With less data than the range, the graph shows
  what it has, and the rest is a gap: the panel makes up no value. The newest
  hours come from the 48 h history, the older hours from the year
  (REQ-HOUSE-054). The web page shows 48h only, with no switch. The panel
  builds the cards each 50 ms, so it keeps the series of 7d and 30d. It
  builds them again only at a new hour, a new range, a change of the
  year, a rename or a remove. A reading builds again only the hours from
  the reading before it. A full build of 12 sensors on 30d
  takes about 2.4 ms on a PC (`--bench`).
- **Verification:**
  - Test — `apps/house/panel/src/sensor_year.zig` › "year: 7d and 30d are hourly with gaps, and less data shows only what there is"
  - Test — `apps/house/panel/src/sensors.zig` › "cards: 7d has 168 hourly points and day lines, 30d has 720 hourly points and no day lines, both with the range switch"
  - Test — `apps/house/panel/src/view.zig` › "30d: the hourly line, and a missing day is hatched across its 24 hours (REQ-HOUSE-055)"
  - Test — `apps/house/panel/src/view.zig` › "7d: a gap is hatched from the last point before it to the first point after it"
  - Test — `apps/house/panel/src/sensors.zig` › "cards: 7d and 30d build again only after a new range, hour, reading, year change, rename or remove"
  - Test — `apps/house/panel/src/view.zig` › "rangeHit: each segment of the range switch has a target of 44 by 44 px, and other taps are not on it (REQ-HOUSE-053)"
  - Demonstration — PNGs with `--screen panel-sensors:1:0:0:1`, `panel-sensors:3:0:1:2`, `panel-sensors:1:0:0:2:3d` and `panel-sensors:3:0:0:1:back`
- **Relations:**
  - depends-on REQ-HOUSE-054
  - amends REQ-HOUSE-053

## REQ-HOUSE-056 — Each HTTP call of the panel stops after 20 s

- **Status:** active
- **Source:** sean
- **Origin:** #1387
- **Type:** functional
- **Priority:** P0
- **Statement:** When an HTTP call of the tablet panel (the dashboard,
  the flags, the hello, or a Glow API request of the Energy worker) has
  not ended 20 s after its start, the panel shall stop the call with
  the error `error.Timeout`, and close its connection. The limit is for
  the DNS look-up, the connect, the TLS handshake, the send and the
  receive together. The next call starts a new connection.
- **Rationale:** `std.http.Client` has no time limit. A half-open TCP
  connection on a Wi-Fi network with short drop-outs stopped the draw
  loop of a tablet for a full night, and the screen still said "live".
  With the limit, a stalled call stops the loop for at most about 20 s,
  and the status shows "stale". The panel cannot set SO_RCVTIMEO before
  the client connects and starts TLS, and the std.Io read treats EAGAIN
  as a programmer bug. So `netcall.zig` runs each call as a std.Io task
  with a timer task, and cancels the call when the timer ends first. The
  cancel sends a signal that stops the blocked syscall. `netcall.zig`
  has its own copy of `std.http.Client.fetch`: the std version uses
  `bodyErr().?`, which is null after a connection error in the body.
- **Verification:**
  - Test — `apps/house/panel/src/netcall.zig` › "a server that accepts and never answers: a timeout in the limit, and the next try works (REQ-HOUSE-056)"
  - Test — `apps/house/panel/src/netcall.zig` › "a server that sends half an answer, then stops: a timeout in the limit, and the next try works (REQ-HOUSE-056)"
  - Test — `apps/house/panel/src/netcall.zig` › "a connect that never completes (a full accept queue): a timeout in the limit (REQ-HOUSE-056)"
  - Test — `apps/house/panel/src/netcall.zig` › "a TLS server that accepts and never answers the handshake: a timeout in the limit (REQ-HOUSE-056)"
  - Test — `apps/house/panel/src/energy.zig` › "a Glow server that accepts and never answers: the request fails after the time limit (REQ-HOUSE-056)"
- **Relations:**
  - refines REQ-HOUSE-027
  - refines REQ-HOUSE-052

## REQ-HOUSE-057 — The panel writes a heartbeat with a counter and its step

- **Status:** active
- **Source:** sean
- **Origin:** #1387
- **Type:** functional
- **Priority:** P0
- **Statement:** While the tablet panel runs, it shall write the line
  `<pid> <counter> <step>` to `/tmp/panel-alive`, with a counter that
  goes up by 1 at most each second, on each pass of the main loop, on
  each screen. Before each HTTP call on the main loop, the panel writes
  the line again with the name of the call as the step
  (`fetch-dashboard`, `fetch-flags`, `hello`).
- **Rationale:** The panel watchdog (REQ-NETTHINGS-024) stops a panel
  that runs but does not draw. The line has no clock time, because
  `nt-clock` can move the clock by hours. Each screen (the panel, the
  menu, Pong, Snake, Wi-Fi setup, Sensors, Energy, and the dimmed
  screen) passes the top of the main loop, so the counter goes up on
  each of them. The step tells which call stopped the panel. The panel
  writes a temp file and renames it, so the watchdog never reads half a
  line.
- **Verification:**
  - Test — `apps/house/panel/src/heartbeat.zig` › "the counter goes up at most once each second, and never goes down (REQ-HOUSE-057)"
  - Test — `apps/house/panel/src/heartbeat.zig` › "the line has the pid, the counter and a safe step (REQ-HOUSE-057)"
  - Inspection — `apps/house/panel/src/main.zig` (`heart.tick` at the top of the main loop)
- **Relations:** none

## REQ-HOUSE-058 — The tablet register keeps the newest health report

- **Status:** active
- **Source:** sean
- **Origin:** #1387
- **Type:** functional
- **Priority:** P2
- **Statement:** When a check-in of a netthings tablet has `up` and `pr`
  as whole numbers (`up` at most 10 years of seconds, `pr` at most
  1000000), the register shall keep them as `uptime_s` and
  `panel_restarts`, with `why` as `last_restart_reason` when it is 1 to
  40 characters of `a-z`, `0-9`, space, `_` and `-` (else no reason). A
  check-in with no good `up` and `pr` keeps the last report.
- **Rationale:** A frozen or restarting screen must be visible to Sean
  without a visit to the flat. The privacy text "software updates"
  covers the report. The register keeps only the newest report, and no
  IP address. house-be checks the values as strictly as the version. A
  register of an older release gets the 3 columns at the start, with
  null in the old rows.
- **Verification:**
  - Test — `apps/house/house-be/src/house.test.ts` › "the health report of a check-in is kept: uptime, panel restarts, last reason (REQ-HOUSE-058)"
  - Test — `apps/house/house-be/src/house.test.ts` › "a bad health report is not kept, a bad reason is dropped (REQ-HOUSE-058)"
  - Test — `apps/house/house-be/src/house.test.ts` › "a register of an older release gets the health columns, and its rows stay (REQ-HOUSE-058)"
- **Relations:**
  - refines REQ-HOUSE-028
  - depends-on REQ-NETTHINGS-025

## REQ-HOUSE-059 — The devices page shows the health of each tablet

- **Status:** active
- **Source:** sean
- **Origin:** #1387
- **Type:** functional
- **Priority:** P2
- **Statement:** The tablets list of `/admin/devices` shall show the
  uptime, the panel restarts and the last restart reason of the newest
  health report of each tablet (REQ-HOUSE-058).
- **Rationale:** Sean sees a tablet that restarts its screen, or that
  started again, with no visit to the flat. A tablet with an older image
  sends no report, and its cells are empty.
- **Verification:**
  - Inspection — `apps/house/src/Tablets.tsx` (the columns Up, Panel restarts, Last restart)
  - Test — `apps/house/house-be/src/house.test.ts` › "the health report of a check-in is kept: uptime, panel restarts, last reason (REQ-HOUSE-058)"
- **Relations:** depends-on REQ-HOUSE-058
