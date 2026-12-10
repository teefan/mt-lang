# 2D Game Framework — Design Research

What a solo-indie 2D framework should look like on top of Milk Tea's `std/`,
derived from what Godot 4 and Unity actually do and filtered through what the
language can express today.  This is a design record, not a plan for engine
parity; the goal is the smallest framework that makes a solo 2D game pleasant
and keeps every cost visible in source.

Sources are cited as `[godot]` / `[unity]` with the claim verified against the
official documentation listed at the end.  Claims about Milk Tea behaviour were
measured on the 0.26.2 release compiler; the probes live in *Measured
constraints* below and every one of them was compiled and run.

## 1. The two engines disagree, and both are right

| Concern | Godot 4 | Unity | The disagreement |
| --- | --- | --- | --- |
| Composition | Node tree; a behaviour *is* a node subclass | GameObject + Component; a behaviour is a MonoBehaviour added to an object | Tree vs flat list |
| Identity | Node instance | GameObject | Both heap-object identity |
| Frame phases | `_process` (variable, per rendered frame) and `_physics_process` (fixed 60 Hz) | `Update` (variable) and `FixedUpdate` (fixed) | **They agree**; this is the industry answer |
| Interpolation | Built in but **off by default**; `Engine.get_physics_interpolation_fraction()` plus 4.4+ `physics_interpolation` [godot] | Per-rigidbody `Rigidbody2D.interpolation`; `Time.fixedDeltaTime` / `Time.deltaTime` [unity] | Optional in both, different granularity |
| Events | `Signal`: name-keyed, `Callable` targets, weak `ObjectID`, flags for deferred/one-shot/persist [godot] | C# `event`/`Action` + UnityEvent; no engine-level weak lifetime | Engine-level vs language-level |
| Data storage | Node properties | Components | Neither is an ECS |
| Determinism | Order within a priority bucket is tree order; `_process` is unordered w.r.t. physics in a stalling frame | **Explicitly not guaranteed**: "you can't rely on the order in which the same event function is invoked for different GameObjects" [unity] | Both leave gameplay order the developer's problem |

The lesson is **not** "copy one of them".  It is that both converged on a fixed
gameplay tick plus a variable render frame, and both leave ordering and
structure to the developer.  A framework that is explicit about both is
strictly better for a solo developer than either engine's implicit defaults.

### What each engine gets right

- **Godot**: the frame-phase split is documented and enforced by the loop
  ("`_process` … runs after the physics step in single-threaded games" [godot]);
  interpolation is a first-class concept with a documented fraction; signals
  cannot dangle because the engine tracks `ObjectID` and purges on free.
- **Unity**: the execution order is *documented as a diagram* and the docs
  explicitly list what is **not** guaranteed.  That honesty is the single most
  valuable thing to copy: write down the ordering contract and the
  non-contract.
- **Both**: a script's identity is an object on the heap, and lifetime is
  manual or GC's.  Milk Tea has neither a GC nor hidden allocation, so the
  framework must make lifetime explicit — which is a *feature* for a solo dev
  debugging at 2 a.m.

### What both get wrong for a solo indie

- **Hierarchy is a trap.** A scene tree is great for level editing and terrible
  for a 400-entity bullet spawner: every node is an allocation, a transform
  chain walk, and an entry in the draw sort.  Godot's own answer is
  `MultiMeshInstance2D` — i.e. leave the tree.
- **The editor is the product.** Both engines' value is overwhelmingly the
  editor.  A `std/` framework has no editor and should not pretend otherwise;
  it should make the *code* path excellent and let assets be data files.
- **Implicit order.** Unity documents that order is unspecified; Godot leaves
  `_process` unsynchronized with physics.  A solo dev debugging a one-frame
  flicker wants a defined order, not a documented non-guarantee.

## 2. What Milk Tea already ships

Measured from `std/` (0.26.2):

| Piece | Module | Size | Role in a framework |
| --- | --- | --- | --- |
| Generational handles | `std.entity` | 83 L | Entity identity with stale-handle rejection |
| Sparse component rows | `std.component_table` | 97 L | `ComponentTable[T]`: `set`/`get`/`has`/`remove`/`for_each`/`next_present` |
| Joins | `std.ecs` | 48 L | `join` / `join3` over present rows |
| Dense archetype | `std/archetype` | 73 L | `Archetype[T]` keyed by `Entity` |
| Sparse set | `std/sparse_set` | 176 L | `SparseSet[T]` for id→value with iteration |
| Input mapping | `std.input` | 211 L | `InputMap` actions → key/mouse/gamepad, plus `InputSnapshot` for deterministic tests |
| Audio mixer | `std.audio` | 117 L | `Mixer` with 32 voices / 8 buses, priority stealing |
| Timers | `std.timer` | 80 L | one-shot and repeating timers |
| Tween | `std.tween` | 373 L | scalar/vec2/vec3/vec4 with easing |
| Spatial index | `std.spatial` | 175 L | `SpatialGrid[T]` |
| Observer | `std.signal` | — | fixed 16-slot `Signal[Payload]` |
| Events | language | — | typed `event name[N](Payload)`, subscribe/emit, module-private `emit` |
| Rendering | `std.raylib` | 1,621 L | generated binding: texture/camera/draw/input/window |
| Immediate UI | `std.raygui` | 60 fns | panel/label/button/slider |
| Assets | `std.asset_pack`, `std.raylib.packed_assets` | 650+310 L | cooked MTAP pack → texture/wave/font/shader/music |
| Serialization | `std.serialize` | 92 L | `@[packed] @[serializable]` |
| Math | `std.raymath`, `std.linear_algebra`, `std.color` | — | `Vector2/3/4`, `Matrix`, colors |
| Hot reload | `std.hot_reload` | — | `Plugin` over `dynlib` |

That is enough that a framework is **composition, not new subsystems**.  The
gaps are all "glue": a frame loop contract, a draw list, a scene/screen model,
and lifetime rules.

The reference game (`projects/tetris`, 639 lines) already proves the shape
works: `interface ScreenState`, three `implements` structs, and a `main` loop
that calls `run_screen_frame[T implements ScreenState](screen: ref[T], …)`.
That is the framework's spine, hand-written.

## 3. The language decides the architecture

These constraints are not preferences; they are what compiles.  Every claim
below was measured (probes in §7).

1. **`ref[T]` cannot be stored or returned** (manual §13.4).  So a component
   table cannot hold `ref`; it holds values.  Fine — it already does.
2. **`proc` captures by value, and writes to a capture are silently discarded**
   (measured: a `proc` that does `counter += 1` leaves it 0).  So a `proc` is a
   *read-only* closure.  Any mutable callback must be a plain `fn` plus an
   explicit `ptr[State]` argument.
3. **Stateful listeners take `(ptr[State], fn(ptr[State], …))`** — the event
   system's documented 2-argument form.  This is the framework's callback
   currency; verified end to end (`tick.subscribe(ptr_of(c), on_tick)`).
4. **Interfaces require `implements` and the method's mutability must match.**
   A `function update()` in an interface cannot be satisfied by an
   `editable function update()`; the declaration must say `editable`.
   Measured: wrong mutability → `Title.update does not match interface Screen`.
