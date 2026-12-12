# panel

The house panel view, in Zig: it draws the dashboard JSON on an 800x480
screen. The tablet runs it on `/dev/fb0`. The web page (`../src`) runs the
same `view.zig` as WebAssembly, so both show the same pixels.

| File | What it is |
|---|---|
| `src/view.zig` | The layout: clock bar, room cards, trains, the District line. |
| `src/model.zig` | The dashboard JSON (`house-be/src/dashboard.ts` makes it). |
| `src/canvas.zig` | XRGB8888 drawing: rectangles, lines, bitmap text, masks. |
| `src/fonts.zig` | Terminus Bold, made by `tools/psf2zig.py` from `fonts/`. Do not edit. |
| `src/icons.zig` | Weather Icons, made by `tools/icons2zig.py` from `icons/wi/`. Do not edit. |
| `src/png.zig` | A small PNG writer, for `--png`. |
| `src/setup.zig` | The Wi-Fi setup screens. |
| `src/menu.zig` | The settings menu and the About screen. |
| `src/brightness.zig` | The screen brightness steps and their screen. |
| `src/web.zig` | The tablet's web page: a small HTTP server on its own thread. |
| `src/web_page.html` | The page that `web.zig` serves. |
| `src/history.zig` | The sensor history interface, a fake history, and the CSV. |
| `src/phone.zig` | The "Open on your phone" screen: the QR code of the page. |
| `src/qr.zig` | A small QR code encoder (byte mode, level M, versions 1 to 5). |
| `src/pong.zig` | Pong for two players. |
| `src/snake.zig` | Snake for one player, with the best score of the tablet. |
| `src/flags.zig` | The flags of this tablet, from `/api/house/netthings/config`. |
| `src/sensor_guide.zig` | The animation that shows where the sensor pairing button is. |
| `src/sensors.zig` | The tablet's own sensors: the store, the history, the readings, the Shelly requests. |
| `src/durable.zig` | The full write of the year file on its own thread: a temp file, fsync, a rename. |
| `src/sensor_year.zig` | One year of hourly buckets for each sensor: the ring in RAM, the file `/cfg/sensor-year.bin`, the 7d and 30d graphs. |
| `src/pairing.zig` | "Add sensor": the pairing steps and their screens. |
| `src/sensor_screen.zig` | The Sensors screen: the list, Change label, Remove. |
| `src/energy.zig` | The Energy tile: the Glow API client, the parsers, the schedule, the cards. See `GLOW.md`. |
| `src/energy_screen.zig` | The Energy screen: add and remove a Bright account. |
| `src/sensor_guide_art.*` | The frames of the guide, made by `tools/svg2zig.mjs` from `art/`. Do not edit. |
| `src/main.zig` | The tablet: fetch, framebuffer, touch, the main loop. |
| `src/netcall.zig` | The time limit of each HTTP call (20 s), and the fake servers that test it. |
| `src/heartbeat.zig` | The heartbeat line for the panel watchdog. |
| `src/wasm.zig` | The web page: the view as WebAssembly exports. |
| `tools/gzip.zig` | Makes the gzip of the wasm that the tablet binary embeds. |

Fonts and icons are SIL OFL 1.1 (`fonts/LICENSE.txt`, `icons/wi/LICENSE.txt`).
The fonts are the Terminus Bold sizes 16, 20, 24, 28 and 32 from the Debian
package `console-setup-linux`. To make `src/fonts.zig` again:
`python3 tools/psf2zig.py fonts/*.psf > src/fonts.zig`.

## Build

Zig 0.17.0 (`build.zig.zon`).

