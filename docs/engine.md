# MilkTea Engine (`std.engine`)

`std.engine` is the game-engine architecture built on top of the existing
standard library: `std.sdl3` for platform/GPU/audio/async I/O, `std.mem.arena`
for the per-frame scratch arena, native `vec*`/`mat*`/`quat` +
`std.linear_algebra` for math, `std.input` for action state, `std.audio` for
deterministic mixer state, `std.image`/`std.asset_pack` for assets, and
`std.shadercross` for runtime shader compilation.

## Module map

```text
std/engine.mt                     Tier-A facade, EngineContext lifecycle/loop, active ctx
std/engine/types.mt               Rect, tint/color helpers, descriptor defaults
std/engine/handle.mt              Handle[T], SlotMap[T]
std/engine/clock.mt               Fixed-timestep Clock
std/engine/context.mt             EngineConfig, EngineContext (owns all engine state)
std/engine/window.mt              SDL3 window lifecycle, HiDPI/fullscreen/cursors
std/engine/events.mt              Pull-based Event/EventQueue from sdl.Event
std/engine/input.mt               Per-frame input state + action queries
std/engine/scene.mt               Entity allocator, 2D transform/sprite components, interpolation, render
std/engine/ui.mt                  Immediate-mode UI toolkit: themes, layout, widgets, text input, scrolling, modals
std/engine/gfx/device.mt          SDL_GPU device, swapchain, command buffer, transfer ring
std/engine/gfx/resources.mt       Texture/Buffer/Sampler/RenderTarget handles
std/engine/gfx/shaders.mt         Shadercross compile/reflection + built-in shaders
std/engine/gfx/camera.mt          Camera2D/Camera3D, screen/world transforms
std/engine/gfx/batch2d.mt         Sort-keyed auto-batching 2D renderer
std/engine/gfx/text.mt            Embedded 8x8 font layout and metrics
std/engine/gfx/font8x8.mt         Embedded 8x8 bitmap font data
std/engine/gfx/renderer3d.mt      Mesh/Material, render targets, compute, blits
std/engine/audio.mt               SDL_AudioStream device, buses, clips, streams, voices
std/engine/vfs.mt                 Virtual filesystem mounts (directories, MTAP/ZIP packs, memory blobs)
std/engine/assets.mt              SDL_AsyncIO loading, placeholder swaps, mtime hot reload
```

The raw `std.c.shadercross` binding and its wrapper `std.shadercross` are
vendored and generated from `third_party/sdl3_shadercross-upstream` (pinned in
`config/upstream_versions.yml`). The vendored build includes SPIRV-Cross and
DXC so `std.shadercross` can compile HLSL to SPIR-V/DXIL/HLSL and SPIR-V to
MSL/HLSL/DXIL at runtime.

## API tiers

- **Tier A (prototype):** `std.engine` convenience functions operate on the
  single thread-local active `EngineContext` created by `init(...)` or
  `init_with_config(EngineConfig)`:
  `begin_frame`, `step_fixed`, `end_frame`, `dt`, `draw_sprite`, `draw_text`,
  `key_down`, `play_sound`, `render_target_create`, `mesh_create_cube`,
  `draw_mesh`, `shader_load_file`, `texture_state`, and the release helpers.
  Named input constants (`KEY_ESCAPE`, `KEY_SPACE`, `KEY_LEFT`,
  `MOUSE_BUTTON_LEFT`, `GAMEPAD_BUTTON_SOUTH`, `GAMEPAD_AXIS_LEFTX`, etc.)
  are re-exported from `std.engine` and `std.engine.input`; `InputMap.add_action`
  returns `std.input.ActionId`.
- **Tier B (production):** explicit `ref[EngineContext]` APIs plus
  `Camera2D`/`Camera3D`, `RenderTarget`, action maps, audio buses, materials,
  and fixed-timestep simulation.
- **Tier C (escape hatch):** raw SDL GPU pointers via `gpu_raw_device()`,
  `gpu_raw_command_buffer()`/`gpu_raw_cmdbuf()`, and `gpu_raw_render_pass()`
  for custom passes and compute.

## Coordinate spaces

Input mouse coordinates (`mouse_position`, events) are in logical window
coordinates, while swapchain/render-target sizes and the default `Camera2D`
viewport are in pixels. `Window.pixel_ratio()` reports the pixel/logical ratio;
`Window.logical_to_pixel`/`pixel_to_logical` and the `EngineContext`/Tier-A
`window_to_render`, `render_to_window`, and `mouse_position_render` helpers
convert between them. Closed/headless windows use an identity ratio.

