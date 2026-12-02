# house

The house panel: room readings, the weather and the trains, on the wall
tablet and at home.seanmizen.com. Requirements: `requirements/house.md`
(REQ-HOUSE-*).

| Part | What it is |
|---|---|
| `house-be/` | Bun + Fastify API on port 4131. SQLite on a named volume. Settings (rooms, stations, weather place) in `house-be/config.json`. |
| `panel/` | The Zig view (800x480). The tablet draws it on `/dev/fb0`. `panel/README.md`. |
| `src/`, `public/` | The web page on port 4130 (RSBuild + React). It runs `panel/src/view.zig` as WebAssembly in a canvas, so it shows the same pixels as the tablet (REQ-HOUSE-010). |

## Pages

| Page | What |
|---|---|
| `/` | The panel. With no token it shows the public data. "pair" (bottom right) takes a kiosk pairing code, and the browser keeps the token. |
| `/admin` | The panel with the rooms, for Sean (Cloudflare Access). |
| `/admin/devices` | Make a pairing code, list the devices (last seen, LAN address), revoke a device. |

`?freeze` draws one frame with the data's own time. `?page=N` picks the
metric of each card, and `?district=N` picks the page of the District box.
The frame is the same as `house-panel --png out.png --page N --district N`
for the same JSON.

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
| `GET /hello?ip=` | any device token | The device sends its LAN address. The device list shows it. |
| `POST /pair` | anyone | `{"code":"ABCD-EFGH"}` gives `{ token, device }`. One use, 15 minutes (REQ-HOUSE-006). |
| `GET /admin/me` | Access | The signed-in email. |
| `GET /admin/dashboard` | Access | The same JSON as `/dashboard`. |
| `GET /admin/devices` | Access | The devices and the rooms. |
| `POST /admin/pairing-codes` | Access | `{"role":"kiosk","name":"Hall tablet"}` or `{"role":"sensor","name":"…","room":"bedroom1"}`. |
| `POST /admin/devices/:id/revoke` | Access | The device's token stops at once. |

A device sends its token as `Authorization: Bearer <token>`, over HTTPS
only. Metrics: `temp humidity co2 voc pm25 pm10`.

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
| `HOUSE_FETCH_SOURCES` | `1` | `0`: no calls to TfL, National Rail or Open-Meteo. |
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