5. **`dyn[I]` works as a local, parameter, return, and inside a *local* fixed
   array** — but **fails as a struct field or module-level storage**
   (`unknown type name '<module>_dyn'`, `mt_vtable_unknown`).  So a
   heterogeneous screen/behaviour list is a **local array of `dyn[I]`**, never
   a `Vec[dyn[I]]` field.  Verified working: `array[dyn[Screen], 2]`.
6. **`fn(...)` inside `Vec` fails C codegen**, but a struct field and a fixed
   `array[fn(...), N]` both work.  A system table is therefore a fixed array of
   `fn` in a struct — verified.
7. **Generic + interface constraint works**:
   `frame[T implements Screen](s: ref[T], dt: float)` dispatches statically.
   This is the zero-cost path and matches Tetris's `run_screen_frame`.
8. **`SoA[T, N]` works as a local, fails as a struct field.**  Structure-of-
   arrays cannot live in the world struct.
9. **A fixed array has no `len`.** `array[T, N].len` is rejected at `check`
   (it used to emit invalid C); the length is the compile-time `N`, so a
   framework should carry it as a `const` or convert with `a.as_span().len`
   when it genuinely needs a runtime value.
10. **`Vec.sort_by(comparator)` takes a `proc`,** which is read-only — fine for
    a comparator, and verified sorting a `Vec[DrawItem]`.
11. **No inheritance, no exceptions, no GC, no hidden allocation.**  Errors are
    `Result[T, E]` + `?` / `else:`; cleanup is `defer` + explicit `release()`.

Consequence: the framework's data model is **plain structs of values, static
typed tables, and fixed-capacity arrays**, with polymorphic escape hatches
restricted to locals.  That is a real constraint and it also removes a whole
class of engine complexity.

## 4. Recommended architecture

### 4.1 One explicit frame, two phases

Copy the phase split both engines agree on, and make the contract explicit
(the thing Unity documents and Godot enforces):

```
while not window_should_close():
    let frame_dt = clamp(get_frame_time(), 0.0, MAX_FRAME)
    accumulator += frame_dt
    ticks = 0
    while accumulator >= FIXED_DT and ticks < MAX_TICKS:
        step_game(FIXED_DT)        # deterministic; input latched, physics, gameplay
        accumulator -= FIXED_DT
        ticks += 1
    if ticks == MAX_TICKS: accumulator = 0.0    # drop the spiral of death
    let alpha = accumulator / FIXED_DT
    render(alpha)                  # variable; interpolate draw transforms
```

Contract to write down (and test):

- `step_game` sees **only latched input**; nothing reads the OS input inside it.
- `render` sees **only immutable state plus `alpha`**.
- Gameplay ordering is **the registration order of systems**, not tree order.
- `MAX_FRAME` clamp and `MAX_TICKS` cap are mandatory, not tunables: they are
  the difference between a hitch and a lockup.

Measured: the accumulator loop ticks 12 times for 10 frames of 20 ms at
60 Hz — i.e. it does what it says — **but only in `double`**.  With a `float`
accumulator the same loop ticks 11 times, because f32 is too coarse to hold
`1/60` and `0.020` exactly.  `std/app.mt` keeps the accumulator and the step in
`double` for this reason; §6c has the numbers.

### 4.2 World = a struct of typed tables, not a node tree

```mt
struct World:
    entities: ent.EntityAllocator
    positions: ct.ComponentTable[Pos]
    velocities: ct.ComponentTable[Vel]
    sprites: ct.ComponentTable[Sprite]
```

Systems are free functions over `ref[World]` or `fn` pointers in a fixed
array; per-entity work goes through `ecs.join` / `join3`.  Measured working
(spawn → join → mutate).

Why not a tree: Milk Tea has no GC, so a node tree means manual lifetime for
every node and a transform-chain walk per draw.  A typed table is one `Vec`
per component, contiguous, and `join` is a linear pass.  A solo 2D game rarely
has any genuinely hierarchical transforms — and where it does (a turret on a
tank), a `parent: Entity` field plus an explicit `world_transform()` pass is
both cheaper and easier to debug than an implicit chain.

Where a tree *is* right: UI (`raygui` is already immediate-mode, so the tree
is the call stack) and level authoring (that is data, §4.5).

### 4.3 Draw list: explicit, sorted, one place

Godot's 2D path is retained-mode with a CPU sort by `(CanvasLayer.layer,
z_index, y_sort, tree order)`, and batching breaks whenever that order churns
[godot `CanvasItem`].  Unity has `SortingLayer` + `order in layer` and warns
that dynamic batching is order-sensitive.

For a framework the explicit version is better:

```mt
struct DrawItem:
    sort_key: long   # packed (layer, depth, y) -- one comparable value
    texture: rl.Texture
    src: rl.Rectangle
    dst: rl.Rectangle
    tint: rl.Color
