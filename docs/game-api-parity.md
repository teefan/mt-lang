# Game API parity — decision record and roadmap

**Status:** current. This is the durable record for the 2D game API. The research
and rationale behind the design live in [game-framework.md](./game-framework.md);
this document records the *decisions*, the *measured* gap, and the order the gap
closes in.

**Goal.** Reach parity with Godot, Unity and GameMaker **in game programming API,
components and helpers** — the surface a gameplay programmer writes against. The
editor, the asset-import pipeline and vendor platform breadth are out of scope by
the project's own non-goals (§5 of the design doc); this document says so
explicitly in ADR-001 so the target cannot drift into "build an engine".

---

## 1. What "parity" means, and how it is measured

Parity is a per-category property, not a percentage. A category counts as
**complete** only when all four hold:

1. a module exists in `std/` (or a documented reason it does not);
2. **a shipped game calls it** — the failure mode this project has paid for twice
   is a module with zero callers (`std/tween`, `app.run`, `raygui`);
3. **a gate fails when the feature is sabotaged** — the existing four game smokes
   already work this way (drop the score increment, reverse the comparator);
4. a **unit test pins the arithmetic** that is easy to get wrong (the touching
   boundary, the letterbox offset, the arc-length parameter).

A category without a caller is **partial** no matter how good the module is. That
rule is ADR-002 and it is enforced by review, not by tooling.

**Bands used in the scorecard:**

| Band | Meaning |
| --- | --- |
| **Complete** | all four conditions met, and a second game uses it |
| **Strong** | module + caller + gate, one documented gap |
| **Partial** | module exists, unproven or missing a major case |
| **Missing** | no module |
| **Non-goal** | deliberately out of scope, with a recorded reason |

---

## 2. Scorecard (measured against the tree)

Counts are from `test/mt` 168 files / 0 failed and the four game projects.

| Category | Godot / Unity / GameMaker analogue | State | Where |
| --- | --- | --- | --- |
| Frame loop, fixed tick, smoke harness | `_physics_process`/`Update`; GM room speed | **Complete** | `std/app` (`run`, `Frame`, `FrameClock`) |
| Entities / components | nodes + scripts; DOTS; GM instances | **Complete** | `entity`, `component_table`, `ecs` (Queries 1–3), `archetype`, `sparse_set`, `world` |
| Depth ordering | `z_index`, sorting layers, GM depth | **Complete** | `render/draw_list` (packed key) |
| Sprite atlas + animation | AnimatedSprite2D; GM sprite editor | **Strong** — no state machine/blend/events | `render/atlas`, `render/sprite` |
| Camera | Camera2D + limits; Cinemachine | **Strong** — `viewport` owns virtual→window scaling in the showcase; no multi-viewport, no second-game caller | `render/camera`, `render/viewport` |
| Tilemaps | TileMapLayer + terrains; GM room tiles | **Strong** — autotiling via 4-bit neighbour masks and a Tiled JSON importer; no TMX/XML | `render/tilemap`, `render/autotile`, `world/map_import` |
| Text layout | RichTextLabel; TMP | **Strong** — localization plus wrapped/outlined/markup text in the showcase settings page; no second-game caller | `render/text`, `text/locale` |
| UI | Control nodes; uGUI; GM (none built-in) | **Strong** — clamped scrolling, a closed focus chain, and replayable text entry with UTF-8 encoding | `render/ui`, `render/menu`, `render/text_field`, `raygui` |
| Nine-slice / tiling | NinePatchRect; 9-slice | **Strong** — the showcase settings panel calls it; the tiled-fill half has no caller; no second game | `render/nine_slice` |
| Particles | GPUParticles2D; GM particle editor | **Strong** — runtime only | `render/particles` |
| Kinematic collision | `move_and_collide`, `place_meeting` | **Complete** | `collide` |
| Character controller | `CharacterBody2D`, slopes, `IsOnFloor`; GM `place_meeting` | **Strong** — slopes, one-way platforms, coyote time, jump buffering; no ladder/moving-platform carry | `motion/controller` |
| Rigid-body physics | Godot Physics2D; Unity 2D; GM Box2D | **Strong** — body table + joints; no compound bodies | `physics2d`, `box2d`, `box2d/world` |
| Paths / followers | `path_start`; Path2D | **Complete** | `motion/path` |
| Timers / alarms | `alarm[]`, `Timer` node | **Complete** | `timer` |
| Input map + edges + axes | InputMap, `Input.GetAxis` | **Strong** — no rebinding persistence, no touch | `input`, `app.latch_input` |
| Audio playback, buses, voices | AudioStreamPlayer, buses; GM audio groups | **Strong** — per-voice pitch/pan and gain; no DSP | `audio`, `raylib/audio`, `raylib/music` |
| Save/load + slots + migration | `FileAccess`/`Json`; PlayerPrefs; GM `game_save` | **Complete** | `world/level` |
| Screen stack + transitions | SceneTree change + transition | **Complete** | `screen` |
| Tweening / easing | Tween node; DOTween; GM alarms+lerp | **Complete** | `tween` |
| Debug overlay, pause/step | Remote inspector; profilers | **Strong** — no remote inspect | `raylib/debug_console`, `tracy` |
| Pathfinding | NavigationServer2D; A*; GM `mp_grid` | **Strong** — A* over a walkable tile grid with cardinal paths; the showcase seeker uses it; no navmesh or dynamic obstacles | `motion/nav`, `graph` |
| AI helpers | behaviour trees/FSM are plugins or DIY | **Strong** — `fsm`/`blackboard`/`steering` drive the showcase guard; `goap`/`htn`/`behavior_tree` pruned; no second game | `fsm`, `blackboard`, `steering` |
| Randomness / noise | `RandomNumberGenerator`, FastNoiseLite | **Complete** | `random`, `noise` |
| Replay / determinism | partial everywhere | **Strong** — records input plus per-frame state digests, plays it back, and proves a dropped frame diverges; no cross-build guarantee | `replay`, `app`, `input` |
| Networking | `MultiplayerPeer`; NetCode | **Missing** for gameplay (transports exist) | `net`, `enet`, `http`, `tls` |
| Render targets / post-FX | SubViewport; RenderTexture; GM surfaces | **Strong** — offscreen target, viewport presentation, projection and a named-uniform material pass; no built-in blur/normal-map passes | `render/surface`, `render/viewport`, `render/material` |
| 2D lighting / shaders | CanvasItem lights; URP 2D | **Strong** for lights — point lights, additive map, multiply composite; no shadows, no normal maps | `render/light2d` |
| Localization | `TranslationServer`; TMP fallbacks | **Strong** — keyed tables with a counted fallback chain and locale number grouping; no markup-aware translation or plural rules | `text/locale` |
| Prefabs / entity spawn data | `PackedScene`; prefabs | **Strong** — a level's entities are POD records that save and load; no scene graph | `world/spawn`, `world/level` |
| Settings/config | `ConfigFile`; PlayerPrefs | **Strong** — a POD record through `world/level`, restored and applied by the showcase; no second game | `world/settings` |
| Editor | the actual product | **Non-goal** | ADR-001 |
| Mobile / console export | — | **Non-goal** (not requested; separate product) | ADR-001 |

