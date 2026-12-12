# house

The house panel: room readings, the weather and the trains, on the wall
tablet and at home.seanmizen.com. Requirements: `requirements/house.md`
(REQ-HOUSE-*).

| Part | What it is |
|---|---|
| `house-be/` | Bun + Fastify API on port 4131. SQLite on a named volume. Settings (rooms, stations, weather place) in `house-be/config.json`. |
| `panel/` | The Zig view (800x480). The tablet draws it on `/dev/fb0`. `panel/README.md`. |
| `src/`, `public/` | The web dashboard on port 4130 (RSBuild, React, MUI, MUI X Data Grid and Charts). Its panel view runs `panel/src/view.zig` as WebAssembly in a canvas, so it shows the same pixels as the tablet (REQ-HOUSE-010). |

## Pages

| Page | What |
|---|---|
| `/` | Goes to `/admin`. |
| `/admin` | The dashboard (Cloudflare Access): each room, its latest readings and the last 24 h. "Open the panel" opens the panel view in a popup of 800x480 (REQ-HOUSE-016). |
| `/admin/rooms/<id>` | A graph and a table of each metric of the room, for 6 h to 1 year (REQ-HOUSE-015). |
| `/admin/devices` | The devices and their tokens. Make a pairing code, revoke a device. Under them: each netthings tablet that checked for an update, with its label and flags (REQ-HOUSE-029). |
| `/admin/panel` | The panel view with the rooms. The popup opens it. |
| `/panel` | The panel view for a screen with no Access. With no token it shows the public data. "pair" (bottom right) takes a kiosk pairing code, and the browser keeps the token. |

A new page of the dashboard is one entry in `PAGES` (`src/Layout.tsx`) and
one line in `App` (`src/index.tsx`).

In the panel view, `?freeze` draws one frame with the data's own time.
`?page=N` picks the metric of each card, `?district=N` picks the page of
the District box, and `?auto` shows the auto button on. The frame is the
same as `house-panel --png out.png --page N --district N [--auto]` for the
same JSON.

The panel starts with auto mode off, on the temperature, and stays where
a person leaves it. The auto button (top right) turns auto mode on or off
(REQ-HOUSE-013). In auto mode each card shows the same metric and the
metric changes each 12 s. A tap on a card or on the District box shows its
next page and stops auto mode.

The District box has pages, as a room card has: page 0 is the line status
and the reason, and each direction has a page with its next trains. A tap
shows the next page (REQ-HOUSE-011). In auto mode it turns with the room
cards (REQ-HOUSE-012).

## API

All routes start with `/api/house`.

| Route | Who | What |
|---|---|---|
| `GET /health` | anyone | `{ ok: true }` |
| `GET /public` | anyone | The time, weather and trains. `rooms` is empty (REQ-HOUSE-009). |
| `GET /dashboard` | kiosk token | `/public` and the rooms of the house (REQ-HOUSE-005). |
| `POST /readings` | sensor token | One reading for the token's room: `{"temp":19.2,"humidity":55}`. |
| `GET /hello?ip=&version=` | any device token | The device sends its LAN address, and a tablet its image version. The device list shows them (REQ-HOUSE-026). |
| `GET /netthings/latest` | anyone | The newest netthings tablet image: version, URL, size, SHA-256, signature (REQ-HOUSE-025). `?format=text` gives one `name value` line each. `{"version":null}` (text: `version none`) when there is no release. `&id=<id>&version=<version>` is the check-in of a tablet (REQ-HOUSE-028). `&up=<s>&pr=<n>&why=<reason>` is its health report (REQ-HOUSE-058): the register keeps the newest one. The backend keeps no IP address. |
| `GET /netthings/config?id=<id>` | anyone | The flags of one tablet: `{"id":"aaaa","flags":["show-id"]}`. An unknown id gets no flags (REQ-HOUSE-030). |
| `POST /pair` | anyone | `{"code":"ABCD-EFGH"}` gives `{ token, device }`. One use, 15 minutes (REQ-HOUSE-006). |
| `GET /admin/me` | Access | The signed-in email. |
| `GET /admin/dashboard` | Access | The same JSON as `/dashboard`. |
| `GET /admin/rooms` | Access | Each room and all its metrics, with the latest value. |
| `GET /admin/readings?room=&span=&points=` | Access | The mean of each metric of a room in `points` steps over `span` ms before now (or `from` and `to`, in ms). |
| `GET /admin/devices` | Access | The devices and the rooms. |
| `POST /admin/pairing-codes` | Access | `{"role":"kiosk","name":"Hall tablet"}` or `{"role":"sensor","name":"…","room":"bedroom1"}`. |
| `POST /admin/devices/:id/revoke` | Access | The device's token stops at once. |
| `GET /admin/tablets` | Access | The tablet register (id, first and last check, version, label, flags, the newest health report), and the flags that the panel knows. |
| `POST /admin/tablets/:id` | Access | `{"label":"…","flags":["show-id"]}`. Both are optional. The labels and flags are in the database only, never in git. |

A device sends its token as `Authorization: Bearer <token>`, over HTTPS
only.