```

Collect during `render`, `sort_by` once, submit once.  Three consequences worth
designing for from the start:

- **The sort key must be total.**  `Vec.sort_by` is a Shell sort and is *not
  stable* (§7b B): equal keys can come back in any order, so a `z`-only
  comparator reorders overlapping sprites between frames.  Pack
  `(layer, depth, y)` into one `long` and compare that single value, so the
  ordering is fully determined without relying on sort stability.
- **Texture atlas first.** With one atlas the sort is by key only and the
  backend can batch trivially.  `std.asset_pack` + `stb_rect_pack` are already
  present, so an atlas is a build-step concern, not a runtime one.
- **`z` is a sort key, not a depth buffer.** Both engines draw 2D back-to-front
  with alpha blending; pretending otherwise produces the classic
  transparent-sprite-overdraw bug.

`Vec[DrawItem].sort_by(cmp)` measured working; the total-key comparator above is
what the measured instability requires.

### 4.4 Behaviours: two tiers, chosen by need

| Need | Mechanism | Cost |
| --- | --- | --- |
| Fixed set of screens/modes with different data | generic `fn f[T implements Screen](s: ref[T])` | zero; static dispatch |
| Heterogeneous list of behaviours | local `array[dyn[I], N]` + `adapt[I]` | one vtable indirection |
| Data-driven entity behaviour | component + system over the table | zero; the table *is* the dispatch |
| Observer on a game event | `event name[N](Payload)` + `(ptr[State], fn)` | fixed capacity, no allocation |

The rule: reach for `dyn` only for a **local** list whose length is known and
whose entries are constructed at one site (typical: the active screens).  It
cannot be stored, so it cannot leak into the world struct — which is exactly
the discipline you want.

### 4.5 Assets and levels are data, not code

`mtc assets` cooks a pack; `std.raylib.packed_assets` loads from it; the dev
path loads from a directory (`enter_asset_directory`).  Levels should be the
same: a serialized struct, not a scene graph.  `std.serialize` is POD-only,
which is a feature — a level that is `@[packed] @[serializable]` cannot smuggle
in behaviour.

Where an authored format is genuinely needed later (tilemaps, dialogue), the
existing `std.toml` / `std.json` + `std.parse` path is the natural one, and the
loader is a normal function returning `Result`.

### 4.6 Lifetime: `defer` is the whole story

No GC, no hidden cleanup.  Every framework type should follow the existing
`create()` / `release()` convention and every call site should `defer:
x.release()`.  The linter already reports `owning-release-leak` and
`owning-release-double`, so the discipline is machine-checked.

The one place this bites is the **frame loop**: anything created per frame
(e.g. a `Vec[DrawItem]`) must be created once and cleared, not re-created —
otherwise a solo dev ships an allocation storm that a flame graph blames on
the renderer.

### 4.7 Determinism and replay

`std.input.InputSnapshot` exists specifically for this: gameplay reads a
snapshot, never the OS.  Combined with the fixed tick, that makes a
recorded `InputSnapshot` sequence a replayable demo and a unit-testable game
loop — the single highest-leverage property for a solo dev, and something
neither engine gives you for free.

## 5. What NOT to build

Explicitly reject, with the reason:

- **An editor.** The value is in the code path; an editor is a second product.
  Ship data formats and a `mtc`-driven build step instead.
- **A scene graph with implicit transforms.** Table + explicit
  `parent: Entity` beats it here (§4.2).
- **A general query planner.** `ecs.join`/`join3` cover the shapes; a planner
  is speculative complexity (and `plan-status.md` already defers it).
- **Automatic hot reload of game state.** `std.hot_reload` reloads a shared
  library; state survives only if it is POD and explicitly handed over.
  Anything else is a lie.
- **An async-driven frame loop.** `Task[T]`/`await` is not a scheduler; the
  manual is explicit.  Async is for IO (asset loads), never for gameplay
  ordering.
- **Its own audio device layer.** `std.audio.Mixer` + a backend is the
  documented shape; miniaudio streaming is already blocked on toolchain
  linkage and is not a framework task.
- **ECS-with-dyn.** `dyn` cannot be stored (§3), so "polymorphic components"
  is not expressible; use a variant payload or a component per behaviour.

## 6. Sequenced path

**Game first, framework second.**  The order matters: a `run(step, draw)`
signature or a `DrawList` API designed before a game exists is a guess, and this
project has already paid for guesses (the `z`-only sort in §4.3 that the
instability invalidates).  Write one small complete game against the primitives
that already exist, then extract only what the game actually reached for.

The primitives are enough to start today: `entity`, `component_table`, `ecs`,
`input`, `audio`, `timer`, `spawn`/`despawn` by hand, and `rl.*` directly.

1. **A playable 2D game, no new `std` modules.**  Fixed timestep written inline
   in `main`, a `World` struct of tables, `rl.draw_texture_pro` called straight
   from the render pass, screens via the `ScreenState` pattern already proven in
   `projects/tetris`.  Acceptance: it builds, runs headless for N frames in CI,
   and is actually playable for a minute.  Everything the game needed but had to
   hand-roll is the framework's specification.
2. **Extract `std/render/draw_list.mt`.**  `DrawItem` with a packed `sort_key`
   (§4.3), `DrawList` (`clear`/`push`/`sort`/`submit`).  Only if the game has
   more than one draw site — if it draws in one place, a list is premature.
   *Validated by `projects/arena` (§6b): the list and the packed key are both
   needed, and the API the game wrote inline is the API to extract.*
3. **Extract `std/app.mt`.**  `FrameClock` and the `run(step, draw)` shell, with
   the signature the game already wrote twice.  If the game wrote it once, stop
   here — one use is not a pattern.  *Delivered (§6c): `FrameClock` only — neither
   game wanted a `run(step, draw)` shell, and both keep their own `main`.*
4. **Extract `std/world.mt`.**  The spawn/despawn/step bundle the game kept
   repeating.  `ComponentTable.reserve` is already there for the pass boundary.
   *Still not justified (§6c): the bundle stayed a local struct in both games.*
5. **`std/screen.mt`.**  Promote `ScreenState` only when a second game or the
   existing Tetris can share it without contortion.  *Still unvalidated after
   three games (§6c, §6d): each is single-mode.*

Stopping rule: a step that the game did not actually need is not taken.  A
framework with three modules a game uses beats six it does not.

Each extracted module is testable on its own; none needs a new subsystem.

### 6a. Step 1 delivered — `projects/bounce`

`projects/bounce` is that game: a complete brick-breaker written with **no
framework modules**, and the `bounce_smoke` gate builds it and runs it headless
twice (120 frames to prove it starts and draws, 1800 frames to prove the
simulation advances — it fails if no brick was reached).

What it had to hand-roll, which is now the specification for extraction:

- **The frame clock** — an accumulator + `MAX_TICKS` clamp + "drop the backlog"
  rule, about 20 lines, written once in `main`.
- **Draw calls** — bricks, paddle, ball and HUD are drawn from three separate
  loops with no shared sort.  Nothing in the game needed a sorted list, because
  the draw order is fixed by layer (`bricks`, then ball, then paddle, then HUD).
  **Consequence: step 2 (`DrawList`) is not yet justified** — one draw site with
  static layering is not a pattern.  It becomes justified when sprites
  interleave by depth (a y-sorted scene), which this game does not have.
- **Spawn/despawn** — `spawn_box` is a four-line helper over
  `EntityAllocator.spawn` + two `ComponentTable.set` calls.  `despawn` was never
  needed: a destroyed brick is just `bricks.remove`, and the entity stays
  allocated.  **Consequence: step 4 (`World`) is a thin bundle, not a subsystem**
  — and it should probably own the reserve-the-working-set call, since that is
  the one thing every pass must remember.
- **Screens** — this game has none (single mode).  **Consequence: step 5
  (`ScreenState`) stays unvalidated** until a second screen exists.

Two language details the game had to work around, recorded so they are not
rediscovered:

- `str` has no `as_cstr()` method (`as_cstr` belongs to `str_buffer[N]`, manual
  §8).  The conversion at a C boundary is the parameter's `str as cstr`
  declaration: `draw_text(hud)` works.  `hud.as_cstr()` was previously accepted
  by `check` and then failed at `build` with `implicit declaration of function
  '<module>_mt_as_cstr'`; the `str` member check now reports
  `unknown method str.as_cstr` at the member position, matching the rule a
  struct already had.  `extending str:` methods still require `import std.str`,
  like any module method.
- A line may only break **after** a binary operator (manual §2.1); starting a
  physical line with `and` is a deliberate hard error.  The collision condition
  in the game was written the illegal way and was split into named `let`
  bindings — the correct style, not a workaround for a bug.

Bug this game had, found by the smoke: `reset_ball` initially wrote to entity
index 0, which is the *player* — the ball was never spawned as its own entity,
so the two aliased and nothing moved.  The 1800-frame assertion caught it; a
"does it start" smoke alone would not have.

### 6b. Second game — `projects/arena`, and the draw list justified

`bounce` could not settle whether a sorted draw list earns its place, because its
draw order is static.  `projects/arena` is a top-down shooter with **overlapping
actors that must interleave by `y`**, so the question is answerable: the list is
rebuilt, re-sorted and walked every frame, and the `arena_smoke` gate runs it
headless twice (120 and 1800 frames).

**The draw list is justified — with the packed key, and only because of it.**
What the game actually needed beyond `bounce`:

- **One list, one sort per frame.**  Actors are collected from three tables
  (`enemies`, the player, `bullets`) into a `Vec[DrawItem]`, sorted once, then
  walked.  `bounce`'s three independent draw loops cannot express depth order.
- **A total key, not a comparator on one field.**  `sort_key` packs
  `(layer << 40) | quantize(y)`.  This is the §4.3 amendment in practice: a
  `y`-only comparator passes a "does it run" smoke and still gets the order
  wrong when two actors share a `y`, because `Vec.sort_by` is unstable (§7b B).
- **The layer half has to be exercised.**  The HUD is pushed into the same list
  on a higher layer rather than drawn outside it.  Drawing it afterwards would
  leave the layer bits untested — which is exactly the mistake `bounce` made in
  the other direction (no list at all).
- **A sort invariant is cheap and it is the real test.**  `draw_list_ordered`
  asserts every key is `>=` its predecessor; `last_is_hud` asserts the HUD sorts
  last.  Both run in the 1800-frame smoke.  Reversing the comparator makes the
  gate fail, and so does dropping the score increment in the collision pass.
- **Attract mode is an explicit mode, not inferred input.**  The smoke needs the
  player to shoot, and a headless run has no keyboard or mouse.  The first
  attempt inferred "no mouse is aimed" from `get_mouse_position() == (0, 0)`;
  that passed locally and **failed on CI**, because a hidden window's reported
  mouse position differs between X servers.  It is now a `World.demo` flag set
  from `MT_ARENA_SMOKE_FRAMES`, and the gate is deterministic (8/8 local runs
  plus 3/3 under a 1024x768 X screen).  This is the general lesson, not a
  one-off: a test path must be selected by an explicit switch, never by
  inspecting ambient input state.
- **Valgrind is clean at the app level.**  A headless run reports two memcheck
  "errors", both from the NVIDIA EGL driver during window init (`posix_memalign`
  / `realloc` with size 0 in `libnvidia-eglcore`, reached through
  `loadEGLExternalPlatform`).  `bounce` reports the same class.  There are no
  `Invalid read`/`Invalid write`/uninitialised-value errors in game code, so the
  debug profile's zeroing pass does not hide a real lifetime bug here.

What the game did **not** need, which keeps §6 honest:

- **No `ScreenState`.**  Still one mode.  Step 5 stays unvalidated by design.
- **No `World` extraction.**  `spawn_circle` is four lines; `remove_actor` is six
  `remove` calls.  The one thing worth centralising is still the `reserve` call.
- **No interpolation.**  The fixed tick is 1/60 and the render frame matches it
  in a headless run, so `alpha` blending was never observable.  It remains
  unproven rather than wrong.

Two things this game found in the toolchain, both now fixed:

- **`str` accepted any member.**  `check_member` returned `ty_error` for an
  unknown `str` member without reporting it, so `s.as_cstr()` (a `str_buffer`
  method, §8) passed `check` and failed at `build` as an implicit C declaration.
  `str` now resolves through the same `extending str:` lookup a struct uses and
  reports `unknown method str.<name>`.  Real methods still require
  `import std.str`, like any module method.  Pinned by
  `test/mt/diagnostics/str_unknown_method.mt` and
  `module_loader_test.test_unknown_str_method_is_flagged` (which previously
  asserted the permissive behaviour).
- **A leading binary operator is a deliberate hard error** (§2.1), so the
  collision condition had to be split into named bindings.  Correct style, not a
  bug — recorded because the first draft of this game made the mistake.

### 6c. Steps 3 and 4 extracted — `std/app.mt` and `std/render/draw_list.mt`

Both modules are now in `std/`.  The clock has three users; the draw list has
two (`arena`, `collect`) — see §E for why `bounce` keeps its own draw loops.
The extraction was a lift, not a redesign: the API is the one the games had already written, which is
what the game-first order was for.

`std/app.mt` — **`FrameClock`** (`create`/`begin_frame`/`next_tick`/`alpha`),
plus `MAX_FRAME_DT` and `MAX_TICKS_PER_FRAME`.  There is deliberately no standalone clamp helper: `begin_frame` is the only place the guard is needed, and a second entry point would be an unused second API (the stopping rule applies inside a module too).

`std/render/draw_list.mt` — **`DrawList`** (`create`/`clear`/`push`/`sort`/
`next`/`current`/`len`/`is_ordered`), `DrawItem`, `key(layer, y)` and
`layer_of(item)`.

Two API decisions were forced by the extraction, and both are recorded because
they are the kind of thing a second game would otherwise get wrong:

**The guards are constants, not constructor parameters.**  `MAX_FRAME_DT` (0.25 s)
and `MAX_TICKS_PER_FRAME` (5) are module constants.  Only `fixed_dt` is a
parameter.  §4.1 calls the clamp and the cap mandatory rather than tunable, and a
parameter is an invitation to pass a larger number — which is exactly the
"spiral of death" the cap exists to prevent.  Neither game had a clamp before
this: both fed `get_frame_time()` straight into the accumulator.

**`layer_of(item)` is a free function, not a method.**  It is a property of the
key, not of a particular list.  It also means callers never shift the key
themselves, so the bit layout stays the module's business — arena's HUD test
went from `sort_key >> KEY_SHIFT == LAYER_HUD` to `dl.layer_of(d) == LAYER_HUD`,
and the `KEY_SHIFT` constant disappeared from the game.

#### The precision trap this exposed

`float` in Milk Tea is **f32**; `double` is f64.  Every game so far kept the
accumulator in `float`, and that silently loses time.  Measured, at a 1/60 step
with 20 ms frames:

| Accumulator | 10-frame run (expect 12) | 3,600-frame run (expect 4,320) |
| --- | --- | --- |
| `float` (f32) | **11** | **4,319** |
| `double` (f64) | 12 | 4,320 |

Two independent f32 losses compound here.  `f32(0.020)` is 0.01999999955…, which
is short of the time it claims to be; and `f32(1/60)` is 0.0166666675…, which is
*longer* than 1/60, so six steps need slightly more than 0.1 s.  The drift is
bounded rather than compounding — it stays at one lost tick whether the run is
one minute or 24 — but it is a whole tick of game time per hour for no reason.

`FrameClock` therefore keeps `fixed_dt` and `accumulator` in `double`, and
`begin_frame` takes a `double`.  A `float` parameter would quantize the input
before it ever reached the accumulator, which is the same bug with a smaller
blast radius.  Callers widen their timer reading:
`double<-rl.get_frame_time()`.

`alpha` is still returned as `float` — the interpolation fraction is a rendering
quantity and needs no more.  It measures accurately in f32 (probe: 0.001 s at
60 Hz gives alpha 0.06 to 3 decimal places).

Pinned by `test/mt/app_test.mt`, including a 3,600-frame case that asserts
exactly 4,320 ticks.  Reverting the fields to `float` fails three of those tests,
so the trap cannot be reintroduced silently.

### 6d. Third game — `projects/collect`, and the compiler bug it exposed

`bounce` had static draw order; `arena` had depth but untextured primitives.
Both read raylib input directly, both drew once per tick, and neither touched a
texture — so `std.input`, textured drawing and `std.app`'s `alpha` were all
documented but unexercised.  `projects/collect` exercises all three:

- **Textures.**  Two generated sprites uploaded once and drawn with
  `draw_texture_pro`, scaled to the entity's logical size so art size and entity
  size stay independent.
- **`std.input`.**  `latch_input` is the only place the game reads the OS; the
  simulation sees an `InputSnapshot` and asks `InputMap.check_digital_snapshot`.
  That is the §4.1 contract ("step sees only latched input"), which had no test
  until now.
- **Uncapped render.**  The window runs at 144 fps over a 60 Hz tick, so
  `alpha()` is real and the player is drawn interpolated between the previous
  and current tick positions.  `alpha` is no longer unproven (§6c).

Adding it changed `DrawItem`: the payload gained an optional `texture`, because
a list that can only push `(x, y, size, tint)` cannot draw a sprite.  A
zero-width texture still means "filled primitive", so `arena` is unchanged, and
`has_texture` holds the convention in one place.

#### The compiler defect this exposed

Passing a foreign function as a **value** — `check_digital(id, rl.is_key_down,
…)`, the natural way to use `InputMap` — emitted the Milk Tea name into the C:

```c
/* before */ check_digital(map, jump, rl.is_key_down, ...)   /* 'rl' undeclared */
/* after  */ check_digital(map, jump, IsKeyDown, ...)
```

`check` accepted the program; only `build` failed, in generated code.  Two
independent causes, both fixed:

1. **The C name.**  `lower_identifier_call` resolves foreign/external callees
   through `ctx.foreign_map`/`ctx.extern_map`, but a *value* reference went
   through `lower_identifier_expr`, which had no such lookup and fell back to
   the source name.  A module-qualified member (`rl.is_key_down`) had the same
   hole in `lower_member_access`.
2. **The type.**  `try_imported_member` only consulted `value_types`, so a
   function member typed as `ty_error`; a `let f = rl.is_key_down` lowered to a
   `void` C local.  It now returns the callable's `fn(...)` type, the same shape
   a local function reference already got.

Pinned by `test/mt/foreign_fn_value_test.mt` (callback argument, typed local,
array element).  The pre-fix compiler fails it with `'rl' undeclared`, so the
regression cannot come back silently.

One related limit is **not** fixed, and is a binding issue rather than a
compiler one: `IsKeyDown` takes `KeyboardKey` while `InputMap`'s callback type
declares `int`, so an untyped `let f = rl.is_key_down` builds with
`-Wincompatible-pointer-types`.  Binding the local to `fn(code: int) -> bool`
works, which is what the game does.

### 6e. The composition spine and the showcase — phases 1–3 delivered

The plan in `~/.commandcode/plans/archive/2d-framework-feature-packed.md` replaced
"extract only what two games needed" with a feature-packed target, and the audit
behind it found the real gap was **composition, not module count**: `std/`
already shipped tween, raygui, audio, A* pathfinding, atlasing primitives and
POD serialization that **zero games used**, while ~63% of the three games'
1,422 lines was hand-rolled scaffolding.

**Delivered.**

| Module | What it fixes |
| --- | --- |
| `std/ecs.mt` cursor queries | `Query1/2/3` + `Row1/2/3`. `join` is callback-only and cannot `break`, which is why all three games hand-rolled the `next_present` loop (14 copies). A cursor is that loop once, and hands back typed row accessors so a pass needs no `unsafe: read` per field. |
| `std/world.mt` | The allocator + frame counter every game wrote. Owns nothing else: 11 of 19 `World` fields across the three games belong to one game, so a generic `World[T...]` would be a 19-field union. |
| `std/app.mt` `AppConfig`/`run` | The smoke harness (`MT_SMOKE_FRAMES`, the env parse, the frame-delta branch, the exit code) moves out of gameplay files. |
| `std/screen.mt` | `ScreenState` + `Stack` + `Transition`, adopted from `projects/tetris` and never used by the 2D games. The stack is a caller-local array because `dyn` cannot be stored. |
| `std/render/atlas.mt` | Runtime name→rect, plus the sheet slicer `std/` lacked. |
| `std/render/sprite.mt` | `Clip` + `Animator`; there was no sprite animation at all. |
| `std/render/camera.mt` | Follow with deadzone, smoothing, bounds clamp, deterministic shake, `visible_rect` for culling. |
| `std/render/particles.mt` | Fixed-capacity pool that rides the draw list, with a local LCG so a burst is reproducible. |
| `std/tween.mt` | `with_delay`/`with_repeat`/`with_yoyo`; a tween could previously only play once. |
| `DrawItem` | Gains `src`/`rotation`/`origin` — the list could draw a texture but never a *frame* of one. |

**`projects/showcase` is the acceptance test**: it uses every module above, and
`showcase_smoke` fails when gem collection is disabled, so an unused phase would
be caught.

#### Four compiler defects the work found

Each was the same class: `check` accepted the program, and the failure surfaced
in the generated C.

1. **`.with(...)` on a re-exported imported type.** `rl.Rectangle` is
   `type Rectangle = c.Rectangle`; `lower_with_call` looked the struct up by the
   alias's own name and found nothing. Now follows the alias, then falls back to
   a whole-program field search.
2. **`return this` in an `editable` method** emitted `T*` where `T` was
   declared. The receiver keeps its base type with `pointer = some(true)`, so the
   IR type cannot reveal the indirection; the return now derefs.
3. **An unspecialized generic function as a value** is illegal (manual §13.7) but
   was accepted, emitting a bare name into the C. Now diagnosed.
4. **`ComponentTable.release` left `live_count` stale**, so `count()` reported
   rows that no longer existed.

`std/world.mt`'s first design used a type-erased release thunk — which depends on
defect 3's illegal construct — and was simplified once the diagnostic exposed it.

### 6f. Phases 4 and 5 — content and presentation

**Phase 4 — world content.**  `std/render/tilemap.mt` (`Layer`: dense id grid,
`at`/`set`/`is_solid`, tile-derived collision, and `append_visible`, which pushes
only the tiles in a camera view — a map's draw cost has to scale with the screen,
not the map).  `std/world/level.mt`: versioned, checksummed, atomic saves over
`std.serialize` + `std.fs`.  The ingredients existed but no subsystem did, so
every game would have re-derived the three things easy to get wrong: a format
version (a mismatch is a typed error, not a read into the wrong struct), a
temp-file-then-rename write (a partial write never replaces a good save), and an
FNV-1a checksum (corruption is reported, not unpacked into the game).
`projects/showcase` now builds its level with the tilemap instead of an inline
`array[int, 1200]`.

**Phase 5 — presentation.**  `std/render/text.mt` (wrap, alignment, drop shadow,
`format_time`, `format_count`) and `std/render/ui.mt` (a `Rect` alias of
`rl.Rectangle`, nine-point `anchor`, `centered`/`below`/`inset`/`column`/`row`,
`draw_panel`, `draw_dim`).  The shipped games hard-coded `(10, 10)` for a HUD and
`(236, 210)`/`(300, 210)` to centre a message, and printed a timer as a raw
float.  `raygui` stays the widget layer; this is layout only.
`std/raylib/debug_console.mt` gained caller lines and the pause contract
(`ticks_this_frame`: a paused frame runs zero fixed ticks, a step runs exactly
one and is consumed), which is what makes a 60 Hz game debuggable.

#### The plan's headline metric, closed

The audit's table measured hand-rolled `next_present` walks per game (2, 8, 4) and
named `ecs.join`'s callback-only, no-early-exit design as the reason.  Cursor
queries fixed that, and all four games are now converted — **zero** remain:

| Game | `next_present` before | after |
| --- | --- | --- |
| bounce | 2 | 0 |
| arena | 8 | 0 |
| collect | 4 | 0 |
| showcase | — | 0 |

Bounce is the case that shows what the old shape cost: its collision test probed
`for_each` into two module globals, then re-walked to find what it had recorded,
because a callback cannot `break`.  One `Query3` cursor replaced both passes.

#### What the plan asked for and did not get

The five phases landed, but four items on the plan's own API list were never
built, and two were built and then not adopted.  Recording them here rather than
letting the plan read as fully satisfied:

| Plan item | Outcome |
| --- | --- |
| `TweenSeq` (chain tweens) | not built — `Tween.with_delay`/`with_repeat`/`with_yoyo` cover the cases a game reached for |
| `World.destroyed_count()` | not built — nothing needed the observability it promised |
| `migrate_*` version hook | not built — a version mismatch returns `version_mismatch`; the hook exists only as a comment, so an old save is *rejected*, not upgraded |
| save-slot API | not built — `level.save`/`level.load` take one path |
| `std/render/transition.mt` | not built — transitions live in `std/screen.mt` (`TransitionKind`: fade_black, fade_white, wipe_left, wipe_down) |
| `Tilemap.collision_rects()` | replaced by `is_solid`/`can_stand`/`can_stand_against` predicates — a different shape, and the one the showcase actually calls |
| **`app.run`** | **built, zero callers.** All four games still write `while not window_should_close()` themselves, so the loop duplication the plan set out to remove is still there.  This is the plan's own `std.tween` failure mode. |
| **raygui widgets** | **zero game callers.** The plan endorsed raygui as "the widget layer"; the UI work came out as layout helpers (`anchor`, `centered`, `column`/`row`) and no game draws a widget. |

The last two are the ones worth acting on: a module with no caller occupies a line
in the plan and buys nothing, which is the exact rule §6 exists to enforce.  Later
parity waves closed four of these rows: `std/app` is adopted by `bounce` (wave 0),
raygui has a caller through `std/render/menu` (wave 4), and `std/world/level`
gained save slots plus `load_slot_migrated` (wave 6).

#### The Phase 5 gate, item by item

The plan asked for four gates; all four now exist and all four are load-bearing
(each was verified by sabotaging the feature it covers):

| Gate | Where | Sabotage that proves it |
| --- | --- | --- |
| text wrap | `test/mt/text_ui_test.mt` | — |
| anchors at two screen sizes | `test/mt/text_ui_test.mt` | breaking the vertical centre fails two cases |
| audio voice stealing | `test/mt/audio_mixer_test.mt` | exhausts `VOICE_CAPACITY`, then checks the stolen slot is the low-priority one |
| pause/step determinism | `test/mt/text_ui_test.mt` | a paused frame runs zero ticks; a step runs exactly one and is consumed |
| music crossfade | `test/mt/music_test.mt` | an equal-power curve (both tracks quiet mid-fade) fails the sum-to-one case |

The crossfade's invariant is worth stating: the two gains sum to exactly one at
every point in a transition, so the total level never changes.  A curve that dips
is audible as a hole; one that swells clips.  Equal-power is the usual advice for
*correlated* material, and game tracks are not — the comment records the choice.

The plan's "focus/pause menu pattern" is `std/screen.mt`, which the showcase
already drives with a title/play/game-over stack and fade transitions; there is
no separate focus concept because a menu here is a screen, not a widget tree.

#### Four gates that never ran

Routing the game gates into `tools/gates.sh` exposed that four of them —
`tetris_smoke`, `packed_assets_smoke`, `hot_reload_smoke`, `audio_bank_smoke` —
were *defined* but absent from `gate_cmd`'s dispatch, so they fell through to the
`*) echo "true"` default: they printed their label, executed nothing, and
reported success.  A gate that silently does nothing is worse than no gate, since
it occupies a line in the plan and buys no coverage.

Routing them found two real environment couplings that the vacuous pass had
hidden:

- **`tetris_smoke`** exits 105 on a runner because tetris loads a sound at startup
  and correctly refuses to run without an audio device.  The game is right; the
  gate assumed hardware.  Its `audio_bank_smoke` and `ecs_audio_assets_smoke`
  siblings had the same exposure, so all three now share one
  `gates_audio_unavailable` predicate and report `skipped`, loudly.
- **`packed_assets_smoke`** read its font from
  `third_party/imgui-upstream/…/DroidSans.ttf`.  `imgui` is not in
  `config/upstream_versions.yml`, so `mtc toolchain bootstrap` never fetches it:
  a stale local tree passes and CI cannot.  It now uses a tracked font, verified
  by moving the vendor tree aside and re-running.

#### Three language rules this phase broke, and one it found

Writing the debug overlay hit three rules the hard way, each caught at `check`:

- `editable` is a *method* modifier.  On a free function it is a parse error.
- `out` and `flags` are reserved and cannot name a binding.
- **A `##` comment is not inert.**  A `f"..."` written inside one is still lexed
  as a format string, which then swallows the rest of the file until the next
  quote — the error points at an unrelated later declaration.

