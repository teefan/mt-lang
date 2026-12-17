# Planning Status

Current project line: **0.35.3, released** (`main`).  The newest tag is
`v0.35.3`; the release archive and checksum are in `dist/`.  The affine, drop-hook and owned-teardown work is archived on
`archive/post-0.18`.

## Authoritative documents

- `docs/language-manual.md` and `README.md` — current language surface.
- `docs/language-design.md` — design direction and non-goals.
- `docs/self-host-plan.md` — compiler status, gates and session ledger; its
  “Status at a glance” table, the 0.26.4 sections, and the 0.28.0 handoff are
  historical; the 0.34.0 section is current.
- `docs/refactoring.md` — structural protocol and current baseline.
- `docs/language-audit.md` — historical 0.7.2 audit plus the 0.26.4 update.
- `docs/lsp-enhancement-plan.md` — LSP scope and deliberate skips.
- `docs/plan-status.md` — this file; plan and roadmap status.

## Active work

- **std.engine UI parity with Raygui/Dear ImGui (session 329 continued)**:
  expanded `std.engine.ui` to cover the full Raygui control surface and core
  ImGui widget families: `spinner`, editable `value_box_int`/`value_box_float`,
  `drag_float`, `slider_int`/`slider_bar`, multi-line `text_area`
  (wrap/scroll/selection/clipboard/line navigation), `list_view`, `grid`,
  `selectable`, `table_header_bar`, `group_box`, `tab_bar`, `status_bar`,
  `collapsing_header`, `tree_node`, `label_button`, `image_button`,
  `invisible_button`, `toggle_group`, `window_box`, `message_box`,
  `text_input_box`, `popup_menu` (right-click, checked/disabled masks),
  `plot_lines`/`plot_histogram`, and `color_picker_hsv` (SV square + hue/alpha
  bars) alongside the RGBA color picker. Added right-mouse state, Tab-blur
  cleanup, expanded showcase/tests, and a documented parity/limitations matrix.
- **std.engine complete immediate-mode UI toolkit (session 329 continued)**:
  expanded `std.engine.ui` into a themed immediate-mode GUI with stable hashed
  ids, keyboard focus/Tab traversal, `UiLayout` row/column cursors, cards,
  buttons (normal/primary/active/danger/ghost), checkboxes, radios, toggles,
  sliders, tabs, progress bars, list rows, sortable table headers, images,
  tooltips, combos/menu buttons with blocking popups, clipped/draggable scroll
  views, modal dialogs, color picker/swatches, and caller-owned single-line
  text input with UTF-8 cursor/selection/clipboard editing. `FrameInput` now
  captures text input and mouse wheel; `InputSnapshot` stores SDL special
  keycodes. Fixed compiler default-argument lowering for bare enum defaults
  (e.g. `ButtonKind.normal`) and added `String.insert`/`remove_range`. Added a
  full showcase example, UI HUD in the reference game, and expanded headless
  UI/input tests; docs and catalog updated.
- **std.engine VFS directory listing (session 329 continued)**: added
  `DirectoryListing` + `Vfs.list_directory` for OS directory, MTAP archive,
  and ZIP mounts (immediate-child names, not_directory/unreadable errors) and
  `asset_pack.Reader.list_paths`; tests cover directory, archive, and ZIP
  listings.
- **std.engine immediate-mode UI (session 329 continued)**: added
  `std.engine.ui` (`Ui` hot/active sequential ids, `panel`, aligned `label`,
  `button`, and draggable `slider`) with screen-space mouse input, disabled
  state, catalog registration, docs, and headless input tests.
- **std.engine text wrapping/alignment (session 329 continued)**: added
  `Font.next_line`/`measure_wrapped` for UTF-8 word wrapping and newline
  iteration, `TextAlign` + `TextDesc.align`/`wrap_width` alignment within a
  wrap box, and line-based `Batch2D.draw_text`; tests cover wrap breaking,
  forced newlines, and default descriptor fields.
- **std.engine audio low-pass effects (session 329 continued)**: added
  per-voice and per-bus one-pole low-pass filters in the software mix path
  (`set_voice_low_pass`, `set_bus_low_pass`, `low_pass_coefficient`) with
  clamped cutoffs, persistent filter state, context/Tier-A wrappers, and
  headless tests.
- **std.engine scene layer (session 329 continued)**: added
  `std.engine.scene` with `EntityAllocator` + `ComponentTable` transforms and
  sprites, parented 2D transform composition with cycle rejection, fixed-tick
  world-transform snapshots, interpolation, and Batch2D sprite submission;
  `EngineContext` owns a default scene with `scene_begin_tick`/`draw_scene`
  helpers and Tier-A wrappers. Ported `examples/engine/reference_game.mt` to
  scene entities and added headless scene tests.
- **std.engine named asset catalog (session 329 continued)**:
  `AssetCatalog` parses `kind name path` manifests, rejects duplicates and
  malformed lines, exposes borrowed `AssetLocator` lookups, and integrates with
  `EngineContext.catalog_load(_text)` plus typed loaders for textures, audio
  clips/streams, shaders, and fonts; Tier-A wrappers added.