## Metrics

The metrics are the outputs of the Sensirion SEN6x family
(REQ-HOUSE-014). `config.json` gives the metrics of each room.

| Key | What | Unit | SEN66 | SEN68 | SEN69C | Panel |
|---|---|---|---|---|---|---|
| `temp` | Temperature | °C | yes | yes | yes | yes |
| `humidity` | Relative humidity | % | yes | yes | yes | yes |
| `co2` | CO2 | ppm | yes | no | yes | yes |
| `voc` | VOC index, 1 to 500. 100 is the mean of the last 24 h. | idx | yes | yes | yes | yes |
| `nox` | NOx index, 1 to 500. 1 is clean air. | idx | yes | yes | yes | no |
| `pm1` | PM1.0 | µg/m³ | yes | yes | yes | no |
| `pm25` | PM2.5 | µg/m³ | yes | yes | yes | yes |
| `pm4` | PM4.0 | µg/m³ | yes | yes | yes | no |
| `pm10` | PM10 | µg/m³ | yes | yes | yes | yes |
| `hcho` | Formaldehyde | ppb | no | yes | yes | no |

A room card on the panel has space for six metrics. The web dashboard
shows each metric of the room, and each other metric that the room's
sensor sent. No room lists `hcho`, because only SEN68 and SEN69C have it.

## Pair a device

1. Make a code. With Access: the device page. Without Access, on the
   server:

   ```bash
   docker exec house-backend bun src/cli.ts pair kiosk "Hall tablet"
   docker exec house-backend bun src/cli.ts pair sensor "Bedroom 1 sensor" bedroom1
   ```

2. On the device, send the code within 15 minutes:

   ```bash
   curl -X POST https://home.seanmizen.com/api/house/pair \
     -H 'content-type: application/json' -d '{"code":"ABCD-EFGH"}'
   ```

3. Keep the `token` from the answer on the device. The server keeps only
   its hash, so nobody can show it again. A lost token: revoke the device
   and pair again.

`bun src/cli.ts devices` lists the devices. `bun src/cli.ts revoke <id>`
revokes one.

## Data

- Raw readings stay 30 days. Then each 15-minute bucket keeps its mean,
  minimum, maximum and count (REQ-HOUSE-002). The rollup runs at start and
  each hour.
- Buckets stay 10 years (REQ-HOUSE-003).
- Mock mode (REQ-HOUSE-008), on in local dev and off in production: a room
  with no real reading in the last 48 h
  shows mock data. The mock data is in memory only. `"mock": true` in the
  JSON marks such a room.
- The weather is from Open-Meteo, and the District line and East Putney
  trains are from the TfL API. None of them needs a key. The Putney
  departures come from the `__NEXT_DATA__` JSON in the National Rail page,
  so they stop when that site changes. The Rail Data Marketplace feed is the
  next step.

## Env

| Variable | Default | What |
|---|---|---|
| `PORT` | `4131` | |
| `LOG_LEVEL` | `info` | `error`, `warn`, `info` or `debug`. Each request logs at `debug`. |
| `DB_PATH` | `./db/house.sqlite` | In Docker, on the volume. |
| `HOUSE_MOCK` | `1` | `0` turns the mock data off. |
| `HOUSE_FETCH_SOURCES` | `1` | `0`: no calls to TfL, National Rail, Open-Meteo or GitHub. `/netthings/latest` then answers 503. |
| `HOUSE_NETTHINGS_REPO` | `seanmizen/seanorepo` | The GitHub repo of the netthings tablet releases. |
| `HOUSE_ACCESS_TEAM_DOMAIN` | none | For example `<team>.cloudflareaccess.com`. |
| `HOUSE_ACCESS_AUD` | none | The AUD tag of the Access application. Set both, or neither. |
| `HOUSE_DEV_ADMIN` | `0` | Local development only: the admin routes need no Access. The backend stops at start if Access is set or `NODE_ENV` is `production`. |

## Deploy

`yarn prod:docker` starts `house` (4130) and `house-backend` (4131) with
`docker-compose.yml`. cloudflared sends `home.seanmizen.com/api/*` to 4131
and the rest to 4130. The SQLite file is on the volume `house_data`. The
house panel is not on the LAN edge: a device token goes over HTTPS only.

Cloudflare Access (`infra/cloudflare/access.tf`) covers `/admin` and
`/api/house/admin`. house-be reads its two Access values from
`/etc/seanorepo/house.env`, which is optional and not secret:

```bash
HOUSE_ACCESS_TEAM_DOMAIN=<team>.cloudflareaccess.com
HOUSE_ACCESS_AUD=<the output house_admin_access_aud of infra/cloudflare>
```

Without the file, the admin routes answer 503, and the CLI makes the
pairing codes.

## Run

```bash
yarn workspace house start:docker  # the same in Docker (dev profile)
yarn workspace house start:all     # the page on :4130 and the API on :4131 (needs Zig 0.17)
yarn workspace house-be start      # the API on :4131
yarn workspace house-be test
HOUSE_DEV_ADMIN=1 yarn workspace house-be start   # admin routes with no Access
```