```bash
zig build                                  # zig-out/bin/house-panel (this machine)
zig build -Dtarget=arm-linux-musleabihf -Dcpu=cortex_a7 -Doptimize=small   # the tablet
zig build wasm -Doptimize=small            # zig-out/web/house-panel.wasm
zig build test                             # the tests of view, setup, menu, pong, snake, flags, sensor_guide, brightness, the sensors, the sensor year, qr, phone, history, web, energy, netcall and heartbeat
zig-out/bin/house-panel --png out.png --url http://127.0.0.1:4131/api/house/public
zig-out/bin/house-panel --png out.png --auto --page 2 --url ...  # the auto button on, the third metric
zig-out/bin/house-panel --png out.png --version v0.1.0 --url ...  # the version line under the status
zig-out/bin/house-panel --png out.png --age 845 --url ...  # the status of 14-minute-old data ("offline": no data)
zig-out/bin/house-panel --png out.png --screen menu       # the settings menu
zig-out/bin/house-panel --png out.png --screen menu-demo --scroll 9999  # 7 demo rows, scrolled to the bottom
zig-out/bin/house-panel --png out.png --screen games      # the Games screen
zig-out/bin/house-panel --png out.png --screen about --version v0.1.0  # About
zig-out/bin/house-panel --png out.png --screen brightness:2  # the brightness screen at step 2 (1 to 5)
zig-out/bin/house-panel --png out.png --screen brightness:2:off  # the same, with the tick box off
zig-out/bin/house-panel --png out.png --screen phone      # "Open on your phone", with the address 192.0.2.10
zig-out/bin/house-panel --serve-demo --http-port 8089 --url http://127.0.0.1:4131/api/house/public  # only the web page, with made-up sensors
zig-out/bin/house-panel --png out.png --screen pong       # a Pong frame, in play
zig-out/bin/house-panel --png out.png --screen pong-start # Pong before the first touch
zig-out/bin/house-panel --png out.png --screen snake      # a Snake frame, in play
zig-out/bin/house-panel --png out.png --screen snake-start # Snake before the first touch
zig-out/bin/house-panel --png out.png --screen snake-over # the game-over screen, with the top 10
zig-out/bin/house-panel --png out.png --screen sensor-guide:11 # frame 11 (1 to 11) of the sensor guide
zig-out/bin/house-panel --png out.png --screen sensors    # the Sensors screen (also sensors-empty, sensors-many, sensor-rename, sensor-remove)
zig-out/bin/house-panel --png out.png --screen pair-scanning # "Add sensor" (also pair-not-found, -connecting, -name, -waiting, -done, -failed, -no-wifi)
zig-out/bin/house-panel --png out.png --screen panel-sensors:5:1 # the panel with 5 demo sensors, the second group of cards
zig-out/bin/house-panel --png out.png --screen panel-sensors:3:0:1:2 # 3 demo sensors on 30d, humidity (:N:G:P:R: range R 0 48h, 1 7d, 2 30d)
zig-out/bin/house-panel --png out.png --screen panel-sensors:1:0:0:2:3d # 30d with only 3 days of demo data (:back adds the bar of the return to 48h)
zig-out/bin/house-panel --png out.png --screen energy-none  # the Energy screen (also energy-add, -checking, -wrong, -no-answer, -no-meter, -set, -refused, -remove)
zig-out/bin/house-panel --png out.png --screen panel-energy:2 # the panel with 2 demo sensors and a demo Electricity card (:N:G:P: group G, metric P, 1 is the usage)
zig-out/bin/house-panel --png out.png --screen panel-energy:0:0:0:1 # the Electricity card on 7d (:R: 0 48h, 1 7d, 2 30d; :R:back adds the bar of the return to 48h)
zig-out/bin/house-panel --glow-login-test EMAIL PASSWORD  # only the login to Glow: "refused", "ok" or "error <name>" (never the password or the token)
zig-out/bin/house-panel --png out.png --setup list        # a Wi-Fi setup screen
zig-out/bin/house-panel --png out.png --setup forget      # "Forget example-net?"
zig-out/bin/house-panel --png out.png --setup list-away   # the saved network is not in range
zig-out/bin/house-panel --bench                           # the time of a Pong frame and a Snake frame
zig-out/bin/house-panel --png out.png --show-id aaaa --url ...  # the tablet id at the bottom right (the flag show-id)
```

On a tablet the panel reads the version from `/etc/netthings-version`
(REQ-HOUSE-018). The WASM view shows no version line. The cog at the right
end of the header opens the settings menu on the tablet (REQ-HOUSE-019).
A long press (2 s) on the status corner opens it too.