- **std.engine listener + textured 3D materials (session 329 continued)**:
  audio listener state (`set_listener_2d`/`set_listener_3d`) and relative
  `set_voice_listener_2d`/`set_voice_listener_3d` positioning with 3D
  right-vector panning; built-in 3D lit/unlit shaders sample a bound material
  texture/sampler, and `Material` adds `texture`/`sampler` fields with
  white/linear fallback. Documented the SDL_GPU-only platform support matrix.
- **std.engine rounded rects + DPI coordinates (session 329)**:
  `RoundedRectDesc`/`Batch2D.draw_rounded_rect` build rounded panels from
  non-overlapping bars plus circle-texture corners; `EngineContext` and Tier-A
  wrappers expose it. `Window.pixel_ratio`/`logical_to_pixel`/`pixel_to_logical`
  and context/Tier-A `window_to_render`/`render_to_window`/`mouse_position_render`
  define the logical-vs-pixel coordinate contract (identity when closed).
- **0.35.3 (session 328)**: patch release for the SqlTea/LogTea/ArchiveTea
  and compiler-probes dogfooding findings.  Fixes `fn(...)` function returns
  emitting invalid C declarators, nested `try` expressions in arbitrary
  positions (hoisted guards, lazy statement expressions, C if/return/block
  rendering), and `Result` error types captured by another import's same-named
  `Error` during `qualify_type`.  `std.sqlite3` gains `sqlite3_destructor_type`,
  `bind_zeroblob`/`bind_zeroblob64`, and nullable destructor/blob parameters;
  `std.tar` gains validated `parse_archive`/`Entry`/`Listing` and
  `extract_report` dry-run/collision/unsupported reporting; `std.zstd` becomes
  a hand-written facade with `compress_bytes`/multi-frame `decompress_bytes`;
  `std.gzip` accepts `const_span` inputs; `std.fs` adds `append_text`/
  `append_bytes`; `RingBuffer.push` returns the evicted element.  Artifact
  `dist/mtc-0.35.3-linux-x86_64.tar.gz` (13,584,107 bytes, sha256
  `7ff9427879d632382fa379d7bbe56fd2f965850242099e284e95b3fec504fe87`) passed
  release smoke and is tagged **v0.35.3**.  Version 0.35.3; docs, CLI oracle,
  refactor baseline, and bootstrap seed updated.
- **std.engine 2D sheet/animation helpers (session 327 continued)**:
  `Batch2D` adds `SpriteSheet` (frame count/size, normalized grid frame UVs
  with spacing/margin) and `SpriteAnimation` (looping/clamped frame selection
  from elapsed time), plus `EngineContext.draw_sprite_sheet` and Tier-A
  `draw_sprite_sheet`; tests cover frame math and animation timing.
- **std.engine reference game + Xvfb gate (session 327 continued)**:
  `examples/engine/reference_game.mt` exercises VFS directory mounts, async
  texture/audio loads, TTF HUD text, action maps, fixed-step simulation with
  interpolation, audio buses, and enemy sprites; it honors
  `MT_ENGINE_SMOKE_FRAMES` for deterministic smoke runs. Added letter/digit
  key constants and the `engine_game_smoke` gate (build + 5 Xvfb frames).
- **std.engine TTF/UTF-8 text (session 327 continued)**: `std.engine.gfx.text`
  gains `TtfAtlas.build` (stb_truetype packed ranges, default ASCII/Latin),
  `Font.load_ttf` GPU atlas upload, per-glyph UV/offset/advance metrics,
  UTF-8 codepoint layout and measurement in `Batch2D.draw_text`/`Font.measure`,
  and `Font.release`; `EngineContext.font_load_ttf`/`font_release` and Tier-A
  wrappers expose it. Added `test/mt/engine_text_test.mt` building an atlas
  from the bundled font and checking glyph lookup/metrics.
- **std.engine onboarding surface (session 327 continued)**: named input
  constants (`KEY_*`, `MOUSE_BUTTON_*`, `GAMEPAD_BUTTON_*`, `GAMEPAD_AXIS_*`)
  live in `std.engine.input` and are re-exported from `std.engine`;
  `std.input.ActionId` names action IDs and `InputMap.add_action` returns it.
  `engine.init_with_config(EngineConfig)` replaces config-dropping init-only
  setup, and the Tier-A façade wraps render targets, meshes, shader assets,
  async asset state, and resource release helpers. Engine examples use
  returned action IDs and named constants; `examples/engine/template.mt` adds
  a minimal configured starter with hot reload.
- **std.engine lifecycle and recoverable errors (session 327)**: added
  per-resource teardown (`Resources.destroy_texture`/`destroy_buffer`/
  `destroy_sampler`/`destroy_render_target`, `Mesh.release`,
  `AudioBackend.unload_clip`/`unload_stream`), context release/state wrappers
  (`texture_state`, `audio_clip_state`, `texture_release`,
  `audio_clip_release`, `audio_stream_release`, `render_target_release`,
  `mesh_release`, `shader_release`), and asset cleanup (`watch_count`,
  `drop_watches`, `drop_asset_status`, `remove_shader_asset`, typed
  `asset_states` tracking). Shader compilation and cache APIs now return
  `Option`/invalid handles on failure instead of aborting; sync audio decode
  failures return invalid handles; shader hot reload compiles before dropping
  pipelines and swapping the cache, so a broken edit keeps the previous shader.
  Windows balance SDL subsystem init/quit; `EngineConfig.max_fixed_steps` caps
  fixed substeps and minimized frames throttle instead of busy-spinning.
  Split builds emit the `stb_vorbis` implementation once through the
  root-unit `-DSTB_VORBIS_IMPLEMENTATION` flag, fixing duplicate symbols in
  engine apps. Added `test/mt/engine_lifecycle_test.mt` and clock cap tests;
  engine suite green.