## Scene layer

- `std.engine.scene.Scene` owns an `EntityAllocator` and component tables for
  `Transform2D` and `Sprite2D`, plus a previous-world transform table for
  interpolation. `spawn`/`spawn_at`/`spawn_sprite` create generational
  entities; `destroy` removes all components and invalidates stale handles.
- `Transform2D` carries position, rotation, scale, and an optional parent
  entity. `set_parent` rejects self/cyclic links (depth bounded by
  `MAX_TRANSFORM_DEPTH = 16`); `transform()` composes the parent chain into a
  world transform, `local_transform()` returns the local row. `begin_tick()`
  snapshots world transforms before fixed-step updates; `render_transform(e, alpha)`
  interpolates position/rotation/scale between the previous and current world
  transforms, and `render(batch2d, resources, alpha)` submits every visible
  `Sprite2D` row (using texture dimensions when size is zero, applying scale,
  pivot, UV, color, and batch ordering fields) and returns the draw count.
- `Sprite2D.set_sheet_frame(sheet, frame_index)` applies a `SpriteSheet` frame.
  `EngineContext` owns a default `scene` with `scene_begin_tick()`,
  `draw_scene(alpha)`, and `draw_scene_instance(ref[Scene], alpha)`; Tier-A
  exposes the corresponding wrappers. `examples/engine/reference_game.mt` uses
  the scene layer for player/enemy/bullet transforms and sprite rendering.

## Immediate-mode UI

`std.engine.ui` is a complete immediate-mode toolkit for screen-space app and
game UI. It renders through `Batch2D` on dedicated UI layers above world
rendering; call `reset_camera()` before using it if a `Camera2D` is active.

### Frame protocol and state

- Create one `Ui` with `Ui.create()` or `Ui.create_with_theme(UiTheme.dark())`;
  `UiTheme.light()` and `UiTheme.with_font(font)` are also provided. Load a TTF
  with `EngineContext.font_load_ttf` and attach it with `ui.set_font(font)`
  (the default 8x8 batch font is used if no font is set). Theme metrics and
  colors are public fields (`font_size`, `small_size`, `title_size`, `radius`,
  `padding`, `spacing`, `control_height`, panel/border/text/accent/status
  colors, input/track/selection/tooltip colors).
- Call `ui.begin(ctx)` once per frame before widgets and `ui.end(ctx)` at the
  end. Caller code owns application state (`String` text buffers, `ScrollState`,
  selected indices, colors, booleans, open-modal flags); widgets return updated
  values or events instead of retaining widget trees.
- Widget ids hash explicit labels/paths with a 64-bit FNV-1a mix, so sibling
  conditionals do not shift ids. Wrap logical groups in `ui.push_id("group")`
  / `ui.pop_id()` when labels repeat, or pass an explicit `id` (sliders, text
  inputs, combos, scroll views, modals). Labels are stable ids for buttons,
  checkboxes, radios, toggles, tabs, list rows, and table headers.
- Mouse input uses press-to-activate and release-over-widget to click. Right
  button down/pressed/released state is exposed on `Ui.mouse_right_down`,
  `mouse_right_pressed`, and `mouse_right_released` for context menus. Tab and
  Shift+Tab move keyboard focus through focusable widgets; Return/Space
  activate buttons/checkboxes/radios/toggles/tabs/list rows; arrow keys,
  Home/End drive sliders/numeric fields/lists/grids; Escape closes
  popups/modals or cancels text editing. Keyboard focus draws an accent
  indicator, and moving focus with Tab ends single-line/multi-line editing.
- `EngineContext.input` carries per-frame text and wheel input:
  `FrameInput.text_input` (`push_text_input` for headless tests), and
  `wheel_x`/`wheel_y` (`add_wheel`), both cleared at `begin_frame`. SDL
  special keycodes (`KEY_LEFT`, `KEY_RIGHT`, `KEY_UP`, `KEY_DOWN`, Home/End,
  PageUp/PageDown, shift/control modifiers, function keys) are stored by
  `InputSnapshot` alongside normal keys, so arrow/modifier input works in the
  same snapshot as gameplay keys.

### Widgets