#### What the extraction confirmed about the stopping rule

- **`World` (step 4) is still not justified**, but the margin is now narrow
  enough to state precisely.  Every game has a local `World`; four fields are
  common to all three (`entities`, `positions`, `player`, `state`), four to two
  (`draw`, `frame`, `demo`, `velocities`), and **eleven belong to one game only**
  (`bounce`: `bricks`, `colliders`, `ball`; `arena`: `circles`, `bullets`,
  `enemies`, `players`; `collect`: `gems`, `sprites`, `previous`, `textures`).
  A shared struct today would be the union of 19 fields where any one game uses
  10–12 — a 40% dead-field tax plus a generic parameter for every component
  type.  What *is* shared is the four-line body of `create`
  (`EntityAllocator.create` + `reserve` per table), which `DrawList.create(capacity)`
  already covers for the case that mattered.  If a fourth game lands with the
  same four core fields and the same `create`, the shared part will be a small
  `Core` struct rather than a parameterised `World`.
- **`ScreenState` (step 5) is still unvalidated.**  All three games are
  single-mode: a round ends and the process exits, so nothing has needed a
  screen switch.  This is the one step now waiting on a *game* rather than on an
  API decision.
- **`alpha` is now used.**  `projects/collect` (§6d) renders at 144 fps over a
  60 Hz tick and interpolates the player, so the fraction is exercised, not just
  exposed.

