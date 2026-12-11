# Glow (the Bright app): the API that the Energy tile uses

A neighbour adds their Bright account on the tablet. The tablet then
shows their electricity and gas usage as cards (REQ-HOUSE-049 to
REQ-HOUSE-052). Glow (Hildebrand) reads a SMETS2 smart meter through the
national smart-meter network, with the consent of the person who lives
there. The person signs up in the Bright app first. Data comes up to 48 h
after Bright checks the meter.

This page records the API contract, what the tablet does with it, and
what is not sure yet. Nobody tested the tablet with a real Bright
account yet. The fake Glow server in the tests of `src/energy.zig` is the
proof for now.

## The contract

The sources: the Glowmarkt API PDF of Glow (version 1.8), and the
open-source clients pyglowmarkt and ha-hildebrandglow-dcc.

| Item | Contract |
|---|---|
| Base URL | `https://api.glowmarkt.com/api/v0-1/` |
| Login | `POST auth`, headers `Content-Type: application/json` and `applicationId: b0f1b774-a586-4f72-9edd-27ead8aa7a8d`. Body `{"username": "...", "password": "..."}`. The answer has `valid` (false: refused), `token` and `exp`. `exp` is in Unix seconds. A token lasts 7 days. |
| Other calls | Headers `applicationId` and `token`. |
| `GET virtualentity` | A JSON list. Each item has `veId`, and can have `name` and `postalCode`. |
| `GET virtualentity/{veId}/resources` | `resources`: each has `resourceId`, `name`, `classifier` and `baseUnit`. The classifiers: `electricity.consumption`, `electricity.consumption.cost`, `gas.consumption`, `gas.consumption.cost`. |
| `GET resource/{id}/readings` | Query `from` and `to` (`YYYY-MM-DDTHH:MM:SS`, UTC), `period=PT30M`, `offset=0`, `function=sum`, `nulls=1`. With `function=sum`, each point is the total of its period: the kWh (or the pence) used in that half-hour. The answer has `units` (`kWh` or `pence`) and `data`: a list of `[unix_seconds, value]`. A value can be null (missing). |
| Periods | `PT30M` gives at most 10 days in one query. The tablet asks for 48 h at most. `PT1M` is for electricity only, and the meter network (DCC) gives half-hours only, so the tablet uses `PT30M`. 7d: `PT1H` (at most 31 days in one query). 30d: `P1D` (at most 31 days), with `offset` in minutes for UK days (BST: `-60`). |
| A bad token | Glow answers `GET virtualentity` and `GET resource/{id}/readings` with **404** `{"error":"Not found"}`, not 401. Seen live on 2026-12-11, with the expired example token of the Glow PDF. A wrong login is 401 with `{"valid":false}`. |
| `GET resource/{id}/catchup` | Asks Glow to get the newest data from the meter network. Call it before a read. |
| `GET resource/{id}/tariff` | `data[]` with `currentRates.rate` and `currentRates.standingCharge`, in pence. The tablet does not use it. |
| Delay | The data is about 30 minutes late, sometimes up to a day. The clients read at about :05 and :35 past each hour. |
| Limits | No documented rate limits. |

## What the tablet does

`src/energy.zig` has the client, the parsers and the schedule.
`src/energy_screen.zig` has the screens. `src/main.zig` runs the worker
on its own thread.

1. "Add Bright account" sends the email and password to the worker. The
   worker logs in (`POST auth`). A refused login keeps nothing. With a
   token, the worker reads `virtualentity`, then the resources of each
   virtual entity. The first resource of each classifier wins.
2. The worker keeps the email, the password and the resource ids in
   `/cfg/energy.json`, mode 0600 (REQ-HOUSE-051). The tablet needs the
   password to log in again when the token expires.
3. With no usage resource, the screen says that the account has no meter
   yet. The worker looks again each hour.
4. With a usage resource, the worker reads at once. For each resource it
   calls `catchup`, then `readings` from the newest half-hour that it has
   (or 48 h ago) to now (REQ-HOUSE-052).
5. Then it reads at :05 and :35 past each hour, up to 2 minutes late (a
   random time), and never less than 30 minutes after the last read.
6. A failed read waits 1 h, then 2 h, then 4 h, then 6 h each time. The
   cards keep the readings that the tablet has.
7. A 401 or a 404 makes the worker log in again once, and try the call
   once more. Glow answers a bad or expired token with 404. A second 401
   or 404 is a failed read: no loop.
8. 7d and 30d (REQ-HOUSE-053): the worker reads them only while that
   range is on show, and at most each 30 minutes. 7d: `PT1H` from the
   start of the first bar to now, summed into 56 bars of 3 hours (UK
   time). 30d: `P1D` from UK midnight 29 days ago, with
   `offset=0` (GMT) or `offset=-60` (BST). Each day point goes in the
   bar whose start is nearest, so a day that starts at UTC midnight or
   at UK midnight goes in the same bar.

The readings and the token stay in RAM. After a restart the worker logs
in and reads 48 h again.