- **0.35.2 (session 326)**: patch release for the NetTea HTTP/API-workbench
  dogfooding findings.  Variant-arm constructors (`V.arm(x = ...)`,
  `Option[T].some(value = ...)`, imported arms) now validate named payload
  fields (required names, duplicate/unknown fields, and types after generic
  substitution) instead of passing `check` and failing in generated C.
  `std.http` post/put/patch and `std.oauth2` token requests build mutable
  `bytes.Bytes` body spans.  f-string interpolation rejects aggregate,
  container, nullable, and function types unless the value type implements the
  `format_len`/`append_format` hook pair.  Generic `T = void` return lowering
  evaluates `return void_expr()` before defers instead of emitting a `void`
  temp, and direct `Task[T]` arguments to `proc() -> Task[T]` roots are
  explicitly compatible (no strict-types warning on `aio.run(async_void())`).
  Artifact `dist/mtc-0.35.2-linux-x86_64.tar.gz` (13,544,816 bytes, sha256
  `b794be9556d8ef9d0867232c2858c7594e3db24c71cf52fe48ff5ec1c8eb8d4b`) passed
  release smoke and is tagged as **v0.35.2**.  Version 0.35.2; docs,
  CLI/format oracles, refactor guard, and bootstrap seed updated.
- **std.engine Phase 7 — VFS, async assets, hot reload (session 325)**: added
  ZIP archive mounts (stored/deflate via raw zlib inflate, metadata bounds,
  unsupported-format rejection), `Vfs.resolve_os_path`, and the
  `std.engine.assets` manager with SDL_AsyncIO file requests, stable
  texture/audio placeholder handles, shader-file loading, and 4 Hz mtime hot
  reload behind stable handles for textures, shaders, and audio clips.
  `EngineContext` owns `vfs`/`assets`, wires `EngineConfig.hot_reload`, polls
  completions in `begin_frame`, and exposes texture/audio/shader asset wrappers;
  Tier-A adds `texture_load`, `texture_load_async`, and `load_clip_async`.
  Headless coverage lives in `test/mt/engine_vfs_test.mt` and
  `test/mt/engine_assets_test.mt`; runtime Xvfb probe verified placeholder
  swap plus texture/shader hot reload. `std.c.stb_vorbis` now wraps its
  external C include with macro cleanup so stb_image/stb_vorbis can coexist
  in either include order. Verified on 0.35.1: `test/mt` 229 files/0 failed,
  `strict_c` compiler self-build passed, examples 326/0, `format_lint` 950
  files clean, `golden_cli` 272/272 and diag/lint/format differ=0,
  `refactor_guard` ok, bindings 31/31, Xvfb hot-reload probe rc=0.
- **std.engine Phase 7 start — VFS (session 324)**: `std.engine.vfs.Vfs`
  provides a generational mount table with longest-prefix virtual path
  resolution, separator/`.`/`..` normalization and escape rejection, OS
  directory mounts, MTAP archive mounts (with `std.asset_pack` entry metadata
  helpers), and owned memory blobs; synchronous `read_bytes`/`read_text`,
  `stat`, `exists`, `unmount`, and `release` are covered by
  `test/mt/engine_vfs_test.mt` on compiler **0.35.1** (full `test/mt`
  224/0, all std/example/oracle gates green). Next Phase 7 work: SDL_AsyncIO
  async asset manager with stable placeholder handles, then mtime hot reload
  (ZIP archive backend still pending alongside those).