## Time limits and the heartbeat

Each HTTP call of the panel stops after 20 s with `error.Timeout`: the
dashboard, the flags, the hello and the Glow requests (REQ-HOUSE-056).
The limit is for the DNS look-up, the connect, the TLS handshake, the
send and the receive together. `std.http.Client` has no limit, and a
half-open connection once stopped a tablet's screen for a night.

`src/netcall.zig` runs the call as a std.Io task beside a timer task.
When the timer ends first, it cancels the call: std.Io.Threaded sends a
signal to the thread of the call, and the blocked syscall stops. The
next call makes a new connection. Why not SO_RCVTIMEO: the client makes
the socket and does the TLS handshake in one call, so the panel cannot
set the option first, and the std.Io read treats EAGAIN as a programmer
bug. `netcall.zig` has its own copy of `std.http.Client.fetch`, because
the std copy uses `bodyErr().?`, which is null after a connection error
in the body (a panic, or undefined behavior in ReleaseSmall).

The calls stay on the main loop, so a stalled call stops the drawing
for at most about 20 s, and the status then shows "stale". The panel
also writes a heartbeat to `/tmp/panel-alive` (`--heartbeat-file`):
`<pid> <counter> <step>`. The counter goes up each second on each screen.
Before each call, the step is the call (`fetch-dashboard`, `fetch-flags`,
`hello`). The watchdog of the tablet (`utils/netthings/initramfs/nt-panel`)
stops a panel whose counter does not change for 60 s (REQ-HOUSE-057,
REQ-NETTHINGS-024).

## Graphs

The room cards on the screen that show the same metric share one y range
(REQ-HOUSE-045). `graphRanges` in `src/view.zig` finds the lowest and
highest value of those graphs, with the page of each card. Then each graph
adds the minimum span, the margin and the round steps, as before. A card
alone on its metric keeps its own range. A card with no data does not
change the range of the other cards.

## One year of sensor readings

The tablet keeps two histories for each sensor:

- 48 h of 15-minute buckets in `/cfg/sensor-history.bin`, written at most
  once each 5 minutes (REQ-HOUSE-038).
- 366 days of hourly buckets (mean, minimum and maximum of the
  temperature and the humidity) in `/cfg/sensor-year.bin`
  (`src/sensor_year.zig`, REQ-HOUSE-054).

At the end of each hour, the panel makes the bucket of the hour from the
48 h history and adds one small record for all sensors to the end of the
year file. Each record has a CRC-32, so the load skips a torn record. A
full write of the file removes the hours older than 366 days, at most
once each day. It runs on its own thread from a copy of the hours
(`src/durable.zig`): a temp file, fsync, a rename, then fsync of the
directory. Remove and "Delete all readings" write the full file at
once. A tablet with only the 48 h file starts with an empty year, and
the first end of an hour adds the 48 h of history to it.

The sensor cards on the tablet have the range switch of the Energy card
(REQ-HOUSE-055). 7d and 30d use the line graph of 48h: 7d is a line of
the last 168 hourly means, and 30d is a line of the last 720 hourly
means. The year keeps the minimum and maximum of each hour too, but no
graph shows them.

## Flags

Sean sets flags for each tablet on the devices page (REQ-HOUSE-029). With
`--base`, the panel reads the flags of its id (the end of the host name
`netthings-<id>`) at the start and then each hour. A failed read keeps the
flags that the panel has, and tries again after 5 minutes. The panel keeps
the last good copy in `/cfg/panel-flags.json` (`--flags-file`), for a
start with no network (REQ-HOUSE-031). A flag that the image does not know
does nothing. The demo flag `show-id` shows the tablet id small at the
bottom right. To add a flag, see the comment at the top of `src/flags.zig`.

## Settings menu

The menu has one row for each item: Wi-Fi, Brightness, Sensors, Energy,
Open on your phone, About and Games.
Games is the last row. It opens the Games screen, with Pong and Snake. To
add an item, add one line to `entries` (see the comment at the top of
`src/menu.zig`). The menu goes back to the panel after 2 minutes with no
touch. The WASM view has no menu.

