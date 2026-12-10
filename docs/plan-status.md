# Planning Status

Current project line: **0.28.0, unreleased** (`main`).  The newest tag is
`v0.27.0`; the tree is ahead of it.  The affine, drop-hook and owned-teardown
work is archived on `archive/post-0.18`.

## Authoritative documents

- `docs/language-manual.md` and `README.md` — current language surface.
- `docs/language-design.md` — design direction and non-goals.
- `docs/self-host-plan.md` — compiler status, gates and session ledger; its
  “Status at a glance” table and the 0.26.4 sections are historical; the 0.28.0
  section and the Handoff are current.
- `docs/refactoring.md` — structural protocol and current baseline.
- `docs/language-audit.md` — historical 0.7.2 audit plus the 0.26.4 update.
- `docs/lsp-enhancement-plan.md` — LSP scope and deliberate skips.
- `docs/game-framework.md` — 2D game framework design research (Godot/Unity
  comparison, measured language constraints, sequenced path).
- `docs/game-api-parity.md` — **the 2D game API decision record**: ADRs, the
  measured parity scorecard, the gap register and the roadmap to parity.
- `docs/plan-status.md` — this file; plan and roadmap status.

## Active work

- **Game API parity — the active program (sessions 278+)**: the durable record is
  [game-api-parity.md](./game-api-parity.md) — ADRs, the measured parity
  scorecard, the gap register and the phased roadmap.  Scope is fixed by ADR-001:
  **runtime API, components and helpers only**; no editor, no asset-import UI, no
  mobile/console export.  Acceptance is ADR-002: a module is done only with a game
  caller, a gate that fails when sabotaged, and a unit test on the arithmetic.

  First execution pass landed nine waves, and Phase A1 adds a tenth.  Every
  module below is built and gated; the three adoption-debt modules now have
  showcase callers and Phase E gates:

  | Module | Closes | Caller |
  | --- | --- | --- |
  | `std/app` contract + `std/input` edges | `app.run` had no callers; no `just_pressed` | bounce |
  | `std/collide` | four hand-rolled collision tests | bounce, arena, collect |
  | `std/render/viewport` | `WINDOW_WIDTH` baked into bounds/HUD/camera | showcase every screen; resize + letterbox gates 39/40 |
  | `DrawItem` half-extents + `std/render/nine_slice` | panels could not scale without smearing; items were forced square | submit: showcase/collect; `nine_slice`: showcase settings panel (41); tiled fill still uncalled |
  | `std/render/menu` | no pause menu; raygui had no caller | showcase |
  | `std/motion/path` | no patrols or moving platforms | showcase |
  | `std/world/level` slots + migration | a version header with no upgrade path | showcase |
  | `std/render/text` (wrap/measure/outline/markup) | no measured block, no inline colour | showcase settings heading/help/hint (42/43) |
  | `std/timer` | hand-rolled countdowns dropped their remainder | arena |
  | `std/physics2d` (Phase A1) | the Box2D engine was bound but no game stepped it | showcase (crates + jointed plank) |
  | `std/motion/controller` (Phase A2) | no slopes, one-way platforms or coyote time | showcase player (now a platformer) |
  | `std/render/surface` (Phase A3) | one fixed render target, no general offscreen pass | showcase minimap |
  | `raylib/audio` pitch/pan (Phase A4) | retro SFX played flat and identical | showcase coin cue |
  | `std/render/autotile` (Phase B1) | every tile variant hand-placed | showcase wall sheet |
  | `std/world/spawn` (Phase B2) | level entities hard-coded in `populate` | showcase gems |
  | `std/world/map_import` (Phase B3) | levels written in code, not authored | showcase `assets/level.json` |
  | `mtc assets` atlas packing (Phase B4) | art sheets hand-registered per game | showcase wall sheet |
  | `std/render/light2d` (Phase C1) | no 2D lighting helpers | showcase torch |
  | `std/render/material` (Phase C2) | no material/shader helper | showcase palette swap |
  | `std/text/locale` (Phase C3) | no localization | showcase English + Vietnamese |
  | `ui.Scroll` / `menu.Focus` / `text_field` (Phase C4) | no UI scroll, text entry or focus chain | showcase settings screen |
  | `std/world/settings` (Phase D3) | settings reset on every launch; music/shake/fullscreen/volume rows were inert | showcase settings page (persisted + applied) |
  | `std/replay` (Phase D2) | input primitives but no recorder; divergence was invisible | showcase 1200-frame record/replay pair + sabotaged frame |
  | `std/motion/nav` (Phase D1) | A* existed but no tilemap bridge | showcase seeker paths around the wall block |

  **Four defects the pass found, all "`check` accepted what the C rejected or
  what was silently inert":** an imported Milk Tea function used as a value
  emitted its source name (`app.latch_input`); a qualified type name that
  resolved to nothing typed as `void *` (the C failed at the call site, not the
  typo); a qualified constant in type-argument position had to be excluded from
  that diagnostic; and **the showcase's tilemap was inert** —
  `zero[array[int, 1200]]` into a `tilemap.Layer` field, so `fill`/`set` were
  no-ops and Phase 4 had been testing nothing.

  **Three more the new modules' own tests found before shipping:** swept
  `move_and_collide` tunneled (it tested only the destination);
  `move_circle` under-resolved a centre inside the box; `motion/path`'s follower
  reflected a long step once and missed exact arrival.

  **Phase A1 landed — `std/physics2d`.**  The integration, not a third engine:
  a body table with `add_box` (static/dynamic/kinematic) and `add_revolute`, a
  single `step(dt)` that advances the world *and* writes every pose back, and
  `body_at` returning a copy.  It imports `box2d`, `vec` and `math` only —
  deliberately not `box2d/interop`, which would pull raylib into the simulation
  layer (ADR-011).  Caller: `showcase` gained a static shelf, five loose crates
  that fall and settle into a pile, and a plank hinged to a static anchor.
  `std/render/draw_list` gained `push_rect_rotated` because a crate tumbles.

  Two new acceptance codes in the showcase's 1800-frame tier: **7** if no crate
  left its spawn pose, **8** if the plank never rotated.  Both were proved by
  sabotage — disabling the pose write-back makes the tier exit 7 — which is the
  ADR-002 requirement.  New unit test `test/mt/physics2d_test.mt` pins a fall, a
  static body's rest, a stack settling, a hinged pair staying connected, and
  determinism.

  Verification: `test/mt` **158/0**, bootstrap fixed point holds, refactor guard
  ok, showcase 120/1800/3600 green, the six game smokes green, CLI golden
  re-recorded (only the two `std-list` rows moved, for the new module).

  **Phase A2 landed — `std/motion/controller`.**  The character layer `collide`
  cannot express: slopes (`ramp_up`/`ramp_down` are walked up, not walked into),
  one-way platforms (pass through from below, land on from above), and coyote
  time with jump buffering.  Solids are a `span[Solid]` built from the level, so
  the module depends on neither the tilemap nor raylib (ADR-011).

  Two rules it had to get right, both found by probing the game rather than by
  reading the code: **a body rests on the highest point under its whole
  footprint**, not under its centre (a centre sample climbs a ramp at half rate
  and jams against the ledge it should walk on), and **only a ramp is steppable
  from below** (giving `box` the same `step_up` lets a body climb any wall).

  The caller is the `showcase` player, now a platformer: gravity, jump, a ramp
  onto a ledge, and a pit bridged by a one-way plank.  New acceptance codes in
  the 1800-frame tier: **9** if the ramp is never used, **10** if the plank is
  never stood on.  Both were proved by sabotage (ramp-as-box → 9, one-way
  landing disabled → 10).

  Verification: `test/mt` **159/0**, unit tests pin all three rules plus both
  bug regressions, the game smokes green.

  **Phase A3 landed — `std/render/surface`.**  The general offscreen target
  `render/viewport` was a special case of: `create`/`release`, `begin(clear)`/
  `end`, and `blit(dst, tint)` into any rectangle.  Two things justify it as a
  module rather than four lines per game: the bottom-up flip constant now lives
  once in `surface.source_rect` (and `viewport` calls it), and the world-to-target
  projection is a pure function, unit-tested with no GL context.  `Surface.pixel`
  reads the target back, so the gate asserts pixels rather than calls.

  Caller: the showcase minimap — the whole level, gems and the player in a
  160x120 target presented in the HUD corner.  New acceptance codes: **11** if
  the surface is never presented, **12** if it presents an unpainted minimap.
  Both proved by sabotage.

  Verification: `test/mt` **160/0**, the game smokes green.

  **Phase A4 landed — per-voice pitch/pan.**  `SoundBank.play_with` takes a
  `VoiceParams` (pitch, pan) and `jitter(amount, rng)` produces a deterministic
  spread; `play` routes through it with the neutral values.  Pitch and pan live on
  the raylib *handle*, and the bank reuses aliases, so every play resets both —
  including the busy-pool fallback.  A leaf bug of the same class was fixed in the
  same pass: `apply_volumes` re-pushed gain to the owning sound while playback
  used an alias, so bus changes never reached the audible handle.

  Caller: the showcase coin cue.  The gate records the first eight pitches and
  requires two to differ — forcing the pitch to neutral makes the 1800-frame tier
  exit **13**.

  Verification: `test/mt` **161/0**, the game smokes green.

  **Phase A review — three defects fixed.**  A pass over all four waves found
  one shape three times: two things that must agree, kept apart.
  `SoundBank.stop` stopped the *owning* sound while playback went through an
  *alias*, so the mixer reported silence while the alias kept playing (reproduced
  under Xvfb; the old smoke only checked `active_count()`, which `stop` clears
  either way).  The bank now records which handle each voice plays through and
  `stop`/`apply_volumes` share one lookup.  Separately, `Config.buffer_seconds`
  was dead — `request_jump` used a module constant — so it now takes the config
  and the constant is gone.  Each has a check that fails against the old
  behaviour: the audio smoke returns 9, and a new controller test fails if the
  config is ignored.

  **Phase A is complete.**

  **Phase B1 landed — `std/render/autotile`.**  A tile's appearance from its four
  cardinal neighbours: a 4-bit mask (north 1, east 2, south 4, west 8), a
  `Terrain` holding which ids join and the mask→name table, and
  `tilemap.mask_at`/`append_autotiled` to draw through it.  Four bits rather than
  eight on purpose: corner combinations are a blob-tile authoring model, and the
  artefact they prevent is rarer than the one a missing cardinal edge causes.

  Caller: the showcase wall sheet, generated from the same mask loop that selects
  it.  New codes: **14** if no wall went through a mask, **15** if only one
  variant ever appeared.  Both proved by sabotage.

  Verification: `test/mt` **162/0**, the game smokes green.

  **Phase B2 landed — `std/world/spawn`.**  A level's entities are POD records:
  `Spawn(kind, x, y, tag)` in a count-plus-fixed-array `List`, because
  `std.serialize` packs POD only and a `Vec` is three pointers.  `push` reports a
  full list rather than dropping a record; `encode`/`parse` give the flat 16-byte
  form a cook step writes.  The showcase's gems now come from records, and the HUD
  total and win condition read the data's count rather than a constant.

  `FORMAT_VERSION` is deliberately not bumped: it covers the save payload, and
  level content is a separate file — a game can ship a level without invalidating
  a save.  The 3600-tier save test round-trips the live level through
  `world/level`, so the record layout is proven file-shaped.

  New codes: **16** if the level data holds no gems, **17** if the spawn pass did
  not produce one entity per record.  Both proved by sabotage.

  Verification: `test/mt` **163/0**, the game smokes green.

  **Phase B3 landed — `std/world/map_import`.**  Tiled **JSON** into a grid and
  spawn records.  JSON rather than TMX because `std/` has no XML parser and Tiled
  exports JSON natively; writing an XML parser to read a map would be three
  parsers for a format that already has a reader here.

  Two translations are the module: a Tiled layer's global ids become the game's
  small ids through a caller-supplied table (an unmapped gid is counted and makes
  `load_map` refuse the map rather than run a partial level), and an object's
  top-left corner becomes the centre a `Spawn` wants.  Both are silent when wrong,
  which is why they are the unit tests.

  Caller: the showcase loads `assets/level.json`; `map_imported` records that the
  imported path ran, so a broken import cannot pass by falling back.  New codes:
  **18** if the level did not come from the map file, **19** if it did not
  translate every cell.  Corrupting one ramp cell in the map makes the ramp-unused
  check exit **9** — the ADR's own sabotage case, verified.

  Verification: `test/mt` **164/0**, the game smokes green.

  **Phase B4 landed — build-time atlas packing.**  Four flat `build.atlas_*` keys
  in `package.toml`; `mtc assets` reads the sheet's size from its PNG header and
  writes a `name -> rect` frame table into the pack beside it, and
  `atlas.load_frame_table` expands it into the same rows `split_grid` produces.
  The cook does not link raylib — slicing a grid is arithmetic on two integers,
  and a build step needing a GPU context cannot run in CI.

  Flat keys rather than a `[build.atlas]` sub-table: this TOML parser has no
  dotted-table support, and adding it would touch every manifest reader for one
  section.  A grid rather than bin packing, so frame positions do not move when a
  neighbouring image changes size.  The ADR's open B4 question is resolved.

  Caller: the showcase loads its wall sheet and table from the pack, and
  `art_packed` makes the gate require that path (**20**).  Dropping the keys exits
  20; cutting the grid to 2x2 (12 frames lost) exits **14**.

  Verification: `test/mt` **164/0**, the game smokes green, `assets_cook` green.

  **Phase B review — four dead or unverified exports fixed.**  All of one kind:
  code written for a need a later wave solved differently, never removed.
  `append_autotiled` had **no caller** — `showcase` carried an inline copy of the
  loop, invisible because the refactor guard only scans `projects/mtc/src`, so
  `std/` has no unused-export check.  The module gained `append_autotiled_masked`
  (reporting the masks used, which is what the game needed) and the game now calls
  it.  `spawn.encode`/`parse` were speculative — B3 used a Tiled importer instead —
  and are deleted; `next_free_alias` went dead in the A4 fix and is deleted;
  `atlas_inset` was parsed and never exercised, and now has a test.
  `all_kinds_below` was test-only, so `load_map` now calls it: an object kind the
  game does not know is data the spawn pass would silently skip.

  Verification: `test/mt` **164/0**, the game smokes green.

  **Phase B is complete.**

  **Phase C1 landed — `std/render/light2d`.**  A light map: lights accumulate
  additively into a `render/surface` target and the map multiplies over the frame.
  Additive because two torches must be brighter than one; multiply because a red
  torch must darken a blue wall rather than grey it.  No shader — the multiply is
  a blend mode, so there is nothing to compile or ship; shadows and normal maps
  stay out of scope.  One radial gradient texture is reused by every light.

  Caller: a torch on the showcase player, composited before the HUD so the score
  stays readable at night.  New codes: **21** if no light was added, **22** if the
  map has no gradient.  Both proved by sabotage; the second needed a light that
  runs but lands nowhere, since a counter alone would pass.

  **The lighting exposed a real pre-existing bug:** `showcase` configured its
  camera with a deadzone, smoothing and bounds and never called `follow`, so the
  player walked off-screen.  The "camera moved" gate check could never fail — it
  tested `target_position().x > 0.0`, which `snap_to` sets at startup.  It now
  asserts the camera is near the player and fails when `follow` is removed.

  Verification: `test/mt` **165/0**, the game smokes green.

  **Phase C2 landed — `std/render/material`.**  A shader plus its named uniforms.
  The module exists for one raylib behaviour: a misspelled uniform resolves to -1
  and `set_shader_value` with -1 silently does nothing, so a material that has lost
  its inputs still draws — every default.  Locations are resolved once at
  construction and `missing()` reports the rest; the setters return false for a
  name the shader lacks.

  It also guards a crash the unit tests found: `get_shader_location` on an
  *invalid* shader dereferences the program id, so `create` checks
  `is_shader_valid` first and records -1s.

  Caller: a palette swap in the showcase, shader loaded from the cooked pack.  A
  post-process needs a target, so the world renders into a scene surface and is
  blitted; the gate reads that surface back, because screen readback is black
  under Xvfb.  New codes: **23** if the material did not resolve, **24** if it did
  not grade the frame.  The first version of 24 used a loose tolerance that
  counted the *ungraded* wall colour as graded — it would have passed with the
  shader doing nothing, so the test is now a distance to the line between the two
  uniform colours, read from the game.

  Verification: `test/mt` **166/0**, the game smokes green.

  **Phase C3 landed — `std/text/locale`.**  A keyed string table whose fallback is
  *counted*: a key missing from one locale draws as the key (or as nothing) in that
  language only, and nobody notices until a player does.  `text` returns the key
  itself when nothing matches — a placeholder is visible where an empty string
  looks like a layout bug — and the catalog counts every fallback and every miss.
  `format_number` handles the non-string part: `1,234` is English, `1.234` is
  Vietnamese.

  Two bugs the tests caught: the base locale was pre-created empty, so adding the
  real table made a *second* locale with the same code and the empty one stayed
  active; and a miss with a single locale loaded counted as both a fallback and a
  miss.

  Caller: a two-locale showcase (English, Vietnamese) drawing its HUD from the
  catalog.  New codes: **25** tables did not load, **26** the HUD label was not
  translated, **27** a lookup missed every locale.  26 compares against the
  Vietnamese value, not just "not the key", so a quiet fallback to English fails.

  Verification: `test/mt` **168/0**, the game smokes green.

  **Phase C4 landed — scroll, focus chain, text entry.**  `ui.Scroll` clamps both
  ends in one place and `ensure_visible` scrolls the *least* amount that reveals a
  row (centring would move the list under the player on every keypress).
  `menu.Focus` is a closed chain over widgets, separate from `Menu` over choices,
  with `focus_by` on a modulo so a large delta wraps in constant time.

  Text entry was the real gap: `InputSnapshot` had no typed text, so a field could
  only have read `GetCharPressed` live — unreplayable, the defect §4.1 exists to
  prevent.  The snapshot now carries the bytes and a backspace edge, and
  `app.push_utf8` encodes codepoints so an accented character is not `?`.
  `render/text_field` is byte-based by design; grapheme-aware editing needs a
  grapheme database the tree lacks, recorded as the known limit.

  One API split from the caller: `Catalog.text` counts and `draw` gets an immutable
  game, so renderers use `peek`; `resolve` returns the text *and* its source
  (`active`/`base`/`missing`) so the two paths cannot disagree.

  Caller: a settings page of eight rows in a four-row box with toggles, a language
  switch and a typed name, driven headlessly through the same snapshot a keyboard
  fills.  New codes: **28** the chain never wrapped, **29** the list never
  scrolled, **30** the field took no input.  All three sabotages proved.

  **Fixed while verifying C4**: `std/render/atlas` kept entry names as borrowed
  `str` while generating them from `f"..."` temporaries, so every generated name
  dangled.  Found by chasing a one-off SIGSEGV (rc 139) in the showcase smoke with
  valgrind: 3082 invalid reads, `index_of` reading a 12-byte block freed at
  `load_art`.  The atlas now owns its names; `std/render/material` had the same
  shape and was fixed too; `std/intern` borrows by design and now documents that a
  caller must not intern a temporary.  A regression test churns the allocator and
  requires every generated name to resolve — it fails against the old code.
  Valgrind is clean apart from two errors inside NVIDIA's EGL driver.

  **Three compiler defects found by the Phase A–C modules, now fixed.**  Each was
  avoided at the time by writing different code, and each now has a conformance
  case that fails against the old compiler:

  - a local named after an imported module alias made the lowering emit a
    module-qualified symbol (`std_render_text_as_str`) — `check` passed, the C
    failed.  The `token_mod` shape fixed in 0.27.0, whose fix covered sema and not
    the lowering; `type_helpers.shadows_import_alias` now guards both sites that
    treat an identifier as an alias.
  - `% & | ^ << >>` accepted a float operand and failed in the C: the analyzer
    promoted it to the common numeric type, but these operators have no
    floating-point form.  Rejected before the literal-adaptation step, one check
    for the family.
  - explicit type arguments on a foreign or non-generic function returned
    `ty_error` with no diagnostic, passed `check`, and aborted lowering with
    SIGABRT.  Now reported at the call.

  Verification after the fixes: `test/mt` 168/0, `projects/mtc` 23/0, bootstrap
  fixed point, conformance 67/0, all four oracles 0 differ, 19 gates green.

  **Specialization-time checking (same symptom, different mechanism) — closed
  in 0.28.0.**  Sema records every instantiation and
  `mtc.semantic.specializations` re-checks each distinct body with its concrete
  arguments bound: local/imported calls, explicit and inferred calls, function
  values, methods, the `for` iterator protocol, and `await`'s
  `std.async.wait[T]`.  Lowering fails loudly on any generic instance created
  without analyzer validation.  The same pass rejects `void` in parameter and
  local position (it stays valid as a return type and generic argument).  Cases:
  `conformance/types/generic_specialization_*` (13).

  **Phase C review (before D) found four defects the gates missed.**  The settings
  name row drew its catalogue key — `text_field.Field` owned a `label` and drew it
  verbatim, so the page showed `settings.name` in both languages, the very failure
  the locale module exists to expose.  The field no longer owns a label; `draw`
  takes it, and check **31** compares the drawn label against the Vietnamese string.
  `text.format_count` was orphaned by C3 (deleted, with its tests — `format_number`
  is the implementation).  Four dead exports removed (`Scroll.reset`,
  `Scroll.scroll_to`, `Focus.focus`, `Material.is_valid`), all written from habit
  with no caller.  `Menu` and `Focus` reimplemented the same index arithmetic five
  times; `step_index` is now the one implementation.  Four non-compiling doc
  examples and a vignette the lighting module claimed but never drew were also
  corrected.

  Lesson for Phase D: a gate proves the mechanism it names and nothing else — three
  of the four defects sat in paths the gates were pointed away from.

  **Phase D3 landed — `std/world/settings`.**  A POD record (music, shake,
  fullscreen, volume 0..100, fixed-capacity name and locale) persisted through
  `world/level` under its own path, so resetting a save does not reset
  preferences.  `defaults` treats a missing or corrupt file as first-run rather
  than an error; `clamp` bounds the volume and both length fields; `save` clamps a
  copy, so a page never shows a value the file silently changed.  The showcase
  settings page now restores and applies all of it.

  Two settings needed a consumer rather than a stored bit.  `raylib/music` gained
  a master `enabled` flag multiplied into `gain_for`, because a stream volume
  written by a settings page is undone by the next crossfade; the showcase's gem
  collection consults `shake` at the effect site.  Volume is applied to the SFX
  bus and the gate reads the mixer back; fullscreen is applied only off-headless.

  The smoke is a writer/reader pair: the 1800-frame tier flips music, shake and
  volume, types a name and saves; the 3600-frame tier loads and applies it.
  Codes **32** (restored values), **33** (the mixer bus actually moved) and **34**
  (no shake with the setting off) are all sabotage-proved.  Unit tests pin
  defaults, clamping, a save/load round trip, and that a save does not mutate its
  caller.  Verification: `test/mt` **169/0**, `projects/mtc` **23/0**, examples
  **318/318**, showcase 120/1800/3600 green, refactor guard ok.

  **Phase D2 landed — `std/replay`.**  A recorder of `(InputSnapshot, state
  digest)` frames, a versioned file format, and playback.  The digest belongs to
  the game: the showcase composes it over the controller/player, sentinel and
  follower, rigid-body poses, gems, timer/score, RNG and the settings page's
  focus/scroll/name; visual-only state is excluded so a particle jitter cannot
  report a false divergence.  `InputSnapshot` is now `@[packed]
  @[serializable]` — it was already fixed-size and pointer-free.

  The gate is a 1200-frame pair: record a run with one scripted jump and the
  pause/settings demo, replay it and compare every frame, then zero the first
  nonzero key frame and require exit **35**.  Unit tests cover snapshot copying,
  capacity, the file round trip, garbage input, and digest sensitivity.
  Verification: `test/mt` **170/0**, `projects/mtc` **23/0**, examples
  **318/318**, showcase 120/1800/3600 + replay pair green, guard ok.

  **Phase D1 landed — `std/motion/nav`.**  A walkable grid compiled to a
  `graph.DenseGraph` with cardinal edges; `find_path` runs `graph.astar` with a
  Manhattan `proc` that captures the query's target (the graph API's heuristic
  parameter widened from `fn` to `proc`).  The module stays pure: the caller
  fills the grid from its tilemap, and `std/motion` never imports raylib
  (ADR-011).  The showcase seeker paths from the floor left of the central wall
  block to the right of it and walks the route.

  The gate requires a path (**36**), the expected 25-cell detour (**37**), and
  the seeker to finish it (**38**).  Closing one corridor cell changes the route
  and exits 37 — the ADR's sabotage case, verified.  Unit tests pin the detour,
  the cardinal-only rule, an unbuilt grid, a blocked endpoint, equal endpoints,
  and the corridor close.  Verification: `test/mt` **171/0**, `projects/mtc`
  **23/0**, examples **318/318**, showcase 120/1800/3600 + replay pair green,
  guard ok.

  **Compiler defect closed (Phase D review) — nested aggregate equality.**  A
  struct containing a built-in vec/mat/quat field generated
  `left.field != right.field` into the C; the field is a C struct but has no IR
  declaration, so no equality helper was registered.  `emit_eq_field_guard` now
  compares the aggregate's components (vec2/3/4, ivec2/3/4, quat, mat3/mat4
  columns), keeping float value equality rather than a byte compare.  Case
  `conformance/types/struct_builtin_aggregate_equality` fails on the pre-fix
  compiler (invalid `mt_quat`/`mt_mat3` operands) and passes now; conformance
  **81/0**.

  **Phase E landed — adoption proof.**  The showcase draws every screen into a
  960x640 `render/viewport` (integer scaling, `present`, `resize` on
  `is_window_resized`); the HUD, minimap and lighting anchors use `world_rect()`.
  The settings page draws a `render/nine_slice` panel from a generated 16x16
  frame and uses `text.wrap`/`measure_block`/`draw_wrapped`/`draw_outlined`/
  `draw_markup` for its heading, help and key hint.  The 1800 tier resizes the
  window to 1000x700 and gates the fit (39), the painted letterbox (40), nine
  panel pieces (41), the wrapped help (42), and the outlined/markup text (43);
  each was sabotage-proven.  The adoption found and fixed a `std/render/text`
  ownership bug: `append_word` freed the line it had just pushed, so a
  multi-line wrap double-freed on release.

  **AI helpers resolved.**  The showcase guard uses `fsm` + `blackboard` +
  `steering`; gate **44** requires the chase transition and was sabotage-proven
  by zeroing the see radius.  `goap`, `htn` and `behavior_tree` were pruned with
  their tests; `test/mt` is **168/0**.

  **Self-host maintenance checkpoint — parked.**  Two committed slices
  (`d8ef5f4`, `6c547c6`) reduce over-limit functions **44 → 42**.  A third
  span-helper extraction was reverted after the showcase 3600 tier failed code
  9 (`ramp_steps == 0`).  The debt is parked at 42 functions / 15 files /
  8,619 duplicated lines; `docs/refactoring.md` is the record.

  **Phases A–E are complete.**  The active line returns to the game API ADR.
  Remaining scorecard gap: the second-game condition on the Strong rows (the AI
  row is now Strong, pending a second game).  `TweenSeq` is pruned from the
  record (parity ADR §6, non-goals): chaining needs a heterogeneous tween list
  the language does not allow.