The cards (REQ-HOUSE-049): "Electricity", and "Gas" when the account has
a gas usage resource. The big number is today's cost in pounds
("£1.23"), and the small line is today's usage in kWh. A tap shows the
usage big, and a second tap shows the cost again. With no cost resource,
the card shows the usage big, with no cost line. The word beside the big
number is "Today so far". "Today" starts at midnight UK time
(`energy.ukDayStart`, with the BST rule of `history.ukOffsetS`). The big
number is the sum of today's half-hours. On the cost page, the small
text "(plus provider charges)" follows the big number. The tablet does
not add the standing charge, because each supplier charges in a
different way. When the text does not fit beside the number (a card of
one third of the width), it goes on its own line under the tray. On
that card, "Today so far" goes on the name row, at the left of the page
dots, and the tray shows "£2.47" and "10.1 kWh" (no "Cost" and "Usage").

The graph has one bar for each half-hour of the last 48 h: the total of
that half-hour, as Glow gives it. A missing half-hour is a gap, not a
bar at 0. The cost bars are green, in pence, with whole numbers on the
axis (0, 10, 20). The usage bars are amber, in kWh (0.0, 0.5, 1.0). A
dotted line, brighter than the grid, marks each midnight (UK time),
with "00:00" under the axis when it does not touch the other labels. Above the graph, at the
left, the unit: "Pence per half hour" or "kWh per half hour". At the
right, "Updated 14:30": the end of the newest half-hour with a value, in
UK time. On a card of one third of the width, the two do not fit, so the
right side shows "14:30" only. The card dims when that time is more than
26 h ago. The cards do not share the y axis of the sensor cards.

## Safety of the password

- The password goes only in the body of `POST auth`, to the base URL.
  `--glow-base` accepts only `https://api.glowmarkt.com/...` or a test
  server on this machine (`http://127.0.0.1:<port>/...`,
  `http://localhost:<port>/...`).
- The HTTP client follows no redirect, so the token goes to no other
  host.
- The log has no email, no password and no token.
- The web page and `/api/view` get the readings only (`energy.Share`).
  The CSV files have the sensors only.

## The token

The PDF of Glow says that `exp` is in Unix seconds, and that a token
lasts 7 days. The tablet logs in again 1 h before `exp`. It also accepts
`exp` in milliseconds. With no `exp`, the tablet logs in again at the
first 401.

## Not confirmed

- **P1D with an offset.** The tablet sends `from` as the UTC time of UK
  midnight, and `offset=-60` in BST. It is not sure if Glow reads `from`
  as UTC or as local time with an offset. In GMT (`offset=0`) both are
  the same. Check the 30d bars in the summer.
- **A 404 that is not a bad token.** A resource that Glow removed also
  gets 404. The tablet then logs in again once and fails the read. It
  does not loop.

- **A refused login.** The contract says `valid: false`. The tablet also
  takes a 401 or a 403 to `POST auth` as a refused login.
- **The standing charge.** It is not sure that the `.cost` half-hours
  include the standing charge, or that the standing charge of the tariff
  is for each day. The tablet shows the sum of the `.cost` half-hours of
  today, as Bright gives them, and adds nothing. If the cost has no
  standing charge, the card shows less than the bill.
- **The units.** The contract says `kWh` and `pence`. The tablet also
  takes `Wh`, `GBP` and `pounds`. Other units are kWh for a usage and pence
  for a cost.
- **The time of a point.** The tablet takes the time of a point as the
  start of its half-hour.
- **Two virtual entities.** The tablet reads all of them, and the first
  resource of each classifier wins.
- **The id of the Bright app.** The `applicationId` comes from the
  open-source clients. Glow can change it.
- **Time limits.** The HTTP client has no time limit for an answer. A
  server that does not answer stops the worker, but not the screen.

## Test without an account

- `zig build test` runs the fake Glow server of `src/energy.zig`: a good
  login, a wrong login, no virtual entity, electricity only, electricity
  and gas, null points, a 401 or a 404 for a bad token in a session,
  an expiry, a 500 (the wait), and the 7d (`PT1H`) and 30d (`P1D`)
  reads. One test serves the fake on a socket on 127.0.0.1, and runs
  `std.http.Client` against it.
- `house-panel --glow-base http://127.0.0.1:<port>/api/v0-1/` points the
  tablet at a test server.
- `house-panel --png out.png --screen energy-none` (and `energy-add`,
  `energy-checking`, `energy-wrong`, `energy-no-answer`,
  `energy-no-meter`, `energy-set`, `energy-refused`, `energy-remove`)
  draws a screen. `--screen panel-energy:2` draws the panel with 2 demo
  sensors and a demo Electricity card. The demo half-hours look real: a
  base load of 0.1 to 0.2 kWh at night, a morning and an evening peak of
  up to about 1.5 kWh, and a kettle now and then. The cost is 24.5p for
  each kWh. `--screen panel-energy:N:G:P:R` draws range R (0: 48h, 1: 7d,
  2: 30d), and `:R:back` adds the bar of the return to 48h.
- `house-panel --glow-login-test EMAIL PASSWORD` runs only the login,
  with the client and the code of the tablet. It prints one line:
  `glow-login-test: refused`, `glow-login-test: ok` or
  `glow-login-test: error <name>`. It never prints the password or the
  token. On 2026-12-11, `nobody@example.com not-a-real-password` gave
  `glow-login-test: refused` on the PC and on a tablet: the tablet
  reaches Glow over TLS.
