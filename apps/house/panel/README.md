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
| `src/pong.zig` | Pong for two players. |
| `src/main.zig` | The tablet: fetch, framebuffer, touch, the main loop. |
| `src/wasm.zig` | The web page: the view as WebAssembly exports. |

Fonts and icons are SIL OFL 1.1 (`fonts/LICENSE.txt`, `icons/wi/LICENSE.txt`).

## Build

Zig 0.17.0 (`build.zig.zon`).

```bash
zig build                                  # zig-out/bin/house-panel (this machine)
zig build -Dtarget=arm-linux-musleabihf -Dcpu=cortex_a7 -Doptimize=small   # the tablet
zig build wasm -Doptimize=small            # zig-out/web/house-panel.wasm
zig build test                             # the tests of view, setup, menu and pong
zig-out/bin/house-panel --png out.png --url http://127.0.0.1:4131/api/house/public
zig-out/bin/house-panel --png out.png --auto --page 2 --url ...  # the auto button on, the third metric
zig-out/bin/house-panel --png out.png --version v0.1.0 --url ...  # the version line under the status
zig-out/bin/house-panel --png out.png --screen menu       # the settings menu
zig-out/bin/house-panel --png out.png --screen about --version v0.1.0  # About
zig-out/bin/house-panel --png out.png --screen pong       # a Pong frame, in play
zig-out/bin/house-panel --png out.png --screen pong-start # Pong before the first touch
zig-out/bin/house-panel --png out.png --setup list        # a Wi-Fi setup screen
zig-out/bin/house-panel --bench                           # the time of a Pong frame
```

On a tablet the panel reads the version from `/etc/netthings-version`
(REQ-HOUSE-018). The WASM view shows no version line. The cog at the right
end of the header opens the settings menu on the tablet (REQ-HOUSE-019).
A long press (2 s) on the status corner opens it too.

## Settings menu

The menu has one row for each item: Wi-Fi, Pong and About. To add an item,
see the comment at the top of `src/menu.zig`. The menu goes back to the
panel after 2 minutes with no touch. The WASM view has no menu.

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

`yarn workspace house wasm` builds the WebAssembly and copies it to
`../public/`. The Docker build makes its own copy.

## Where it came from

Sean's prototype `~/house-panel/panel` gave `build.zig`
and `src/` (copied 2026-12-02). This copy adds the `wasm` step and
`src/wasm.zig`. `fonts/`, `icons/` and `tools/` came from it too. Until the tablet builds from this folder,
copy a change to the prototype's `src/*.zig` here too.