When the rows do not fit on the screen, a finger drag scrolls them
(REQ-HOUSE-044). A move of 12 px or less is a tap. The rows are 78 px
high, so the screen shows 5.4 rows: the cut row at the bottom shows that
there are more rows. A thin scrollbar at the right edge shows the place
and the length of the part on the screen.

## The tablet's web page

The tablet serves a web page on port 80 (REQ-HOUSE-040), for a phone or
a laptop on the same home Wi-Fi: `http://wall-tablet.local/` or
`http://<address>/`. Anyone on the home Wi-Fi can open it. It has no
access code.

| Path | What it gives |
|---|---|
| `/` | The page: the live view, the downloads, and one sentence about "Not secure". |
| `/house-panel.wasm` | The view (`src/wasm.zig`), gzip. The binary embeds it (about 70 KB). |
| `/api/view` | The dashboard JSON that the tablet draws: the cards of the tablet's own sensors first, then the server's rooms. `X-Data-Age` gives its age in seconds. |
| `/sensors.csv` | All readings of all sensors: `sensor,time,temperature_c,humidity_pct`. |
| `/sensors/<id>.csv` | All readings of one sensor: `time,temperature_c,humidity_pct`. The file name is the sensor label, for example `Kitchen.csv`. |

Each file has one row for each hour of the year with a value (the means
of the hour), up to the start of the 48 h history, then one row for each
15-minute bucket (REQ-HOUSE-054). The rows are oldest first.

`/api/view` adds the sensor cards with `sensors.Cards.merge`, the same
function that the tablet screen uses, from the copy of the store
(`sensors.Share`). So the page shows the same cards as the tablet
(REQ-HOUSE-040). With no server data, the view has only the sensor cards.

The times in the files are UK time (GMT or BST), for example
`2026-12-11 10:45` (REQ-HOUSE-041). The tablet has no time zone data, so
`history.ukOffsetS` calculates BST: from 01:00 UTC on the last Sunday of
March to 01:00 UTC on the last Sunday of October. A label with a
character that is not a letter, a digit, a space or a hyphen gives the
file name `<id>.csv`. The page gets everything from the tablet, and
nothing goes to the house server (REQ-HOUSE-043).

The server runs on its own thread, so it never stops the drawing. The
main loop blocks for seconds in each fetch, so a server in the main loop
would not answer during a fetch. The thread serves one connection at a
time. Each wait has a limit of 5 s, and each connection a limit of 2
minutes. `--http-port N` sets the port. 0 means no web page.

To add a route, give `Site.routes` a `web.Route`. The server checks the
added routes first. A route gets the request body (at most 16 KB).

The sensor history comes through `history.History`: list the sensors, and
read the readings of one sensor with a time cursor. The panel gives
`sensors.Share`: a copy of the sensor store that the main loop puts after
each change (a reading, a pairing, a label, a remove, an import, a
delete). The web thread reads only the copy, behind a lock. The CSV has
one row for each 15-minute bucket with a value, at the start time of the
bucket: the 48 hours that the tablet keeps (REQ-HOUSE-038). The id in
`/sensors/<id>.csv` is the sensor id (12 hex digits).

Two servers, two ports: the web page is on port 80, on its own thread.
The sensors send their readings to port 8780 (REQ-HOUSE-036), and the
main loop takes them. The Shelly webhooks have port 8780 in their URL, so
a change of the web page port does not touch the sensors.

The settings menu has "Open on your phone" (REQ-HOUSE-042). It shows a QR
code of `http://<address>/`, because many Android phones do not open
`.local` names. Under the code: "Scan this QR code with your phone",
"Or type this into your phone's browser:", the `.local` name, "or
<address>", and a help line about the Wi-Fi and a VPN. The
name comes from `/tmp/mdns-names` (or `/tmp/mdns-name`), which the mDNS
responder writes. With no file, the name is `wall-tablet.local`.

## Brightness