- **Surfaces and containers:** `panel` (rounded fill/border), `card` (shadow,
  panel, accent tick, title header, returns the padded content `Rect`),
  `group_box` (titled bordered frame), `window_box` (title bar, optional close
  button, returns `WindowBox.content`/`close_requested`), `separator`,
  `section_header`, `label` (size/color/alignment/wrapping, returns height),
  `status_bar`, `image` (texture handle with tint), `collapsing_header`, and
  `tree_node` (indented depth, caller-owned open bool).
- **Buttons and choices:** `button` with `ButtonKind.normal/primary/active/
  danger/ghost`, disabled state, and keyboard activation; `label_button`,
  `image_button`, and `invisible_button` (dummy hit region for custom widgets);
  `checkbox` and `toggle` return the new bool; `radio` returns whether it was
  clicked so the caller owns the selected index; `toggle_group` returns the
  updated 64-bit active mask; `tab` and `tab_bar` handle active tab selection.
- **Numeric values:** `slider(ctx, id, x, y, width, value, min, max, enabled)`
  supports mouse drag, wheel adjustment, and keyboard stepping (5% per arrow,
  Home/End); `slider_int` rounds/clamps to an integer; `slider_bar` draws a
  labeled filled bar; `spinner` combines -/+ buttons with a numeric value box;
  `value_box_int`/`value_box_float` are editable numeric fields with UTF-8
  selection, sign/decimal filtering, clamping, arrow/wheel stepping, and
  commit-on-Enter/blur/cancel-on-Escape; `drag_float` changes a value by
  horizontal drag (keyboard arrows/Home/End and wheel also supported);
  `progress_bar` draws a rounded fill with optional centered label and color.
- **Text:** `text_input` and `text_area` edit caller-owned
  `std.string.String` in place and return `TextInputResult` (`changed`,
  `submitted`, `cancelled`, `focused`). Both support UTF-8 cursor movement,
  Shift-selection, Ctrl+A/C/X/V clipboard operations, Backspace/Delete, and
  `max_len`. `text_input` is single-line with password masking, placeholder,
  and horizontal scrolling (Return submits, Escape cancels). `text_area` is
  multiline: Enter inserts newlines, Ctrl+Enter submits, Escape cancels, and
  the widget wraps lines to its width with vertical scrolling, line-aware
  Home/End, Up/Down column-preserving navigation, selection highlighting, and
  wheel scrolling. SDL text input starts/stops automatically on focus changes.
- **Lists, tables, and grids:** `list_row(ctx, id, title, subtitle, x, y,
  width, height, selected, enabled, accent)` provides styled two-line rows;
  `list_view(ctx, id, x, y, width, height, selected, span[str], ref[ScrollState])`
  provides a complete scrollable single-select list box with click, wheel,
  keyboard navigation (arrows/PageUp/PageDown/Home/End), clipping, and
  scrollbar; `selectable` is the compact row primitive; `table_header` and
  `table_header_bar` draw sortable headers (`^`/`v`) with equal-width columns
  and return the clicked column; `grid` draws interactive cells (selected,
  hover, keyboard movement) and returns the selected index. Custom tables
  compose `table_header_bar`, `selectable`/`list_row`, `scroll_begin`/`end`,
  and caller-drawn cells.
- **Color:** `color_picker(ctx, id, x, y, width, height, color, enabled)` edits
  RGBA channels through four sliders; `color_picker_hsv` provides an HSV
  saturation/value square plus hue and alpha bars (mouse drag with zones and
  keyboard arrows; drag state persists hue for grayscale colors);
  `swatch` draws a bordered preview.
- **Scrolling, layout, and clipping:** `UiLayout.column(...)`/`UiLayout.row(...)`
  provide no-allocation `next`, `skip`, `remaining`, and `end_remaining` rect
  helpers. `scroll_begin(ctx, id, x, y, width, height, ref[ScrollState],
  content_height)` clips content, consumes wheel input once (nested scroll
  areas do not double-scroll and non-scrollable regions do not capture wheel),
  draws a draggable scrollbar on a detail layer, and returns the offset content
  rect; `scroll_end(ctx)` pops the clip. `push_clip`/`pop_clip` expose nested
  rect scissor clipping directly.