### 6g. The parity program — waves and the defects they found

The decision record for the 2D API is
[game-api-parity.md](./game-api-parity.md) (ADR-001 fixes the scope: runtime API
only, no editor, no platform export).  This section records what the first
execution pass closed and, more usefully, what it broke open.

**Scope closed in this pass.**  Every item below is built and gated; the three
adoption-debt modules now have showcase callers through Phase E, and the table
records them:

| Wave | Module | Closes | Caller |
| --- | --- | --- | --- |
| 0 | `std/app` contract, `std/input` edges | `app.run` had no callers; no `just_pressed` | bounce |
| 1 | `std/collide` | four hand-rolled collision tests | bounce, arena, collect |
| 2 | `std/render/viewport` | every game baked `WINDOW_WIDTH` into bounds | showcase (every screen; Phase E) |
| 3 | `DrawItem` pair / `nine_slice` | items were forced square; panels could not scale | submit: showcase, collect; `nine_slice`: showcase settings panel (Phase E) |
| 4 | `std/render/menu` | no pause menu anywhere; raygui had no caller | showcase |
| 5 | `std/motion/path` | no patrols/platforms; `path_start` analogue | showcase |
| 6 | `std/world/level` slots + migration | a version header with no upgrade path | showcase |
| 7 | `std/render/text` | no outline, no markup, no measured block | showcase settings heading/help/hint (Phase E) |
| 8 | `std/timer` | hand-rolled countdowns losing their remainder | arena |