- **0.35.1 (session 323)**: patch release for the 0.35.0 pin/dogfooding
  findings.  Declaration parameter rendering preserves `= default`
  expressions so serialized `.mti` interface sources and independent
  per-module lowering fill omitted arguments (TopTea failed to compile in
  default object mode).  `std.c.stb_truetype` always emits
  `-DSTB_TRUETYPE_IMPLEMENTATION` (raylib's copy is `STBTT_STATIC`),
  `std.c.stb_rect_pack` emits `-DSTB_RECT_PACK_IMPLEMENTATION` without raylib,
  and raw `stb_truetype` links libm, resolving FontTea F1.  Object/binary/
  unit-source/interface cache writes are atomic via unique sibling temp files
  and rename (plus already-valid object-store skip), fixing truncated-object
  link failures from concurrent builds sharing a cache.  Artifact
  `dist/mtc-0.35.1-linux-x86_64.tar.gz` (13,531,761 bytes, sha256
  `dcba636eba2149b627a21d38b0b71944e6b54bf60661298907de7cf18b0d49c8`)
  passed release smoke and is tagged as **v0.35.1**.  Version 0.35.1; docs,
  CLI/format oracles, refactor guard, and bootstrap seed updated.
- **0.35.0 (session 322)**: cc-style module compilation and incremental build
  cache release bundling the post-0.34.8 work through session 321, plus the
  release-build interface layout lifetime fix, watch-loop memory fixes, and
  vendored-build path/CI dependency fixes.  Native/WASM builds default to
  self-contained per-module C units and per-TU objects (no shared generated
  header/data unit); `--kind static|shared` library ABI/visibility, serialized
  `.mti` interfaces, independent per-module lowering, `.mti` frontend and
  persistent unit-source caches, generic/opaque interface layouts, extended
  `--shared-runtime` helper deduplication, and `--explain` build plans are
  included.  Also bundles `std.engine` Phases 0-6 (SDL3-backed window/input/
  events/2D/3D/audio/shadercross), data attributes/external vars/no-main
  freestanding OS support, and the QEMU smoke fixture.  Artifact
  `dist/mtc-0.35.0-linux-x86_64.tar.gz` (13,531,082 bytes, sha256
  `5aae2c1433008f7289ec353080479fdb3a15ae3b7d7aa8ee860ce4f9f240b926`)
  passed release smoke and is tagged as **v0.35.0**.  Version 0.35.0; docs,
  CLI/format/lint oracles, refactor guard, and bootstrap seed updated.
- **Build-plan introspection and incremental cache fixes (session 321)**:
  added `mtc build --explain` (also forwarded by `mtc watch --explain`), which
  prints a line-oriented per-unit plan to stdout: a mode/kind/runtime/cache
  header, per-unit `frontend=mti|source lowering=interface|full
  unit-c=hit|miss object=hit|miss`, an optional shared-runtime object line, and
  object totals; single-file builds report `binary-cache=hit|miss|off` and
  discarded retry attempts print nothing.  Fixed serialized interface source
  hashing in the lowering driver (was double-hashing the stored source hash, so
  fresh builds never actually loaded `.mti` declarations), recorded empty
  unit-source markers for modules with no translation unit (preludes), and
  added a full-source retry when an interface-loaded module newly produces a
  unit, so cache-enabled builds now reuse `.mti` frontend surfaces and skip
  lowering for unchanged modules as intended.  Extended `tools/split_build.rb`
  and `tools/watch_smoke.rb` to assert plan lines and cache transitions; updated
  help/usage, golden CLI, README, build guide, and performance notes.
- **cc-style incremental frontend/unit caches and shared helpers (session 320)**:
  added `.mti`-backed fresh-process frontend loading: on cache-enabled builds
  `mtc build` loads unchanged dependency modules from their serialized
  interface declaration source instead of parsing/checking full implementation
  bodies (`check_program_with_interface_cache`, per-module `source_hash`,
  `interface_only`, path/source validation, and format-sink preservation).
  Added a persistent per-module generated-C unit cache under
  `<cache root>/unit-sources/` keyed by compiler identity, build config,
  includes, interface digests, module path, and original source hash; body-only
  edits reuse cached unit C for unchanged modules, record symbol/parallel
  metadata, validate against the freshly lowered hybrid IR (falling back to a
  full reload/rebuild on missing or colliding symbols), seed public APIs of
  changed modules for hybrid reachability, and include placeholder unit views
  for cached modules outside that reachability walk.  Extended `--shared-runtime` beyond
  the four core helpers with string slice (`mt_str_slice`), all format-string
  helpers, async memory, builtin callbacks, foreign-cstr temporaries,
  entry-argv helpers, string equality (`mt_str_equal`), and parallel/task
  helpers (with cached parallel requirements propagated to runtime/link
  flags).  Interface layout metadata now specializes concrete generic
  structs/prelude Option/Result and generic variants (including nested type
  arguments) and treats opaque declarations as pointer-sized fields.  Added
  loader/unit-cache/metadata tests to
  `projects/mtc/test/interface_test.mt`, extended
  `tools/split_build.rb` shared-runtime coverage for extended helper families,
  and made `compiler_identity` process-memoized so watch rebuilds stay flat.
  Fresh builds also fall back cleanly to full loading when a cached interface
  has no persisted unit source.
- **cc-style interfaces and per-module lowering (session 319)**: added
  serialized per-module `.mti` interfaces under the cache root (`interfaces/`)
  carrying canonical declaration source (ordinary runtime bodies stubbed,
  generic/comptime bodies retained), ABI signatures, constants, computed
  struct/union/variant layouts with field offsets, and dependency hashes.
  `mtc.loader.interface` plus `interface_store` parse/check/write them
  atomically; build lowering (`lower_checked_with_interfaces`) re-checks the
  interface sources into dependency views and lowers each module independently
  against those views (including program-wide returns/async tables from the
  interface set) while preserving whole-program output.  `ModuleCache` now
  snapshots dependency interface digests instead of only raw analysis versions,
  so body-only dependency edits keep dependents cached.  Native and WASM builds
  default to module objects; WASM compiles every unit with `emcc -c` and links
  the objects, and `--shared-runtime` optionally moves the core runtime helpers
  into one shared runtime object.  Added `projects/mtc/test/interface_test.mt`
  (roundtrip ABI/layout/body checks, digest invalidation, store I/O, standalone
  interface check, whole-vs-independent lowering parity), extended
  `tools/split_build.rb` with shared-runtime checks, and re-recorded CLI
  golden/help for the new flag.
- **cc-style default object mode and library ABI (session 318)**: native
  `build`/`run`/`watch` now default to module-object compilation (`--split`);
  `--single-file` selects the monolithic fixed-point/reference/WASM path, and
  bootstrap stages pass it explicitly.  `ir.Constant`/`ir.Global` carry
  `public_export`: library builds retain and externally define public
  functions, constants, and variables; shared builds hide non-public helpers,
  data, and attributed private symbols (public and `@[export]` stay visible).
  `--keep-c` writes a unit tree by default or one C file with `--single-file`.
  CLI help/golden, bootstrap docs, QEMU/watch/split harnesses, and C-backend
  tests updated for the new default and shared-library symbol table.
- **cc-style module units (session 317)**: `--split` now emits one
  self-contained C translation unit per owning module with no shared generated
  header or data unit.  Each unit carries only its closed declaration/type set;
  attributed constants/globals are defined once in their owning unit and
  declared `extern` (or copied as TU-local `static const`) in consumers; root
  module units receive binding-implementation defines.  Per-TU cache keys are
  unit-source based, so private/body edits rebuild one unit and public
  signature/layout edits rebuild only referencing units.  `--kind static` and
  `--kind shared` work with `--split`; library builds retain all `public`
  functions.  Compiler tests cover unit closure, data ownership, library
  retention, and cache isolation; QEMU split boots pass GCC/Clang,
  release/debug, KVM/TCG.
- **Post-0.34.8 OS compiler work (session 316)**: module `var`/`const`
  low-level data attributes (`@[section]`, `@[align]`, `@[used]`, `@[export]`,
  `@[link_name]`) with C aliases and single-copy `--split` attributed
  constants; `@[used]` on functions; ordinary-module `external var name: T
  [= c"symbol"]` for C globals and linker symbols (same/cross-module reads,
  writes, and addresses); freestanding builds no longer require a hosted C
  `main`; committed `test/os/qemu-kernel` fixture + `tools/qemu_os_smoke.sh`
  reproducibly boot a no-main 64-bit kernel under QEMU/KVM (or TCG) using Milk
  Tea-owned page tables/stack and linker symbols, GCC/Clang, release/debug, and
  `--split`.
- **0.34.8 (session 315)**: second OS/kernel support release from session 314.
  Adds the `x86_64-unknown-none` target profile (`--target TARGET` and
  package.toml `[build] target`, implying freestanding and `-mno-red-zone`),
  exported C symbol attributes `@[export]` and `@[link_name("...")]` for
  top-level functions, and freestanding C generation defaults (trap-only
  `mt_fatal` without `@[panic_handler]`/libc headers, explicit memory-symbol
  prototypes instead of `<string.h>`, and `-fno-builtin`).  Adds pure-MilkTea
  `std.rt` C ABI runtime symbols (`memcpy`/`memmove`/`memset`/`memcmp`/
  `strlen`) plus `std.arch.x86_64` port I/O, interrupt/descriptor-table,
  CR3/MSR/TSC helpers backed by `std/c/x86_64_support.h`.  The QEMU/KVM smoke
  kernel is now shimless (`boot.S` + `src/main.mt` only) and links with zero
  undefined symbols under Clang and GCC, including a default-trap panic build
  without libc.  Artifact `dist/mtc-0.34.8-linux-x86_64.tar.gz`
  (13,377,467 bytes, sha256
  `e305821976552ad1686814c901a1ca4471db29ddcb7381a3efbbd84096299ea7`)
  passed release smoke and is tagged as **v0.34.8**.  Version 0.34.8; docs,
  CLI/format/lint oracles, refactor guard, and bootstrap seed updated.
- **0.34.7 (session 313)**: first OS/kernel support release, bundling the
  OS-readiness fixes (session 309), low-level language hooks and freestanding
  builds (session 311), and booted QEMU/KVM dogfooding plus ASM heredoc
  highlighting (session 312).  `atomic[T]` uses plain C values with GCC/Clang
  `__atomic_*` builtins; ordinary-module `external function` declarations emit
  `extern` prototypes; `volatile_read`/`volatile_write` provide MMIO accesses;
  debug null traps and split-link flags are restored.  `asm(...)`/`<<-ASM`
  heredoc inline assembly emits `__asm__ volatile` with literal `%` register
  escaping; `@[naked]`, `@[interrupt]`, `@[section("...")]`, function
  `@[align(N)]`, and `@[panic_handler]` lower to C attributes with validation;
  `--freestanding`/`--linker-script` and package `[build]`
  `freestanding`/`linker_script`/`sources`/`compiler_flags` drive hosted-free
  single-unit and split builds.  VS Code/LSP highlight `ASM` heredocs.  A
  freestanding Multiboot kernel was booted under QEMU/KVM and exercised
  atomics, volatile VGA MMIO, heredoc asm, `@[interrupt]`, bounds checks, and
  the panic handler under Clang and GCC.  Artifact
  `dist/mtc-0.34.7-linux-x86_64.tar.gz` (13,366,786 bytes, sha256
  `16f3f6c0d4ae90d7d84da3fbf34677037354797e087cbb9a9ed3372681647469`)
  passed release smoke and is tagged as **v0.34.7**.
- **std.engine (sessions 302–308, Phases 0–6; review hardening session 310)**: vendored and bound
  SDL_shadercross (with SPIRV-Cross, SPIRV-Tools, and DXC) as
  `std.c.shadercross` / `std.shadercross`, scaffolded the `std.engine` module
  tree (19 modules registered in `std_catalog`, recursive `mtc std list`
  discovery, `docs/engine.md`), and landed the headless core (generational
  `Handle[T]`/`SlotMap[T]`, fixed-timestep `Clock`, `Rect`/color types,
  `EngineConfig`/`EngineContext` + frame arena, extended `std.input`,
  `FrameInput`), platform layer (events, SDL3 window/gamepad lifecycle,
  TLS-backed Tier-A façade, loop), SDL_GPU device/resources layer (swapchain,
  transfer ring, built-ins), auto-batched 2D renderer (sort-keyed batching,
  embedded 8x8 font, `Camera2D`/`Camera3D`, Tier-A draw helpers), audio
  mixer/action layer (semantic bus hierarchy with mute/fade/pitch/pan,
  WAV/OGG clips and streams, SDL audio device/bus streams with hot-swap
  refresh, voice handles, Tier-A action and audio APIs), and the 3D pipeline
  layer (`RenderTarget` color/depth passes, `Mesh`/`Material` lit/unlit
  pipelines, `Camera3D` model-matrix helpers, fullscreen custom-shader blits,
  HLSL/SPIR-V shader reflection and cache reload hooks, and compute pipeline
  dispatch). Review hardening fixed per-frame mouse-delta accumulation/reset,
  priority-aware voice stealing, minimized-frame cancellation state,
  GPU transfer/buffer cycling, 2D-in-render-pass batching, fixed-capacity
  action/voice preallocation, zero-default tint/blend/material normalization,
  spatial attenuation, expanded shader IO/compute reflection, focus-loss input
  clearing, and text metric alignment.
  `examples/engine/window.mt`, `clear.mt`, `sprites.mt` (50k sprites + HUD,
  ~60 FPS under Xvfb), `audio_actions.mt` (music + pitch-varied `ACT_FIRE`
  SFX), `render_target.mt` (rotating cube + 2D marker -> offscreen HDR target
  -> custom post-process shader), and `shadercross_probe.mt` verify the stack.
  Next: Phase 7 VFS, async assets, and hot reload.
- **0.34.6 (session 301)**: patch release for the three open 0.34.4 tea-suite
  dogfooding defects.  Integer `match` arms using named constants fold to
  literal C case labels, mutable `str_buffer[N] as ptr[char]` foreign arguments
  keep writing through struct fields reached via `ref[T]`, and f-string
  scanning/formatting preserves literal braces and literal `#{` text.
  Regression tests cover compiler codegen, runtime matches, foreign buffer
  writes, lexer scanning, and formatter round-trips.  Artifact
  `mtc-0.34.6-linux-x86_64.tar.gz` (13,335,546 bytes, sha256
  `767db2b8c5ab9d5288c6ab6e789106f30a89ed879291889802e4b1086b33f6ec`)
  passed release smoke and is published as **v0.34.6**.
- **0.34.5 (session 300)**: patch release for the raylib vendored build and
  newcomer onboarding.  `mtc build` compiles raylib's bundled GLFW (`rglfw.c`)
  with the bundled headers and `-D_GLFW_X11` into the vendored `libraylib.a`,
  links only the Linux X11 desktop dependencies (no system GLFW package), and
  rebuilds stale archives that lack `rglfw.c.o`.  Adds the `docker/` newcomer
  image and `tools/docker_smoke.sh`, extends
  `tools/release_container_smoke.sh` with a `std.raylib` build on Ubuntu 24.04
  and Arch, and documents the Linux X11/OpenGL development prerequisites.
  Artifact `mtc-0.34.5-linux-x86_64.tar.gz` (13,333,604 bytes, sha256
  `6574b4c8a236756566ac4cd1bb263c15e0a5dd23c055a93890443b94e93013e1`)
  passed release smoke and is published as **v0.34.5**.
- **0.34.4 (session 299)**: patch release for the DiskTea v0.2 dogfooding
  findings.  `std.crypto` gains an incremental `Sha256` hasher (OpenSSL EVP
  context create/update/final/free) so files can be hashed in bounded chunks,
  and `std.fs` gains a sequential `File` handle (`fs.open`, `File.read_into`,
  `close`, `release`) over libuv on Linux and Windows.  Tests cover chunked
  digests and file streaming.  DiskTea pins 0.34.4.  Artifact
  `mtc-0.34.4-linux-x86_64.tar.gz` (sha256
  `a324ab480eaad8d8ded863810a614bafa25d909593d54148aa1dceb8307f9165`)
  passed release smoke and is published as **v0.34.4**.
- **0.34.3 (sessions 296–297)**: patch release for the 0.34.2 dogfooding and
  review findings.  Fixes `mtc test` isolation and package/parse-error
  handling, proc pointer codegen, async `Task`-root specialization, type-valued
  const export and compile-time folding, transparent match destructuring,
  top-level visibility enforcement, stdlib crypto/stdio safety, read-only
  toolchain doctor, and the parenthesized-string/reinterpret/asset-pack
  defects found by KVTea, PackTea, and BundleTea.
- **0.34.2 (sessions 292–293)**: patch release for the ImageTea and
  Mint/Sift/Pulse dogfood findings.  Generic match scrutinees (`Option[T]`)
  now go through exhaustiveness checking; guard-bound pointer method calls
  resolve through the narrowed visible type instead of the `mt_` fallback;
  `raygui.list_view_ex`/`tab_bar_ex` take `span[cstr]`; and the CLI records the
  `mtc run -- ARGS...` handoff, accepts `std.`-prefixed `std show`/`doc`
  modules, hints `read(name)` for ref writes, and reports test failures under
  the user's test file.  The owned-copy read rule is documented.  ImageTea
  can pin 0.34.2 after the release.
- **0.34.1 (session 291)**: patch release for the 0.34.0 dogfood findings.  The
  progress callback now handles the no-pending-cancel `Option.none` branch (the
  first `--progress` event previously hit `__builtin_unreachable` and aborted),
  the editor probe calls the callback with a synthetic event as a regression,
  and the release archive carries the pinned stb headers so `std.image` builds
  from an installed compiler.  The release smoke now builds and runs a
  `std.image` program.  ImageTea pins 0.34.1 and has the model browser and CLI
  progress; the editor shell remains the next milestone.
- **0.34.0 (session 290)**: built and installed locally the image I/O layer
  (`std.image`), the typed generative-image progress/preview/cancel relay
  (`std.ml.image_progress`), the GGUF header reader (`std.ml.gguf`), the model
  library and bundle suggestions (`std.ml.model_library`), and the installer's
  `latest`/explicit-release modes.  The release smoke passed, the bootstrap seed was refreshed, and the archive
  is published as `v0.34.0`.  The ImageTea app's editor shell remains the next
  milestone.
- **2D framework removed and released in 0.33.0 (session 283)**: the framework modules, the four game
  projects, their gates, tests and design docs were removed from the tree.  The
  design record is in git history; `docs/self-host-plan.md` session 283 is the
  removal record.  The pre-period demos (`tetris`, `mtop`, `stress`) and general
  `std` modules remain.
- **Release 0.26.4 (session 274)**: a patch release for two user-visible
  defects.  `str` now rejects unknown members (`s.as_cstr()` used to pass
  `check` and fail at `build` with an implicit C declaration), and
  `workspace/diagnostic` no longer aborts the LSP server on any file that fails
  to parse (it double-freed the region-owned parse-diagnostics buffer, which
  crashed VS Code's server five times and then stopped restarting).  Also
  recorded: `projects/arena` (the second game, which justifies the sorted draw
  list) and the `arena_smoke` gate.
  The arena project and gate mentioned here were removed in session 283.
- **Compiler defect fixed (session 275)**: passing a foreign function as a
  *value* (`check_digital(id, rl.is_key_down, …)`) emitted the Milk Tea name
  into the C (`'rl' undeclared`), and typed it as `ty_error` so a `let f =
  rl.is_key_down` lowered to a `void` local.  Both fixed in
  `lower_identifier_expr`, `lower_member_access` and `try_imported_member`;
  pinned by `test/mt/foreign_fn_value_test.mt`, which the pre-fix compiler
  fails.  `test/mt` is **132/0**.
- **Member misses are now all reported (session 277)**: auditing the member
  resolution paths the `span`, `str`, enum and `as_span` fixes had opened found
  two more silent accepts — a member of a scalar (`s.a.bogus`) and of a union
  (`u.nope`).  Both reached the C as "not a structure or union" / "has no member
  named".  Fixing them also exposed a real bug in the compiler's own LSP code: a
  local `var token_mod: uint` shadowed the imported module of the same name, so
  `token_mod.token_lexeme(...)` resolved as a method on a `uint` and emitted a
  call on a `uintptr_t`.  It had been wrong for as long as the file existed.
- **`array.as_span()` had no type (session 277)**: `check_generic_member`'s
  `array` branch returned `ty_error` for it, and the branch that meant to handle
  it sat *below* an unconditional `return` — unreachable, and reading as a
  handled case.  `let s = a.as_span()` therefore bound a value of unknown type:
  `s.len` worked because the lowering recognizes the call by shape, which hid the
  defect, while `s.<anything>` was accepted by `check` and emitted a call to a
  function that does not exist.  It showed only on a local binding; a span
  received as a parameter was checked correctly, because its type is declared
  rather than inferred.  Now answers `span[T]`.
- **Compiler defects fixed (session 277)**: a user type named `T`/`U`/`K`/`V`/`E`
  lowered to `void` (`is_raw_type_param_name` fired on *resolved* types too, so
  `enum E` produced `void x`); a method name read as a value was accepted and
  reached C as a missing struct field; `span` members were unchecked, so
  `s.slice(0z, 2z)` compiled to a call to a nonexistent function.  `test/mt` is
  **145/0**.
- **Compiler defects fixed (session 276)**: four, all of the same class — `check`
  accepted the program and the C failed.  `.with(...)` on a re-exported imported
  type (`rl.Rectangle` is `type Rectangle = c.Rectangle`); `return this` in an
  `editable` method emitting `T*` where `T` was declared; an unspecialized
  generic function used as a value (illegal per manual §13.7, previously
  undiagnosed); and `ComponentTable.release` leaving `live_count` stale.
  `test/mt` is **139/0**.
- **`str` unknown-member diagnostic (session 274)**: `check_member` returned
  `ty_error` for an unknown `str` member without reporting, so `s.as_cstr()` (a
  `str_buffer` method) passed `check` and failed at `build` as an implicit C
  declaration.  `str` now resolves through the `extending str:` lookup and
  reports `unknown method str.<name>`; real methods still need `import std.str`.
  `module_loader_test.test_unknown_str_method_is_permissive` asserted the old
  behaviour and is now `_is_flagged`.  `test/mt` is **129/0**.
- **Compiler defects fixed (session 273)**: probing the language for that
  design exposed two defects, both now fixed and pinned.  A call through an
  indexed `array[fn(...)]` element did not lower (four causes: the parser read
  `fns[0](…)` as a specialization, lowering fell back to an empty statement,
  the analyzer typed the call as an error, and codegen never walked the
  indirect callee for bounds-check helpers).  `array[T, N].len` emitted `a.len`
  into the C; it is now a diagnostic.  `test/mt` is **128/0**.
- **Vertical slice**: `examples/ecs_audio_assets_smoke.mt` cooks a pack,
  loads it, joins ECS component tables, and plays/stops a SoundBank voice under
  Xvfb. The next step is a game, not another library wrapper.
- **Asset pipeline**: packed font and shader loaders, an Xvfb runtime gate, and
  `mtc assets` package cooking are landed; model loading and external generators
  are deliberately deferred until a concrete workflow exists.
- **Audio**: fixed-capacity voice/bus mixer state, a raylib sound bank
  backend, and Tetris integration are landed. Miniaudio-specific streaming is
  blocked on toolchain linkage and is not a pending std task.
- **ECS**: generational entity handles, the free-list allocator, sparse
  component tables, present-row queries, two/three-table joins, and dense
  single-component archetype storage are landed. Richer query plans are deferred
  until a game needs a specific shape.
- **`own[T]`**: manual-only ownership is landed; automatic scope cleanup and
  container auto-drop are removed.  The linter still warns about explicit
  release leaks/doubles.
- **Language contract**: integer `+`/`-`/`*` wrap two's-complement under
  `-fwrapv`; division/modulo by zero is a documented runtime fault. A
  spec-derived wrap conformance case is landed, generated C carries the
  required `-fwrapv` notice, and the explicit own-to-raw escape is
  `heap.own_to_ptr`.
- **Conformance and inference**: conformance has **81** spec-derived cases;
  strict assignability is default-on, and `--strict-inference` is implemented
  but intentionally default-off. The generic value-parameter and non-nullable
  `null` gaps are closed.

## Retired or superseded

| Plan | Status |
| --- | --- |
| `affine-value-locals.md` | Rejected; affine ownership reverted. |
| `own-lifetime-completion.md` | Superseded by manual-only `own[T]`; automatic cleanup was removed. Historical record only. |
| `language-docs-raii-sync.md` | Obsolete drop-hook premise; only the docs/index example fix was relevant and is applied. |
| `self-host-completion.md`, `finish-self-host-full-parity.md`, `finish-self-host-parity.md`, `self-host-full-parity.md`, `selfhost-full-parity.md` | Obsolete after Ruby host retirement; the self-host is the compiler. |
| `ir-typeid-arena-refactor.md` | Superseded; the TypeId layer and IR arena direction were removed or closed. |
| `box2d-3.2-migration.md` | Done. |
| `dap-vscode-parity.md` | Done; only optional manual F5 smoke remains. |
| `compact-self-host-plan.md`, `unify-self-host-planning.md` | Executed; the self-host plan is consolidated. |
| `selfhost-c4-lsp-parse-regions.md`, `selfhost-refactor-safety-suite.md` | Landed as the current LSP/refactor instrumentation. |
| `simple-line-roadmap-and-own.md`, `mtc-next-priorities.md` | Superseded by the 0.26 review state; archived. |
| `post-0.25.5-reprioritization.md` | Completed and archived; vertical slice, contract, strict inference and conformance target are closed. |
| `mtc-semantic-runtime-hardening.md` | Historical/archived; any still-reproducible low-priority items are tracked by current gate output, not this plan. |

## Other projects

These are not Milk Tea plans and are left untouched:
`hard-blockers-foundation.md`, `critter-combat-poc.md`,
`story-teller-llm-studio.md`.

`milk-tea-game-project-onboarding.md` is an adjacent plan: an onboarding pack
for a future `<game>/` repository, not a compiler plan.  Its pinned release
checksum matches the 0.26.0 record.