The Brightness screen has 5 boxes, 1 (dimmer) to 5 (brighter)
(REQ-HOUSE-033). A tap on a box sets that step. A finger that slides along
the boxes sets each step on the way. The screen changes at once. The
steps set the backlight to 1, 2, 4, 7 and 10 of 10
(`/sys/class/backlight/backlight`). 0 is dark, so no step uses it. The
panel writes the backlight only when the value changes.

Below the boxes is a tick box: "Go to full brightness for 30 seconds when
the screen is tapped" (REQ-HOUSE-039). It is on by default. When it is
on, a tap anywhere sets the backlight to 10, and the tap still does its
normal action. 30 seconds after the last tap, the backlight goes back to
the chosen step. On the Brightness screen there is no boost: the screen
shows the chosen step, so that you can see it. A tap on Close also gives
no boost.

When the finger lifts on a new step, or on the tick box, the panel writes
the settings to `/cfg/panel-brightness` (`--brightness-file`). It writes
only when they change. Line 1 is the step, and line 2 is `boost on` or
`boost off`. An old file with line 1 only is good: the boost is then on.
At the start the panel sets the step in the file. With no file, the
backlight stays at the kernel default (8 of 10, step 4).

## Wi-Fi setup

The list shows the networks of the last scan, strongest first. The saved
network is always the first row, with its state ("connected", "saved" or
"not in range") and a Forget button (REQ-HOUSE-024). Forget asks
`Forget <name>?`, with Cancel and Forget. Forget runs `/bin/wifi-forget`
(`utils/netthings/initramfs/`). The script stops Wi-Fi and removes the
saved network from the tablet. After it, the list shows no network in use,
and the next start opens Wi-Fi setup by itself. Close stays at the top
right (REQ-HOUSE-021). Other `--setup` screens: `entry`, `other`,
`connecting`, `ok`, `fail`, `forgetting`, `forget-fail` and `forgotten`.

## Pong

Two players, one at each side (REQ-HOUSE-020). A finger on the left half
moves the left paddle. A finger on the right half moves the right paddle.
The silead driver gives up to 5 fingers, so two players can play at the
same time. A side with no finger for 3 s plays by itself. The first side
to 11 wins. Close (top right, as on each panel screen) goes back to the panel, and so does 2
minutes with no touch.

The game gets faster as the points go up. For each point played (both
scores added), the serve is 5 % faster, the top speed is 20 px/s higher
(900 px/s at the start, 1300 px/s at 10-10), and each paddle hit adds
0.2 % more speed.

A frame draws only the areas that changed: the ball, the paddles, and the
top bar when the score changes. `--bench` gives the time of a frame. On a
PC, a frame takes about 1 us (about 1 000 px). A full frame takes about
0.1 ms. Under `qemu-arm` (the tablet build), a frame takes about 24 us and
a full frame about 5.6 ms. The game draws a frame every 16 ms.

## Snake

One player (REQ-HOUSE-022). A tap on the start screen starts a game. A
swipe of 30 px or more turns the snake up, down, left or right. The snake
cannot turn back on itself. The grid has 32 x 16 cells of 24 px, below the
top bar. Each food makes the snake one cell longer and adds one point. A
hit on a wall or on the snake ends the game. A step takes 160 ms at the
start, and 3 ms less for each point (70 ms at the least). Close (top right)
goes back to the panel, and so does 2 minutes with no touch.