**Four defects the work found, all one class: `check` accepted what the C
rejected, or accepted a value that was silently inert.**

1. An **imported Milk Tea function used as a value** emitted its source name
   (`app.latch_input` in the C).  The 0.26 line fixed this for *foreign*
   functions; this is the layer above.
2. A **qualified type name that resolved to nothing** was silent, so the value
   typed as `void *` and the C failed at the *call* site instead of the typo.
   Narrowly reported: a declared import whose module is bound, plus an alias that
   names no import in fully-resolved mode.  Reflection meta-variables and
   same-package private types stay silent because both are real constructs.
3. A **qualified constant in type-argument position**
   (`array[b2.Vec2, b2.B2_MAX_POLYGON_VERTICES]`) had to be excluded from (2).
4. **The showcase's tilemap was inert.**  `tiles` was initialised
   `zero[array[int, 1200]]` into a `tilemap.Layer` field: a zeroed struct, so
   `fill`/`set` were no-ops, no wall was drawn, `can_stand` always passed and
   `Layer.release` never ran.  The Phase-4 acceptance test had been testing
   nothing for two phases.

**Three more found by the new modules' own tests, before shipping.**

- `collide.move_and_collide` tested only the destination, so a fast body tunnelled
  through a thin wall — the case its doc claimed to handle.  Now swept per axis.