- **Dropdowns, menus, and overlays:** `combo(ctx, id, ..., selected, span[str],
  enabled, placeholder)` returns the selected index and opens a popup list with
  keyboard Up/Down/Return/Escape, mouse selection, outside-click dismissal, and
  base-widget input blocking. `menu_button(...)` is a command-menu wrapper.
  `popup_menu(ctx, id, x, y, width, items, enabled, checked_mask,
  disabled_mask)` supports right-click context menus, Escape/arrow/Enter
  navigation skipping disabled items, outside-click dismissal, checked markers,
  and base-widget blocking; returns `PopupMenuFrame` with `chosen`/`closed`.
  `tooltip`/`tooltip_over` draw clamped popup-layer tooltips (base tooltips are
  suppressed while a popup is open). `modal_begin(ctx, id, title, x, y, width,
  height, close_on_backdrop)` draws a full-viewport scrim and popup card, adds
  an Escape/backdrop/close-button request in `ModalFrame.close_requested`, and
  returns the content rect; `modal_end(ctx)` restores layers. `message_box` and
  `text_input_box` compose modal panels with wrapped text, buttons, optional
  password input, Return-to-submit, and dismissed/chosen results. Skip drawing
  base widgets while a modal is open so clicks do not fall through.
- **Plots:** `plot_lines` and `plot_histogram` draw clamped polylines/bars with
  grid lines on a padded plot panel, taking any `span[float]`, explicit
  minimum/maximum, and color.

`examples/engine/ui_showcase.mt` exercises the full widget set (cards, buttons,
choices, numeric fields, RGBA and HSV color pickers, text input and text area,
dropdowns, tabs, scrollable lists, collapsing headers, grids, progress bars,
plots, tooltips, popup/modal/message boxes); `examples/engine/reference_game.mt`
uses the UI card, label, and progress bar for its HUD. Headless coverage lives
in `test/mt/engine_ui_test.mt` (stable ids, focus/activation, every widget,
numeric editing/filtering, UTF-8 single/multi-line selection/clipboard/limits,
popup blocking, menus, clipping/scrolling, modals, windows, message/text-input
boxes, plot/color smoke, and Tab blur).

### Raygui and Dear ImGui parity

The widget surface covers every control in `std.raygui` (`GuiButton`,
`GuiLabelButton`, `GuiToggle`/`GuiToggleGroup`/`GuiToggleSlider`, `GuiCheckBox`,
`GuiComboBox`/`GuiDropdownBox`, `GuiSpinner`, `GuiValueBox`/`GuiValueBoxFloat`,
`GuiTextBox`, `GuiSlider`/`GuiSliderBar`, `GuiProgressBar`/`GuiStatusBar`,
`GuiDummyRec`, `GuiGrid`, `GuiListView`, color picker/panel/bar functionality,
`GuiLine`, `GuiPanel`/`GuiGroupBox`, `GuiTabBar`, `GuiScrollPanel`,
`GuiWindowBox`, `GuiMessageBox`, `GuiTextInputBox`, labels, tooltips, and
rounded/line drawing) with engine-native equivalents. It also covers the core
Dear ImGui widget families: input text (single and multiline), scalar value/
drag/slider controls, spinner, color editing (RGBA and HSV), trees/collapsing
headers, tabs/tab bars, selectables/list boxes/grids, sortable header bars,
plots, tooltips, context/popup menus with checked/disabled entries, modal and
message/text-input dialogs, and static window frames.

Relative to Raygui, the engine toolkit replaces global static style/state with
per-instance `Ui` state and value-type `UiTheme` tokens, recoverable widget
results with explicit caller-owned models, no per-frame heap allocation, and
headless deterministic interaction tests. Relative to Dear ImGui, it avoids a
C++ dependency and secondary render model while preserving the same
immediate-mode ownership contract and sort-keyed renderer integration.

Deliberate limits: floating windows are static frames rather than draggable/
dockable multi-viewport OS windows; drag-and-drop payload routing, submenu
nesting, and IME candidate-window UI are not implemented (SDL text input is
enabled for typing); HSV gradients are quantized from flat-color primitives
because `Batch2D` has no per-vertex color gradients; rich text markup/icon
atlases are replaced by TTF glyph labels and caller-drawn primitives; and
resizable multi-column tables are composed from header/row/scroll primitives
rather than a full layout engine.

## 3D, render targets, runtime shaders, and compute

- **2D sprites and sheets:** `Batch2D` batches sprites/rects/rounded
  rects/circles/lines/text by sort key; `RoundedRectDesc`/`draw_rounded_rect`
  assemble non-overlapping rect bars and circle-texture corners (radius clamped
  to half the shorter side, zero radius falls back to a plain rect).
  `SpriteSheet.create` computes normalized frame UVs for grid
  atlases (with spacing/margin) and `SpriteAnimation.frame_at` selects looping
  or clamped frames from elapsed time. `EngineContext.draw_sprite_sheet` and
  the Tier-A wrapper apply a sheet frame to a `SpriteDesc` (defaulting size to
  the frame size) before batching.