**The three adoption-debt modules are now adopted by the showcase** (Phase E):
`render/viewport` presents every frame, `render/nine_slice` draws the settings
panel, and the `render/text` wrappers draw its heading, help and key hint.  They
remain **Strong**, not Complete, because the band requires a second game and no
second game uses them yet.  The Phase E gate proves each path and was
sabotage-checked.

**Reading of the table:** the runtime surface is broad and mostly *strong*.  The
physics, content, presentation and systems gaps closed in Phases A–D, and the
adoption debt Phase E named is closed and the AI-helper row is resolved in the
showcase; what remains is the second-game condition on the Strong rows. §9
reports what is unscheduled and why.

---

## 3. Decisions

Each decision is recorded once. Status is `accepted` unless noted.

### ADR-001 — Scope is the runtime API, not the editor or platform export

**Context.** "Parity with Godot/Unity/GameMaker" is unbounded if read literally.
Those products are editors with exporters; their API is one part of the value.

**Decision.** This program targets the **game programming API, components and
helpers**: what a gameplay file imports and calls. It does **not** build an
editor, an asset-import UI, or mobile/console export. Those remain non-goals until
the user re-scopes them.

**Consequences.** "Parity" is judged by the scorecard, never by feature-count
comparison with the engines. A category marked *Non-goal* is not a debt.

### ADR-002 — A module is not done until a game calls it and a gate can fail

**Context.** Three modules shipped with zero callers (`std/tween`, `app.run`,
every raygui widget). Each occupied a line in a plan and bought nothing.

**Decision.** Acceptance requires: a caller in a shipped game, a gate that fails
when the feature is sabotaged, and a unit test for the arithmetic. An unused
module is a bug in the plan, not a head start.

**Consequences.** Every roadmap item names its caller and its sabotage check up
front. Items that cannot name one are not scheduled.

### ADR-003 — Compose the stdlib before adding a module

**Context.** `std/` already carries A*, BFS/DFS toposort, steering, FSM,
behaviour trees, GOAP, HTN, a spatial grid, seeded RNG, noise, pools, ring
buffers, zstd, JSON/TOML, HTTP, TLS, SQLite, and Steamworks.

**Decision.** A new game module is justified only when the *composition* is
missing, not the primitive. `motion/path` wraps existing math; `collide` exists
because four games hand-rolled the same three tests; `menu` exists because raygui
could not be replayed.

**Consequences.** Each proposed module states which existing modules it composes.
A proposal that reimplements a primitive is rejected.

### ADR-004 — Two collision systems, split by what the body is

**Context.** `std/collide` is kinematic (swept moves, push-out, segments) and
`box2d` is a full rigid-body engine. Shipping both without a rule produces two
half-used systems.

**Decision.**
- **Kinematic** (`collide`): characters, bullets, platforms, anything whose
  motion the game computes. No mass, no restitution, no solver.
- **Dynamic** (`box2d`): stacking, jointed bodies, ragdolls, anything that needs
  forces.

Never mix the two on one body.

**Consequences.** Phase A1 adds `std/physics2d` as the *integration*, not a third
engine: a body table keyed by entity index, one `step(dt)`, and transform
write-back. Gate: a stack settles and a jointed pair stays connected.

**Landed (Phase A1).** `std/physics2d` is that integration: `Physics.create`,
`add_box` (static/dynamic/kinematic), `add_revolute` for a hinge given a world
pivot, `step(dt)` which advances the world *and* refreshes every body's pose in
one operation, and `body_at` returning a copy. It imports only `box2d`, `vec`
and `math` — deliberately not `box2d/interop`, whose `rl.Vector2` conversions
would drag raylib into the simulation layer. The caller is `showcase`: a static
shelf, five loose crates that fall and settle into a pile, and a plank hinged to
a static anchor. The gate assertions are that a crate's pose left its spawn
value and that the plank's angle changed; disabling the pose write-back makes
the 1800-frame tier exit **7**.

**Landed (Phase A2).** `std/motion/controller` is the character layer `collide`
cannot express: `collide` answers "where does a box stop against boxes", and the
controller adds the three platformer rules on top — a `ramp_up`/`ramp_down`
surface is walked up rather than into, a `one_way` plank is passed through from
below and landed on from above, and a jump is still accepted for `coyote_seconds`
after the feet leave a ledge (with `buffer_seconds` the mirror image, so a press
just before landing fires on contact). Solids are a `span[Solid]` built once
from the level, so the module depends on neither the tilemap nor raylib.

Two rules it had to get right, each now pinned by a test and by a probe:
**a body rests on the highest point of the surface under its whole footprint**,
not under its centre (a centre-only sample climbs a ramp at half rate and jams
against the ledge it should walk onto); and **only a ramp may be stepped onto
from below** — allowing a `box` the same `step_up` lets a body climb any wall,
one step at a time.

The caller is the `showcase` player, which is now a platformer: gravity, a jump,
a ramp onto a ledge, and a pit bridged by a one-way plank. The gate reads
`ramp_steps` and `platform_steps` from the controller's own surface report, so
treating a ramp as a box makes the 1800-frame tier exit **9** and disabling
one-way landing exits **10**.

**Landed (Phase A3).** `std/render/surface` is the primitive the other targets
are uses of: `create`/`release` around a render texture, `begin(clear)`/`end` to
draw into it, and `blit(dst, tint)` to present it into any rectangle. It is a
target, not a screen — `blit` draws into whatever is current, so a minimap can
sit inside a HUD that is itself inside a `viewport`.

Two details that made it a module rather than four lines in a game. **The flip is
owned here**: raylib stores render textures bottom-up, so presenting one means a
negative-height source rect. That constant now lives in `surface.source_rect`,
and `viewport` calls it too — two copies of a sign is how one of them ends up
wrong. **The projection is pure**: `surface.project`/`map_point` fit a world into
a surface at one uniform scale (never two, which would stretch the map and make a
round player dot an ellipse), separated from the drawing so it is unit-testable
with no GL context.