- `collide.move_circle`'s centre-inside-the-box branch under-resolved by the
  distance already inside, leaving the body embedded.
- `motion/path`'s follower reflected a long step only once (leaving `t` outside
  `[0,1]`), and exact arrival never triggered the end behaviour.

The pattern is the same every time: the *tests* found it, not the smokes.  That is
the argument for pinning arithmetic at the module boundary rather than trusting a
headless run to notice.

### A note on the parity target

`game-api-parity.md` §2 is the measured scorecard and §4 the gap register.  Two
things it makes explicit that the earlier §§6e–6f left implicit:

- **A module with no caller is a bug in the plan.**  `std/tween` and `app.run` both
  shipped unused; the parity record makes "caller + sabotage gate + unit test" the
  acceptance rule (ADR-002).
- **The remaining gaps cluster.**  The first pass closed physics integration
  (A1), content data (B1–B4), presentation (C1–C4), systems (D1–D3), and Phase E
  adopted the three modules that were still waiting for a game caller
  (`viewport`, `nine_slice`, the `text` wrappers), each with a sabotage-checked
  gate (39–43).  The AI-helper row is resolved by the showcase guard
  (`fsm`/`blackboard`/`steering`, gate 44); the unused `goap`, `htn` and
  `behavior_tree` were pruned.  What remains is the second-game condition on the
  Strong rows; rendering breadth is not the problem, and the tick/snapshot
  contracts are settled.

## 7. Measured constraints (probes)

All compiled and run with the release compiler on Linux x86-64.
`CHECK`/`BUILD`/`RUN` are exit codes.

| Probe | Result | Meaning |
| --- | --- | --- |
| `array[fn(...), N]` field, call through a **local binding** | BUILD 0, RUN 0 | system tables work |
| `array[fn(...), N]` **indexed call** `fns[0](x)` | BUILD 0, RUN 0 | system tables dispatch directly (§7a) |
| `Vec[fn(...)]` | BUILD 1 | use a fixed array (§3.6) |
| `array[dyn[I], N]` local, `adapt` + dispatch | BUILD 0, RUN 0 | heterogeneous list works |
| `dyn[I]` struct field | BUILD 1 | cannot store `dyn` |
| `struct S implements I` with mismatched mutability | CHECK 1 | interface mutability must match |
| `fn f[T implements I](s: ref[T])` | BUILD 0, RUN 0 | static dispatch works |
| `array[T, N].len` | **CHECK 1** | rejected with a diagnostic (§7a) |
| `a.as_span().len` | BUILD 0, RUN 0 | the working length idiom |
| accumulator fixed-step loop | RUN 0 (12 ticks / 10×20 ms) | §4.1 contract holds |
| `tick.subscribe(ptr_of(c), on_tick)` stateful event | BUILD 0, RUN 0 | event currency works |
| `proc` writing a capture | RUN 10 (counter stayed 0) | `proc` is read-only (§3.2) |
| `Vec[DrawItem].sort_by(cmp)` | BUILD 0, RUN 0 | draw-list sort works |
| `World` struct of `EntityAllocator` + 3 tables + `ecs.join` | BUILD 0, RUN 0 | §4.2 works |

Two compiler defects were found by these probes and have since been fixed
(see *Defects fixed* below).  The table records the behaviour this design
relies on today.

## 7a. Defects fixed

Both were found by the probes in §7 and fixed at their root.

1. **A call through an indexed `array[fn(...)]` element did not lower.**
   `fns[0](x)` lowered to an empty statement; the generated C then failed to
   compile.  Four separate causes, each fixed:

   - The parser treated `fns[0](…)` as a *type specialization* because the
     speculative type-argument parse accepts an integer literal as a type
     argument.  A bracket whose first token is an integer literal is now always
     an index (`parser/expressions.mt`).
   - `calls.mt` fell back to `expr_zero_init(void)` for a non-proc
     index callee.  It now routes an `fn`-typed element through the same
     callee-expression path a `let f = fns[i]` local takes.
   - The analyzer returned `ty_error` for a call whose callee is not an
     identifier.  It now types such a call from the callee's own
     `fn` signature.
   - The codegen helper-collection walk did not descend into a
     `call_indirect` callee, so the bounds-check helper was called but never
     emitted (`c_backend.mt`).

   Pinned by `test/mt/indexed_fn_call_test.mt` (dispatch, arguments, return
   value, and a loop over the table).

2. **`array[T, N].len` emitted `a.len` verbatim**, producing a C error instead
   of a diagnostic.  The analyzer now reports
   `array has no member 'len': a fixed array's length is its compile-time N;
   use \`as_span().len\`` at the member position
   (`semantic/analyzer.mt`, `semantic/diagnostics.mt`).  A fixed array has no
   members of its own, so this is the consistent rule rather than a special
   case.  Pinned by `test/mt/diagnostics/array_len.mt`.

## 7b. Review findings (design vs. what `std/` actually does)

The design above was written from the language.  Reviewing it against the
shipped `std/` code found four places where the design assumed behaviour the
code does not provide.  Two are design-document errors, and two were real
defects in `std/` — both now fixed.

### A. `ComponentTable.get()` returns a pointer that `set()` invalidates — **fixed**

This is the important one.  `get` returns `ptr[T]` into `values`, a `Vec[T]`;
`set` pushes, and `Vec.push` grows through `heap.resize`, i.e. `realloc`.  Any
pointer obtained before a growth is freed.