- **Render targets:** `Resources.create_render_target` allocates a sampled
  color texture plus optional depth texture and stores a generational
  `Handle[RenderTarget]`; `create_render_target_hdr` selects `RGBA16F` color
  with `DEPTH32F` depth, and `create_render_target_rgba8` covers 8-bit targets.
  `render_target_color_texture(target)` returns a `Handle[Texture]` that can be
  sampled like any other texture. `EngineContext.render_target_create(...)`
  exposes the same API with `FMT_RGBA8`/`FMT_RGBA16F`/`FMT_DEPTH32F` constants;
  the invalid `SWAPCHAIN` handle targets the window swapchain.
- **Passes and 3D:** `EngineContext.pass_begin(target, clear_color, clear)` /
  `pass_end()` begin and end an offscreen or swapchain render pass, clearing
  color/depth, setting the viewport/scissor, and preparing target-format
  pipelines lazily. Auto-batched 2D calls made during a pass are folded into
  that target: `pass_end()` pauses the pass, uploads the instance buffer
  (with GPU buffer cycling), resumes the pass with color/depth load, draws
  the sorted 2D batch, and ends the pass. Immediate 3D/fullscreen draws in the
  same pass therefore submit before its deferred 2D batch; use the
  `pass_begin` clear color for pass clears. Raw `set_render_target_raw` uses
  the swapchain color format for its 2D pipelines. `Mesh.create` uploads
  vertex/index buffers for `MeshVertex` (position/normal/uv, 32 bytes);
  `Mesh.create_cube` builds a 24-vertex, 36-index cube. `Material` selects the
  built-in lit or unlit pipeline (`color`, `light_direction`,
  `light_intensity`, `texture`, `sampler`; all-zero color/light and invalid
  texture/sampler handles normalize to defaults, with white texture and linear
  sampler) and `draw_mesh(mesh, material, camera, model)` pushes
  model/view-projection and material uniforms and binds the material texture at
  fragment slot 0. `camera.mt` also provides
  `mat4_translation`/`mat4_scale`/`mat4_rotation_x/y/z`.
- **Runtime shaders:** `ShaderCache.get_or_compile_hlsl` compiles
  HLSL vertex/fragment source through `std.shadercross`, reflecting
  uniform/sampler/storage counts from SPIR-V automatically;
  `compile_hlsl_program_auto` and `compile_spirv_graphics_program` are the
  uncached forms and return `Option[ShaderPair]` (`None` on compile failure
  instead of aborting). `reflect_hlsl_graphics`/`reflect_graphics_spirv_bytes`
  expose resource counts plus per-input/per-output metadata (name, location,
  vector type, vector size; `ShaderIOVar.name_str()`), while
  `reflect_hlsl_compute` exposes compute counts and threadgroup dimensions.
  Direct source input is HLSL; GLSL can be supplied as precompiled SPIR-V
  because the vendored `std.shadercross` entry points compile HLSL and
  transpile SPIR-V. Built-in sources cover the 2D instanced shader,
  lit/unlit 3D shaders, and the fullscreen vertex shader;
  `ShaderCache.invalidate`/`reload_hlsl` and
  `EngineContext.shader_invalidate`/`shader_reload_hlsl` are the hot-reload
  hooks. `reload_hlsl` compiles before replacing the cache entry and returns
  `Option`; `replace_pair` swaps an already-compiled pair after pipelines are
  dropped. `draw_fullscreen_shader(...)` compiles/uses a custom fragment
  shader and binds a texture+sampler at slot 0 for post-processing.
- **Compute and raw access:** `create_compute_pipeline` compiles a compute
  shader through `SDL_shadercross`; `compute_begin` /
  `compute_begin_with_buffers` (read-write storage buffers),
  `compute_bind_pipeline`, `compute_bind_storage_buffers` (read-only),
  `compute_bind_storage_texture` (read-only storage texture),
  `compute_push_uniform`, `compute_dispatch`, and `compute_end` expose a
  complete buffer-dispatch loop. Compute sampler bindings and read-write
  storage-texture pass bindings are not exposed yet. The raw escape hatch
  adds `gpu_raw_device()`, `gpu_raw_command_buffer()`/`gpu_raw_cmdbuf()`, and
  `gpu_raw_render_pass()` on the façade.