The caller is the showcase minimap: the whole level, gems and the player drawn
into a 160x120 target and blitted into the HUD corner. `Surface.pixel` reads the
target back through the CPU so the gate can assert the player's dot is actually
in the picture at the pixel the projection names — not merely that a function was
called. Skipping the blit makes the tier exit **11**; presenting an unpainted
minimap exits **12**.

**Landed (Phase A4).** `raylib/audio.SoundBank` gained `play_with(sound, priority,
bus, VoiceParams)` and a `jitter(amount, rng)` helper; `play` now routes through
it with the neutral values. Pitch and pan belong to the raylib *handle*, not the
voice, and the bank reuses aliases — so **every** play sets both, including the
busy-pool fallback to the owning sound. Skipping that reset would let a pitch
from the previous cue detune the next one, which is why `play` resets rather than
leaving the handles alone.

Agent of the same bug, fixed in the same pass: `apply_volumes` re-pushed gain to
the *owning* sound while `play` set it on the *alias*, so a bus change never
reached the handle that was audible. It now walks the alias pool as well.

The caller is the showcase coin cue, at a ±8% pitch spread and ±4% pan. The gate
records the first eight pitches and requires two of them to differ: a cue that
always plays at 1.0 passes every other check — the sound fires, the score rises —
so the spread is the only observable difference between randomised and not.
Forcing the pitch to neutral makes the tier exit **13**.

### Phase A review (post-A4)

A pass over all four waves before starting Phase B found three defects, all the
same shape: **two things that must agree, kept apart.**

1. **`SoundBank.stop` silenced the wrong handle.** raylib's owning `Sound` and its
   aliases are distinct handles sharing one buffer. `play_with` started an
   *alias*, `stop` stopped the *owner*, and the mixer reported silence while the
   alias kept playing — reproduced under Xvfb with the alias still
   `is_sound_playing` after the call. The existing smoke missed it because it
   checked `active_count()`, which `stop` clears either way. Fixed by recording
   which handle each voice plays through (`voice_alias`) and looking it up in one
   place (`handle_for_voice`), which `stop` and `apply_volumes` now share.
2. **`apply_volumes` had the same split** and was fixed in the A4 commit for the
   bus-change case only; it now goes through `handle_for_voice` too, so a
   voice that fell back to the owning sound is also handled correctly.
3. **`Config.buffer_seconds` was dead.** `request_jump` used a module constant,
   so a game asking for a longer jump buffer silently got 0.12 s. `request_jump`
   now takes the `Config`; the constant is deleted, and a test pins a 1 s config
   producing a 1 s buffer.

Each is now covered by a check that fails against the old behaviour: the audio
smoke returns **9** if `stop` leaves the alias playing, and
`test_buffer_window_comes_from_the_config` fails if the config is ignored.

The other modules were read for the same class and are clean: `physics2d` keeps
one handle per body and returns copies, and `surface` has a single flip constant
that `viewport` shares.

**Landed (Phase B1).** `std/render/autotile` computes a tile's appearance from
its four cardinal neighbours. The mask is 4 bits — north 1, east 2, south 4,
west 8 — so a `split_grid` 4x4 sheet names the sixteen variants directly, and
index 0 is "nothing around me" through index 15 "surrounded". `Terrain` records
which tile ids join (a wall beside a door is an edge, not a join) and maps mask to
name, with `<prefix><mask>` as the default and `set_name` as the escape hatch for
a sheet that is not canonically ordered.

**Deliberately 4 bits, not 8.** Corner combinations are where autotiling systems
disagree: a 47- or 256-tile set is a different authoring model (blob tiles), and
the failure it prevents — a corner that looks slightly wrong — is rarer than the
one 4 bits prevents (a wall in the middle of a run showing an edge). A caller
that wants corners builds its own mask; the module does not guess.

The caller is the showcase's wall sheet, generated from the same mask loop that
selects it, so a cell's drawn edges and the bit that picks it cannot disagree.
The gate asserts both that walls went through a mask at all (exit **14**) and
that more than one distinct variant appeared (exit **15**) — counting tiles would
prove nothing, since a disabled mask still fills the screen.

**Landed (Phase B2).** `std/world/spawn` makes a level's entities data: a
`Spawn` record (`kind`, `x`, `y`, `tag`) and a `List` of them. The list is a
**count plus a fixed array, not a `vec.Vec`** — `std.serialize` packs POD only,
which is the deliberate rule that keeps behaviour out of a save file, and a `Vec`
is three pointers that cannot be written. `push` reports a full list rather than
dropping a record, because a silently lost spawn is a level that lost content.

`encode`/`parse` give the flat 16-byte record form a cook step can write, in this
module so the writer and reader cannot diverge across a document.

The caller is the showcase's gems: `populate` walks the level's records, and both
the HUD's total and the win condition read `count_kind` rather than a `GEM_COUNT`
constant — a constant beside the data is the thing that drifts. The 3600-frame
tier additionally saves and reloads the live level through `world/level`, which is
what proves the record layout is actually file-shaped; the gates are that the
level holds gems at all (exit **16**) and that the spawn pass produced one entity
per record (exit **17**).

