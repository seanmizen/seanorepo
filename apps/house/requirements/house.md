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
- **Statement:** The house web page shall draw the panel with the tablet's
  `view.zig`, compiled to WebAssembly, into an 800x480 canvas.
- **Rationale:** Sean wants the page to look the same as the tablet, pixel
  for pixel. A second layout in HTML would drift from the tablet. The
  canvas scales by whole device pixels when it can, with no smoothing.
- **Verification:** Inspection — `apps/house/panel/src/wasm.zig`
- **Relations:** none

## REQ-HOUSE-011 — A tap turns the District box

- **Status:** active
- **Source:** sean
- **Origin:** #1300
- **Type:** functional
- **Priority:** P2
- **Statement:** When a person taps the District box, the house panel shall
  show the next page of the District box only, and stay in manual mode for
  60 s.
- **Rationale:** Sean wants each box on the panel to work the same way as a
  room card. Page 0 is the line status and the reason. Each direction has a
  page with more trains than the one-line summary. Dots in the title bar
  show the page. The tablet and the web page use the same rules.
- **Verification:** Inspection — `apps/house/panel/src/view.zig` (`district`), `apps/house/panel/src/main.zig` (`runPanel`), `apps/house/src/PanelView.tsx`
- **Relations:** none

## REQ-HOUSE-012 — The District box turns with the room cards

- **Status:** active
- **Source:** sean
- **Origin:** #1300
- **Type:** functional
- **Priority:** P2
- **Statement:** While the panel is in auto mode, the house panel shall show
  District page `step` modulo the page count, and change it with the room
  cards every 12 s.
- **Rationale:** In auto mode all boxes change page at the same time. After
  manual mode, auto mode starts again from page 0, as the room cards do.
- **Verification:** Inspection — `apps/house/panel/src/main.zig` (`runPanel`), `apps/house/src/PanelView.tsx`
- **Relations:** depends-on REQ-HOUSE-011
