# Clay layout binding (`std.clay`)

[Clay](https://github.com/nicbarker/clay) is an immediate-mode UI **layout** library shipped as a
single header. This tree binds it to Milk Tea:

- `std.clay` — headless layout, element/style helpers, ids, scroll containers and a command list
  you can inspect without a window.
- `std.clay.raylib` / `std.clay.sdl3` — optional immediate-mode renderers that draw a finished
  frame through the existing `std.raylib` / SDL3 types.

There is no global `libclay`, no user C file and no new language syntax. The small C adapter is
built from the pinned, toolchain-fetched header and archived like the other vendored libraries.

## Pins

- **Clay**: commit `e6cc36941ab2af5d81107617039d6f527a1c660b` (`v0.14-99-ge6cc369`; the header
  reports `0.14` — the commit, not the header string, is the pin). Vendored at
  `third_party/clay-upstream/`, fetched by `mtc toolchain bootstrap`. The `clay.h` + `LICENSE.md`
  sentinels and the revision stamp are checked; a sentinel file alone does not prove the revision
  (`git -C third_party/clay-upstream rev-parse HEAD`).
- **raylib**: the existing reviewed pin `02566453880e06bec97f5b8160fa6fe1e98397ca`; not upgraded.
  The SDL3 renderer uses the checkout's SDL3 binding/dependency.

## Files: generated vs handwritten

| File | Role |
| --- | --- |
| `bindings/raw/clay.json`, `bindings/nullable/clay.json` | Generated binding metadata (`mtc-tools rebind_binding clay`). Do not hand-edit. |
| `std/c/clay.mt` | Generated ABI externs for the adapter header. Do not hand-edit; regenerate with `rebind_binding clay --write`. |
| `std/c/mt_clay.h`, `std/c/mt_clay.c` | **Handwritten** C adapter. `CLAY_IMPLEMENTATION` is defined only in `mt_clay.c`, before the first `#include "clay.h"`; the header stays independent of `clay.h`/`raylib.h`. Opaque context, fixed-width records, checked out-parameters, one context per process/UI thread. |
| `std/clay.mt` | **Handwritten** Milk Tea wrapper: ownership, defaults, validation, error mapping, style/measure helpers, ids, scroll and command reads. |
| `std/clay/raylib.mt`, `std/clay/sdl3.mt` | **Handwritten** renderers over `std.raylib` / SDL3. The caller owns the window, input polling, `BeginDrawing`/`EndDrawing`, fonts and textures. |
| `config/upstream_versions.yml`, `projects/mtc/src/mtc/upstream_sources.mt`, `toolchain_bindings.mt`, `build.mt` | Build/toolchain integration: version pin, vendored source registry (clay is source 21), binding registry (binding 35, `prepare_source = 21`), and the keyed vendored archive + link/include flags. |
| `examples/clay_api_smoke.mt` | Headless command/geometry/input/lifetime smoke (the `clay_smoke` gate). |
| `examples/clay_raylib.mt`, `examples/clay_sdl3.mt` | Visual examples with deterministic finite-frame modes. |
| `examples/raylib/others/clay_sidebar_scrolling_container.mt`, `examples/sdl3/demo/clay_simple_demo.mt` | Ports of the upstream sidebar/scrolling and simple-demo examples. |
| `examples/resources/clay/NotoSans*.ttf` | Bundled OFL-licensed fonts with Vietnamese codepoints. |
| `test/mt/clay_test.mt` | In-language test suite. |
| `tools/gates.sh` | `clay_smoke` (headless) and `clay_visual` (Xvfb finite runs) gates. |

The native archive is keyed on the Clay revision, the actual `clay.h`/`mt_clay.*` contents,
target, toolchain and relevant flags. Changing any of those invalidates `tmp/vendored-clay/` and
the final binaries; unrelated builds stay offline and Clay-free.

## Headless quick start

`examples/clay_api_smoke.mt` is the compiled, gated example — it creates a context with a
deterministic measure callback, lays out frames and asserts on the command list. The frame body:

```mt
var frame = ui.input(width, 180.0)
frame.dt = 0.016
let begun = ui.begin_frame(ctx, frame)
if begun != ui.Status.MT_CLAY_OK:
    return begun
var outer = ui.root_style()
outer.padding = ui.padding(10)
outer.gap = 8
outer.background = ui.rgba(51.0, 102.0, 153.0)
ui.open(ctx, ui.id("root"), outer)
# ...fixed and growing children via ui.fixed/ui.grow, ui.open/ui.close...
ui.close(ctx)
let status = ui.end_frame(ctx)
```

Commands are read **after** `end_frame` and before the next `begin_frame`:

```mt
let count = ui.command_count(ctx)
match ui.command_at(ctx, index):
    Option.some as command: ... command.value.bounds / .kind / .color ...
    Option.none: ...
```

Build and run (dev compiler `tmp/mtc-dev`, or `build/stage2/mtc` after bootstrap):

```sh
tmp/mtc-dev build examples/clay_api_smoke.mt -I . -o tmp/clay-smoke && ./tmp/clay-smoke
# both emission modes:
tmp/mtc-dev build examples/clay_api_smoke.mt -I . --split       -o tmp/clay-split
tmp/mtc-dev build examples/clay_api_smoke.mt -I . --single-file -o tmp/clay-single
```

The smoke prints `clay smoke: OK` and exits 0. Bounds, id and scroll queries use the previous
completed layout — immediate-mode hit testing lags by one frame, including first-frame hover.

## Visual examples

The visual programs open a real window but also support a deterministic finite run: set
`CLAY_FRAMES=N`, and they script input, render N frames, print an `... OK` marker and exit 0.

```sh
CLAY_FRAMES=90  xvfb-run -a -s "-screen 0 1280x1024x24" ./tmp/clay-raylib
CLAY_FRAMES=90  SDL_VIDEODRIVER=x11 SDL_RENDER_DRIVER=software \
                xvfb-run -a -s "-screen 0 1280x1024x24" ./tmp/clay-sdl3
CLAY_FRAMES=24  xvfb-run -a -s "-screen 0 1280x1024x24" ./tmp/clay-sidebar
CLAY_FRAMES=37  SDL_VIDEODRIVER=x11 SDL_RENDER_DRIVER=software \
                xvfb-run -a -s "-screen 0 1280x1024x24" ./tmp/clay-demo
```

Use a wide enough screen. The fixed-size desktop layout is about 800 px wide; on a 640 px Xvfb
screen Clay viewport-culls the far-right scrollbar, which looks like a missing thumb fill. The
`clay_visual` gate already uses `-screen 0 1280x1024x24`. These are scripted finite runs, not
human play-tests.

## Gates

- `clay_smoke` — headless build + run of `clay_api_smoke.mt`; no display.
- `clay_visual` — builds `clay_raylib.mt` and `clay_sdl3.mt`, then runs finite frames under Xvfb
  (software GL / SDL software renderer); requires `xvfb-run`.

```sh
tools/gates.sh --areas examples,bindings --only clay_smoke,clay_visual --run
```

The gate functions use `build/stage2/mtc`, so run `tools/bootstrap.sh` first to refresh stage2.

## Upgrading the Clay pin

1. Bump the revision in `config/upstream_versions.yml` and the clay source entry in
   `upstream_sources.mt`; fetch with `mtc toolchain bootstrap`. Verify the checkout HEAD and the
   `LICENSE.md` sentinel.
2. Diff the pinned `clay.h` against the adapter: `Clay_EndLayout(dt)`, `CLAY`/`CLAY_AUTO_ID`,
   by-value text config, overlay commands, scroll/clip `childOffset`, pointer/capture and clip
   enums, and command kinds. Update `mt_clay.c`/`mt_clay.h`, then regenerate the ABI:
   `tools/mtc-tools rebind_binding clay --write` (review the generated diff; never hand-edit
   generated files).
3. `tools/mtc-tools rebind_binding clay --check` and `tmp/mtc-dev imported-bindings --all --check`.
4. Rebuild; the archive cache key includes the header/adapter/pin, so the old
   `tmp/vendored-clay/` archive and dependent binaries are invalidated automatically.
5. Run `test/mt/clay_test.mt`, `clay_smoke`, and the finite raylib + SDL3 visual runs. Check the
   Vietnamese glyphs in the bundled fonts (`Tiếng Việt`, `Đặng`, `Sài Gòn`); a fallback `?` can
   pass a width-only test.
6. If `renderers/raylib/clay_renderer_raylib.c` changed command behavior, port it into
   `std/clay/raylib.mt` and `std/clay/sdl3.mt`. The upstream `.c` is reference only — it owns
   window/shader/camera state and an example-specific 3D custom command, none of which are ported.
7. Keep `tools/release.sh` bundling `clay.h` + `LICENSE.md` so offline release archives carry the
   header and its MIT attribution.

## Platform support and limitations

- **Built and run on Linux x86-64** (Arch/Manjaro): `test/mt/clay_test.mt` (12/12), the headless
  smoke, and Xvfb software-GL finite runs of all four visual examples.
- **Not built/run here**: Windows, macOS, MinGW, Android NDK, wasm/emscripten. The C ABI is
  fixed-width and the design keeps a single context and no global libclay, so the port is intended
  to be portable, but those targets are unverified — report support from an actual build rather
  than assuming it.
- The renderers implement the command subset the examples use: rounded rectangles, per-side
  borders, text via `measure_text_ex`/`draw_text_ex` with bounded NUL-terminated copies and the
  bundled fonts, images by stable texture key, and a scissor start/end intersection stack.
  `OVERLAY_*`, `CUSTOM` and unknown commands return a specific unsupported-command diagnostic
  (kind + index). The upstream debug overlay, custom 3D command, shaders and camera are not ported.
- Hit testing is previous-frame; the first frame has no hover/scroll history. The visual
  examples drive synthetic input — wheel/hover scripts must keep the pointer over the intended
  element, because a floating CAPTURE element takes wheel/hover away from the content below it.
