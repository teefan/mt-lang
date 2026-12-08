# Planning Status

Current project line: **0.27.0** (`main`, tag `v0.27.0`).  The affine,
drop-hook and owned-teardown work is archived on `archive/post-0.18`.

## Authoritative documents

- `docs/language-manual.md` and `README.md` — current language surface.
- `docs/language-design.md` — design direction and non-goals.
- `docs/self-host-plan.md` — compiler status, gates and session ledger; its
  “Status at a glance” table is historical, and the 0.26.4 status section is
  current.
- `docs/refactoring.md` — structural protocol and current baseline.
- `docs/language-audit.md` — historical 0.7.2 audit plus the 0.26.4 update.
- `docs/lsp-enhancement-plan.md` — LSP scope and deliberate skips.
- `docs/game-framework.md` — 2D game framework design research (Godot/Unity
  comparison, measured language constraints, sequenced path).
- `docs/plan-status.md` — this file; plan and roadmap status.

## Active work

- **2D framework parity — Waves 7 and 8 landed: text polish, and `std/timer`
  adopted**: `std/render/text` gains `wrap` (returns owned lines, against
  `wrap_into`'s caller-owned buffer), `measure`, `measure_block`, `draw_outlined`
  (a one-pixel outline on four sides, for contrast over varying terrain, against
  `draw_shadowed`'s directional offset), and `draw_markup` for inline `#rrggbb`
  colour runs. `parse_hex_color` is public and pure — a draw call needs a window,
  and the part that goes wrong in markup is the parse, not the blit.

  `std/timer` finally has a caller: `arena`'s hand-rolled `spawn_timer: float`
  became a repeating `Timer`. The hand-rolled version reset to the full interval
  and **dropped the remainder**, so a long frame lost a spawn; the timer carries
  its overshoot. This is the alarm GameMaker gives every instance, and it was
  already in `std/` with zero adopters.

- **2D framework parity — Wave 5 landed: `std/motion/path`**: waypoints a body
  follows. The GameMaker `path_start` shape: a patrol route, a moving platform, a
  camera rail, a projectile arc. It lives under `std/motion/` because
  `std/path.mt` is the filesystem module.

  `linear` joins with straight segments (exact; right when the corners are the
  level design), `catmull_rom` passes *through* every point with a smooth tangent,
  and `closed` joins the ends for a looping circuit. Catmull-Rom rather than
  Bezier because the points *are* the path — a designer places waypoints and
  expects the curve to touch them; a Bezier needs separate control handles, which
  is a different authoring model.

  **`t` is arc-length, not segment index.** The path keeps a cumulative length
  table and `at` walks it, so a constant-speed follower looks constant on a
  polyline with unequal segments — advancing `t` uniformly would speed up through
  short ones.

  `Follower` walks at a constant speed with `once`/`loop`/`ping_pong`. Two real
  bugs the tests found: a step longer than the whole path reflected only once
  (leaving `t` outside `[0,1]`), and exact arrival at the end never triggered the
  end behaviour, so `step(length/speed)` left a `once` follower not-done. Both are
  fixed by consuming travel leg by leg, with the exact-arrival case handled after.

  `showcase` now has a patrolling sentinel on a closed route, and the 1800-frame
  gate asserts the follower actually carried it (sabotage: forcing the assertion
  false exits 6). A path with no caller buys nothing.

- **2D framework parity — Wave 6 landed: save slots and a working migration
  hook**: the last two recorded gaps. `std/world/level` gains
  `slot_path`/`save_slot`/`load_slot`/`slot_exists`/`delete_slot`/`list_slots`/
  `best_slot`. The path format is a free function so a test pins the naming
  contract — `<prefix>slot-<n>.save`, a negative index clamped to 0 rather than
  `slot--1.save`.

  `list_slots` reads only the **header**, so a load menu can show a slot's version
  and size without unpacking its payload, and one corrupt slot reports
  `exists = true, version = 0` instead of failing the whole listing — which is
  what lets a UI offer a delete rather than pretending the slot is empty.
  `delete_slot` on an absent slot is a success, so a caller need not special-case
  it.

  **The migration hook is real, not a comment.** The header already *detected* a
  version mismatch; `load_payload(path, expected_version)` reads a file at any
  declared version (still checking length and checksum, so a corrupt old save is
  rejected rather than unpacked into the wrong layout), and
  `load_slot_migrated[Old, New]` converts it through the game's own function. A
  slot already at the current version loads as `New` directly, so **the same call
  site works before and after an upgrade**. Loading never writes back: a caller
  that wants to persist the upgrade calls `save_slot`.

  Tested with a hand-written v0 file over an old layout (the test constructs the
  header itself, because `save` always writes the current version): the strict
  loader rejects it as `version_mismatch`, the migrating loader upgrades it, the
  new field starts at zero, and asking for an unknown source version is still a
  typed refusal. 13 unit tests total.

  `showcase`'s save roundtrip now writes slots 1 and 2, asserts the listing
  describes both at the current version, asserts they hold their own values
  rather than each other's, and still compares the bytes of a write-load-write
  cycle for determinism.

- **2D framework parity — Wave 4 landed: `std/render/menu`, and raygui's first
  caller**: a pause menu every game needs and none had. `showcase` set
  `state.paused` and drew nothing; the others have a single `over_requested` bool.
  `Menu` holds focus, navigation, wrap and auto-repeat; `button`/`toggle`/
  `progress`/`focus_ring` are immediate-mode widgets.

  **Focus is snapshot state, which is the design point.** raygui reads the mouse
  through raylib, so a menu built on it cannot be replayed, driven by a gamepad
  through the same path, or exercised by a headless gate. `menu.update` takes
  `InputSnapshot` and reads `just_pressed`, so a recorded input stream drives it
  exactly as a keyboard would. Auto-repeat lives in the menu, not the input layer:
  holding down must scroll, but only after a delay, and the hold timers are focus
  state a replayed snapshot cannot carry.

  **A design correction the tests forced.** `button`/`toggle` originally both
  decided and drew, and a raylib draw call needs a live window — so the decision
  could not be unit tested at all. The hit tests are now pure
  (`button_clicked`, `toggle_value`, `pointer_inside`, all window-free) with the
  drawing as a thin wrapper. This is the same split `viewport.compute_fit` uses.

  **raygui has a caller.** `menu.raygui_button` wraps `raygui.button`, and the
  showcase's pause screen draws one per frame. It is deliberately *not* the
  interactive path — raygui's OS mouse is the reason — but `gui_calls` counts it,
  so "raygui is the widget layer" is now a fact on the draw path rather than an
  endorsement with no bridge. The 1800-frame gate asserts the counter is non-zero
  (sabotaging the demo pause makes it exit 5), which means the widget layer, the
  menu and the pause screen are all covered headlessly.

  **The pause action was bound and never read.** `showcase` registered
  `ACTION_PAUSE` (P/Escape) and nothing consumed it. `PlayScreen` now checks
  `just_pressed` before stepping, so the frame that opens the menu does not also
  advance the simulation, and Escape/P closes it again. The pause screen's rows
  are Resume / Restart / Quit, and Restart resets the round through
  `Game.reset_round`.

  A headless run enters the pause screen between explicit frame counts
  (`DEMO_PAUSE_FROM`/`TO`) rather than inferring it from absent input — the same
  lesson `arena`'s demo flag recorded.

  17 unit tests cover wrap/non-wrap, the press-once edge, the repeat delay,
  reset clamping, hover mapping, and the pure widget decisions.

- **2D framework parity — Wave 3 landed: nine-slice, tiling, and a non-square
  `DrawItem`**: `std/render/nine_slice` draws a framed panel by splitting the
  source into a 3x3 grid — corners at their authored size, edges stretched along
  one axis, centre along both — so a panel can grow without smearing its border.
  `push_tiled` fills a box with a repeating source, clipping partial edge tiles
  on **both** the source and the destination (clipping only the source stretches
  the tile into the remainder and overhangs the box; that was a real bug the
  tests caught). A destination smaller than the two margins degrades to one
  stretched quad rather than emitting inverted geometry.

  **The prerequisite was a `DrawItem` defect.** It carried one `size`, and the
  two submit sites squared it, so every item was forced square at draw time — a
  nine-slice edge could not be drawn at all. `DrawItem` now has `half_w`/`half_h`,
  `push`/`push_sprite`/`push_atlas` still take one `size` and set both, and
  `push_atlas_stretched`/`push_rect` take the pair. `push_atlas_centered` adds the
  centre pivot: `push_atlas` rotates about the top-left, which is how a rotated
  sprite ends up orbiting its own corner.

  **`draw_list.submit`** is now a function in the module. `showcase` and
  `collect` each had their own copy of the three-payload-shape dispatch, and both
  had drifted the same way (squaring every item). A game's submit loop is
  `while list.next(): dl.submit(list.current())`.

  12 unit tests cover the decomposition, the corner-invariance property, the
  zero-margin collapse, tiling counts and partial-tile clipping.

- **2D framework parity — Wave 2 landed: `std/render/viewport`**: virtual
  resolution, the GameMaker `application_surface` equivalent and the biggest DX
  gap left. Every shipped game bakes `WINDOW_WIDTH`/`WINDOW_HEIGHT` into movement
  clamps, HUD coordinates, camera bounds and level extents, so resizing the
  window breaks gameplay, not just presentation. The module renders the world
  into a fixed-size target and blits it to the window, so game coordinates never
  change.

  `ScaleMode.integer` picks the largest whole multiple that fits — pixel art
  blitted at a fractional scale blurs every edge — with `fit` (fractional, aspect
  preserved) and `stretch` (distorting, for art that can take it) alongside.
  Letterboxing falls out of the arithmetic rather than being a setting: the
  uncovered area is filled with `background`.

  `compute_fit` is a **free function** over plain ints, so the geometry is unit
  tested headless with no window; nine cases pin the whole multiples, the
  non-multiple floor, the tighter-axis limit, aspect preservation, the differing
  axes under `stretch`, symmetric bars, and four degenerate sizes (a zero
  dimension must not produce a zero scale, because `mouse_virtual` divides by
  it). A window smaller than the virtual size clamps to 1x rather than 0x, so
  the game is cropped rather than invisible.

  **`mouse_virtual` is the other half.** Window coordinates are not game
  coordinates once the view is scaled, and a hand-rolled conversion gets the
  offset wrong the moment the window is not an exact multiple. It maps through
  the blit rect and clamps into the virtual view, so a click on a letterbox bar
  reports the nearest edge instead of a coordinate outside the world.

  Verified visually, not just by the arithmetic: a 320x180 target in a 640x360
  window at 2x renders with the origin marker at the top-left and a centred
  marker in the middle, upright (the source rectangle is negative-height because
  OpenGL stores render targets flipped).

- **2D framework parity — Wave 1 landed: `std/collide`**: collision as a
  first-class verb. Three games had each hand-written the same test —
  `bounce.collides_with` (circle-vs-box), `arena.overlap` (circle-vs-circle),
  `collect`'s inline gem reach — and they disagreed at the touching boundary
  (`arena` used `<=`, so two exactly-tangent circles killed). All three now call
  the module, and 24 unit tests pin the behaviour, the boundary included.
  (`showcase`'s `can_stand` stays on the tilemap: it queries tile ids, which is
  map data, not shape math — the plan over-counted this one as a hand-rolled
  copy.)

  The shapes are **centre plus half-extent**, not corners: that is what makes
  the overlap tests symmetric and the push-out trivial. `Rect.from_corners` is
  there for the draw-call convention.

  **Three movement functions, and the difference is load-bearing:**

  - `move_and_collide` — swept per axis, nearest surface first, so a fast body
    cannot tunnel and a diagonal into a wall keeps its free component (the
    slide). Resolving each axis before starting the next is what produces that.
  - `move_circle` — **resolves a destination**, pushing out along the shortest
    exit. For a body already in contact (an overlapping spawn, a moving platform
    pushing a player). It *can* tunnel a fast circle; that is why it is not the
    only one.
  - `sweep_circle` — the swept form. A circle's swept volume is a capsule, and a
    capsule against a box is a segment against the box grown by the radius, so
    this is the slab method on an expanded rect: exact, no sampling.

  Two real bugs were found by writing the tests rather than after shipping:

  - `move_and_collide` originally tested only the destination, so a 200-unit
    move through a 4-unit wall reported "no collision" (the tunnelling case its
    own doc claimed to handle). Now swept.
  - `move_circle`'s centre-inside-the-box branch computed `push = r - 1` and
    moved that far along the normal, under-resolving by the distance the centre
    was already inside and leaving the body embedded. That branch is now an
    explicit move to the nearest face plus the radius.

  `segment_hits_rect`/`segment_hits_circle` cover hitscan and line of sight.

- **2D framework parity — Wave 0 landed (sessions 278+)**: closing the recorded
  gaps and the defects behind them before extending the surface.

  **Three compiler defects, all of one class — `check` accepted what the C
  rejected, and the error pointed somewhere else:**

  1. **An imported Milk Tea function used as a value emitted its source name.**
     `app.run(..., app.latch_input, ...)` produced `app.latch_input` in the C —
     not a C symbol. Session 275 fixed the same class for *foreign* functions
     (`rl.is_key_down` → `IsKeyDown`); this is the layer above, a function the
     importing module itself exports. Fixed in `imported_callable_c_name`.
  2. **A qualified type name that resolved to nothing was silent.** `resolve_named`
     returned `ty_error` for any dotted name without reporting, so the parameter
     typed as `void *` in the generated C. `check` passed; the C compiler failed
     at the *call* site with "incompatible pointer type", pointing at the caller
     rather than the misspelt type. Now reports `module X has no type Y` (or
     `unknown module X in type X.Y`), narrowly: a declared import whose module is
     already bound, and — in fully-resolved mode — an alias that names no import.
     Reflection meta-variables (`field.type` in an `inline for`) and same-package
     private types (`lowering.SimpleCallee`) stay silent, because both are real
     constructs in std/ and the compiler itself. Pinned by
     `test/mt/diagnostics/qualified_type_unknown_member.mt`.
  3. **A qualified *constant* in type-argument position** had to be excluded from
     (2): `array[b2.Vec2, b2.B2_MAX_POLYGON_VERTICES]` is a constant, not a type,
     and the fold cannot always evaluate it in the analyzer's pass. Guarded by
     `is_qualified_constant_name`.

  **`std/app.run` now has callers, and the contract that blocked them.**
  It passed `(state, clock)` only, so a HUD could not anchor (no screen size),
  music/debug could not advance on the real delta, and the frame counter was
  private — which is exactly why all four games wrote their own loop. The shell
  now takes `run(config, state, latch, step, draw, finish)`:

  - `Frame { dt, fixed_dt, alpha, index, width, height, headless_frames, input }`
    — the per-frame facts a `draw` needs, including the resolved headless budget
    so a game's acceptance tier needs no global.
  - `latch` is the caller's, because *which* inputs matter is the game's business
    (`InputMap`, mouse-only aim, a replay feeder). `app.latch_input` is the
    conventional keyboard/mouse implementation and is now passable as a value.
  - `finish(state, headless_frames)` returns the process exit code the gate
    reads — the verdict belongs to the game, not the shell.
  - `AppConfig.env_var` names the per-game smoke variable. The fixed
    `MT_SMOKE_FRAMES` was a second reason `run` had no callers: no gate sets it,
    so every game parsed `MT_BOUNCE_SMOKE_FRAMES` itself.
  - `request_exit`/`exit_was_requested` exist, so a menu's Quit does not have to
    own `close_window` (the shell's `defer` does).

  **`projects/bounce` is fully rewired onto `run`** and both smoke tiers pass
  (120 and 1800 frames, 0 exit, ~3.4 s each). The other three games still write
  their own loops; they follow in the same wave.

  **Input edges are in the snapshot.** `just_pressed`/`just_released` could not
  be expressed from held state alone, so every caller — including the debug
  overlay's pause — read `rl.is_key_pressed` directly, contradicting §4.1's
  "step sees only latched input". `InputSnapshot.begin_frame` rotates held state
  into `previous_*`; the mouse and gamepad edges came with it. Pinned by four
  cases in `test/mt/input_state_test.mt`.

  **Two showcase defects fixed.** `Game.tiles` was initialised
  `zero[array[int, 1200]]` into a `tilemap.Layer` field — a stale Phase-4
  initializer that compiled to a zeroed struct, so `fill`/`set` were silent
  no-ops, no wall was ever drawn, `can_stand` always passed, and `Layer.release`
  never ran. Now `tilemap.Layer.create(MAP_W, MAP_H)` with a matching release.
  The 1800-frame tier asserts the map is real, so the tilemap cannot rot again.
  The dead `dyn[ScreenState]` array (built, then `let _ = screens`) is gone;
  `std/screen.mt`'s header documented `screen.adapt[ScreenState, TitleScreen]`,
  which cannot compile — `adapt` takes one type parameter — and has been
  corrected to the index-dispatch the showcase actually uses.

  `std/world` gained the `destroyed_count()` accessor the gap list promised
  (the counter already existed).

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
- **2D framework — feature-packed plan, complete**: all five phases landed and
  every gate the plan asked for exists and is load-bearing (sabotage-verified).
  Rendering: `atlas`, `sprite`, `camera`, `particles`, `tilemap` (culled drawing),
  `text`, `ui`.  Spine: `world`, `ecs` cursor queries, `app.FrameClock`,
  `screen.Stack`.  Audio: alias pooling so one sound can overlap itself, and
  `music.crossfade` with a sum-to-one gain invariant.  `std/world/level` saves are
  versioned, checksummed and atomic; the showcase's 3600-frame tier proves
  write→load→write produces identical bytes.

  **Four plan items were not delivered, and are recorded as gaps rather than
  quietly dropped**: `TweenSeq` (tweens chain via `with_delay` instead),
  `World.destroyed_count()`, the `migrate_*` version hook (a mismatch returns
  `version_mismatch`; the hook is a comment), and a save-slot API.  The plan's
  `std/render/transition.mt` also does not exist — transitions live in
  `std/screen.mt`.  `Tilemap.collision_rects()` became `is_solid`/`can_stand`
  predicates.

  **`app.run` has no caller**: it exists, but all four games still write their own
  `while not window_should_close()` loop, so the duplication it was meant to
  remove remains.  This is the plan's own `std.tween` failure mode and is the
  first item for the next framework session.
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
- **2D framework — feature-packed plan, phases 1–3 landed**: the plan
  (`~/.commandcode/plans/2d-framework-feature-packed.md`) replaced "extract only
  what two games needed" with a feature-packed target.  Landed: `std/world.mt`,
  `std/ecs.mt` cursor queries (replacing 14 hand-rolled table walks),
  `std/app.mt` `AppConfig`/`run` (absorbing the smoke harness), `std/screen.mt`,
  `std/render/atlas.mt`, `std/render/sprite.mt`, `std/render/camera.mt`,
  `std/render/particles.mt`, and the tween repeat/yoyo/delay modifiers.
  `projects/showcase` is the acceptance test and uses every one of them; its
  gate fails when collection is disabled.  Phases 4 (tilemap/levels) and 5
  (text/UI/audio/debug) remain.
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
  parameters, so a game cannot opt out.  `std/world.mt` and `std/screen.mt`
  remain unbuilt: the stopping rule held.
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
- **Conformance and inference**: conformance has **63** spec-derived cases;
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
