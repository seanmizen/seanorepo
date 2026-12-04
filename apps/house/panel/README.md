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
| `src/main.zig` | The tablet: fetch, framebuffer, touch, the main loop. |
| `src/wasm.zig` | The web page: the view as WebAssembly exports. |

Fonts and icons are SIL OFL 1.1 (`fonts/LICENSE.txt`, `icons/wi/LICENSE.txt`).

## Build

Zig 0.17.0 (`build.zig.zon`).

```bash
zig build                                  # zig-out/bin/house-panel (this machine)
zig build -Dtarget=arm-linux-musleabihf -Dcpu=cortex_a7 -Doptimize=small   # the tablet
zig build wasm -Doptimize=small            # zig-out/web/house-panel.wasm
zig-out/bin/house-panel --png out.png --url http://127.0.0.1:4131/api/house/public
zig-out/bin/house-panel --png out.png --auto --page 2 --url ...  # the auto button on, the third metric
zig-out/bin/house-panel --png out.png --version v0.1.0 --url ...  # the version line under the status
```

On a tablet the panel reads the version from `/etc/netthings-version`
(REQ-HOUSE-018). The WASM view shows no version line. The cog at the right
end of the header opens the settings (Wi-Fi setup today) on the tablet.

`yarn workspace house wasm` builds the WebAssembly and copies it to
`../public/`. The Docker build makes its own copy.

## Where it came from

Sean's prototype `~/house-panel/panel` gave `build.zig`
and `src/` (copied 2026-12-02). This copy adds the `wasm` step and
`src/wasm.zig`. `fonts/`, `icons/` and `tools/` came from it too. Until the tablet builds from this folder,
copy a change to the prototype's `src/*.zig` here too.