```mt
let p = t.get(0) else: return 1     # pointer into the Vec
t.set(500, value)                   # grows the Vec -> p is dangling
unsafe: read(p).x                   # use-after-free
```

Measured with valgrind (`Invalid read of size 4 … block free'd` in
`Vec_reserve` ← `ComponentTable_set`) and observable without a tool: the
re-read value is stale (rc 7 in the probe).

Why it matters for the framework: §4.2 recommends a `World` of component
tables, and the natural system shape is "read a component, spawn/reparent in
the same pass".  That pattern is exactly the one that dangles.  `ecs.join`
itself is safe — its pointers live only for the callback — so the hazard is
specifically *holding* a pointer across a `set`.

The design must say one of:

- **Document the rule** (cheapest): a `get` pointer is valid only until the
  next `set`/`remove` on that table.  Copy the value out, or re-`get` after a
  mutation.  This is the C-style contract the language already assumes
  elsewhere.
- **Make the contract checkable**: add `ComponentTable.reserve(n)` and have the
  framework reserve up front for the entity cap.  That removes the *common*
  case (spawn during iteration) without changing types.
- **Change the return type** to a value copy (`Option[T]`) — correct but costly
  for large components, and it would rewrite every `for_each`/`join` body.

Recommendation, and what shipped: the rule is documented in
`std/component_table.mt`'s own doc comment — that is what a user reads at the
call site — and `ComponentTable.reserve(capacity)` was added so a pass can size
the table up front and make growth (and so the hazard) unlikely.  `ptr[T]` was
kept: a per-frame pass is short, and copying every component per frame is a
real cost.  Pinned by `test/mt/component_table_test.mt`, which fails without
the reserve.

### B. `Vec.sort_by` is unstable, so `z`-only draw sorting cannot preserve order

§4.3 proposes sorting `DrawItem` by `z` and notes `sort_y` "for y-sort ties".
`sort_by` is a Shell sort (`std/vec.mt:405`) and is **not stable**.  Measured:
five items with `z = 1, 1, 0, 1, 1` come back with the equal-`z` items out of
insertion order (first inversion at output position 2).  A list whose keys are
*all* equal happens to keep its order, which makes the defect easy to miss —
it needs an interleaved lower key to surface.

Two consequences:

- Equal-`z` sprites may reorder between frames whenever the collection order
  varies, which shows up as flicker or z-fighting on overlapping sprites.
- A "tie-break on `sort_y`" only works if the comparator *compares* `sort_y` —
  the sort will not do it implicitly.

Fix in the design (**applied** — §4.3 now carries it): make the sort key total —
pack `(layer, depth, y)` into one `long` and compare that single value — and
state that stability is not assumed.  A packed key is also cheaper than a
three-way branch in the comparator and is what a batching renderer wants anyway.

### C. `InputSnapshot` had no analog axes or pointer position — **fixed**

§4.7 leans on `InputSnapshot` for deterministic replay.  The shipped struct was
`keys: array[bool, 512]`, `mouse_buttons: array[bool, 8]`,
`gamepads: array[array[bool, 32], 4]` — all digital.  A 2D game needs, at
minimum, a pointer position and a stick/throttle axis; neither was
representable, so **replay was not actually achievable** with the type as it
stood.

Fixed in `std/input.mt`: `InputSnapshot` now also carries `pointer: vec2` and
`axes: array[array[float, 8], 4]`, with `set_pointer`/`pointer_position` and
`set_axis`/`axis_value` (out-of-range device or axis is a no-op, matching the
digital setters).  `GAMEPAD_AXIS_CAPACITY` names the axis count.  Pinned by
`test/mt/input_state_test.mt`.

§4.7's claim now holds; before this change it did not.

### D. What the review confirmed as sound

Worth stating, so the correct parts are not re-litigated:

- **The frame contract (§4.1).** The accumulator + `MAX_TICKS` clamp + `alpha`
  behaves as specified: a 250 ms hitch runs exactly `MAX_TICKS` steps and
  discards the backlog; a normal frame keeps `alpha` in `[0, 1)`.  Verified by
  probe.
- **Fixed capacity is observable.** `event hit[2]` rejects a third subscriber
  with `EventError.full`, and emits reach exactly the live listeners.
- **`DrawItem` compiles** as a plain struct with an `rl.Texture` and
  `rl.Rectangle`s, so the draw list needs no new type machinery.
- **The composite `World`** (allocator + typed tables + `ecs.join`) builds and
  runs, as does static dispatch through `fn f[T implements Screen]`.
- **The two compiler defects** the design leans on were fixed in 0.26.3 and are
  pinned by `test/mt`.

### E. Scope note

Steps 1–3 of §6 are delivered.  `projects/bounce` (§6a) and `projects/arena`
(§6b) were written with no framework modules, each with a headless gate; the
frame clock and the sorted draw list were then extracted as `std/app.mt` and
`std/render/draw_list.mt` (§6c).  All three games use `std/app`; `arena` and
`collect` also use the draw list.  `bounce` deliberately does not — its draw
order is static, which is the evidence for *not* extracting the list (§6a), so
converting it would erase the reason the module exists.

`projects/collect` (§6d) is the third game and the first to exercise textures,
`std.input` and `alpha`.  Writing it found a compiler defect — a foreign
function referenced as a value emitted its Milk Tea name into the C — which is
now fixed and pinned.

Steps 4 and 5 (`std/world.mt`, `std/screen.mt`) were built later, in the
feature-packed pass (§6e/§6f) once the showcase needed a shared allocator and a
real title/play/over stack — which is the stopping rule working in the other
direction: the modules landed when a game reached for them, not before.  The
`showcase` gate is what proves the stack is used, and its 1800-frame tier asserts
the map, the camera, the score and the screen handover.

The shipped-code changes this design has produced are the `ComponentTable`
contract and `reserve` (A), the `InputSnapshot` analog fields (C) and edges, the
`str` unknown-member diagnostic (§6b), the two extracted modules (§6c) — including
the f32-accumulator defect extraction exposed — and, in the parity pass (§6g), the
three "checked but lowered to `void`" compiler defects plus the inert-tilemap
defect in the acceptance test itself.

## 8. Sources

- Godot: `tutorials/scripting/idle_and_physics_processing` (phase split and
  `_process`/`_physics_process` ordering), `tutorials/physics/interpolation/
  physics_interpolation_introduction` (ticks vs frames, interpolation fraction,
  off-by-default), `classes/class_canvasitem` (draw order, `z_index`,
  `y_sort_enabled`, `top_level`, `queue_redraw`, `modulate`), `scene/main/node`
  and `scene/main/scene_tree` (lifecycle, process modes) as described by the
  class reference.
- Unity: `manual/scripting/managing-update-order/execution-order` (lifecycle
  diagram, physics simulation mode, and the explicit non-guarantee of
  per-GameObject ordering), `manual/scripting/managing-time-and-frame-rate`
  (`Update`/`FixedUpdate`, `Time`), `Manual/TimeFrameManagement` redirect
  target for the time/frame-rate topics.
- Milk Tea: `docs/language-manual.md` (§4.1, §6.2, §6.3, §11, §13.4, §13.6,
  §13.8), `docs/plan-status.md` (game-facing validation is the active line).