- **Audio and text:** `std.engine.audio` provides semantic buses,
  clips/streams, voices, pitch/pan, and 2D/3D position panning with linear
  distance attenuation; listener state (`set_listener_2d`,
  `set_listener_3d(position, forward, up)`) and
  `set_voice_listener_2d`/`set_voice_listener_3d` position voices relative to
  the stored listener (3D pan uses the listener's right vector).
  Per-voice and per-bus one-pole low-pass filters (`set_voice_low_pass`,
  `set_bus_low_pass`, `low_pass_coefficient`; cutoff <= 0 disables and resets
  state, clamped to 20-20000 Hz) run in the software mix path with persistent
  per-voice/bus filter state.
  `AudioStream` currently stores pre-decoded PCM (true
  file streaming and MP3 remain future work). `std.engine.gfx.text` provides
  the embedded ASCII 8x8 bitmap font and runtime TTF atlases:
  `TtfAtlas.build` rasterizes `stb_truetype` ranges (default ranges cover
  ASCII, Latin-1, and Latin Extended-A; callers can pass custom `FontRange`
  spans), `Font.load_ttf` uploads the RGBA atlas through `Resources`, and
  `Font.glyph`/`measure`/`Batch2D.draw_text` operate on UTF-8 codepoints with
  atlas UVs and per-glyph advance/offset metrics. `Font.next_line` and
  `measure_wrapped` handle UTF-8 word wrapping and newline iteration;
  `TextDesc.align` (`TextAlign.left`/`center`/`right`) aligns lines within
  `TextDesc.wrap_width`. `Font.release` frees the
  glyph table and atlas texture; kerning and MSDF fonts remain future work.
- **Example:** `examples/engine/template.mt` is the minimal configured
  template (`EngineConfig`, `init_with_config`, hot reload, named constants);
  `examples/engine/reference_game.mt` is a playable arcade shooter using VFS
  assets, async texture/audio loads, TTF HUD text, action maps, fixed-step
  simulation with interpolation, audio buses, and an
  `MT_ENGINE_SMOKE_FRAMES` exit hook; `examples/engine/render_target.mt`
  renders a rotating lit cube
  to an offscreen 640x360 `RGBA16F` `RenderTarget` with depth testing and a
  2D corner marker flushed into the same pass, then runs a custom
  Reinhard-tonemap + vignette fragment shader fullscreen over the swapchain
  sampling the target's color texture.

## Virtual filesystem

- `std.engine.vfs.Vfs` owns a generational `SlotMap` of mounts and resolves
  normalized virtual paths with longest-prefix mount matching.
- `normalize_virtual_path` canonicalizes forward/back slashes, empty segments
  and `.`/`..`, preserves URI schemes such as `assets://`, and rejects paths
  that escape the virtual root.
- Backends: `mount_directory` for OS directories via `std.fs`,
  `mount_archive` for MTAP packs via `std.asset_pack`, `mount_zip` for ZIP
  archives (stored and raw-deflate entries; no encryption or ZIP64), and
  `mount_memory` for owned byte blobs. ZIP entry metadata is parsed once at
  mount time and inflate uses the raw-deflate helper in `std.gzip`.
  `read_bytes`, `read_text`, `stat`, `exists`, `list_directory` (owned
  `DirectoryListing` names for directory, MTAP, and ZIP mounts; memory mounts
  report `not_directory`), `unmount` (stale-safe handle),
  `mount_count`, `resolve_os_path` (OS path for directory mounts, used by
  async loading and hot reload), and `release` cover access; headless coverage
  lives in `test/mt/engine_vfs_test.mt`. `std.asset_pack.Reader.list_paths`
  exposes archive entry paths for cataloging.
- ZIP mounts reject multi-disk/ZIP64/encrypted archives, validate entry bounds
  against the stored archive, and decompress deflate entries through zlib's
  raw inflate path.

## Async assets and hot reload

- `EngineContext` owns `vfs: Vfs` and `assets: AssetManager`; `begin_frame`
  drains SDL_AsyncIO completions and applies ready uploads before starting the
  GPU frame. `AssetManager` exposes generic async file requests
  (`file_load_async`, `file_state`, `file_bytes`, `file_text`, `release_file`)
  using `SDL_LoadFileAsync` for OS paths; memory/archive mounts complete from
  VFS synchronously, and direct relative/absolute OS paths work without a VFS
  mount. `EngineContext.file_load_async` and the generic manager API are
  headless-safe.
- `texture_load(path)` decodes an image synchronously and uploads it;
  `texture_load_async(path)` immediately allocates an 8x8 checker placeholder
  texture and returns its stable `Handle[Texture]`. On completion the main
  thread decodes the async bytes with `std.image.load_from_memory(..., 4)` and
  swaps the GPU texture in place through `Resources.replace_rgba_texture`
  (same SlotMap slot/handle, old texture released after swap). Failures leave
  the placeholder intact and mark the asset failed; `EngineContext.texture_state(handle)`
  reports `pending`/`ready`/`failed`.
- `audio_load_async(path)` returns a stable placeholder `AudioClip` handle
  (`frame_count == 0`); completion decodes WAV through `SDL_LoadWAV_IO` or OGG
  through stb_vorbis memory decoding, converts to the mixer format, and replaces
  the clip PCM in place through `AudioBackend.replace_clip_from_bytes`.
  `EngineContext.audio_clip_state(handle)` exposes the same load state.
  Completed typed requests are removed from the async request map and tracked
  in `AssetManager.asset_states` (`target_state`, `drop_asset_status`).
- `shader_load_file(path, vertex_entry, fragment_entry)` reads one HLSL file,
  compiles both stages through `ShaderCache.get_or_compile_hlsl` (returning an
  invalid handle on compile failure instead of aborting), and is drawn
  through `EngineContext.draw_fullscreen_shader_asset`; `shader_key`,
  `shader_source`, and entry accessors expose the asset for custom draw paths.
  Tier-A wrappers exist for `texture_load`, `texture_load_async`, and
  `load_clip_async`.
- **Hot reload:** setting `EngineConfig.hot_reload = true` enables mtime
  polling at 4 Hz (`AssetManager.HOT_RELOAD_INTERVAL = 0.25 s`) for
  OS-backed textures, shader files, and audio clips loaded while enabled.
  Reloads decode/compile first, then swap into the existing handle; texture
  swaps use `replace_rgba_texture`, shader reloads compile a new pair before
  dropping cached pipelines and swapping the cache entry, and audio reloads
  replace clip PCM. Failed reads/decodes/compiles keep the previous live
  resource and retry on later polls. Watches are pruned by `drop_watches` when
  an asset is released; memory/archive mounts have no mtime and are not
  watched. An Xvfb + GPU probe verifies placeholder swap, texture/shader reload,
  and continued drawing under the same handles; audio async loading and audio
  mtime reload are exercised headlessly in `test/mt/engine_assets_test.mt`
  alongside the generic async file and context polling tests.
- **Limits:** image decoding covers PNG/JPEG/BMP/TGA through stb_image; audio
  clips remain fully pre-decoded PCM (no true streaming/MP3); ZIP support is
  the stored/deflate subset without encryption, ZIP64, or CRC validation; model
  and external asset formats are not wired yet.

## Named asset catalogs

`std.engine.assets.AssetCatalog` maps logical names to typed asset paths from a
line-based manifest (`kind name path`, blank lines and `#` comments ignored;
kinds: `file`, `texture`, `audio_clip`, `audio_stream`, `shader`, `font`).
Malformed lines or duplicate names clear the catalog and make `parse` return
`false`. `EngineContext.catalog` owns the catalog; `catalog_load(path)` reads a
manifest through the VFS, `catalog_load_text(text)` parses inline, and typed
helpers (`catalog_texture`, `catalog_texture_async`, `catalog_audio_clip_async`,
`catalog_audio_stream`, `catalog_shader_load`, `catalog_font_load`) resolve a
name and call the underlying loader (returning invalid/none on missing or
wrong-kind entries). `AssetCatalog.find(name)` returns a borrowed
`AssetLocator` (`path`, `kind`) valid until the catalog changes. Tier-A
wrappers exist for these helpers.

## Resource lifetime and error handling

- Per-resource teardown is available without releasing the whole context:
  `Resources.destroy_texture`, `destroy_buffer`, `destroy_sampler`, and
  `destroy_render_target` (which also destroys its owned color/depth
  textures), `Mesh.release`, and `AudioBackend.unload_clip`/`unload_stream`.
  `EngineContext` wraps these as `texture_release`, `render_target_release`,
  `mesh_release`, `shader_release`, `audio_clip_release`, and
  `audio_stream_release`; releases drop stale handles and hot-reload watches,
  and remove asset status entries.
- Sync load errors are recoverable: `AudioBackend.load_clip`/`load_stream`
  return invalid handles when files are missing or fail to decode, shader
  compile/cache APIs return `Option`/invalid handles, and
  `EngineContext.shader_compile_hlsl`/`shader_reload_hlsl` return
  `Option[ShaderPair]`. Fatal paths remain only for programmer errors such as
  an uninitialized context or invalid config.
- `EngineContext.texture_state`/`audio_clip_state` report typed async load
  state; `AssetManager.target_state`, `watch_count`, `drop_watches`,
  `drop_asset_status`, and `remove_shader_asset` support explicit cleanup.
  `test/mt/engine_lifecycle_test.mt` covers recoverable failures, unload
  invalidation, watch cleanup, and headless state transitions.

## Invariants

1. **State in `EngineContext`:** all engine state lives in that heap-owned
   struct (never copy it; it owns arena/vec/string allocations and is passed by
   `ref[EngineContext]`). The only global is the Tier-A thread-local active
   context pointer backed by `std.sdl3`'s TLS id.
2. **No per-frame heap allocation:** draw commands and transient per-frame
   data come from pre-sized arenas (`EngineContext.frame_arena` default 4 MiB,
   reset at `end_frame`; Batch2D owns its command arena). Event queues,
   action buffers, Batches, and audio voice tables are preallocated (fixed
   capacity or reserved at init) so steady-state frame/input/audio paths avoid
   heap growth.
3. **Generational handles:** GPU/audio/asset resources are referenced by
   `Handle[T]` (`[index:32 | generation:24 | tag:8]` over `ulong`) through
   `SlotMap[T]`; stale or tag-mismatched handles return `null`/`None`, never
   crash.
4. **Zero-is-default descriptors:** zero-initialized draw/audio descriptors
   normalize to sensible defaults (scale 0 => 1.0, zero tint => `WHITE` via
   `resolve_tint`, default alpha-blend mode is 0, zero light direction/intensity
   normalize in `Material`, pivot 0.0, full UVs, etc.). Because all-zero color
   means default white, an explicitly invisible alpha-0 tint must use a
   non-zero RGB channel.
5. **Strict layering:** `handle`, `types`, `clock`, and pure input state import
   no SDL; window/events/gfx/audio import `std.sdl3`; only `std.engine`/
   `context` aggregate subsystems (avoiding import cycles by passing
   `ref[GpuDevice]`/`ref[Arena]`, never `ref[EngineContext]`, into lower
   layers).
6. **Bounded frame work:** `Clock` caps fixed substeps per frame
   (`EngineConfig.max_fixed_steps` / `Clock.set_max_steps`, default 8) so a
   long stall cannot spiral into unbounded catch-up ticks. Windowed frames
   that cannot acquire a swapchain (e.g. minimized) return `true` but throttle
   instead of busy-spinning; `Window` balances SDL video/gamepad subsystem
   init/quit rather than calling global `SDL_Quit`.

## Platform support

`std.engine` requires SDL3 with an SDL_GPU backend (Vulkan, Metal, or D3D12
depending on host); there is no OpenGL/software/Web fallback, and GPU device
creation failure is fatal. Linux is runtime-tested through the
`engine_game_smoke` Xvfb gate; other platforms should gain equivalent runtime
gates before claiming parity.

## Build and verification

- Among the std modules, the compile path is covered by the repo gates:
  `tools/gates.sh --areas std,examples --run` (strict C compile, example
  emit-c sweep, lint/format hygiene).
- Vendored shadercross integration is checked with
  `tools/gates.sh --areas bindings --run`,
  `mtc imported-bindings --all --check`, and
  `tools/rebind_binding.rb shadercross --check`.
- `examples/engine/*.mt` are compiled by the examples sweep; the
  `engine_game_smoke` gate builds and runs `examples/engine/reference_game.mt`
  for 5 frames under Xvfb (deterministic `MT_ENGINE_SMOKE_FRAMES` exit),
  covering GPU submission, TTF text, VFS assets, and audio setup. Other visual
  probes (the render-target example's captured frame with its 2D-in-pass
  marker, compute dispatch storage-buffer readback) remain manual/optional.
  Headless unit tests live under `test/mt/engine_*_test.mt`.