- **Release 0.26.4 (session 274)**: a patch release for two user-visible
  defects.  `str` now rejects unknown members (`s.as_cstr()` used to pass
  `check` and fail at `build` with an implicit C declaration), and
  `workspace/diagnostic` no longer aborts the LSP server on any file that fails
  to parse (it double-freed the region-owned parse-diagnostics buffer, which
  crashed VS Code's server five times and then stopped restarting).  Also
  recorded: `projects/arena` (the second game, which justifies the sorted draw
  list) and the `arena_smoke` gate.
- **Game-facing validation**: language semantics are frozen; the next work is a
  real playable 2D vertical slice and only the production gaps it exposes.
  There is no active compiler implementation plan.
- **2D framework research — landed (`docs/game-framework.md`)**: the proposed
  shape is an explicit fixed-tick/render loop, a `World` struct of typed
  component tables (no scene graph), an explicit sorted draw list, and
  fixed-array or generic-constraint dispatch instead of `dyn` storage.
- **2D framework review — findings fixed**: reviewing that design against
  shipped `std/` found two real defects, both fixed.  `ComponentTable.get()`
  returned a pointer that a growing `set()` frees (use-after-free, reproduced
  under valgrind); the rule is now documented in the module and
  `ComponentTable.reserve(capacity)` was added so a pass can size up front.
  `InputSnapshot` carried no analog state, so the design's replay claim was
  unreachable; it now has `pointer: vec2` and `axes`.  The review also found
  `Vec.sort_by` unstable, which invalidated the `z`-only draw sort — §4.3 now
  specifies a packed total `sort_key`.
- **2D framework sequencing — game first**: `docs/game-framework.md` §6 orders
  the work as one playable game against existing primitives, then extraction of
  only what that game needed (`draw_list`, `app`, `world`, `screen`).  No
  framework module is written speculatively.
- **2D game — `projects/bounce` landed**: a complete brick-breaker written with
  no framework modules, gated by `bounce_smoke` (120 frames to prove it starts
  and draws, 1800 to prove the simulation advances).  It is the acceptance test
  for the primitives and the specification for what to extract.  Its findings
  are in `docs/game-framework.md` §6a: `World` is a thin bundle and
  `ScreenState` stays unvalidated until a second screen exists.
- **2D game — `projects/collect` landed, the remaining contracts exercised**: the
  third game is the first to use textures (`draw_texture_pro` over generated
  sprites), `std.input` (`latch_input` + `InputMap.check_digital_snapshot`, the
  §4.1 "step sees only latched input" contract), and `alpha` (renders at 144 fps
  over a 60 Hz tick, interpolating the player).  Gated by `collect_smoke`
  (120 + 1800 frames); the long run requires all 8 gems collected and the draw
  list ordered, and fails when collection is disabled.  `DrawItem` gained an
  optional `texture` — a zero-width texture still means "filled primitive", so
  `arena` is unchanged.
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
- **2D framework — steps 3 and 4 extracted (`std/app.mt`, `std/render/draw_list.mt`)**:
  the frame clock and the sorted draw list are now standard modules.  All three
  games use `std/app`; `arena` and `collect` use `draw_list`; `bounce` keeps its
  own static-order draw loops on purpose (that is §6a's evidence).  Extraction exposed a real precision
  defect: `float` is f32, and an f32 accumulator loses a whole tick per hour
  (measured 4,319 vs 4,320 over 3,600 frames) because f32 cannot hold `1/60` or
  `0.020` exactly.  `FrameClock` now keeps `fixed_dt`/`accumulator` in `double`
  and takes a `double` frame delta; `test/mt/app_test.mt` pins the 4,320 case.
  Also fixed: neither game clamped `frame_dt`, so a hitch could queue a burst of
  steps — `MAX_FRAME_DT`/`MAX_TICKS_PER_FRAME` are constants in the module, not
  parameters, so a game cannot opt out.  `std/world.mt` and `std/screen.mt` were still unbuilt at this point;
  both landed later (§6e/§6f) once a game needed them.
- **2D game — `projects/arena` landed, draw list justified**: a top-down shooter
  whose actors interleave by `y`, so it settles the question `bounce` could not.
  It rebuilds and re-sorts a draw list every frame using the packed
  `(layer, y)` key, and the HUD rides in that list on a higher layer so the layer
  bits are exercised.  Gated by `arena_smoke` (120 + 1800 frames) which also
  asserts the sort invariant and that the HUD sorts last; reversing the
  comparator or dropping the collision score fails the gate.  §4.3's packed key
  is therefore validated, and `std/render/draw_list.mt` is the next extraction.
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