**This does not bump `FORMAT_VERSION`.** The version covers the *save* payload
(the player's progress), and level content is a separate file with its own
`List` — a game can ship a new level without invalidating a player's save. A
change to `Spawn`'s layout would bump it, and the header would then reject old
level files rather than misreading them.

**Landed (Phase B3).** `std/world/map_import` reads a **Tiled JSON** map into a
grid plus spawn records. Tiled's native format is XML and `std/` has no XML
parser; writing one to read a map would be a parser, a DOM and an entity decoder
for a format that has a JSON export `std/json` already reads. Accepting a TMX
subset later is a parser decision, not a reason to half-write one now.

Two translation rules are the module's actual content, because both are silent
when wrong:

- **Global ids are not this engine's ids.** A Tiled tile layer stores
  `firstgid + index`, with 0 empty; a level uses small local ids. The caller
  supplies the `gid -> id` table, and an unmapped gid is counted and left empty
  rather than becoming a wrong tile — `load_map` refuses a map with any unknown
  gid, since running on a partial grid hides a data error behind a plausible
  level.
- **Tiled's origin is a corner; a `Spawn` wants a centre.** An object's `x`/`y`
  is its top-left, so the importer adds half its size. Left to the game, every
  level would repeat a half-tile offset.

The caller is the showcase: `build_map` loads `assets/level.json` and only falls
back to the procedural layout if it is absent, and `map_imported` records which
path ran so the gate can require the imported one (exit **18**) and that every
cell translated (exit **19**). Corrupting a single ramp cell in the map file
makes the ramp-unused check exit **9** — the ADR's own sabotage case.

**Landed (Phase B4).** Atlas packing is a build step, which settles the open
question above. `package.toml` gains four flat keys (`atlas_sheet`,
`atlas_columns`, `atlas_rows`, `atlas_prefix`), and `mtc assets` reads the sheet's
size from its PNG header — 24 bytes, no image decoder — and writes a
`name -> x,y,w,h` frame table into the pack beside the sheet.
`atlas.load_frame_table` expands that table into the same rows `split_grid` would
have produced, so a game queries frames by name either way.

**The cook does not link raylib.** That is the constraint that shaped it: a
build step needing a GPU context cannot run in CI, and slicing a grid is
arithmetic on the header's two integers. It is also why the frame table is
emitted data rather than a baked texture atlas.

**A grid, not bin packing.** `stb_rect_pack` would pack more tightly, but a
manifest naming a sheet and a grid is what an artist actually exports, and grid
positions are stable: a bin packer would move every frame when one neighbouring
image changed size, breaking a level file that references a frame by name.

The caller is the showcase's wall sheet: `build_wall_sheet` loads
`assets/walls.png` and `atlas.json` from the pack and records `art_packed`, and
the procedural sheet survives only as a fallback. The gate requires the packed
path (exit **20**); dropping the `atlas_*` keys makes it exit 20, and cutting the
grid to 2x2 — losing 12 of the 16 variants — makes the autotile check exit **14**,
because the masks that selected those names now resolve to nothing.

**Landed (Phase C1).** `std/render/light2d` is a light map: lights accumulate
**additively** into an offscreen target (`render/surface`) and the map is
**multiplied** over the frame. Additive accumulation means two torches are
brighter than one; multiply composition means a red torch darkens a blue wall
instead of turning it grey, because brightness is a product and hue is not.

**No shader.** The multiply is a blend mode, so the module runs on the plain
raylib path with nothing to compile or ship. Normal maps, per-light blend modes
and shadow casting are shader work and stay out of scope (ADR-001's non-goals).
`gen_image_gradient_radial` supplies the falloff once, and every light is that
texture scaled and tinted — one upload rather than N.

The caller is a torch on the showcase player, composited over the scene and
**before** the HUD: a game that dims its own score is telling the player the
lighting is wrong. The gate requires a light to have been added (exit **21**) and
the map to have a gradient (exit **22**). The contrast test rather than a
brightness threshold is deliberate — a threshold needs retuning with the ambient
colour, while "some pixel is brighter than another" holds at any ambient and is
exactly what a disabled light pass breaks. A light that is added but lands nowhere
(tested by shrinking its radius to 1 px) exits 22, which a call counter alone
would miss.

**The lighting exposed a real pre-existing bug.** `showcase` configured its camera
with a deadzone, smoothing and bounds and then **never called `follow`**, so the
player walked off-screen and the torch with it. The gate had a "camera moved"
check that could never fail: it tested `target_position().x > 0.0`, and `snap_to`
sets a non-zero target at startup. It now asserts the camera is *near the player*,
which fails when `follow` is removed (exit **1**). The gate's check ordering was
also restructured so the camera failure is reported before the lighting symptom it
causes.

**Landed (Phase C2).** `std/render/material` is a shader plus its named uniforms.
The reason it exists is one raylib behaviour: `get_shader_location` returns -1 for
a misspelled uniform and `set_shader_value` with -1 silently does nothing, so a
material that has lost half its inputs still draws — it just draws every default.
A `Material` therefore resolves locations **once** at construction and reports
`missing()`; `set_float`/`set_vec4`/`set_color` return false for a name the shader
does not have.

A second raylib behaviour shaped it: querying an **invalid** shader crashes rather
than returning -1 (`get_shader_location` dereferences the program id). `create`
checks `is_shader_valid` first and records the names against -1, so a material
describing a shader that failed to compile is still inspectable. The unit tests
caught this — they build materials over a null shader on purpose.

The caller is a palette swap in the showcase: a fragment shader mapping luminance
between two uniform colours, loaded from the cooked pack (`.vs`/`.fs` are packed
asset entries). A post-process needs a target, so the world now renders into a
scene surface and is blitted; that surface is also what the gate reads back, since
screen readback returns black under Xvfb.

The gate requires the material's uniforms to have resolved (exit **23**) and the
graded frame to lie on the palette ramp (exit **24**). The second assertion is
deliberately a *distance to the line between the two uniform colours* read from the
game, not "the frame looks warm": the first version of this test used a loose
tolerance and counted the **ungraded** wall colour as graded, so it would have
passed with the shader doing nothing. Skipping the uniform upload makes the tier
exit 24.

**Landed (Phase C3).** `std/text/locale` is a keyed string table with the fallback
made **visible**. The failure mode localisation actually has is silent: a key
missing from one locale draws as the key (or as nothing) in that language only, and
nobody notices until a player does. So `Catalog` counts every lookup that fell back
to the base locale and every one that resolved nowhere, and `text` returns the
**key itself** when nothing matches — a placeholder is visible on screen, where an
empty string looks like a layout bug.

`text` is `editable` because a lookup records a diagnostic; that is the module's
whole content, not an accident of the API.

Two design points settled while building it:
- **The base is identified by code, not by index.** `create` does not pre-create an
  empty base locale — the first version did, so `add_locale("en", …)` added a
  *second* locale with the same code and the empty one stayed active. Caught by the
  first unit test that loaded a table.
- **A miss is not a fallback.** With one locale loaded there is nowhere to fall
  back to, so counting both made a single missing key register twice. The fallback
  counter now increments only when a *different* base locale could have answered.

`format_number` is the one localisation concern that is not a string table: `1,234`
is English, `1.234` is Vietnamese. A game that formats its score in one style has
a number that reads wrong everywhere else.

The caller is a two-locale showcase (English and Vietnamese) drawing its HUD from
the catalog, with both tables packed as assets. The gate requires the tables to
load (**25**), the HUD label to be the translated string (**26**), and no lookup to
miss every locale (**27**). 26 compares against the *Vietnamese* value rather than
merely "not the key", which is what catches a run that quietly fell back to
English. Both sabotages are proved: removing a key exits 26, a key in no locale
exits 27.

### Phase B review (post-B4)

The same pass as the Phase A review, over all four B waves. It found one real
problem and three smaller ones, all of the same kind: **code written for a need
that a later wave solved differently, and never removed.**

1. **`append_autotiled` had no caller.** `showcase` carried an inline copy of the
   loop — the exact drift the module exists to prevent, and invisible because the
   refactor guard only scans `projects/mtc/src`, so `std/` has no unused-export
   check at all. Fixed by giving the module a `append_autotiled_masked` variant
   that reports which masks it used (which is what the game needed and the plain
   form could not provide), and calling it once for the whole view. The game's
   draw loop is now the module's loop.
2. **`spawn.encode`/`parse` were speculative.** Written in B2 for a cook step
   that B3 solved with a Tiled JSON importer instead; the level file is committed
   by hand. Deleted — the POD list already round-trips through `world/level`,
   which is the path that is actually used.
3. **`next_free_alias` went dead** when the A4 fix routed callers through
   `next_free_alias_slot`. Deleted.
4. **`atlas_inset` was parsed and never exercised.** Rather than delete a knob the
   manifest advertises, it now has a test: a 2 px inset on a 32 px cell yields a
   28 px frame 2 px in.

Also settled while reviewing: `all_kinds_below` was test-only, so it is now called
by `load_map` — an object whose kind the game does not know is data the spawn pass
would silently skip, the same rule already applied to unknown gids. And the
`TILE_FLOOR` mapping entry is kept with a comment: the current level paints no
floor, but an unmapped gid would make a legitimate edit fail the build.

**The lesson worth keeping:** the guard's blind spot is structural, not
accidental. Every dead export in this review is in `std/`, and none of them would
have been caught by any existing gate — they were only found by grepping for
callers.

### ADR-005 — Virtual resolution owns the coordinate transform

**Context.** All four games bake `WINDOW_WIDTH` into clamps, HUD coordinates,
camera bounds and level extents, so a resize breaks gameplay.

**Decision.** `render/viewport` is the only owner of virtual→window scaling.
Gameplay is always in virtual coordinates; input maps through `mouse_virtual`;
`integer` scaling is the default for pixel art.

**Consequences.** New HUD/UI code anchors against the virtual rect, never a
literal. A game that reads `get_screen_width()` for layout is a bug.

**Landed (Phase E).** Every showcase screen draws into the viewport, the HUD,
minimap, lighting and scene blits use `world_rect()`, and the only window-size
reads are the viewport's own resize and the debug overlay (a dev tool, not game
UI). The 1800 tier resizes the window and checks the fit and the painted bar.

### ADR-006 — Input and UI are snapshot-driven; OS-level widgets are an escape hatch

**Context.** `InputSnapshot` had no edge state, so every menu and the debug
overlay read `rl.is_key_pressed` directly — unreplayable, and a second input path
for gamepads.

**Decision.** Gameplay, menus and pause consume `InputSnapshot` only.
`begin_frame` rotates edges; `just_pressed`/`just_released` are the verbs.
`raygui` remains available as a themed escape hatch (`menu.raygui_button`), and is
explicitly **not** on the interactive path, because its OS mouse cannot be gated
or replayed.

**Consequences.** Any new widget proposes a snapshot-driven decision function
first (`button_clicked`, `toggle_value`) and a draw wrapper second — the split is
forced because a draw call needs a window and therefore cannot be unit tested.

### ADR-007 — Saves are POD, versioned, checksummed, atomic, migratable

**Decision.** `world/level` is the only save path: fixed header (magic, version,
length, FNV-1a), write-then-rename, per-slot files, and a migration hook
(`load_payload` + `load_slot_migrated`) so a schema change does not erase
progress. Loading never writes back.

**Consequences.** New persistent state defines a `@[packed] @[serializable]`
struct. Anything that needs pointers or behaviour in a save is a design error.
A format change bumps `FORMAT_VERSION` and supplies a migration in the same
commit.

### ADR-008 — Depth is a packed total key, never a comparator on one field

**Context.** `Vec.sort_by` is unstable, so a `z`-only or `y`-only comparator
reorders equal keys arbitrarily and flickers.

**Decision.** `draw_list.key(layer, y)` packs both into one integer and the sort
compares whole keys. The layer band and position range are module constants.

**Consequences.** Games push into one list and sort once per frame. A second list,
or a comparator over separate fields, is rejected in review.

### ADR-009 — Tilemaps are data; authoring is code or a cook step

**Decision.** `tilemap.Layer` is a dense id grid with culled drawing and
tile-derived collision. There is no editor; level authoring is either code
(`showcase.build_map`) or a file the game loads (Phase B2/B3). Tile ids are ints,
never pointers, so a level stays POD.

**Consequences.** Autotiling and object layers are data transforms (Phase B), not
editor features.

### ADR-010 — `DrawItem` carries half-extents; nothing assumes square

**Context.** One `size`, squared at every submit site, made a nine-slice edge
impossible and silently distorted every non-square item.

**Decision.** Items carry `half_w`/`half_h`; the square-taking `push` helpers set
both, `push_rect`/`push_atlas_stretched` take the pair, and `draw_list.submit`
owns the three payload shapes (primitive, whole texture, atlas frame).

**Consequences.** A game does not inline the submit dispatch. Rotation pivots
about `origin`; `push_atlas` is top-left, `push_atlas_centered` is the middle.

### ADR-011 — Module placement follows the dependency direction

**Decision.** `std/render` may touch raylib; `std/motion`, `std/collide`,
`std/world` (except `level`) and `std/ecs` must not. `std/world/level` may touch
`std/fs`/`std/serialize`. A module that needs a GPU call in a pure layer is a
layering error.

**Consequences.** Enforced by `tools/refactor_guard.rb` and the layering rules in
`docs/refactoring.md`.

---

## 4. Gap register

Grouped by the phase that closes it. Each row names the module, the caller, and
the gate's sabotage check.

### Phase A — Physics and feedback (highest leverage)

| # | Gap | Module | Caller | Sabotage check |
| --- | --- | --- | --- | --- |
| A1 | **DONE** — Box2D is bound and `std/physics2d` steps it | `std/physics2d` — body table, `step(dt)`, transform write-back | `showcase` crates + a jointed platform | proved: disabling the pose write-back makes the 1800-frame tier exit 7 |
| A2 | **DONE** — slopes, one-way platforms and coyote time | `std/motion/controller` over `collide` | `showcase` player (now a platformer) | proved: treating a ramp as a box makes the 1800-frame tier exit 9; disabling one-way landing exits 10 |
| A3 | **DONE** — a general offscreen target | `std/render/surface` (target, blit, projection) | `showcase` minimap | proved: skipping the blit exits 11; presenting an unpainted minimap exits 12 |
| A4 | **DONE** — per-voice pitch/pan | `raylib/audio.SoundBank.play_with` + `VoiceParams` | `showcase` coin cue randomised | proved: forcing the pitch to 1.0 makes the 1800-frame tier exit 13 |

### Phase B — Content data (authoring without an editor)

| # | Gap | Module | Caller | Sabotage check |
| --- | --- | --- | --- | --- |
| B1 | **DONE** — terrain masks | `std/render/autotile` + `tilemap.mask_at`/`append_autotiled` | `showcase` wall sheet | proved: bypassing the mask exits 14; pinning it to one value exits 15 |
| B2 | **DONE** — level content is data | `std/world/spawn` (record list, POD, encode/parse) | `showcase` gems from records | proved: skipping the spawn pass exits 17; empty level data exits 16 |
| B3 | **DONE** — map import | `std/world/map_import` (Tiled JSON → grid + spawns) | `showcase` loads `assets/level.json` | proved: a missing map exits 18; corrupting one ramp cell exits 9 |
| B4 | **DONE** — build-time atlas packing | `build.atlas_*` manifest keys + `mtc assets` frame table + `atlas.load_frame_table` | `showcase` walls from the pack | proved: a pack with no table exits 20; a 2x2 grid (12 frames dropped) exits 14 |

### Phase C — Presentation

| # | Gap | Module | Caller | Sabotage check |
| --- | --- | --- | --- | --- |
| C1 | **DONE** — 2D lighting | `std/render/light2d` (light map, additive + multiply) | `showcase` torch | proved: no light added exits 21; a light that does not light the map exits 22 |
| C2 | **DONE** — material/shader helper | `std/render/material` (named uniforms, resolved once) | `showcase` palette swap | proved: skipping the uniform upload makes the 1800-frame tier exit 24 |
| C3 | **DONE** — localization | `std/text/locale` (keyed table, counted fallback, locale-aware numbers) | `showcase` English + Vietnamese | proved: removing a key exits 26; a key in no locale exits 27 |
| C4 | **DONE** — scroll, text input, focus chain | `ui.Scroll` (clamped; least-move reveal), `menu.Focus` (closed chain), `text_field.Field` + UTF-8 typing in `InputSnapshot` | `showcase` settings screen: 8 rows in a 4-row box | proved: wrap off exits 28; scroll frozen exits 29; field deactivated exits 30; a raw catalogue key as a label exits 31 |

**Landed (Phase C4).** Three pieces, because a settings page needs all three and
each fails differently.

`ui.Scroll` is the clamp: an offset past the end leaves a blank panel and a
negative one draws the first row under the heading, so both ends are enforced in
one place. `ensure_visible` scrolls the **least** amount that brings a row into
view — scrolling to centre it would move the list under the player on every
keypress, which reads as the page jumping rather than as navigation. `visible_rows`
includes a partial row at each edge so a scrolled list does not pop rows in and out
at the boundary.

`menu.Focus` is a chain over *widgets*, not choices, which is why it is not
`Menu`: Tab moves along the chain while the direction keys move within a widget's
value. The property that matters is that the chain is **closed** — pressing next on
the last widget reaches the first, or a gamepad player can never leave the bottom
of the page. `focus_by` uses a modulo rather than a loop so a delta larger than the
chain wraps in constant time.

Text entry was the real gap. `InputSnapshot` carried keys, buttons, axes and a
pointer, but **no typed text**, so a text field could only have been built by
reading `GetCharPressed` live — unreplayable and untestable, the same defect §4.1
was written to kill. The snapshot now carries the typed bytes and a backspace edge,
cleared by `begin_frame`; `app.push_utf8` encodes a codepoint into UTF-8, which is
what keeps an accented character from rendering as `?` in a game with a Vietnamese
locale. Surrogates and out-of-range codepoints are dropped rather than written.

`render/text_field` is a single-line field that owns its buffer and reads only the
snapshot. Its known limit is recorded rather than hidden: **editing is byte-based**,
so the caret can rest inside a multi-byte character and backspace removes one byte.
Grapheme-aware editing needs a grapheme database the tree does not have, and a
player-name field does not justify one.

One API split came out of the caller. `Catalog.text` counts, and a `draw` receives an
**immutable** game, so a renderer cannot call it — and should not: a counter that
moves while drawing measures frames rendered, not catalogue completeness. `peek`
walks the same chain without counting, and `resolve` returns both the text and where
it came from (`active`/`base`/`missing`), so the two paths cannot disagree about what
a lookup means.

The caller is a settings page of eight rows in a four-row box, with toggles, a
language switch, and a typed player name. The headless gate drives it through the
same snapshot a keyboard fills — eight press/release Tab pairs, so the chain wraps
exactly once, then a frame of typing. The gate requires the chain to have wrapped
(**28**), the list to have scrolled (**29**), and the field to have taken four typed
bytes and hold `"Milk"` (**30**). All three sabotages are proved: turning wrap off
exits 28, freezing `ensure_visible` exits 29, deactivating the field exits 30.

Two traps worth recording. The demo's first version set Tab **true every frame**, so
the chain saw one `just_pressed` and moved once — a held key is one move, and the
script has to release between presses. And `match` dispatches on sum-type variants,
not integer literals, so a row id is an if-chain.

**Review of Phase C (before Phase D).**  Four defects, all in code this phase
added, none caught by a gate.

1. **The settings name row drew its catalogue key.** `text_field.Field` owned a
   `label` and drew it verbatim, so the page rendered `settings.name` in both
   languages — the exact failure `std/text/locale` exists to expose, hiding inside
   the caller that was supposed to prove it. No gate could see it: check 26 looked
   at the HUD label, and nothing looked at the settings page. The field no longer
   owns a label; `draw` takes it, because the caller is the one that knows the
   locale. A new check (**31**) compares the drawn label against the *Vietnamese*
   string, so a raw key and a quiet English fallback both fail.
2. **`text.format_count` was orphaned.** C3 replaced its last caller with
   `locale.format_number`, leaving two implementations of digit grouping in the
   tree and one of them dead. Deleted, with its five tests; `format_number` is the
   implementation. Its doc had also referenced a `format_count_str` that never
   existed.
3. **Dead exports.** `ui.Scroll.reset`, `ui.Scroll.scroll_to`, `menu.Focus.focus`
   and `material.Material.is_valid` were added with no caller outside a test — I
   wrote them from habit rather than need. Removed. `clamp_offset`'s doc justified
   itself with a hypothetical caller that did not exist, and `scroll_to`'s tests now
   use `scroll_by`.
4. **`Menu` and `Focus` reimplemented the same index arithmetic** — five copies of
   "move within `[0, count)`, wrapping or clamping". They differ in what a selection
   *means*, not in how it moves. `step_index` is now the single implementation, with
   its own tests for the wrap/clamp/empty cases.

Also corrected: four doc examples that could not compile (`light2d`'s `present`
signature, `text_field`'s `update`/`draw` arity, `material`'s array literal, and
`locale`'s `misses()` called as a method), and a **vignette the lighting module
claimed to provide and did not** — neither the module nor the showcase draws one.

The general lesson, and the one worth carrying into Phase D: a gate proves the
mechanism it names, and nothing else. Three of these four defects lived in exactly
the paths the gates were pointed *away* from.

**A use-after-free found while verifying C4.** The showcase smoke segfaulted once
(rc 139) in a run that had passed twenty times before, so it was chased rather than
retried. Valgrind reported 3082 invalid reads: `std/render/atlas` stored entry names
as borrowed `str`, but the names it *generates* come from `f"<prefix><i>"`, which is
a temporary freed at the end of the statement. Every generated name dangled, and
`index_of` read 12 bytes that `load_art` had already freed. Heap reuse made it
timing-dependent, which is why it looked intermittent.

The atlas now owns its names. `std/render/material` had the identical shape —
`location_of` reads stored names on every `set_*` — so it was fixed the same way,
and `std/intern`, where borrowing is the design, now states that a caller must never
intern a temporary. The regression test writes names from temporaries, churns the
allocator to force reuse, and requires each name to resolve to its own entry; it
fails against the old code. One candidate test was **dropped** rather than kept: its
churn never reused the freed block, so it passed under the bug and proved nothing.

The general rule this exposes: a registry that outlives a call must own its keys.
`Atlas`, `Material` and `text.locale`'s `Catalog` now all do; only `Interner`
borrows, deliberately, and says so.

### Phase D — Systems

| # | Gap | Module | Caller | Sabotage check |
| --- | --- | --- | --- | --- |
| D1 | **DONE** — a walkable tile grid compiled to a graph and searched with A* | `std/motion/nav` over `graph.astar`; the caller fills the grid from its tilemap | `showcase` seeker paths around the wall block | proved: closing one corridor cell changes the path length and exits **37** |
| D2 | **DONE** — replay records input and a per-frame state digest | `std/replay` over `app`'s tick contract and `InputSnapshot` | `showcase` 1200-frame record/replay pair | proved: zeroing one frame's keys makes the replay exit **35** |
| D3 | **DONE** — settings persist across a restart and are applied | `std/world/settings` (POD record, defaults, clamp) over `world/level` | `showcase` settings page: music, shake, fullscreen, volume, locale, name | proved: no file exits 32; a skipped bus apply exits 33; an ignored shake guard exits 34 |
| D4 | No gameplay networking (transports only) | deferred; record as non-goal until a game needs it | — | — |

**Landed (Phase D3).** `std/world/settings` is a POD `Settings` record — three
toggles, a 0..100 volume, fixed-capacity name and locale bytes — persisted
through `world/level` under its own path, so resetting a save does not reset
preferences.  The module owns two boundary rules: `defaults` makes a missing or
unreadable file first-run rather than an error, and `clamp` treats a length field
as untrusted even after the checksum passes.  `save` clamps a copy, so a page can
keep showing a value the file normalizes.

Two settings needed a real effect, not just a stored bit.  `raylib/music` gained
a master `enabled` flag multiplied into `gain_for`, because a stream volume
written by a settings page is undone by the next crossfade; the showcase's gem
collection consults `shake` at the effect site.  The volume is applied to the SFX
bus and the gate reads the mixer back; fullscreen is applied only off-headless.

The showcase smoke is now a writer/reader pair: the 1800-frame tier flips music,
shake and volume, types a name and saves; the 3600-frame tier loads the file,
applies it, and checks the restored values (**32**), the bus gain read back from
the mixer (**33**), and that no shake started while shake was disabled (**34**).
All three are sabotage-proved.  Unit tests pin defaults, clamping, a save/load
round trip, and that a save does not mutate its caller.

**Landed (Phase D2).** `std/replay` records the `InputSnapshot` a tick saw plus a
state digest, writes a versioned file, and plays it back.  It lives beside `app`
rather than inside it: the shell owns the tick, the module owns the file format
and the digest mixing.  `InputSnapshot` gained `@[packed] @[serializable]`, which
it already qualified for — fixed-size and pointer-free.

The digest belongs to the game.  The showcase composes `digest_*` over the
controller/player row, the sentinel/follower, the rigid-body poses, gem
collection, the timer/score, RNG state and the settings page's focus/scroll/name.
Visual-only state is deliberately excluded: a digest that changed on a particle
jitter would report a divergence no input caused.

The 1200-frame smoke pair records a run that includes one scripted jump and the
pause/settings demo, replays it, and compares every frame.  The gate then zeroes
the first input frame with a nonzero key and requires exit **35**: dropping the
jump makes the next digest differ.  Unit tests cover snapshot copying, capacity,
the file round trip, garbage input, and digest sensitivity.

**Landed (Phase D1).** `std/motion/nav` is a walkable grid compiled to a
`graph.DenseGraph` with cardinal edges; `find_path` runs `graph.astar` with a
Manhattan `proc` that captures the query's target.  It is pure: the caller fills
the grid from its tilemap — the showcase marks a cell walkable when it is not
`TILE_WALL` — and the module never imports raylib (ADR-011).  `graph.astar`'s
heuristic parameter widened from `fn` to `proc` so the target can be captured;
named heuristics still coerce, and the graph tests pass unchanged.

The showcase caller is a seeker that paths from the floor left of the central
wall block to the right of it and walks the route.  The block forces a 25-cell
route; the gate requires the path to exist (**36**), its length to be 25
(**37**), and the seeker to finish it (**38**).  Closing one corridor cell makes
the route longer, which exits 37 — the ADR's sabotage case.  Unit tests pin the
detour, the cardinal-only rule, an unbuilt grid, a blocked endpoint, equal
endpoints, and the corridor close.

### Phase E — Proof

**Landed.** The showcase is the acceptance caller. Every screen draws into a
960x640 `render/viewport` target with integer scaling; `present` blits it to
the window, `resize` follows `is_window_resized`, and the HUD/UI anchors use
`world_rect()`, never the window size. The settings page draws a
`render/nine_slice` panel from a generated 16x16 frame and uses
`text.wrap`/`measure_block`/`draw_wrapped`/`draw_outlined`/`draw_markup` for
its heading, help and key hint.

The 1800-frame tier resizes the window to 1000x700 and requires the fit to be
the pure `compute_fit` result (**39**), the letterbox bar to be painted in the
real framebuffer (**40**), the panel to decompose into nine pieces (**41**), the
help block to wrap to at least two lines (**42**), and the outlined/markup text
to run (**43**). Each code was proved by breaking the specific path.

The adoption found a real `std/render/text` defect: `append_word` pushed the
current line into the vector and then released the same buffer, leaving the
pushed line dangling; a multi-line wrap double-freed under valgrind. The
ownership transfer is fixed, and the settings footer draws for 140 frames
without a fault.

---

## 5. Ordering rationale

1. **Physics first** because it is the largest missing *integration* and the
   engine is already vendored (Box2D 3.2.0). A bound-but-unstepped physics engine
   is the biggest sunk asset in the tree.
2. **Content data second** because it makes every later game cheaper. Hand-authored
   maps and hand-spawned entities are the tax that an editor would otherwise
   remove; data files are the no-editor substitute.
3. **Presentation third** because it is additive — a palette swap or a minimap
   cannot break gameplay, so it can follow the systems that can.
4. **Systems last** because replay and networking both depend on the tick and
   snapshot contracts being settled, which Phases A–C exercise.

---

## 6. Non-goals (unchanged)

- No editor, no scene graph with implicit transforms, no query planner, no
  scripting VM, no retained-mode UI, no async-driven frame loop (design doc §5).
- No automatic hot reload of game state.
- No third audio device layer.
- `TweenSeq` is **pruned** from the record: chaining needs to store a
  heterogeneous tween list, which the language does not allow, and
  `with_delay`/`with_repeat`/`with_yoyo` cover every case the games reached for.

---

## 7. Verification protocol

Every item lands with the same sequence, in this order:

1. `"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o tmp/mtc-dev`
2. `tmp/mtc-dev test projects/mtc -I . --timeout 120`
3. `build/stage2/mtc test test/mt -I .` — must stay at 0 failed
4. `tools/gates.sh --areas std,tests,examples --run`
5. `ruby tools/refactor_guard.rb --check` when module shape changes
6. **Sabotage**: break the feature, watch the named gate fail, restore.

Game binaries run sandboxed (`timeout` + `ulimit -v`), at most four heavy processes
at a time. Each item is committed at its green checkpoint with the doc update in
the same commit.

---

## 8. Open questions

- ~~**C1 lighting**~~: **decided and landed** — `render/light2d` ships the light
  map (additive accumulation, multiply composite, no shader), with the showcase
  torch as its caller and gate codes 21/22 as proof. Shadows and normal maps stay
  out of scope (ADR-001's non-goals).
- **D4 networking**: transports exist; rollback does not. Do not build it until a
  game needs it — building netcode without a consumer is the `std/tween` mistake
  at a much larger cost.
- ~~**B4 atlas packing**~~: **decided** — a build step, as flat `build.atlas_*`
  keys rather than a `[build.atlas]` sub-table (this TOML parser has no
  dotted-table support, and adding it would touch every manifest reader for one
  section). The format is a grid, not bin packing, so frame positions do not move
  when a neighbouring image changes size.

---

## 9. Remaining work (post-Phase E)

Phases A–E are landed and the ADRs are accepted; the only open question is D4,
deliberately deferred. What remains is adoption and breadth, not a new runtime
primitive. Every item is still subject to ADR-002: a named game caller, a gate
that fails when the feature is sabotaged, and a unit test. An item with no caller
is unscheduled, not a head start.

### 9.1 AI helpers — resolved

The row was the only Partial: six modules with tests and no callers. The
decision is **adopt the composed guard, prune the rest**:

- `fsm`, `blackboard` and `steering` drive the showcase's flying sentry
  (patrol → notice → chase → return). The blackboard is the shared
  perception/target state; the FSM state hooks write the steering target; the
  guard's colour is the FSM state. Gate **44** requires a transition to chase and
  was sabotage-proven by zeroing the see radius.
- `goap`, `htn` and `behavior_tree` had no game need and were pruned with their
  tests. Keeping them would have left the row Partial under ADR-002. The
  scorecard marks the composed stack **Strong**, pending a second game.

### 9.2 The second-game condition — the Strong rows

The **Complete** band requires all four conditions *and a second game*. The
Strong rows have one caller and, for most, one documented gap; they are not
Phase E adoption debt. Closing one means a second game plus closing or
explicitly re-scoping that gap:

- **Sprite atlas/animation** — no state machine, blend, or events.
- **Camera** — no multi-viewport.
- **Tilemaps** — no TMX/XML.
- **Nine-slice/tiling** — `push_tiled` has no caller.
- **Particles** — runtime only.
- **Character controller** — no ladder or moving-platform carry.
- **Rigid-body physics** — no compound bodies.
- **Input** — no rebinding persistence or touch.
- **Audio** — no DSP.
- **Debug overlay** — no remote inspect.
- **Pathfinding** — no navmesh or dynamic obstacles.
- **Replay** — no cross-build guarantee.
- **Render targets/post-FX** — no built-in blur or normal-map passes.
- **2D lighting** — no shadows or normal maps.
- **Localization** — no markup-aware translation or plural rules.
- **Prefabs/spawn data** — no scene graph.
- **AI helpers** — the fsm/blackboard/steering guard is showcase-only.
- **Text, UI and Settings** — no additional module gap listed; second caller only.

No second game is assigned; `showcase` is the first caller throughout. The
scorecard remains the source of truth for which row has which gap.

### 9.3 Deferred and excluded

- **D4 networking** — transports exist, gameplay networking does not. It stays
  deferred until a game needs it (Open questions); building netcode without a
  consumer is the `std/tween` failure at a much larger cost. Not scheduled.
- **Editor and mobile/console export** — ADR-001 non-goals; not debt.
- **The breadth gaps themselves** are not all scheduled. Several are explicit
  scope boundaries (no shadows/normal maps, no TMX/XML, no scene graph, no
  multi-viewport); a game that needs one creates the next ADR or phase.

There is no Phase F in the record. The AI caller-or-prune choice is recorded
above; the remaining in-scope decision is the second-game assignment. No second
game has a named caller or gate yet, so it is unscheduled.