The top bar shows the score and the best score of this tablet ("Best
here"). The game-over screen shows the score, the best score of this
tablet, and "Touch the screen to play again."

The best score stays on the tablet (REQ-HOUSE-023). The tablet keeps it in
the file of `--best-file` (default `/cfg/snake-best`). It writes a temp
file and renames it. No score goes to a server. A tablet with no `/cfg`
(a tablet that starts from SD) forgets its best score when it restarts.

A frame draws only the cells that changed: the new head, the old head, the
old tail and the food. A full draw comes only with a new phase. On a PC, a frame takes about 0.6 us (about 550 px). A full
frame takes about 0.1 ms. Under `qemu-arm` (the tablet build), a frame
takes about 16 us and a full frame about 5.3 ms.

`yarn workspace house wasm` builds the WebAssembly and copies it to
`../public/`. The Docker build makes its own copy.

## Sensor guide

The guide shows where the pairing button of the Shelly H&T Gen3 is
(REQ-HOUSE-032): the small black button on the white board inside the
case. The "Add sensor" flow uses it later. The screen has a status line
at the top (`Guide.status`, "Find the button" by default). The `--png`
demo shows "Scanning for your sensor..." there. Under it, side by side:
the animation, a big arrow, and a picture of the front of the sensor
with "SEt" and "AP" on its screen, as the real sensor shows after a
press.
The picture is faint until the last frame.

The animation has 11 frames, all with one camera: the same angle,
scale and position. Key frames show for 1.2 s, the frames between them
for less (`frame_ms`):

1. The front of the sensor.
2. to 4. The sensor turns over about its vertical axis, a white arrow
   under it.
5. The back, with the slot at the bottom edge of the back cover.
6. A flat-head screwdriver comes to the slot.
7. The flat tip is in the slot.
8. and 9. The screwdriver levers, and the cover lifts from the bottom.
10. The cover comes away: the 4 AA batteries show.
11. The same view with no cover, a red circle and a red arrow on the
    black button.

Each frame has the words under the animation: "Remove the back cover of
the sensor. Press the black button once." Only frame 11 adds "Tap to see
the animation again." The art has no text labels. Frame 11 stays for
8 s, then the animation plays again. A tap plays it again at once. Close
goes back.
"Add sensor" shows the guide, with its status line at the top. The WASM
view does not have it.

The art is original flat cartoon art, with no photo and no logo. To
change it:

```bash
node art/draw.mjs        # writes art/sensor-guide-N.svg and art/sensor-result.svg
node tools/svg2zig.mjs   # writes src/sensor_guide_art.zig and .bin
zig build && zig-out/bin/house-panel --png out.png --screen sensor-guide:11
```

`art/draw.mjs` keeps the palette and the shapes. Edit it, not the SVGs.
`tools/svg2zig.mjs` uses resvg (`@resvg/resvg-js`, a dev dependency of
the `house` workspace, so run `yarn` first). It makes one palette of 48
colours for all images, and writes each frame of 320 x 320 pixels (and
the result picture of 240 x 240) as pairs of bytes (run, index). The
art is about 140 KB. Commit the
`.svg`, `.zig` and `.bin` files, so `zig build` needs no SVG tool.
`--preview DIR` also writes the resvg render of each frame.

## Sensors

A neighbour adds Shelly H&T Gen3 thermometers from the tablet, with no app
(REQ-HOUSE-034). The readings stay on the tablet (REQ-HOUSE-035). Nothing
about a sensor goes to the house server. `SHELLY.md` has the Shelly API
that the panel uses, with links, and what the hardware test must check.

Settings, then Sensors, shows the sensors, each with Change label and
Remove. Under "+ Add sensor": "You need to remove the back cover from the
sensor."
Remove asks `Remove <name>?` (Cancel, Remove). "+ Add sensor" starts the
pairing:

1. "Scanning for your sensor...", with the sensor guide under it. The
   tablet scans for a `ShellyHTG3-...` network each 4 s. After 4 minutes:
   "Sensor not found. Press the black button once more." The scan goes on.
   Close stops it.
2. "Sensor found. Connecting...". `/bin/sensor-net setup` joins the
   sensor's setup network, sends the requests, and joins the home Wi-Fi
   again. The tablet is off the home Wi-Fi for up to a minute. The panel
   fetches nothing in this time, and the screen has no Close.
   The last request restarts the sensor (`Shelly.Reboot`): the sensor
   joins the home Wi-Fi only after a restart.
3. "Which room is this sensor in?". The field starts with "Kitchen".
   Under the field: "Type the room name. For example: Bedroom."
4. "Waiting for the first reading...". After 30 s it also says "Try
   pressing the black button once more." The waiting goes on.
5. "Done. The sensor is paired - you may put it back together now.",
   under it a note that the sensor can still show "SET" for a short
   time, then the reading. The Done button goes to the home screen.

A sensor that was paired before can have its setup network off. It
still sends readings to this tablet. A reading from a sensor that is not
in the list, while step 1 runs, goes to step 3 at once (the tablet adopts
the sensor), then to step 5. After Remove, the tablet remembers the
sensor for 1 h. At its next reading in that time, the tablet turns the
setup network of the sensor on again, so that a single press opens it
(REQ-HOUSE-048).

At the bottom of the Sensors screen, "Delete all readings on this tablet"
asks "Delete all readings? This cannot be undone." (Cancel, Delete).
Delete removes the history and the last reading of each sensor, in RAM
and in `/cfg` at once. The sensors stay paired (REQ-HOUSE-046).

A tablet keeps up to 12 sensors. One sensor gets one wide card. More
sensors get cards in a row, 3 at a time, so that each card stays
readable. With more than 3 cards, dots under the cards show the group. A
tap on the dots shows the next group. In auto mode, each step shows the
next group, and the kind of reading changes after the last group. The
Sensors screen shows 4 sensors on each page, with page buttons. The
sensors come before the rooms of the server. With no server data, the panel shows the sensors with the tablet's
own clock.

The panel receives the readings on TCP port 8780, at
`GET /api/sensor?id=<12 hex>&t=<C>&h=<%>&b=<%>`. It answers 200 for a
sensor of this tablet, and 404 for other requests. It keeps a sensor's
address from its last reading. When the tablet gets a new address, it
sends the new address to each sensor at the next time that the sensor is
awake (REQ-HOUSE-036, see `SHELLY.md`).

The files, in `/cfg`:

| File | Content | Written |
|---|---|---|
| `sensors.json` (`--sensors-file`) | The ids, the names, the tablet address in each sensor's webhooks, and if the setup network is off | Only when it changes: a pairing, a rename, a remove, a visit, an import |
| `sensor-history.bin` (`--history-file`) | 48 h of 15-minute buckets for each sensor, and the last reading. About 0.8 KB for each sensor. | At most once each 5 minutes, after a change (REQ-HOUSE-038) |

The history is 48 hours only, for now. Years of storage are a later
change. The history stays in RAM. A power cut loses at most the readings of 5
minutes. The large UBI volume for sensor data does not exist yet, so the history is a
small file in `/cfg`, with 48 hours only. The sensor reports only a
change, so a bucket with no report keeps the value of the last report
when the gap is less than 2.5 hours. A longer gap shows as hatch.

### Developer tool: import a history

For a demo, `house-panel --import-history FILE` adds a history from a
JSON file to the sensors that are paired with the tablet (REQ-HOUSE-047).
It adds no sensor. This is not for neighbours.

```json
{"series":[{"name":"Kitchen","metric":"temp","points":[[1800000000,20.5],[1800000900,20.7]]},
           {"name":"Kitchen","id":"a8032ab636ec","metric":"humidity","points":[[1800000000,52]]}]}
```

- `metric` is `temp` (degrees C, -40 to 85) or `humidity` (%, 0 to 100).
  A series with another metric is skipped.
- `points` are `[Unix seconds, value]`, in any order. The history keeps
  48 hours of 15-minute buckets: each bucket keeps its last point. The
  tool skips points older than 48 hours, points in the future and values
  out of range. The newest point is also the last reading.
- A series goes to the paired sensor with its `id` (12 hex digits,
  optional), or else to the paired sensor with `name` as its label
  (capitals and small letters are the same). A series with no paired
  sensor is skipped, with a log line that gives its name. "Delete all
  readings" deletes the imported readings too.
- The file can be at most 8 MB.

On the tablet (over SSH), with the panel running. The image has no
`scp`, so `cat` copies the file:

```sh
ssh root@<tablet> 'cat > /tmp/history.json' < history.json
ssh root@<tablet> house-panel --import-history /tmp/history.json
```

The tool checks the file against `/cfg/sensors.json` and prints the
series that it skips. With no series for a paired sensor, it stops. Else
it copies the file to `/tmp/sensor-import.json`
(RAM). The running panel checks for that file each 2 s. It adds the
series, writes `sensors.json` and `sensor-history.bin` at once, removes
the file, and writes its answer to `/tmp/sensor-import.result`. The tool
waits at most 20 s and prints the answer. The panel does not stop, and
only the panel writes the files in `/cfg`. If the panel does not run,
it takes the file when it starts (a restart of the tablet erases
`/tmp`).

## Energy

The Energy row of the menu adds a Bright account (REQ-HOUSE-050). The
tablet then shows an "Electricity" card, and a "Gas" card when the
account has a gas meter, after the sensor cards (REQ-HOUSE-049). The big
number is today's cost in pounds ("£1.23"), and the small line under the
graph is today's usage in kWh. The word beside the big number is
"Today so far". On the cost page, "(plus provider charges)" follows the
big number: the tablet does not add the standing charge. A tap shows the usage big, and a second tap shows the
cost again. With no cost resource, the card shows the usage big, with no
cost line.

The graph has one bar for each half-hour of the last 48 h of the metric
on show: pence (green) for the cost, kWh (amber) for the usage. A
missing half-hour is a gap. A dotted line, brighter than the grid,
marks each midnight (UK time), with "00:00" under the axis when it does
not touch the other labels. Above the graph: "Pence per half hour" or "kWh per half hour" at
the left, "Updated 14:30" at the right. "Updated 14:30" is the end of the
newest half-hour. On a card of one third of the width, the right side
is "14:30" only. "Today so far" moves to the name row, and the tray
shows "£2.47" and "10.1 kWh" (no "Cost" and "Usage"). The card
dims when that time is more than 26 h ago.

The range switch "48h | 7d | 30d" sits at the top right of the card
(REQ-HOUSE-053). 7d shows bars of 3 hours ("Pence per 3 hours", "kWh per
3 hours") and "Last 7 days". 30d shows bars of one UK day ("£ per day",
"kWh per day") and "Last 30 days". Each segment has a touch target of
at least 44 by 44 px, and a tap there does not change the metric. After
5 minutes with no touch, the card goes back to 48h. A thin bar under the
segment on show shrinks over those 5 minutes. The tablet reads 7d and
30d only while that range is on show, and at most each 30 minutes. The
sensor cards and the web page have no switch. The web page shows the same cards. The CSV files have the sensors
only.

`GLOW.md` has the API, the rules of the reads, and the points that are
not confirmed. The account is in `/cfg/energy.json` (`--energy-file`),
mode 0600 (REQ-HOUSE-051). `--glow-base URL` points the tablet at a test
server on this machine.

The screens, word for word:

| Screen | Words |
|---|---|
| No account | "You need the free Bright app, with your smart meter added to it." Button: "Add Bright account". |
| Add | Fields "Bright email" and "Bright password" (dots, with Show). "Type the email and password that you use in the Bright app." Buttons: "Back", "Add". |
| Checking | "Checking..." |
| Wrong login | "Bright did not accept this email and password. Check them in the Bright app, then try again." Button: "Try again". |
| No answer | "The tablet could not reach Bright. Check that the tablet is on Wi-Fi, then try again." Button: "Try again". |
| No meter | "Your Bright account has no meter yet. Bright can take up to 2 days after you sign up." "The tablet checks again each hour." "Bright account" and the email. Button: "Remove". |
| Set up | "Bright account" and the email. "Your usage shows on the home screen." Button: "Remove". |
| Refused later | "Bright no longer accepts this email and password. Remove the account, then add it again." |
| Remove | "Remove Bright account?" "The tablet stops showing your usage," "and forgets this email and password." Buttons: "Cancel", "Remove". |

Each screen has Close at the top right, except Add (Back).

## Where it came from

Sean's prototype `~/house-panel/panel` gave `build.zig`
and `src/` (copied 2026-12-02). This copy adds the `wasm` step and
`src/wasm.zig`. `fonts/`, `icons/` and `tools/` came from it too. Until the tablet builds from this folder,
copy a change to the prototype's `src/*.zig` here too.
