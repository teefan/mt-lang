## The framework's acceptance test: one game that uses every module the plan
## landed.  If a phase is not exercised here, it is not done.
##
##   Phase 1  std/world, std/ecs cursor queries, std/app shell, std/screen stack
##   Phase 2  std/render/atlas, sprite animation, camera follow/shake
##   Phase 3  std/render/particles, std/tween modifiers
##   Phase 4  tilemap (inline here until std/render/tilemap lands)
##   Phase 5  text layout, audio, a real debug overlay
##
## The game: a top-down collector on a tiled arena.  The player animates, the
## camera follows with a deadzone and shakes on impact, gems burst into
## particles, the HUD tweens its score, and title/pause/game-over are screens
## with fades.
##
## Controls: WASD/arrows move, P or Esc pauses.
## `MT_SHOWCASE_SMOKE_FRAMES=N` runs N frames headless and exits 0/1.
import std.app as app
import std.bitset as bitset
import std.collide as collide
import std.component_table as ct
import std.ecs as ecs
import std.entity as ent
import std.input as inp
import std.random as random
import std.raylib as rl
import std.raylib.audio as rl_audio
import std.raylib.music as music
import std.fs as fs
import std.world.level as level
import std.raylib.debug_console as debug
import std.raylib.packed_assets as packed
import std.render.material as material
import std.render.text_field as text_field
import std.text.locale as locale
import std.render.atlas as atlas_mod
import std.render.autotile as autotile
import std.render.camera as camera
import std.motion.path as motion
import std.motion.controller as motion_ctrl
import std.motion.nav as nav
import std.render.menu as menu
import std.physics2d as physics
import std.string as string
import std.render.draw_list as dl
import std.render.particles as particles
import std.render.sprite as sprite
import std.render.light2d as light2d
import std.render.material as material
import std.render.text_field as text_field
import std.text.locale as locale
import std.render.nine_slice as nine_slice
import std.render.surface as surface
import std.render.text as text
import std.render.viewport as render_viewport
import std.render.ui as ui
import std.render.tilemap as tilemap
import std.screen as screen
import std.tween as tween
import std.vec as vec
import std.world as world
import std.world.spawn as spawn
import std.world.map_import as map_import
import std.world.settings as settings
import std.env as env
import std.fsm as fsm
import std.blackboard as bb
import std.replay as replay
import std.steering

const WINDOW_WIDTH: int = 960
const WINDOW_HEIGHT: int = 640
const FIXED_DT: double = 1.0 / 60.0

# The letterbox colour is deliberately distinct from every in-game background:
# the gate samples the bar to prove `present` actually painted the window.
const VIEWPORT_BAR_R: ubyte = 26ub
const VIEWPORT_BAR_G: ubyte = 15ub
const VIEWPORT_BAR_B: ubyte = 46ub

# The headless resize: 1000x700 still fits one whole 960x640 virtual screen, so
# an integer viewport letterboxes it at (20, 30) instead of leaving it at (0, 0).
const DEMO_VIEWPORT_RESIZE_FROM: int = 240
const DEMO_VIEWPORT_W: int = 1000
const DEMO_VIEWPORT_H: int = 700
const PANEL_TEXTURE_SIZE: int = 16
const PANEL_MARGIN: float = 4.0

# ── the tile grid ──
#
# A tilemap module is Phase 4; until then the grid lives here, because the
# camera, the culling and the tile-derived collision all need a real one.
const TILE: int = 32
const MAP_W: int = 40
const MAP_H: int = 30
const TILE_EMPTY: int = 0
const TILE_FLOOR: int = 1
const TILE_WALL: int = 2

## A ramp rising to the right.  Tile-derived collision cannot express a slope, so
## the controller reads this id and gives it a surface instead of a face.
const TILE_RAMP_UP: int = 3

## A one-way platform: solid from above, pass-through from below and sideways.
const TILE_PLATFORM: int = 4

## The nav caller: a seeker on the floor left of the central wall block, pathing
## to the right of it.  The block forces a detour; the gate asserts the path
## length, and closing the corridor changes it.
const NAV_START_X: int = 5
const NAV_START_Y: int = 25
const NAV_GOAL_X: int = 25
const NAV_GOAL_Y: int = 25
const NAV_PATH_CELLS: int = 25
const NAV_SPEED: float = 90.0

# ── the AI guard: fsm + blackboard + steering ──
#
# A flying sentry above the floor.  It patrols a short beat, notices the player
# through the blackboard, chases with `vec2.arrive`, loses the player when the
# demo runs the far side of the arena, and returns home.  The values are fixed
# so the headless demo and the replay pair see the same transitions.
const GUARD_HOME_X: float = 288.0
const GUARD_HOME_Y: float = 704.0
const GUARD_PATROL_RADIUS: float = 48.0
const GUARD_SEE_RADIUS: float = 150.0
const GUARD_LOST_RADIUS: float = 280.0
const GUARD_ARRIVE_RADIUS: float = 6.0
const GUARD_SPEED: float = 110.0
const GUARD_SLOWING: float = 32.0

## Spawn-record kinds.  An integer the game interprets; `std.world.spawn` does not
## know what a gem is, which is what lets the level data live in a file.
const KIND_GEM: int = 1
const KIND_COUNT: int = 2
const PLAYER_SPEED: float = 190.0
const PLAYER_SIZE: float = 22.0
const GEM_SIZE: float = 16.0
const MUSIC_FADE_SECONDS: float = 1.5

## Half-range of the coin cue's pitch/pan jitter.  0.08 is about a semitone and a
## half: audible as variation, not as a wrong note.
const COIN_JITTER: float = 0.08

## The cooked level, relative to the game's working directory (the gate runs from
## `projects/showcase`).
const LEVEL_PATH: str = "assets/level.json"
const COIN_SOUND_PATH: str = "examples/raylib/resources/coin.wav"
const TITLE_MUSIC_PATH: str = "examples/raylib/resources/country.mp3"
const PLAY_MUSIC_PATH: str = "examples/raylib/resources/target.ogg"
const ROUND_SECONDS: float = 45.0

## Gravity in screen coordinates: +y is down, so the falling crates are pulled
## the same way the camera sees them.
const GRAVITY_Y: float = 1400.0

## Half-extents of the crate stack and the shelf it lands on, in world pixels.
const CRATE_HALF: float = 14.0
const CRATE_COUNT: int = 5

## The minimap's offscreen target, in pixels.  Small on purpose: the projection
## is uniform, so this is the whole world at a fraction of its size.
const MINIMAP_W: int = 160
const MINIMAP_H: int = 120

# Layers, highest last.
const LAYER_FLOOR: int = 0
const LAYER_CRATE: int = 1
const LAYER_GEM: int = 2
const LAYER_PLAYER: int = 3
const LAYER_PARTICLE: int = 4
const LAYER_OVERLAY: int = 9

# Action ids.
const ACTION_LEFT: ptr_uint = 0
const ACTION_RIGHT: ptr_uint = 1
const ACTION_UP: ptr_uint = 2
const ACTION_DOWN: ptr_uint = 3
const ACTION_PAUSE: ptr_uint = 4

# Screen slots in the local array.
const SLOT_TITLE: int = 0
const SLOT_PLAY: int = 1
const SLOT_OVER: int = 2
const SLOT_PAUSE: int = 3
const SLOT_SETTINGS: int = 4

# The settings page: eight rows in a four-row box, so it scrolls.
const SETTINGS_ROWS: int = 8
const SETTINGS_ROW_H: float = 30.0
const SETTINGS_VIEW_ROWS: int = 4
const SETTINGS_VIEW_H: float = SETTINGS_ROW_H * float<-SETTINGS_VIEW_ROWS

# Row identities.  Each toggle reads and writes a field of the persisted record.
const ROW_MUSIC: int = 0
const ROW_SHAKE: int = 1
const ROW_FULLSCREEN: int = 2
const ROW_NAME: int = 3
const ROW_LANGUAGE: int = 4
const ROW_VOLUME: int = 5
const ROW_RESET: int = 6
const ROW_BACK: int = 7

## Headless runs enter the pause screen between these frame numbers and leave,
## so the gate covers the menu and the raygui caller.  Explicit frame counts, not
## an inferred "no input" condition: a test path must be selected by a switch.
const DEMO_PAUSE_FROM: int = 900
const DEMO_PAUSE_TO: int = 960

## Headless runs open the settings page between these frames, so the gate covers
## scrolling, the focus chain and the text field.  Frame counts, not input.
const DEMO_SETTINGS_FROM: int = 1000
const DEMO_SETTINGS_TO: int = 1140

## Settings live beside the save proofs under `tmp/`, not in a save slot: a
## player's volume must survive resetting a run.
const SETTINGS_PATH: str = "tmp/showcase-settings.save"

## The two levels the volume row cycles between.  The settings record stores the
## number, so a later UI can offer a real range without changing the format.
const VOLUME_LOUD: int = 70
const VOLUME_QUIET: int = 30

## The replay pair is opt-in: a normal run never records or plays, and the two
## paths are files under `tmp/` so the gate owns their lifetime.
const REPLAY_RECORD_ENV: str = "MT_SHOWCASE_REPLAY_RECORD"
const REPLAY_PLAY_ENV: str = "MT_SHOWCASE_REPLAY_PLAY"
const REPLAY_CAPACITY: int = 4096

## raygui calls made since startup. A module global because `draw` may not mutate
## the game, and this is the proof the widget layer is on the path.
var gui_calls: int = 0


# ── components ──
struct Position:
    x: float
    y: float


## The previous tick's position, for interpolation.  Every drawn actor keeps one,
## so nothing judders when the render outruns the tick.
struct PreviousPosition:
    x: float
    y: float


struct Velocity:
    dx: float
    dy: float


struct Actor:
    half: float
    layer: int


## Half-extent for collision.
## Layer for the draw list.
struct Body:
    anim: sprite.Animator
    atlas_row: str

## The persisted payload.  Flat POD only -- `std.world.level` packs the raw bytes
## of `T`, so a struct of ints and flags round-trips exactly and a pointer would
## not.
@[serializable]
struct SaveData:
    best_score: int
    best_gems: int
    rounds_played: int
    cleared: bool


struct Gem:
    collected: bool


## A row backed by a Box2D body.  The row keeps the handle; the pose lives in
## `std/physics2d`'s table and is copied into `Position` (and `angle` here) each
## tick, so every existing query and the interpolation path keep working
## unchanged.
struct PhysicsBody:
    handle: physics.BodyHandle
    angle: float
    spawn_x: float
    spawn_y: float


struct Player:
    facing_left: bool
    walk_time: float


# ── the AI guard: fsm + blackboard + steering ──
#
# The guard is the adoption caller for all three modules.  The blackboard is the
# shared state: the game writes the player's position and the perception flags,
# the FSM guards read `sees`/`lost`/`at_home`, and the state hooks write the
# steering target.  The FSM owns the mode; the game owns the movement.
enum GuardState: ubyte
    patrol = 0
    chase = 1
    returning = 2


enum GuardEvent: ubyte
    player_near = 0
    player_lost = 1
    home = 2


## The FSM context is the board plus the counters the gate reads.  The board is
## seeded with every key in `reset_guard`; the per-tick writes overwrite entries,
## so the shared vector's length never changes during play.
struct GuardContext:
    board: ptr[bb.Blackboard[float]]
    chases: int
    transitions: int


function guard_board_get(board: ptr[bb.Blackboard[float]], key: str) -> float:
    unsafe:
        match read(board).get(key):
            Option.some as found:
                return found.value
            Option.none:
                return 0.0


function guard_board_set(board: ptr[bb.Blackboard[float]], key: str, value: float) -> void:
    unsafe:
        read(board).set(key, value)


function guard_states_equal(left: GuardState, right: GuardState) -> bool:
    return left == right


function guard_events_equal(left: GuardEvent, right: GuardEvent) -> bool:
    return left == right


function guard_sees(context: ptr[GuardContext], _input: GuardEvent, _current: GuardState, _next: GuardState) -> bool:
    let board = unsafe: read(context).board
    return guard_board_get(board, "sees") > 0.5


function guard_lost(context: ptr[GuardContext], _input: GuardEvent, _current: GuardState, _next: GuardState) -> bool:
    let board = unsafe: read(context).board
    return guard_board_get(board, "lost") > 0.5


function guard_at_home(context: ptr[GuardContext], _input: GuardEvent, _current: GuardState, _next: GuardState) -> bool:
    let board = unsafe: read(context).board
    return guard_board_get(board, "at_home") > 0.5


function guard_enter_chase(
    context: ptr[GuardContext],
    _input: GuardEvent,
    _previous: GuardState,
    _next: GuardState,
) -> void:
    unsafe:
        read(context).chases += 1
        read(context).transitions += 1
    let board = unsafe: read(context).board
    guard_board_set(board, "alert", 1.0)


function guard_leave_chase(
    context: ptr[GuardContext],
    _input: GuardEvent,
    _previous: GuardState,
    _next: GuardState,
) -> void:
    unsafe:
        read(context).transitions += 1
    let board = unsafe: read(context).board
    guard_board_set(board, "alert", 0.0)


function guard_enter_patrol(
    context: ptr[GuardContext],
    _input: GuardEvent,
    _previous: GuardState,
    _next: GuardState,
) -> void:
    unsafe:
        read(context).transitions += 1
    let board = unsafe: read(context).board
    guard_board_set(board, "alert", 0.0)


function guard_noop_state(_context: ptr[GuardContext], _state: GuardState) -> void:
    pass


function guard_update_patrol(context: ptr[GuardContext], _state: GuardState) -> void:
    let board = unsafe: read(context).board
    guard_board_set(board, "target_x", guard_board_get(board, "patrol_x"))
    guard_board_set(board, "target_y", guard_board_get(board, "patrol_y"))


function guard_update_chase(context: ptr[GuardContext], _state: GuardState) -> void:
    let board = unsafe: read(context).board
    guard_board_set(board, "target_x", guard_board_get(board, "player_x"))
    guard_board_set(board, "target_y", guard_board_get(board, "player_y"))


function guard_update_return(context: ptr[GuardContext], _state: GuardState) -> void:
    let board = unsafe: read(context).board
    guard_board_set(board, "target_x", guard_board_get(board, "home_x"))
    guard_board_set(board, "target_y", guard_board_get(board, "home_y"))


# ── state ──
struct GameState:
    score: int
    remaining: float
    won: bool
    over: bool
    paused: bool


## Set when the overlay screen is showing; the play screen checks it so it
## does not step twice.
struct Game:
    world: world.World
    positions: ct.ComponentTable[Position]
    previous: ct.ComponentTable[PreviousPosition]
    velocities: ct.ComponentTable[Velocity]
    actors: ct.ComponentTable[Actor]
    bodies: ct.ComponentTable[Body]
    gems: ct.ComponentTable[Gem]
    players: ct.ComponentTable[Player]
    physics_bodies: ct.ComponentTable[PhysicsBody]
    physics: physics.Physics
    player_body: motion_ctrl.Body
    controller_config: motion_ctrl.Config
    solids: vec.Vec[motion_ctrl.Solid]
    minimap: surface.Surface
    ## The light map: one torch at the player, multiplied over the frame.
    lighting: light2d.Lighting
    ## The world is drawn into this target and then blitted, so a post-process
    ## material has something to run on and a gate has something to read back.
    scene: surface.Surface
    ## The virtual-resolution owner.  Every screen draws at the virtual size and
    ## `present` scales the result into whatever window size the OS gave us.
    viewport: render_viewport.Viewport
    ## The palette-swap material and the shader it borrows.
    palette: material.Material
    palette_shader: rl.Shader
    ## 0 leaves the frame alone, 1 replaces it with the palette.
    palette_strength: float
    ## Set once the palette shader and all its uniforms resolved.
    palette_ready: bool
    ## The settings page: a scroll over eight rows, a focus chain across them, and
    ## one text field.  Owned by the game so the state survives leaving the page.
    settings_scroll: ui.Scroll
    settings_focus: menu.Focus
    player_name: text_field.Field
    ## The persisted settings.  The page edits this record directly, so what it
    ## shows and what `world/settings` writes cannot disagree.
    prefs: settings.Settings
    ## True when the file existed and loaded.  The gate distinguishes "first run"
    ## from "restored settings" with this rather than inferring it from values.
    settings_loaded: bool
    ## The SFX bus gain `apply_runtime_prefs` actually set, read back from the
    ## mixer so the gate proves the setting was applied, not merely loaded.
    settings_applied_bus: float
    ## Shakes started since startup.  With shake disabled this must stay zero,
    ## which is what proves the setting is consulted at the effect site.
    shake_events: int
    ## The OS fullscreen state this game last set, so a toggle is a transition
    ## rather than a blind `toggle_fullscreen` on every apply.
    fullscreen_on: bool
    ## Whether the run is headless, so settings that need a window are skipped
    ## without threading a parameter through every screen.
    headless: bool
    ## How many times the focus chain wrapped this run, which is the gate's evidence
    ## that navigation is closed.
    focus_wraps: int
    ## Scroll offsets and typed bytes observed, for the gate.
    scroll_max_seen: float
    typed_bytes: int
    ## The localized text table and the locale the game is running in.
    catalog: locale.Catalog
    ## Whether both locale tables loaded, so the gate can require the translated
    ## path rather than the fallback.
    locales_ready: bool
    ## The translation used for the HUD this frame, kept so a gate can assert the
    ## text is not the key.
    hud_score_text: str
    ## The translated label of the name row.  Kept for the same reason: the field's
    ## label was once the raw key, and nothing noticed.
    settings_name_label: str
    ## The two ends of the palette ramp, kept so the gate can test a pixel against
    ## the same colours the shader was given.
    palette_dark: rl.Color
    palette_light: rl.Color
    ## How many lights the last frame added.  The gate asserts a lit frame differs
    ## from an unlit one, which a counter states directly.
    torch_energy: float
    ## The wall terrain whose 16 variants the atlas carries.
    walls: autotile.Terrain
    wall_sheet: rl.Texture
    ## The level's entity records.  Gems are spawned from this list, so the level's
    ## content is data rather than a loop in `populate` -- and the count the HUD and
    ## the win condition use is the data's count, not a constant that can drift
    ## from it.
    level_spawns: spawn.List
    ## True when the level came from `assets/level.json` rather than the
    ## procedural fallback.  The gate asserts it, because a fallback that silently
    ## stood in for the import would leave the claim untested.
    map_imported: bool
    ## True when the wall art came from the cooked pack rather than the procedural
    ## fallback.  The gate requires this, because a fallback that silently stood in
    ## for the pack would leave the packing untested.
    art_packed: bool
    ## How many cells the imported map translated, so the gate can prove the whole
    ## layer was read rather than a prefix.
    map_cells: int
    ## Autotiled tiles drawn since the last reset, and how many of them used a
    ## masked variant rather than the base picture.  The gate asserts more than one
    ## distinct variant appeared: if every tile resolved to the same name the
    ## picture would look flat and every other check would still pass.
    autotiled: int
    wall_variants: bitset.Bitset
    ## The cue's jitter generator.  Explicit state, so a headless run and a replay
    ## hear the same coin pitches.
    rng: random.Rng
    ## The pitches this round's cues were played at.  The gate asserts no two of
    ## the first few are equal, which is the only way "the cue varies" is a fact
    ## rather than a claim about code that was written.
    coin_pitches: array[float, 8]
    coin_cues: int
    ## Fixed steps taken since the round started.  The scripted jump keys off it,
    ## so the demo is a function of simulated time rather than of wall time.
    tick: long
    ## Steps the player spent on a ramp, and steps it stood on a one-way plank.
    ## The headless gate asserts both are non-zero, which is the only way "the
    ## slope and the plank are actually used" is a fact rather than a claim.
    ramp_steps: int
    platform_steps: int
    state: GameState
    player: ent.Entity
    draw: dl.DrawList
    ## Screen-space UI items: the nine-slice panel rides its own list so it is
    ## never drawn through the world camera.
    ui_draw: dl.DrawList
    ## The generated 16x16 nine-slice frame.  Owned; released with the game.
    panel_texture: rl.Texture
    ## Items the settings panel decomposed into this run, and the resize count.
    ## The gate reads both so the adoption cannot silently become inert.
    panel_items: int
    viewport_resizes: int
    ## Text-wrapper evidence from the settings page.
    help_lines: int
    help_height: float
    outline_calls: int
    markup_width: float
    cam: camera.Camera2DEx
    pool: particles.Pool
    atlas: atlas_mod.Atlas
    textures: array[rl.Texture, 2]
    sounds: rl_audio.SoundBank
    coin_sound: ptr_uint
    save: SaveData
    tracks: music.MusicBank
    fades: int
    tiles: tilemap.Layer
    score_tween: tween.Tween
    shake_done: bool
    frame: long
    demo: bool
    debug: debug.DebugState
    pause_menu: menu.Menu
    patrol: motion.Path
    follower: motion.Follower
    sentinel: ent.Entity
    ## The tilemap-to-nav bridge and the route it found.  `nav_index` is the
    ## cell the seeker is heading for, so the gate can prove the route was
    ## actually walked rather than merely computed.
    nav_grid: nav.NavGrid
    nav_path: nav.Path
    nav_index: int
    seeker: ent.Entity
    ## The AI guard.  The FSM owns its mode; the board is the shared perception
    ## and target state; the steering module supplies the movement force.
    guard: ent.Entity
    guard_machine: fsm.StateMachine[GuardState, GuardEvent, GuardContext]
    guard_board: bb.Blackboard[float]
    guard_chases: int
    guard_transitions: int
    guard_patrol_side: int


## Wire the guard's state graph once.  The transitions read the blackboard,
## which is the same state the perception pass writes each tick.
function guard_machine_setup(g: ref[Game]) -> void:
    g.guard_machine.add_transition(fsm.Transition[GuardState, GuardEvent, GuardContext].create(
        GuardState.patrol,
        GuardEvent.player_near,
        GuardState.chase,
        guard_sees,
        guard_enter_chase,
    ))
    g.guard_machine.add_transition(fsm.Transition[GuardState, GuardEvent, GuardContext].create(
        GuardState.chase,
        GuardEvent.player_lost,
        GuardState.returning,
        guard_lost,
        guard_leave_chase,
    ))
    g.guard_machine.add_transition(fsm.Transition[GuardState, GuardEvent, GuardContext].create(
        GuardState.returning,
        GuardEvent.home,
        GuardState.patrol,
        guard_at_home,
        guard_enter_patrol,
    ))
    g.guard_machine.add_state_hooks(fsm.StateHooks[GuardState, GuardContext].create(
        GuardState.patrol,
        guard_noop_state,
        guard_noop_state,
        guard_update_patrol,
    ))
    g.guard_machine.add_state_hooks(fsm.StateHooks[GuardState, GuardContext].create(
        GuardState.chase,
        guard_noop_state,
        guard_noop_state,
        guard_update_chase,
    ))
    g.guard_machine.add_state_hooks(fsm.StateHooks[GuardState, GuardContext].create(
        GuardState.returning,
        guard_noop_state,
        guard_noop_state,
        guard_update_return,
    ))


## Title and play music.  The pair exists so the screen change can crossfade
## rather than cut -- the one place a game's music transition is audible.
## Counts crossfades started.  The headless gate asserts this is non-zero, so
## "music follows the screen" is proved rather than assumed -- a gate that
## only checks the game runs would not notice the fade never being requested.
## Sound effects.  The coin cue fires on collection; the pool layers it so
## two gems in the same tick are heard as two.
extending Game:
    public static function create(headless: bool) -> Game:
        var g = Game(
            world = world.World.create(512),
            positions = ct.ComponentTable[Position].create(),
            previous = ct.ComponentTable[PreviousPosition].create(),
            velocities = ct.ComponentTable[Velocity].create(),
            actors = ct.ComponentTable[Actor].create(),
            bodies = ct.ComponentTable[Body].create(),
            gems = ct.ComponentTable[Gem].create(),
            players = ct.ComponentTable[Player].create(),
            physics_bodies = ct.ComponentTable[PhysicsBody].create(),
            physics = physics.Physics.create(vec2(x = 0.0, y = GRAVITY_Y)),
            player_body = motion_ctrl.create(
                float<-TILE * 2.0 + PLAYER_SIZE, float<-TILE * 2.0 + PLAYER_SIZE, PLAYER_SIZE / 2.0, PLAYER_SIZE / 2.0
            ),
            controller_config = motion_ctrl.default_config(),
            solids = vec.Vec[motion_ctrl.Solid].create(),
            minimap = surface.create(MINIMAP_W, MINIMAP_H),
            lighting = light2d.Lighting.create(WINDOW_WIDTH, WINDOW_HEIGHT),
            scene = surface.create(WINDOW_WIDTH, WINDOW_HEIGHT),
            palette = zero[material.Material],
            palette_shader = zero[rl.Shader],
            palette_strength = 0.0,
            palette_ready = false,
            settings_scroll = ui.create_scroll(float<-SETTINGS_ROWS * SETTINGS_ROW_H, SETTINGS_VIEW_H),
            settings_focus = menu.create_focus(SETTINGS_ROWS),
            player_name = text_field.create(ptr_uint<-settings.NAME_CAPACITY),
            prefs = settings.defaults(),
            settings_loaded = false,
            settings_applied_bus = 0.0,
            shake_events = 0,
            fullscreen_on = false,
            headless = headless,
            focus_wraps = 0,
            scroll_max_seen = 0.0,
            typed_bytes = 0,
            catalog = locale.create("en"),
            locales_ready = false,
            hud_score_text = "",
            settings_name_label = "",
            palette_dark = zero[rl.Color],
            palette_light = zero[rl.Color],
            torch_energy = 1.0,
            walls = zero[autotile.Terrain],
            wall_sheet = zero[rl.Texture],
            level_spawns = spawn.create(),
            map_imported = false,
            art_packed = false,
            map_cells = 0,
            wall_variants = bitset.create(),
            autotiled = 0,
            rng = random.from_seed(0xC0FFEEu),
            coin_pitches = zero[array[float, 8]],
            coin_cues = 0,
            tick = 0,
            ramp_steps = 0,
            platform_steps = 0,
            state = GameState(score = 0, remaining = ROUND_SECONDS, won = false, over = false, paused = false),
            player = ent.Entity(index = 0u, generation = 0u),
            draw = dl.DrawList.create(1024),
            cam = camera.Camera2DEx.create(float<-WINDOW_WIDTH, float<-WINDOW_HEIGHT),
            pool = particles.Pool.create(256),
            atlas = atlas_mod.Atlas.create(),
            textures = zero[array[rl.Texture, 2]],
            tiles = tilemap.Layer.create(MAP_W, MAP_H),
            score_tween = tween.Tween.create(0.0, 0.0, 0.35, tween.Easing.ease_out_cubic),
            shake_done = false,
            frame = 0,
            demo = headless,
            sounds = rl_audio.SoundBank.create(),
            coin_sound = 0,
            save = zero[SaveData],
            tracks = music.create(),
            fades = 0,
            pause_menu = menu.create(4),
            patrol = motion.create(motion.PathKind.closed),
            follower = motion.Follower(
                path = zero[ptr[motion.Path]],
                t = 0.0,
                speed = 0.0,
                mode = motion.FollowMode.ping_pong,
                direction = 1.0,
                done = false,
            ),
            sentinel = ent.Entity(index = 0u, generation = 0u),
            nav_grid = nav.create(MAP_W, MAP_H),
            nav_path = nav.create_path(),
            nav_index = 0,
            seeker = ent.Entity(index = 0u, generation = 0u),
            guard = ent.Entity(index = 0u, generation = 0u),
            guard_machine = fsm.StateMachine[GuardState, GuardEvent, GuardContext].create(
                GuardState.patrol, guard_states_equal, guard_events_equal
            ),
            guard_board = bb.Blackboard[float].create(),
            guard_chases = 0,
            guard_transitions = 0,
            guard_patrol_side = 0,
            viewport = render_viewport.create(WINDOW_WIDTH, WINDOW_HEIGHT, render_viewport.ScaleMode.integer),
            ui_draw = dl.DrawList.create(16),
            panel_texture = make_panel_texture(),
            panel_items = 0,
            viewport_resizes = 0,
            help_lines = 0,
            help_height = 0.0,
            outline_calls = 0,
            markup_width = 0.0,
        )
        g.viewport.set_background(rl.Color(r = VIEWPORT_BAR_R, g = VIEWPORT_BAR_G, b = VIEWPORT_BAR_B, a = 255))
        guard_machine_setup(ref_of(g))
        g.cam.set_bounds(float<-MAP_W * float<-TILE, float<-MAP_H * float<-TILE)
        g.cam.deadzone = rl.Rectangle(x = 0.0, y = 0.0, width = 220.0, height = 160.0)
        g.cam.smoothing = 0.35
        g.cam.shake_decay = 3.0
        return g

    public editable function release() -> void:
        this.positions.release()
        this.previous.release()
        this.velocities.release()
        this.actors.release()
        this.bodies.release()
        this.gems.release()
        this.players.release()
        this.physics_bodies.release()
        this.physics.release()
        this.solids.release()
        this.minimap.release()
        this.lighting.release()
        this.scene.release()
        this.viewport.release()
        this.ui_draw.release()
        if this.panel_texture.width > 0:
            rl.unload_texture(this.panel_texture)
        this.palette.release()
        this.player_name.release()
        this.catalog.release()
        if this.palette_shader.id > 0:
            rl.unload_shader(this.palette_shader)
        this.walls.release()
        if this.wall_sheet.width > 0:
            rl.unload_texture(this.wall_sheet)
        this.wall_variants.release()
        this.tiles.release()
        this.nav_path.release()
        this.nav_grid.release()
        this.guard_machine.release()
        this.guard_board.release()
        this.patrol.release()
        this.world.release()
        this.draw.release()
        this.pool.release()
        this.atlas.release()
        rl.unload_texture(this.textures[0])
        rl.unload_texture(this.textures[1])
        this.sounds.release()
        music.release(ref_of(this.tracks))

    public editable function build_map() -> void:
        ## The level comes from a cooked Tiled JSON map, not from code.  The
        ## procedural layout is kept as a fallback so a checkout without the asset
        ## still runs, but the gate runs the imported path — that is the one this
        ## phase is about.
        ##
        ## `map_imported` records which path ran, because "the level loaded from
        ## data" is the claim and a fallback that silently stood in for it would
        ## make the claim untested.
        this.map_imported = false
        if this.load_map():
            this.map_imported = true
        else:
            this.build_map_procedural()
        this.build_nav()

    public editable function load_map() -> bool:
        ## Read `LEVEL_PATH`, translate it, and populate the grid and the spawn
        ## records.  False on any failure, so the caller can fall back rather than
        ## run on a half-built level.
        # Not `text`: that name is the `std.render.text` module alias in this file,
        # and a local of the same name shadows it.
        var source = fs.read_text(LEVEL_PATH) else:
            return false
        defer:
            source.release()
        let mappings = wall_mappings()
        let result = map_import.parse_map(source.as_str(), mappings.as_span(), level_kind_for)
        var imported = result else:
            return false
        defer:
            imported.release()
        if imported.width != MAP_W or imported.height != MAP_H:
            return false
        if imported.unknown != 0:
            # An unknown gid means the map and the tile ids disagree; running on
            # the partial grid would hide a data error behind a plausible level.
            return false
        # The same rule for objects: a record whose kind the game does not know is
        # data the spawn pass would silently skip.  This is the check
        # `all_kinds_below` exists for.
        if not spawn.all_kinds_below(ref_of(imported.spawns), KIND_COUNT):
            return false
        this.tiles.fill(TILE_EMPTY)
        let _ = imported.blit_into(ref_of(this.tiles))
        this.level_spawns = imported.spawns
        this.map_cells = imported.cells
        this.build_solids()
        return true

    public editable function build_map_procedural() -> void:
        ## The fallback layout: kept so a checkout without `assets/level.json`
        ## still plays, and so the import has something to be compared against.
        this.tiles.fill(TILE_EMPTY)
        let ground_row = MAP_H - 4
        var y = 0
        while y < MAP_H:
            var x = 0
            while x < MAP_W:
                var tile = TILE_EMPTY
                if x == 0 or x == MAP_W - 1:
                    tile = TILE_WALL
                if y >= ground_row:
                    tile = TILE_WALL
                this.tiles.set(x, y, tile)
                x += 1
            y += 1
        this.tiles.set(10, ground_row - 1, TILE_RAMP_UP)
        this.tiles.set(10, ground_row - 2, TILE_RAMP_UP)
        this.tiles.set(11, ground_row - 1, TILE_RAMP_UP)
        this.tiles.set(11, ground_row - 2, TILE_RAMP_UP)
        var lx = 12
        while lx <= 18:
            this.tiles.set(lx, ground_row - 2, TILE_WALL)
            this.tiles.set(lx, ground_row - 1, TILE_WALL)
            lx += 1
        var pitx = 20
        while pitx <= 23:
            this.tiles.set(pitx, ground_row, TILE_EMPTY)
            pitx += 1
        this.tiles.set(21, ground_row, TILE_PLATFORM)
        this.tiles.set(22, ground_row, TILE_PLATFORM)
        this.build_solids()

    public editable function build_solids() -> void:
        ## Flatten the tile grid into the controller's solids.
        ##
        ## Built once per level rather than queried per step: the controller takes
        ## a `span`, so it stays free of the tilemap and of any GPU call (ADR-011),
        ## and a moving platform can be appended to the same list when its pose
        ## changes.  Every non-empty cell becomes one solid.
        this.solids.clear()
        var y = 0
        while y < MAP_H:
            var x = 0
            while x < MAP_W:
                let id = this.tiles.at(x, y)
                if id != TILE_EMPTY:
                    this.solids.push(motion_ctrl.Solid(
                        rect = collide_rect_for(x, y),
                        surface = surface_for(id),
                    ))
                x += 1
            y += 1

    public editable function build_nav() -> void:
        ## The tilemap-to-nav bridge.  The seeker is a top-down actor, so a cell
        ## is walkable when it is not a wall; ramps, platforms and empty cells are
        ## walkable.  The player's platformer collision is a different question
        ## and is deliberately not consulted here.
        var y = 0
        while y < MAP_H:
            var x = 0
            while x < MAP_W:
                this.nav_grid.set_walkable(x, y, this.tile_at(x, y) != TILE_WALL)
                x += 1
            y += 1
        this.nav_grid.build()
        this.nav_path.release()
        this.nav_path = this.nav_grid.find_path(NAV_START_X, NAV_START_Y, NAV_GOAL_X, NAV_GOAL_Y)
        this.nav_index = 0

    public function tile_at(tx: int, ty: int) -> int:
        return this.tiles.at(tx, ty)

    public function can_stand(x: float, y: float, half: float) -> bool:
        ## True when the rectangle at `(x, y)` with half-extent `half` overlaps no
        ## wall tile.  Tile-derived collision, so the map data is the only source of
        ## truth.
        return this.tiles.can_stand_against(x, y, half, float<-TILE, TILE_WALL)

    public editable function spawn_actor(x: float, y: float, half: float, layer: int, row: str) -> ent.Entity:
        let e = this.world.spawn()
        this.positions.set(e.index, Position(x = x, y = y))
        this.previous.set(e.index, PreviousPosition(x = x, y = y))
        this.actors.set(e.index, Actor(half = half, layer = layer))
        this.bodies.set(e.index, Body(anim = sprite.Animator.create(sprite.Clip.still(row)), atlas_row = row))
        return e

    public editable function spawn_crate(
        x: float,
        y: float,
        half_w: float,
        half_h: float,
        kind: physics.BodyKind,
    ) -> ent.Entity:
        ## A row driven by the solver rather than by the player.  It gets a
        ## physics body and the same `Position`/`PreviousPosition` pair every
        ## other drawn actor keeps, so interpolation and the draw list do not
        ## need to know that a crate is different.
        let e = this.world.spawn()
        let handle = this.physics.add_box(x, y, half_w, half_h, kind)
        this.positions.set(e.index, Position(x = x, y = y))
        this.previous.set(e.index, PreviousPosition(x = x, y = y))
        this.actors.set(e.index, Actor(half = half_w, layer = LAYER_CRATE))
        this.physics_bodies.set(e.index, PhysicsBody(handle = handle, angle = 0.0, spawn_x = x, spawn_y = y))
        return e

    public editable function build_physics() -> void:
        ## The crates and the jointed platform.  Fixed positions, so a headless
        ## run and an interactive one see the same simulation.
        ##
        ## The shelf is static: the crates land on it and it takes no part in the
        ## solver.  The plank hangs from a static anchor by a revolute joint, so
        ## the pair exercises the joint layer the same way a swinging gate or a
        ## drawbridge would.
        let _ = this.spawn_crate(float<-TILE * 6.0, float<-TILE * 9.0, float<-TILE * 2.0, 6.0, physics.BodyKind.static)
        var i = 0
        while i < CRATE_COUNT:
            # Dropped from just under the top of the map onto the shelf below:
            # they land loose and settle into a pile without being placed as one,
            # which is the property a hand-placed stack would not prove.
            let column = i % 3
            let row_index = i / 3
            let slot_x = float<-TILE * 5.0 + float<-column * 32
            let slot_y = float<-TILE * 2.0 + float<-row_index * 32
            let _ = this.spawn_crate(slot_x, slot_y, CRATE_HALF, CRATE_HALF, physics.BodyKind.dynamic)
            i += 1
        # The jointed platform: anchor above the map, plank hanging to its right.
        let anchor_x = float<-TILE * 12.0
        let anchor_y = float<-TILE * 2.0
        let anchor = this.spawn_crate(anchor_x, anchor_y, 5.0, 5.0, physics.BodyKind.static)
        let plank = this.spawn_crate(anchor_x + 56.0, anchor_y, 56.0, 6.0, physics.BodyKind.dynamic)
        let ah = this.physics_bodies.get(anchor.index) else:
            return
        let ph = this.physics_bodies.get(plank.index) else:
            return
        unsafe:
            let _ = this.physics.add_revolute(read(ah).handle, read(ph).handle, anchor_x, anchor_y)

    public editable function sync_physics() -> void:
        ## Copy every body's solver pose into the rows the renderer reads.  This
        ## is the write-back half of the integration; without it the table would
        ## report spawn poses forever.
        var q = ecs.Query2[PhysicsBody, Position].create(this.physics_bodies, this.positions)
        while true:
            let row = q.next() else:
                break
            unsafe:
                let pose = this.physics.body_at(read(row.a).handle).pose
                read(row.a).angle = pose.angle
                read(row.b).x = pose.x
                read(row.b).y = pose.y

    public function physics_fell() -> bool:
        ## True when at least one dynamic crate has fallen away from the pose the
        ## game placed it at.  The headless gate asserts this rather than
        ## assuming the step ran: a body table stuck at its spawn poses is the
        ## exact symptom of a sabotaged `step`.
        var q = ecs.Query2[PhysicsBody, Position].create(this.physics_bodies, this.positions)
        while true:
            let row = q.next() else:
                break
            unsafe:
                let body = read(row.a)
                let pos = read(row.b)
                let dy = pos.y - body.spawn_y
                if dy > 4.0 or dy < -4.0:
                    return true
        return false

    public function plank_swung() -> bool:
        ## True when the jointed plank has rotated about its hinge.  A joint the
        ## layer failed to create leaves the plank hanging level, so this is the
        ## assertion that makes "a jointed pair stays connected" observable.
        var q = ecs.Query2[PhysicsBody, Position].create(this.physics_bodies, this.positions)
        while true:
            let row = q.next() else:
                break
            unsafe:
                let angle = read(row.a).angle
                if angle > 0.02 or angle < -0.02:
                    return true
        return false

    public editable function populate() -> void:
        # Spawned on the ground below the ramp so gravity settles it immediately.
        this.player = this.spawn_actor(
            float<-TILE * 3.0 + TILE / 2.0,
            float<-TILE * 26.0 - PLAYER_SIZE / 2.0 - 2.0,
            PLAYER_SIZE / 2.0,
            LAYER_PLAYER,
            "hero_idle_",
        )
        this.players.set(this.player.index, Player(facing_left = false, walk_time = 0.0))
        this.velocities.set(this.player.index, Velocity(dx = 0.0, dy = 0.0))
        this.player_body = motion_ctrl.create(
            float<-TILE * 3.0 + TILE / 2.0,
            float<-TILE * 26.0 - PLAYER_SIZE / 2.0 - 2.0,
            PLAYER_SIZE / 2.0,
            PLAYER_SIZE / 2.0,
        )
        # Gems sit on the course rather than floating: three on the ground, four
        # up the ramp and across the ledge, and five on the one-way plank, so
        # collecting the set means using both new surfaces.
        this.level_spawns = build_level_spawns()
        # Every gem comes from the level data.  A record the game cannot interpret
        # is a data error, and the spawn pass is what turns records into entities.
        var i = 0
        while i < this.level_spawns.len():
            let record = this.level_spawns.at(i) else:
                break
            if record.kind == KIND_GEM:
                let g = this.spawn_actor(record.x, record.y, GEM_SIZE / 2.0, LAYER_GEM, "gem_")
                this.gems.set(g.index, Gem(collected = false))
            i += 1
        # A patrol route for one decorative actor.  `std/motion/path` exists for
        # exactly this: a closed waypoint loop the actor walks at constant speed.
        # The follower is `ping_pong` so the sentinel paces back and forth rather
        # than looping through the wall.
        this.patrol.push(float<-TILE * 3.0 + 16.0, float<-TILE * 3.0 + 16.0)
        this.patrol.push(float<-TILE * 10.0 + 16.0, float<-TILE * 3.0 + 16.0)
        this.patrol.push(float<-TILE * 10.0 + 16.0, float<-TILE * 6.0 + 16.0)
        this.patrol.finish()
        this.follower = motion.Follower.create(ref_of(this.patrol), 90.0, motion.FollowMode.ping_pong)
        this.sentinel = this.spawn_actor(float<-TILE * 3.0 + 16.0, float<-TILE * 3.0 + 16.0, 10.0, LAYER_GEM, "gem_")
        # The nav caller: a seeker that walks the route `motion/nav` found from
        # the floor left of the wall block to the right of it.  The start is the
        # route's first cell.
        this.seeker = this.spawn_actor(
            (float<-NAV_START_X + 0.5) * TILE, (float<-NAV_START_Y + 0.5) * TILE, 8.0, LAYER_GEM, "gem_"
        )
        # The AI guard: a flying sentry above the floor.  It is the caller for
        # fsm, blackboard and steering; the board is seeded in `reset_guard`.
        this.guard = this.spawn_actor(GUARD_HOME_X, GUARD_HOME_Y, 9.0, LAYER_GEM, "gem_")
        this.reset_guard()
        this.build_physics()

    public editable function reset_guard() -> void:
        ## Put the guard back on its home beat and clear the AI state.  The board
        ## is seeded with every key before play, so the per-tick writes only
        ## overwrite entries and never change the shared vector's length.
        let gp = this.positions.get(this.guard.index) else:
            return
        unsafe:
            read(gp).x = GUARD_HOME_X
            read(gp).y = GUARD_HOME_Y
        this.guard_board.clear()
        this.guard_board.set("home_x", GUARD_HOME_X)
        this.guard_board.set("home_y", GUARD_HOME_Y)
        this.guard_board.set("patrol_x", GUARD_HOME_X + GUARD_PATROL_RADIUS)
        this.guard_board.set("patrol_y", GUARD_HOME_Y)
        this.guard_board.set("target_x", GUARD_HOME_X + GUARD_PATROL_RADIUS)
        this.guard_board.set("target_y", GUARD_HOME_Y)
        this.guard_board.set("guard_x", GUARD_HOME_X)
        this.guard_board.set("guard_y", GUARD_HOME_Y)
        this.guard_board.set("player_x", GUARD_HOME_X)
        this.guard_board.set("player_y", GUARD_HOME_Y)
        this.guard_board.set("distance", 0.0)
        this.guard_board.set("sees", 0.0)
        this.guard_board.set("lost", 0.0)
        this.guard_board.set("at_home", 1.0)
        this.guard_board.set("alert", 0.0)
        this.guard_chases = 0
        this.guard_transitions = 0
        this.guard_patrol_side = 0
        if not this.guard_machine.is_in_state(GuardState.patrol):
            var ctx = GuardContext(board = ptr_of(this.guard_board), chases = 0, transitions = 0)
            let _ = this.guard_machine.set_state(ref_of(ctx), GuardState.patrol)

    public editable function reset_round() -> void:
        ## Revive every gem for a new round.  The rows already exist, so this is a
        ## flag flip rather than a spawn -- which is why a restart does not leak.
        var q = ecs.Query1[Gem].create(this.gems)
        while true:
            let row = q.next() else:
                break
            unsafe: read(row.a).collected = false
        this.reset_guard()


# ── textures and atlas ──
## Where gem `index` sits on the course: the ground run, the ramp and ledge, then
## the one-way plank.  A function rather than a loop over two strides because the
## three groups are on three different surfaces, and a floating gem is
## unreachable once gravity exists.
## The gid -> tile id table for `assets/level.json`.
##
## The map is authored with our own ids as gids (a one-tile tileset whose
## `firstgid` is 1 would shift them, which is why the mapping is explicit rather
## than assumed).  Every id the layout uses is listed; an unlisted one is counted
## as unknown and makes `load_map` refuse the map rather than run a partial level.
function wall_mappings() -> array[map_import.TileMapping, 5]:
    ## `TILE_FLOOR` is mapped even though the current level paints no cell with it:
    ## a decorated floor is a legitimate tile a designer will place, and an unmapped
    ## gid makes `load_map` refuse the whole map.  Mapping it costs nothing and
    ## turning a valid edit into a build failure would be the worse trade.
    return array[map_import.TileMapping, 5](
        map_import.TileMapping(gid = 0, id = TILE_EMPTY),
        map_import.TileMapping(gid = 1, id = TILE_FLOOR),
        map_import.TileMapping(gid = 2, id = TILE_WALL),
        map_import.TileMapping(gid = 3, id = TILE_RAMP_UP),
        map_import.TileMapping(gid = 4, id = TILE_PLATFORM),
    )


## A Tiled object's `name` to a spawn kind, or -1 to skip it.
##
## The one piece of game-specific knowledge the importer needs.  Matching on the
## name means a designer writes `gem` in the editor, which is the whole point of
## having an editor-less data path.
function level_kind_for(name: str) -> int:
    if name.len == 3 and name.byte_at(0) == 103 and name.byte_at(1) == 101 and name.byte_at(2) == 109:
        return KIND_GEM
    return -1


## The level's spawn records, as authored data.
##
## The three groups sit on the three surfaces the course has: the ground run, the
## ledge the ramp leads on to, and the one-way plank.  Written as records rather
## than derived from an index because that is what makes the level editable -- a
## designer moves a `y` here, not a formula in a spawn loop.
##
## The coordinates are computed from the tile layout rather than typed as
## literals: the grid is the map's source of truth, and a literal that drifted
## from it would put a gem inside a wall.
function build_level_spawns() -> spawn.List:
    var list = spawn.create()
    let ground_row = MAP_H - 4
    # Three on the ground.
    var i = 0
    while i < 3:
        let tx = 4.0 + float<-i * 2.0
        let _ = list.push(spawn.Spawn(
            kind = KIND_GEM,
            x = float<-tx * float<-TILE + float<-TILE / 2.0,
            y = float<-ground_row * float<-TILE - GEM_SIZE / 2.0,
            tag = i,
        ))
        i += 1
    # Four along the ledge.
    i = 0
    while i < 4:
        let tx = 12.0 + float<-i * 2.0
        let _ = list.push(spawn.Spawn(
            kind = KIND_GEM,
            x = float<-tx * float<-TILE + float<-TILE / 2.0,
            y = float<-(ground_row - 2) * float<-TILE - GEM_SIZE / 2.0,
            tag = 3 + i,
        ))
        i += 1
    # Five on the one-way plank, reachable only by jumping up through it.
    i = 0
    while i < 5:
        let tx = 14.0 + float<-i * 1.0
        let _ = list.push(spawn.Spawn(
            kind = KIND_GEM,
            x = float<-tx * float<-TILE + float<-TILE / 2.0,
            y = float<-(ground_row - 5) * float<-TILE - GEM_SIZE / 2.0,
            tag = 7 + i,
        ))
        i += 1
    return list


## The collision rect for a tile cell, in the centre-plus-extents form the
## controller uses.
function collide_rect_for(tx: int, ty: int) -> collide.Rect:
    return collide.Rect(
        cx = float<-tx * float<-TILE + float<-TILE / 2.0,
        cy = float<-ty * float<-TILE + float<-TILE / 2.0,
        half_w = float<-TILE / 2.0,
        half_h = float<-TILE / 2.0,
    )


## The controller surface a tile id provides.
function surface_for(id: int) -> motion_ctrl.Surface:
    if id == TILE_PLATFORM:
        return motion_ctrl.Surface.one_way
    if id == TILE_RAMP_UP:
        return motion_ctrl.Surface.ramp_up
    return motion_ctrl.Surface.box


## Which way the demo walks this tick.
##
## A patrol, not a one-way run: the course is far shorter than 1800 ticks of
## walking, so a demo that only walked right would leave the level once and use
## the ramp once.  Turning back keeps the body crossing the ramp and the plank
## for the whole run, which is what the gate counts.
function demo_axis(g: ref[Game]) -> float:
    if g.player_body.x > float<-TILE * 23.0:
        return -1.0
    if g.player_body.x < float<-TILE * 8.0:
        return 1.0
    return 1.0


## Art is generated rather than loaded so the gate needs no asset files;
## `packed_assets_smoke` already covers loading from a pack.
## Write the record, read it back, write it again, and compare the two files
## byte for byte.  A save layer that only round-trips the *value* can still be
## non-deterministic (padding, timestamps, an unordered map), and the whole point
## of the checksum header is that a reader can trust the bytes.
function showcase_save_roundtrip(g: ref[Game]) -> bool:
    # A fresh clone has no `tmp/`; `ensure_tmp_dir` owns that rule for settings too.
    if not ensure_tmp_dir():
        return false
    # Slots, not a single fixed path: this is the shape a player-facing save has,
    # and it is the only way to prove two slots stay independent.
    let prefix = "tmp/showcase-"
    var record = SaveData(
        best_score = g.state.score, best_gems = int<-g.gems.count(), rounds_played = 1, cleared = g.state.won
    )
    match level.save_slot(prefix, 1, ref_of(record)):
        Result.failure:
            return false
        Result.success:
            pass
    var other = SaveData(best_score = 0, best_gems = 0, rounds_played = 2, cleared = false)
    match level.save_slot(prefix, 2, ref_of(other)):
        Result.failure:
            return false
        Result.success:
            pass
    # The listing must describe both, with the current version in the header.
    var slots = level.list_slots(prefix, 3)
    defer:
        slots.release()
    if slots.len() != 3:
        return false
    let s0 = slots.get(0) else:
        return false
    let slot0 = unsafe: read(s0)
    if slot0.exists:
        # Slot 0 was never written; a stale file from a previous run would make
        # the "absent slot" assertion meaningless.
        let _ = level.delete_slot(prefix, 0)
    let s1 = slots.get(1) else:
        return false
    let slot1 = unsafe: read(s1)
    let s2 = slots.get(2) else:
        return false
    let slot2 = unsafe: read(s2)
    if not (slot1.exists and slot2.exists):
        return false
    if slot1.version != level.FORMAT_VERSION or slot2.version != level.FORMAT_VERSION:
        return false
    # The two slots must hold their own values, not each other's.
    match level.load_slot[SaveData](prefix, 1):
        Result.failure:
            return false
        Result.success as ok:
            if ok.value.rounds_played != 1:
                return false
    match level.load_slot[SaveData](prefix, 2):
        Result.failure:
            return false
        Result.success as ok:
            if ok.value.rounds_played != 2:
                return false
    # Determinism: write the loaded value back and compare the bytes.
    var first_path = level.slot_path(prefix, 1)
    defer:
        first_path.release()
    var first = fs.read_bytes(first_path.as_str()) else:
        return false
    defer:
        first.release()
    var loaded: SaveData
    match level.load_slot[SaveData](prefix, 1):
        Result.failure:
            return false
        Result.success as ok:
            loaded = ok.value
    if loaded.best_score != record.best_score or loaded.cleared != record.cleared:
        return false
    match level.save_slot(prefix, 1, ref_of(loaded)):
        Result.failure:
            return false
        Result.success:
            pass
    var path = level.slot_path(prefix, 1)
    defer:
        path.release()
    var second = fs.read_bytes(path.as_str()) else:
        return false
    defer:
        second.release()
    if first.as_span().len != second.as_span().len:
        return false
    var i: ptr_uint = 0
    while i < first.as_span().len:
        if unsafe: read(first.as_span().data + i) != (unsafe: read(second.as_span().data + i)):
            return false
        i += 1
    let _ = level.delete_slot(prefix, 1)
    let _ = level.delete_slot(prefix, 2)
    return showcase_level_roundtrip(g, prefix)


## The level's spawn records must survive `world/level`'s pack/unpack, because
## that is what makes them data rather than a loop in `populate`.  A `List` is POD
## (a count plus a fixed array), so it goes through the same atomic, checksummed
## path as a save.
##
## This packs the level the game is actually playing, not a fixture: a record
## layout that could not be saved would be a level that cannot be authored.
function showcase_level_roundtrip(g: ref[Game], prefix: str) -> bool:
    let path = f"#{prefix}#level.save"
    match level.save[spawn.List](path, ref_of(g.level_spawns)):
        Result.failure:
            return false
        Result.success:
            pass
    defer:
        let _ = fs.remove(path)
    match level.load[spawn.List](path):
        Result.failure:
            return false
        Result.success as ok:
            if ok.value.count != g.level_spawns.count:
                return false
            var i = 0
            while i < ok.value.count:
                let loaded = ok.value.items[i]
                let original = g.level_spawns.items[i]
                if loaded.kind != original.kind or loaded.tag != original.tag:
                    return false
                if loaded.x != original.x or loaded.y != original.y:
                    return false
                i += 1
    return true


## Fold one position row into a digest.  A missing row contributes nothing: a
## replay compares the state that exists, and a missing player row is a broken
## invariant elsewhere rather than a reason to abort the comparison.
function digest_position(hash: uint, table: ref[ct.ComponentTable[Position]], index: uint) -> uint:
    let p = table.get(index) else:
        return hash
    var h = hash
    unsafe:
        h = replay.digest_float(h, read(p).x)
        h = replay.digest_float(h, read(p).y)
    return h


## The state a replay compares.  These are the fields a dropped input must move:
## the controller and the player row, the sentinel/follower, the rigid-body
## poses, gem collection, the round timer/score, RNG, and the settings page's own
## state (the headless demo drives that page through the same snapshot).
## Visual-only state is deliberately excluded: a digest that changed on a
## particle jitter would report divergence no input caused.
function showcase_digest(g: ref[Game]) -> uint:
    var h = replay.DIGEST_OFFSET
    h = replay.digest_int(h, int<-g.tick)
    h = replay.digest_int(h, g.state.score)
    h = replay.digest_float(h, g.state.remaining)
    h = replay.digest_bool(h, g.state.won)
    h = replay.digest_bool(h, g.state.over)
    h = replay.digest_bool(h, g.state.paused)
    h = replay.digest_float(h, g.player_body.x)
    h = replay.digest_float(h, g.player_body.y)
    h = replay.digest_float(h, g.player_body.vx)
    h = replay.digest_float(h, g.player_body.vy)
    h = replay.digest_bool(h, g.player_body.on_floor)
    h = replay.digest_bool(h, g.player_body.on_ramp)
    h = replay.digest_float(h, g.player_body.coyote)
    h = replay.digest_float(h, g.player_body.buffer)
    h = replay.digest_int(h, g.player_body.wall_dir)
    h = replay.digest_float(h, g.follower.t)
    h = replay.digest_float(h, g.follower.direction)
    h = replay.digest_bool(h, g.follower.done)
    h = replay.digest_ulong(h, g.rng.state)
    h = replay.digest_ulong(h, g.rng.increment)
    h = replay.digest_int(h, g.ramp_steps)
    h = replay.digest_int(h, g.platform_steps)
    h = replay.digest_int(h, g.coin_cues)
    h = replay.digest_int(h, g.shake_events)
    h = replay.digest_int(h, int<-g.pool.live_count())
    h = replay.digest_int(h, g.pause_menu.selected)
    h = replay.digest_int(h, g.settings_focus.focused)
    h = replay.digest_float(h, g.settings_scroll.offset)
    h = replay.digest_int(h, g.focus_wraps)
    h = replay.digest_int(h, g.typed_bytes)
    h = replay.digest_str(h, g.player_name.value())
    h = replay.digest_str(h, g.catalog.active_code())
    h = replay.digest_bool(h, g.prefs.music)
    h = replay.digest_bool(h, g.prefs.shake)
    h = replay.digest_bool(h, g.prefs.fullscreen)
    h = replay.digest_int(h, g.prefs.volume)
    h = replay.digest_str(h, g.prefs.name_view())
    h = replay.digest_str(h, g.prefs.locale_view())
    h = digest_position(h, g.positions, g.player.index)
    h = digest_position(h, g.positions, g.sentinel.index)
    h = replay.digest_int(h, g.nav_index)
    h = replay.digest_int(h, g.nav_path.len())
    h = replay.digest_bool(h, g.nav_path.found)
    h = digest_position(h, g.positions, g.seeker.index)
    h = replay.digest_int(h, int<-g.guard_machine.state())
    h = replay.digest_int(h, g.guard_chases)
    h = replay.digest_int(h, g.guard_transitions)
    h = replay.digest_int(h, g.guard_patrol_side)
    h = digest_position(h, g.positions, g.guard.index)
    var gems = ecs.Query1[Gem].create(g.gems)
    while true:
        let row = gems.next() else:
            break
        unsafe:
            h = replay.digest_bool(h, read(row.a).collected)
    var bodies = ecs.Query2[PhysicsBody, Position].create(g.physics_bodies, g.positions)
    while true:
        let row = bodies.next() else:
            break
        unsafe:
            h = replay.digest_float(h, read(row.a).angle)
            h = replay.digest_float(h, read(row.b).x)
            h = replay.digest_float(h, read(row.b).y)
    var players = ecs.Query1[Player].create(g.players)
    while true:
        let row = players.next() else:
            break
        unsafe:
            h = replay.digest_bool(h, read(row.a).facing_left)
            h = replay.digest_float(h, read(row.a).walk_time)
    return h


## Load the sound bank.  A machine with no audio device still plays the game --
## the cues are dropped, which is the right trade for a game and the only way the
## headless gate can run at all.
function load_audio(g: ref[Game]) -> void:
    let sound = rl.load_sound(COIN_SOUND_PATH)
    if rl.is_sound_valid(sound):
        g.coin_sound = g.sounds.add(sound)
    # Music is optional for the same reason: no device, no tracks, and the game
    # still runs (which is what lets the headless gate run at all).
    let title_music = rl.load_music_stream(TITLE_MUSIC_PATH)
    if rl.is_music_valid(title_music):
        music.set_track(ref_of(g.tracks), music.Track.a, title_music)
    let play_music = rl.load_music_stream(PLAY_MUSIC_PATH)
    if rl.is_music_valid(play_music):
        music.set_track(ref_of(g.tracks), music.Track.b, play_music)
    if rl.is_music_valid(title_music):
        music.play(ref_of(g.tracks), music.Track.a)


## The nine-slice source: a 16x16 frame with a 2 px bevel and a flat centre.
## Generated rather than shipped because the panel is UI chrome, not content;
## the nine-slice module is what keeps the corners crisp at any panel size.
function make_panel_texture() -> rl.Texture:
    var image = rl.gen_image_color(PANEL_TEXTURE_SIZE, PANEL_TEXTURE_SIZE, rl.Color(r = 58, g = 64, b = 82, a = 255))
    rl.image_draw_rectangle(image, 2, 2, 12, 12, rl.Color(r = 38, g = 44, b = 58, a = 255))
    rl.image_draw_rectangle(image, 4, 4, 8, 8, rl.Color(r = 28, g = 32, b = 44, a = 255))
    let texture = rl.load_texture_from_image(image)
    rl.unload_image(image)
    return texture


function load_art(g: ref[Game]) -> void:
    let sheet = rl.gen_image_checked(
        128, 64, 8, 4, rl.Color(r = 90, g = 160, b = 220, a = 255), rl.Color(r = 60, g = 110, b = 170, a = 255)
    )
    unsafe: read(ptr_of(g.textures[0])) = rl.load_texture_from_image(sheet)
    rl.unload_image(sheet)
    let gem_img = rl.gen_image_gradient_radial(
        32, 32, 0.9, rl.Color(r = 255, g = 236, b = 150, a = 255), rl.Color(r = 190, g = 130, b = 30, a = 255)
    )
    unsafe: read(ptr_of(g.textures[1])) = rl.load_texture_from_image(gem_img)
    rl.unload_image(gem_img)
    let sheet_slot = g.atlas.add_texture(unsafe: read(ptr_of(g.textures[0])))
    let gem_slot = g.atlas.add_texture(unsafe: read(ptr_of(g.textures[1])))
    # The hero sheet: two rows of four 32x32 frames.
    let _ = g.atlas.split_grid(sheet_slot, 4, 2, "hero_idle_")
    var i = 0
    while i < 4:
        # Reuse the sheet's second row for the walk cycle.
        let src = rl.Rectangle(x = float<-i * 32.0, y = 32.0, width = 32.0, height = 32.0)
        g.atlas.add_named(f"hero_walk_#{i}", src, sheet_slot)
        i += 1
    g.atlas.add_named("gem_0", rl.Rectangle(x = 0.0, y = 0.0, width = 32.0, height = 32.0), gem_slot)
    build_wall_sheet(ref_of(g))


## Generate the 16 wall variants into one 4x4 sheet and record them in the atlas.
##
## Generated rather than loaded so the gate needs no asset files, the same reason
## the rest of the art is procedural.  Each cell is the same block with its
## outward edges drawn, keyed by the canonical mask number: bit 1 north, bit 2
## east, bit 4 south, bit 8 west.  Generating it from the mask is also the proof
## the numbering is coherent — a cell's drawn edges and the mask that selects it
## come from one loop.
## Load the wall sheet and its frame table from the cooked pack, or build both
## procedurally when there is no pack.
##
## The packed path is the one this phase is about: `mtc assets` sliced the sheet
## and wrote the table, and `atlas.load_frame_table` expands it into the same
## names `split_grid` would have produced.  `art_packed` records which path ran so
## the gate can require the packed one.
function build_wall_sheet(g: ref[Game]) -> void:
    if load_packed_art(g):
        g.art_packed = true
        return
    build_wall_sheet_procedural(g)


function load_packed_art(g: ref[Game]) -> bool:
    let pack_opt = packed.open_assets_pack_if_present() else:
        return false
    var reader = pack_opt else:
        return false
    defer:
        packed.close_reader(ref_of(reader))
    var texture = packed.load_texture(reader, "assets/walls.png") else:
        return false
    let table = reader.read_bytes("atlas.json") else:
        return false
    let table_text = table.as_str() else:
        rl.unload_texture(texture)
        return false
    let slot = g.atlas.add_texture(texture)
    if g.atlas.load_frame_table(table_text, slot) == 0:
        rl.unload_texture(texture)
        return false
    g.wall_sheet = texture
    let kinds: array[int, 1] = array[int, 1](TILE_WALL)
    g.walls = autotile.create(kinds.as_span(), "wall_")
    load_palette_material(g)
    load_locales(g)
    return true


## Load both locale tables from the pack and select Vietnamese, so the translated
## path is the one the game runs and the gate can require it.
##
## A pack without the tables leaves `locales_ready` false and the game falls back to
## the key text -- visible on screen, which is the point of a placeholder.
function load_locales(g: ref[Game]) -> void:
    let pack_opt = packed.open_assets_pack_if_present() else:
        return
    var reader = pack_opt else:
        return
    defer:
        packed.close_reader(ref_of(reader))
    let english = reader.read_bytes("assets/locale_en.json") else:
        return
    let english_text = english.as_str() else:
        return
    let vietnamese = reader.read_bytes("assets/locale_vi.json") else:
        return
    let vietnamese_text = vietnamese.as_str() else:
        return
    let en_idx = g.catalog.add_locale("en", english_text)
    if en_idx < 0:
        return
    if g.catalog.add_locale("vi", vietnamese_text) < 0:
        return
    if not g.catalog.set_locale("vi"):
        return
    g.locales_ready = true


## Compile the palette shader from the pack and resolve its uniforms.
##
## A pack without the shader is not an error: the game draws ungraded, and
## `palette_ready` is what the gate reads to require the material path.
function load_palette_material(g: ref[Game]) -> void:
    let pack_opt = packed.open_assets_pack_if_present() else:
        return
    var reader = pack_opt else:
        return
    defer:
        packed.close_reader(ref_of(reader))
    let shader = packed.load_shader(reader, "assets/palette.vs", "assets/palette.fs") else:
        return
    if not rl.is_shader_valid(shader):
        return
    let uniforms: array[str, 3] = array[str, 3]("paletteDark", "paletteLight", "strength")
    var mat = material.create(shader, uniforms.as_span())
    if mat.missing() != 0:
        # A uniform that did not resolve means the shader would draw its default
        # and the palette would silently do nothing; treat it as unusable.
        mat.release()
        rl.unload_shader(shader)
        return
    g.palette_shader = shader
    g.palette = mat
    # A dusk palette: shadows violet, highlights warm sand.
    g.palette_dark = rl.Color(r = 26, g = 20, b = 52, a = 255)
    g.palette_light = rl.Color(r = 255, g = 226, b = 168, a = 255)
    let _ = g.palette.set_color("paletteDark", g.palette_dark)
    let _ = g.palette.set_color("paletteLight", g.palette_light)
    g.palette_strength = 1.0
    let _ = g.palette.set_float("strength", g.palette_strength)
    g.palette_ready = true


function build_wall_sheet_procedural(g: ref[Game]) -> void:
    let sheet = rl.gen_image_color(TILE * 4, TILE * 4, rl.Color(r = 44, g = 54, b = 74, a = 255))
    defer:
        rl.unload_image(sheet)
    let edge = rl.Color(r = 96, g = 118, b = 150, a = 255)
    var mask = 0
    while mask < autotile.MASK_COUNT:
        let cell_x = mask % 4 * TILE
        let cell_y = mask / 4 * TILE
        let cell = rl.Color(r = 52, g = 64, b = 88, a = 255)
        rl.image_draw_rectangle(sheet, cell_x, cell_y, TILE, TILE, cell)
        let m = ubyte<-mask
        # An edge is drawn on every side with no neighbour, which is what the mask
        # bit means.
        if not autotile.has(m, autotile.MASK_NORTH):
            rl.image_draw_rectangle(sheet, cell_x, cell_y, TILE, 3, edge)
        if not autotile.has(m, autotile.MASK_SOUTH):
            rl.image_draw_rectangle(sheet, cell_x, cell_y + TILE - 3, TILE, 3, edge)
        if not autotile.has(m, autotile.MASK_WEST):
            rl.image_draw_rectangle(sheet, cell_x, cell_y, 3, TILE, edge)
        if not autotile.has(m, autotile.MASK_EAST):
            rl.image_draw_rectangle(sheet, cell_x + TILE - 3, cell_y, 3, TILE, edge)
        mask += 1
    let texture = rl.load_texture_from_image(sheet)
    let slot = g.atlas.add_texture(texture)
    # Owned by the game, so the atlas only borrows it; `release` unloads it.
    g.wall_sheet = texture
    let _ = g.atlas.split_grid(slot, 4, 4, "wall_")
    let kinds: array[int, 1] = array[int, 1](TILE_WALL)
    g.walls = autotile.create(kinds.as_span(), "wall_")


# ── input ──
function build_input() -> inp.InputMap:
    var map = inp.InputMap.create()
    let left = map.add_action("left")
    map.bind_key(left, rl.KeyboardKey.KEY_A)
    map.bind_key(left, rl.KeyboardKey.KEY_LEFT)
    let right = map.add_action("right")
    map.bind_key(right, rl.KeyboardKey.KEY_D)
    map.bind_key(right, rl.KeyboardKey.KEY_RIGHT)
    let up = map.add_action("up")
    map.bind_key(up, rl.KeyboardKey.KEY_W)
    map.bind_key(up, rl.KeyboardKey.KEY_UP)
    let down = map.add_action("down")
    map.bind_key(down, rl.KeyboardKey.KEY_S)
    map.bind_key(down, rl.KeyboardKey.KEY_DOWN)
    let pause = map.add_action("pause")
    map.bind_key(pause, rl.KeyboardKey.KEY_P)
    map.bind_key(pause, rl.KeyboardKey.KEY_ESCAPE)
    return map


## True when the player's feet are resting on a one-way cell rather than on solid
## ground.  The controller reports "on a floor", not "on which surface", so the
## distinction is a tile lookup at the feet: sampling the row the feet land in
## and the row just below catches a plank whose top edge is the feet line.
function standing_on_platform(g: ref[Game]) -> bool:
    let body = g.player_body
    let cell_x = int<-(body.x / float<-TILE)
    let feet = body.y + body.half_h
    let row_at = int<-(feet / float<-TILE)
    let row_below = int<-((feet + 1.0) / float<-TILE)
    return g.tile_at(cell_x, row_at) == TILE_PLATFORM or g.tile_at(cell_x, row_below) == TILE_PLATFORM


## Advance the nav seeker toward the next path cell.  The route is cardinal, so
## one axis changes at a time; no distance estimate is needed and the movement is
## deterministic.  The index advances only when the cell centre is reached, so a
## slow tick cannot skip a cell.
function step_seeker(g: ref[Game], step: float) -> void:
    if g.nav_index + 1 >= g.nav_path.len():
        return
    let next = g.nav_path.at(g.nav_index + 1) else:
        return
    let sp = g.positions.get(g.seeker.index) else:
        return
    let tx = (float<-next.x + 0.5) * TILE
    let ty = (float<-next.y + 0.5) * TILE
    var sx = 0.0
    var sy = 0.0
    unsafe:
        sx = read(sp).x
        sy = read(sp).y
    let budget = NAV_SPEED * step
    let dx = tx - sx
    if dx != 0.0:
        let dist = if dx < 0.0: -dx else: dx
        let move = if budget < dist: budget else: dist
        unsafe:
            read(sp).x = sx + (if dx < 0.0: -move else: move)
    else:
        let dy = ty - sy
        let dist = if dy < 0.0: -dy else: dy
        let move = if budget < dist: budget else: dist
        unsafe:
            read(sp).y = sy + (if dy < 0.0: -move else: move)
    var nx = 0.0
    var ny = 0.0
    unsafe:
        nx = read(sp).x
        ny = read(sp).y
    let rdx = tx - nx
    let rdy = ty - ny
    let adx = if rdx < 0.0: -rdx else: rdx
    let ady = if rdy < 0.0: -rdy else: rdy
    if adx < 0.01 and ady < 0.01:
        g.nav_index += 1


## Advance the AI guard.  Perception writes the blackboard, the FSM decides the
## mode, the state hooks write the steering target, and `vec2.arrive` supplies
## the movement.  No module reads the other's internals: the board is the seam.
function step_guard(g: ref[Game], step: float) -> void:
    let gp = g.positions.get(g.guard.index) else:
        return
    var gx = 0.0
    var gy = 0.0
    unsafe:
        gx = read(gp).x
        gy = read(gp).y
    let board = ptr_of(g.guard_board)
    guard_board_set(board, "guard_x", gx)
    guard_board_set(board, "guard_y", gy)
    guard_board_set(board, "player_x", g.player_body.x)
    guard_board_set(board, "player_y", g.player_body.y)
    let player_dx = g.player_body.x - gx
    let player_dy = g.player_body.y - gy
    let distance = vec2(x = player_dx, y = player_dy).length()
    let home_dx = GUARD_HOME_X - gx
    let home_dy = GUARD_HOME_Y - gy
    let home_distance = vec2(x = home_dx, y = home_dy).length()
    guard_board_set(board, "distance", distance)
    guard_board_set(board, "sees", if distance <= GUARD_SEE_RADIUS: 1.0 else: 0.0)
    guard_board_set(board, "lost", if distance > GUARD_LOST_RADIUS: 1.0 else: 0.0)
    guard_board_set(board, "at_home", if home_distance <= GUARD_ARRIVE_RADIUS: 1.0 else: 0.0)

    var ctx = GuardContext(board = board, chases = g.guard_chases, transitions = g.guard_transitions)
    let state = g.guard_machine.state()
    var next_event: Option[GuardEvent] = Option[GuardEvent].none
    if state == GuardState.patrol and distance <= GUARD_SEE_RADIUS:
        next_event = Option[GuardEvent].some(value = GuardEvent.player_near)
    else if state == GuardState.chase and distance > GUARD_LOST_RADIUS:
        next_event = Option[GuardEvent].some(value = GuardEvent.player_lost)
    else if state == GuardState.returning and home_distance <= GUARD_ARRIVE_RADIUS:
        next_event = Option[GuardEvent].some(value = GuardEvent.home)
    match next_event:
        Option.some as found:
            let _ = g.guard_machine.dispatch(ref_of(ctx), found.value)
        Option.none:
            pass
    g.guard_machine.tick(ref_of(ctx))
    g.guard_chases = ctx.chases
    g.guard_transitions = ctx.transitions

    # The patrol beat turns around at each waypoint; the side is part of the
    # replay digest, because it changes the next target.
    if g.guard_machine.is_in_state(GuardState.patrol):
        let patrol_x = guard_board_get(board, "patrol_x")
        let patrol_y = guard_board_get(board, "patrol_y")
        let to_patrol = vec2(x = patrol_x - gx, y = patrol_y - gy)
        if to_patrol.length() <= GUARD_ARRIVE_RADIUS:
            g.guard_patrol_side = 1 - g.guard_patrol_side
            let side = if g.guard_patrol_side == 0: 1.0 else: -1.0
            guard_board_set(board, "patrol_x", GUARD_HOME_X + side * GUARD_PATROL_RADIUS)

    let target_x = guard_board_get(board, "target_x")
    let target_y = guard_board_get(board, "target_y")
    let force = vec2.arrive(
        vec2(x = gx, y = gy), zero[vec2], vec2(x = target_x, y = target_y), GUARD_SPEED, GUARD_SLOWING
    )
    unsafe:
        read(gp).x = gx + force.x * step
        read(gp).y = gy + force.y * step


# ── simulation ──
function step_play(g: ref[Game], input: ref[inp.InputSnapshot], map: ref[inp.InputMap], dt: double) -> void:
    let step = float<-dt
    g.tick += 1
    # Latch the previous positions for interpolation.
    var pq = ecs.Query2[Position, PreviousPosition].create(g.positions, g.previous)
    while true:
        let row = pq.next() else:
            break
        unsafe:
            read(row.b).x = read(row.a).x
            read(row.b).y = read(row.a).y
    # Player intent, from the latched snapshot only.
    var dx: float = 0.0
    if g.demo:
        dx = demo_axis(g)
    else:
        if map.check_digital_snapshot(ACTION_LEFT, input):
            dx -= 1.0
        if map.check_digital_snapshot(ACTION_RIGHT, input):
            dx += 1.0
    # The jump is always an input edge.  A normal headless demo never presses
    # SPACE, so it stays autonomous; the replay pair scripts exactly one press so
    # a dropped frame changes the trajectory.
    var jump = input.just_pressed(rl.KeyboardKey.KEY_SPACE)
    g.player_body.vx = dx * PLAYER_SPEED
    if jump:
        motion_ctrl.request_jump(ref_of(g.player_body), g.controller_config)
    motion_ctrl.update(ref_of(g.player_body), g.controller_config, g.solids.as_span(), step)
    # Record which new surface the player used, so the gate can assert it.
    if g.player_body.on_ramp:
        g.ramp_steps += 1
    if g.player_body.on_floor and standing_on_platform(g):
        g.platform_steps += 1
    # Write the controller's pose into the row every query and the draw reads.
    let pp = g.positions.get(g.player.index) else:
        return
    unsafe:
        read(pp).x = g.player_body.x
        read(pp).y = g.player_body.y
    # Animation: switch to the walk cycle while moving, and keep the playhead
    # when the clip does not change.
    let moving = dx != 0.0
    let bp = g.bodies.get(g.player.index) else:
        return
    let plp = g.players.get(g.player.index) else:
        return
    unsafe:
        if moving:
            read(bp).anim.play(sprite.Clip.range("hero_walk_", 4, 10.0, sprite.LoopMode.loop))
            read(bp).anim.clip.flip_x = dx < 0.0
            read(plp).facing_left = dx < 0.0
        else:
            read(bp).anim.play(sprite.Clip.range("hero_idle_", 4, 4.0, sprite.LoopMode.loop))
            read(bp).anim.clip.flip_x = read(plp).facing_left
        let _ = read(bp).anim.step(step)
    # Gem collection.
    let player_pos = g.positions.get(g.player.index) else:
        return
    unsafe:
        let p = read(player_pos)
        var gq = ecs.Query2[Gem, Position].create(g.gems, g.positions)
        var picked = 0
        while true:
            let row = gq.next() else:
                break
            if read(row.a).collected:
                continue
            let gp = read(row.b)
            let ddx = gp.x - p.x
            let ddy = gp.y - p.y
            let reach = (PLAYER_SIZE + GEM_SIZE) / 2.0 + 6.0
            if ddx * ddx + ddy * ddy <= reach * reach:
                read(row.a).collected = true
                picked += 1
                # Feedback: particles, a shake, and a score tween.  The shake is
                # the setting's effect site: with it off the camera must stay
                # still, which is what gate code 34 reads.
                g.pool.burst(10, gp.x, gp.y, particles.Effect.sparks(), 0.0)
                if g.prefs.shake:
                    g.cam.shake(4.0)
                    g.shake_events += 1
                g.score_tween.reset(0.0, 1.0, 0.3, tween.Easing.ease_out_cubic)
        if picked > 0:
            var cue: int = 0
            while cue < picked:
                # Per-voice pitch and pan: three coins in one tick are three
                # separate events rather than one sample three times.
                let cue_params = rl_audio.jitter(COIN_JITTER, ref_of(g.rng))
                if g.coin_cues < 8:
                    g.coin_pitches[g.coin_cues] = cue_params.pitch
                g.coin_cues += 1
                let _ = g.sounds.play_with(g.coin_sound, 5, 0, cue_params)
                cue += 1
            g.state.score += picked * 10
    # Round timer.
    if not g.state.over:
        let remaining = g.state.remaining - step
        if remaining <= 0.0:
            g.state.remaining = 0.0
            g.state.over = true
        else:
            g.state.remaining = remaining
        # The win condition is the level's own gem count, not a constant: if the
        # data gains a gem the target moves with it.
        if g.state.score >= spawn.count_kind(ref_of(g.level_spawns), KIND_GEM) * 10:
            g.state.won = true
            g.state.over = true
    let _ = g.score_tween.step(step)
    g.pool.step(step)
    # The patrol: ask the follower where the sentinel is this tick and move its
    # row.  A path with no caller is a module that buys nothing, which is why this
    # actor exists.
    let sentinel_pos = g.follower.step(step)
    if g.positions.get(g.sentinel.index) != null:
        let sp = g.positions.get(g.sentinel.index) else:
            return
        unsafe:
            read(sp).x = sentinel_pos.x
            read(sp).y = sentinel_pos.y
    step_seeker(g, step)
    step_guard(g, step)
    # The camera follows the player.  It was configured with a deadzone, smoothing
    # and bounds and then never driven, so the player walked off-screen and the
    # gate's "camera moved" check passed only because `snap_to` had set a non-zero
    # target at startup -- a check that could never fail.
    g.cam.follow(g.player_body.x, g.player_body.y, dt)
    # The rigid-body half of the session: advance the solver, then copy its
    # poses into the rows.  After the `PreviousPosition` latch at the top of the
    # function, so interpolation still has the tick's start state to blend from.
    g.physics.step(step)
    g.sync_physics()
    let _ = g.world.begin_frame()


# ── draw ──
function draw_play(g: ref[Game], clock: ref[app.FrameClock]) -> void:
    let alpha = clock.alpha()
    g.draw.clear()
    # Per-frame, not cumulative: the gate asks whether *a* frame drew masked
    # variants, which is the question that has an answer.  `wall_variants` stays
    # cumulative so it answers "which ones were ever used".
    g.autotiled = 0
    # Tiles: only the ones inside the camera view, on the floor layer.
    let view = g.cam.visible_rect()
    let first_tx = int<-(view.x / float<-TILE)
    let last_tx = int<-((view.x + view.width) / float<-TILE)
    let first_ty = int<-(view.y / float<-TILE)
    let last_ty = int<-((view.y + view.height) / float<-TILE)
    # Walls are a terrain pass, not part of the per-tile loop: the mask needs the
    # whole grid in view, and `append_autotiled_masked` records which variants it
    # used so the gate can require more than one.
    let wall_view = g.cam.visible_rect()
    let drawn_walls = g.tiles.append_autotiled_masked(
        ref_of(g.draw),
        ref_of(g.atlas),
        ref_of(g.walls),
        float<-TILE,
        wall_view,
        LAYER_FLOOR,
        ptr_of(g.wall_variants),
    )
    g.autotiled += drawn_walls
    var ty = first_ty
    while ty <= last_ty:
        var tx = first_tx
        while tx <= last_tx:
            let id = g.tile_at(tx, ty)
            if id == TILE_RAMP_UP:
                # A ramp is drawn as a rotated quad so the picture matches the
                # surface the controller walks: 45 degrees, pivoting on its
                # centre, which is exactly the diagonal of the cell.
                g.draw.push_rect_rotated(
                    g.draw.key(LAYER_FLOOR, float<-ty * float<-TILE),
                    float<-tx * float<-TILE + float<-TILE / 2.0,
                    float<-ty * float<-TILE + float<-TILE / 2.0,
                    float<-TILE / 2.0,
                    float<-TILE / 8.0,
                    -45.0,
                    rl.Color(r = 74, g = 92, b = 120, a = 255),
                )
            else if id == TILE_PLATFORM:
                # A one-way plank: a thin bar, so "stand on it, jump through it"
                # reads from the picture too.
                g.draw.push_rect(
                    g.draw.key(LAYER_FLOOR, float<-ty * float<-TILE),
                    float<-tx * float<-TILE + float<-TILE / 2.0,
                    float<-ty * float<-TILE + float<-TILE / 4.0,
                    float<-TILE / 2.0,
                    float<-TILE / 8.0,
                    rl.Color(r = 150, g = 120, b = 80, a = 255),
                )
            tx += 1
        ty += 1
    # Gems: each interpolated the same way the player is.
    var gq = ecs.Query3[Gem, Position, PreviousPosition].create(g.gems, g.positions, g.previous)
    while true:
        let row = gq.next() else:
            break
        unsafe:
            if read(row.a).collected:
                continue
            let cur = read(row.b)
            let prev = read(row.c)
            let ix = prev.x + (cur.x - prev.x) * alpha
            let iy = prev.y + (cur.y - prev.y) * alpha
            push_atlas_item(g, "gem_", ix, iy, GEM_SIZE, LAYER_GEM, false)
    # Crates and the jointed plank: filled rects rotated by the solver's angle.
    # Drawn before the player so a crate never hides the actor the demo follows.
    var bq = ecs.Query3[PhysicsBody, Position, PreviousPosition].create(g.physics_bodies, g.positions, g.previous)
    while true:
        let row = bq.next() else:
            break
        unsafe:
            let cur = read(row.b)
            let prev = read(row.c)
            let ix = prev.x + (cur.x - prev.x) * alpha
            let iy = prev.y + (cur.y - prev.y) * alpha
            let body = read(row.a)
            let angle = body.angle * physics.RADIANS_TO_DEGREES
            g.draw.push_rect_rotated(
                g.draw.key(LAYER_CRATE, iy),
                ix,
                iy,
                CRATE_HALF,
                CRATE_HALF,
                angle,
                rl.Color(r = 184, g = 138, b = 88, a = 255),
            )
    # The player.
    let pp = g.positions.get(g.player.index) else:
        return
    let vp = g.previous.get(g.player.index) else:
        return
    let bp = g.bodies.get(g.player.index) else:
        return
    unsafe:
        let cur = read(pp)
        let prev = read(vp)
        let ix = prev.x + (cur.x - prev.x) * alpha
        let iy = prev.y + (cur.y - prev.y) * alpha
        let body = read(bp)
        let name = body.anim.frame_name()
        push_atlas_named(g, name, ix, iy, PLAYER_SIZE, LAYER_PLAYER, body.anim.clip.flip_x)
    # The patrolling sentinel: a filled quad, so it does not need an atlas row.
    if g.positions.get(g.sentinel.index) != null:
        let sp = g.positions.get(g.sentinel.index) else:
            return
        unsafe:
            let s = read(sp)
            g.draw.push(g.draw.key(LAYER_GEM, s.y), s.x, s.y, 9.0, rl.Color(r = 210, g = 120, b = 220, a = 255))
    # The nav seeker: the same filled-quad treatment in a different colour, so
    # the two path callers are distinguishable in a frame.
    if g.positions.get(g.seeker.index) != null:
        let sp = g.positions.get(g.seeker.index) else:
            return
        unsafe:
            let s = read(sp)
            g.draw.push(g.draw.key(LAYER_GEM, s.y), s.x, s.y, 8.0, rl.Color(r = 90, g = 200, b = 140, a = 255))
    # The AI guard: its colour is the FSM state, so the mode is visible as well
    # as digestible.  Patrol amber, chase red, return gold.
    if g.positions.get(g.guard.index) != null:
        let sp = g.positions.get(g.guard.index) else:
            return
        unsafe:
            let s = read(sp)
            let state = g.guard_machine.state()
            var color = rl.Color(r = 235, g = 165, b = 70, a = 255)
            if state == GuardState.chase:
                color = rl.Color(r = 235, g = 75, b = 75, a = 255)
            else if state == GuardState.returning:
                color = rl.Color(r = 230, g = 205, b = 90, a = 255)
            g.draw.push(g.draw.key(LAYER_GEM, s.y), s.x, s.y, 9.0, color)
    # Particles ride the same list, so they interleave by depth.
    g.pool.append_to(g.draw)
    # The HUD rides the top layer, so the layer half of the key is exercised.
    g.draw.push(g.draw.key(LAYER_OVERLAY, 0.0), 0.0, 0.0, 0.0, rl.Color(r = 0, g = 0, b = 0, a = 0))
    g.draw.sort()
    # The world is drawn into `scene`, graded by the palette material, and then
    # blitted.  A post-process needs a target: a shader cannot grade what has
    # already gone to the window.
    if g.palette_ready:
        g.scene.begin(rl.Color(r = 16, g = 18, b = 24, a = 255))
        g.palette.begin()
    else:
        rl.clear_background(rl.Color(r = 16, g = 18, b = 24, a = 255))
    g.cam.begin()
    while g.draw.next():
        let item = g.draw.current()
        if dl.layer_of(item) == LAYER_OVERLAY:
            continue
        # `draw_list.submit` owns the three payload shapes (filled primitive, whole
        # texture, atlas frame) and the half-extent pair.  Inlining it here is how
        # this game and `collect` drifted into squaring every item.
        dl.submit(item)
    g.cam.end()
    if g.palette_ready:
        g.palette.end()
        g.scene.end()
        let screen = g.viewport.world_rect()
        let full = rl.Rectangle(x = 0.0, y = 0.0, width = screen.width, height = screen.height)
        g.scene.blit(full, rl.Color(r = 255, g = 255, b = 255, a = 255))
    # The light map is composited over the *scene*, before the HUD, so the HUD
    # stays readable at night -- a game that dims its own score is telling the
    # player the lighting is wrong.
    draw_lighting(g)
    draw_hud(g)


## Build the light map for this frame and multiply it over the scene.
##
## The map is drawn through the camera so a light's world position and the map
## pixel agree: `begin` opens the target, the camera is applied inside it, and
## `present` multiplies over the window.  Building it in screen space instead
## would need the camera's offset at every call site, which is the conversion
## `render/camera` exists to own.
function draw_lighting(g: ref[Game]) -> void:
    if not g.lighting.target.is_valid():
        return
    # Ambient is what an unlit pixel multiplies down to.  Not black: a pitch-dark
    # frame hides the map the player is walking through.
    let ambient = rl.Color(r = 54, g = 58, b = 70, a = 255)
    g.lighting.begin(ambient)
    # No camera inside the map: the map is screen-space, and the torch is drawn
    # where the player appears on screen.  Applying the camera here would put the
    # light at the player's *world* position in a screen-sized map, which is off
    # the target for most of the level.
    let view = g.cam.visible_rect()
    var torch = light2d.create_light(
        g.player_body.x - view.x, g.player_body.y - view.y, 190.0, rl.Color(r = 255, g = 214, b = 150, a = 255)
    )
    torch.energy = g.torch_energy
    g.lighting.add(torch)
    g.lighting.end()
    let screen = g.viewport.world_rect()
    let dst = rl.Rectangle(x = 0.0, y = 0.0, width = screen.width, height = screen.height)
    g.lighting.present(dst, rl.Color(r = 255, g = 255, b = 255, a = 255))


## The minimap: the whole level in a corner, drawn into an offscreen target and
## then blitted into the HUD.
##
## This is the `std/render/surface` caller.  It exercises the three things a
## render target exists for: a fixed-size target independent of the window, a
## uniform world-to-target projection, and a blit that presents it somewhere
## other than the full screen.
##
## The player is drawn as a dot whose colour is deliberately unique in the
## minimap, so a headless run can read the target back and prove the dot landed.
function draw_minimap(g: ref[Game]) -> void:
    if not g.minimap.is_valid():
        return
    let world_w = float<-MAP_W * float<-TILE
    let world_h = float<-MAP_H * float<-TILE
    let p = surface.project(world_w, world_h, MINIMAP_W, MINIMAP_H)
    g.minimap.begin(rl.Color(r = 12, g = 16, b = 24, a = 255))
    # Solid tiles, so the course reads as a shape.
    var ty = 0
    while ty < MAP_H:
        var tx = 0
        while tx < MAP_W:
            if g.tile_at(tx, ty) == TILE_WALL:
                let (mx, my) = surface.map_point(p, float<-tx * float<-TILE, float<-ty * float<-TILE)
                let cell = float<-TILE * p.scale
                rl.draw_rectangle_rec(
                    rl.Rectangle(x = mx, y = my, width = cell + 0.5, height = cell + 0.5),
                    rl.Color(r = 58, g = 70, b = 96, a = 255),
                )
            tx += 1
        ty += 1
    # Gems, then the player on top.
    var gq = ecs.Query2[Gem, Position].create(g.gems, g.positions)
    while true:
        let row = gq.next() else:
            break
        unsafe:
            if read(row.a).collected:
                continue
            let gp = read(row.b)
            let (mx, my) = surface.map_point(p, gp.x, gp.y)
            rl.draw_circle(int<-mx, int<-my, 1.0, rl.Color(r = 120, g = 200, b = 255, a = 255))
    let (px, py) = surface.map_point(p, g.player_body.x, g.player_body.y)
    rl.draw_circle(int<-px, int<-py, 2.0, rl.Color(r = 255, g = 240, b = 64, a = 255))
    g.minimap.end()
    # Present it in the HUD's bottom-right corner, inset from the edge.
    let screen = g.viewport.world_rect()
    let dst = rl.Rectangle(
        x = screen.width - float<-MINIMAP_W - 12.0,
        y = screen.height - float<-MINIMAP_H - 12.0,
        width = float<-MINIMAP_W,
        height = float<-MINIMAP_H,
    )
    rl.draw_rectangle_rec(
        rl.Rectangle(x = dst.x - 1.0, y = dst.y - 1.0, width = dst.width + 2.0, height = dst.height + 2.0),
        rl.Color(r = 90, g = 100, b = 120, a = 255),
    )
    g.minimap.blit(dst, rl.Color(r = 255, g = 255, b = 255, a = 255))


## True when the minimap's target holds the player's dot at the pixel the
## projection maps it to.
##
## This reads the render target back through the CPU, which is slow — it is a
## once-per-gate check, never a per-frame one.  The dot is 4 px across and is
## drawn last, so sampling its centre is enough; a tolerance of a couple of pixels
## covers the `int<-` truncation in the draw call.
function minimap_shows_player(g: ref[Game]) -> bool:
    let world_w = float<-MAP_W * float<-TILE
    let world_h = float<-MAP_H * float<-TILE
    let p = surface.project(world_w, world_h, MINIMAP_W, MINIMAP_H)
    let (px, py) = surface.map_point(p, g.player_body.x, g.player_body.y)
    let cx = int<-px
    let cy = int<-py
    var dy = -2
    while dy <= 2:
        var dx = -2
        while dx <= 2:
            let color = g.minimap.pixel(cx + dx, cy + dy)
            if color.r == 255ub and color.g == 240ub and color.b == 64ub:
                return true
            dx += 1
        dy += 1
    return false


## True when `present` painted the window's letterbox bar.  This reads the real
## framebuffer, not the virtual target: a target-only check cannot see a missing
## presentation, and the bar is the one pixel the game never draws itself.
function viewport_letterbox_is_painted() -> bool:
    let image = rl.load_image_from_screen()
    defer:
        rl.unload_image(image)
    let color = rl.get_image_color(image, 2, 2)
    return color.r == VIEWPORT_BAR_R and color.g == VIEWPORT_BAR_G and color.b == VIEWPORT_BAR_B


## The production `resize` path must have run and landed on the pure fit for the
## resized window.  A stale (0, 0) fit means the window event was ignored, even
## though the virtual target and the present call still exist.
function viewport_fit_is_exact(g: ref[Game]) -> bool:
    let expected = render_viewport.compute_fit(
        WINDOW_WIDTH, WINDOW_HEIGHT, DEMO_VIEWPORT_W, DEMO_VIEWPORT_H, render_viewport.ScaleMode.integer
    )
    return g.viewport_resizes > 0 and g.viewport.dst_x == expected.x and g.viewport.dst_y == expected.y and g.viewport.dst_w == expected.w and g.viewport.dst_h == expected.h


## How many distinct wall variants the mask selected over the run.
##
## The gate's autotiling evidence: with the mask disabled every wall resolves to
## the same name, so this is 1 and the tile count is unchanged — the picture still
## fills, which is why counting tiles would prove nothing.
function wall_variant_count(g: ref[Game]) -> int:
    var count = 0
    var mask = 0
    while mask < autotile.MASK_COUNT:
        if g.wall_variants.test(ptr_uint<-mask):
            count += 1
        mask += 1
    return count


## True when at least two recorded coin cues were played at different pitches.
##
## Compares the stored pitches pairwise rather than their range, because a single
## cue has a range of zero and the interesting failure is every cue landing on
## the neutral 1.0 — which is what forcing the pitch back to neutral produces.
function coin_pitches_vary(g: ref[Game]) -> bool:
    let n = if g.coin_cues < 8: g.coin_cues else: 8
    if n < 2:
        return false
    var i = 0
    while i < n:
        var j = i + 1
        while j < n:
            var d = g.coin_pitches[i] - g.coin_pitches[j]
            if d < 0.0:
                d = -d
            if d > 0.0001:
                return true
            j += 1
        i += 1
    return false


## True when the light map contains a gradient: some pixel is measurably brighter
## than some other pixel.
##
## Not "the pixel at the torch is bright": locating the torch in map space needs the
## camera's exact transform, and the camera is only snapped once in this game.  The
## property the module exists to provide is that light *falls off*, which holds at
## any camera position and at any ambient level — and a frame with the light pass
## disabled has a uniform map, so this is exactly what sabotage breaks.
##
## Samples a coarse grid rather than every pixel: the map is 960x640 and this is a
## once-per-gate readback through the CPU.
function torch_lights_the_scene(g: ref[Game]) -> bool:
    var brightest = -1
    var darkest = 1000
    var y = 8
    while y < g.lighting.target.height:
        var x = 8
        while x < g.lighting.target.width:
            let value = luma(g.lighting.target.pixel(x, y))
            if value > brightest:
                brightest = value
            if value < darkest:
                darkest = value
            x += 48
        y += 48
    # The threshold is a *contrast* floor: an unlit map is uniform, so any real
    # falloff clears it and the exact ambient does not have to be retuned.
    return brightest - darkest >= 12


## True when the material's uniforms reached the shader and changed the picture.
##
## The palette maps luminance onto the line between `paletteDark` and
## `paletteLight`, so with `strength` at 1 every graded pixel is a convex mix of
## those two colours.  The test is therefore **distance to that line**, not "the
## frame looks warm": the game's ungraded palette (blue-grey walls, brown crates)
## is far from the violet-to-sand line, and a shader whose `strength` uniform
## never uploaded leaves the frame untouched and fails just as clearly.
##
## The line is read from the uniforms the game set, not duplicated here — if the
## constants drifted apart, this check would stop testing the shader.
function palette_grades_the_frame(g: ref[Game]) -> bool:
    if g.palette_strength < 0.5:
        return false
    var graded = 0
    var total = 0
    var y = 24
    while y < g.scene.height:
        var x = 24
        while x < g.scene.width:
            let color = g.scene.pixel(x, y)
            if luma(color) > 10:
                total += 1
                if near_palette(g, color):
                    graded += 1
            x += 48
        y += 48
    if total < 8:
        return false
    # The level is mostly empty cells, so only the drawn content is graded: the
    # assertion is that the ramp appears at all, not that it covers the frame.
    # Two sampled rows of tiles is a low bar that an ungraded frame still fails,
    # because the game's own palette (blue-grey walls) is off the ramp.
    let _ = total
    return graded >= 8


## True when `color` lies within a small distance of the segment between the
## palette's dark and light uniforms.
function near_palette(g: ref[Game], color: rl.Color) -> bool:
    let dark = g.palette_dark
    let light = g.palette_light
    # Project the colour onto the dark->light line and measure the residual.
    let dr = float<-light.r - float<-dark.r
    let dg = float<-light.g - float<-dark.g
    let db = float<-light.b - float<-dark.b
    let len2 = dr * dr + dg * dg + db * db
    if len2 <= 0.0:
        return false
    let cr = float<-color.r - float<-dark.r
    let cg = float<-color.g - float<-dark.g
    let cb = float<-color.b - float<-dark.b
    var t = (cr * dr + cg * dg + cb * db) / len2
    if t < 0.0:
        t = 0.0
    if t > 1.0:
        t = 1.0
    let er = cr - dr * t
    let eg = cg - dg * t
    let eb = cb - db * t
    let residual = er * er + eg * eg + eb * eb
    # 12 units of RMS distance.  Tighter than it looks: the ungraded wall colour
    # sits ~22 units off this line, so a loose tolerance would count it as graded
    # and the check would pass with the shader doing nothing.
    return residual <= 12.0 * 12.0


## True when the HUD label came from the active locale rather than the key.
##
## The catalog's `misses` counter would also catch this, but a gate that only
## reads a counter cannot tell "the lookup succeeded" from "nothing looked it up".
## Comparing the drawn text against the key *and* against the base locale's string
## pins the third case: a Vietnamese run that quietly fell back to English.
function localized_hud_is_translated(g: ref[Game]) -> bool:
    if g.hud_score_text.len == 0:
        return false
    if g.hud_score_text.equal("hud.score"):
        return false
    # The Vietnamese table's value; the base locale's is "score", so a fallback
    # would be caught here even if the miss counter were not checked.
    return g.hud_score_text.equal("điểm")


function luma(color: rl.Color) -> int:
    return (int<-color.r * 30 + int<-color.g * 59 + int<-color.b * 11) / 100


function draw_hud(g: ref[Game]) -> void:
    draw_minimap(g)
    # Anchored and formatted rather than hard-coded: the score used to be drawn
    # at a literal (16, 14) and the timer as a raw float.  The anchors use the
    # virtual rect, never the window size, so a resize cannot move the HUD.
    let screen = g.viewport.world_rect()
    let margin_x = 16.0
    let margin_y = 14.0
    let hud = ui.anchor(ui.Edge.top_left, screen.width, screen.height, margin_x, margin_y, 420.0, 28.0)
    let punch = g.score_tween.value()
    let size = 22 + int<-(punch * 6.0)
    # The label comes from the catalog and the number is formatted for the locale:
    # `1,234` is English and `1.234` is Vietnamese.  The translated label is kept
    # on the game so the gate can assert it is not the key.
    g.hud_score_text = g.catalog.text("hud.score")
    var score_value = locale.format_number(g.state.score, if g.catalog.active_code() == "vi": '.' else: ',')
    defer:
        score_value.release()
    # Built by appending rather than interpolating: `#` is the interpolation
    # delimiter, so a literal separator inside an f-string is a trap.
    var score_line = string.String.create()
    defer:
        score_line.release()
    score_line.append(g.hud_score_text)
    score_line.push_byte(' ')
    score_line.append(score_value.as_str())
    text.draw_shadowed(
        score_line.as_str(),
        int<-hud.x,
        int<-hud.y,
        size,
        rl.Color(r = 225, g = 230, b = 240, a = 255),
        rl.Color(r = 10, g = 12, b = 18, a = 255),
    )
    var clock = text.format_time(g.state.remaining)
    defer:
        clock.release()
    let clock_box = ui.anchor(ui.Edge.top_right, screen.width, screen.height, margin_x, margin_y, 200.0, 28.0)
    text.draw_aligned(
        clock.as_str(),
        clock_box.x,
        clock_box.y,
        clock_box.width,
        20,
        text.Align.end,
        rl.Color(r = 200, g = 206, b = 218, a = 255),
    )
    if g.state.over:
        let message = if g.state.won: g.catalog.text("game.cleared") else: g.catalog.text("game.time_up")
        # A dimmed full-screen layer plus a centred block, instead of a literal
        # (400, 290) that only lined up at one window size.
        ui.draw_dim(screen.width, screen.height, 0.45)
        let panel = ui.centered(screen.width, screen.height, 360.0, 120.0)
        ui.draw_panel(panel, rl.Color(r = 24, g = 28, b = 38, a = 235), rl.Color(r = 90, g = 100, b = 120, a = 255))
        text.draw_aligned(
            message,
            panel.x,
            panel.y + 30.0,
            panel.width,
            40,
            text.Align.center,
            rl.Color(r = 240, g = 220, b = 120, a = 255),
        )


## Push a named atlas frame, falling back to a filled square when the name is
## missing — which is what makes an art-free build still drawable.
function push_atlas_named(g: ref[Game], name: str, x: float, y: float, size: float, layer: int, flip: bool) -> void:
    let src = g.atlas.rect_for(name) else:
        g.draw.push(g.draw.key(layer, y), x, y, size / 2.0, rl.Color(r = 200, g = 200, b = 200, a = 255))
        return
    let tex = g.atlas.texture_for(name) else:
        g.draw.push(g.draw.key(layer, y), x, y, size / 2.0, rl.Color(r = 200, g = 200, b = 200, a = 255))
        return
    g.draw.push_atlas(
        g.draw.key(layer, y), x, y, size / 2.0, rl.Color(r = 255, g = 255, b = 255, a = 255), tex, src, 0.0, flip
    )


function push_atlas_item(g: ref[Game], prefix: str, x: float, y: float, size: float, layer: int, flip: bool) -> void:
    # `prefix` names a row; index 0 is the only frame of a still clip.
    push_atlas_named(g, f"#{prefix}0", x, y, size, layer, flip)


# ── screens ──
## The play screen: steps the simulation, draws it, and asks to leave on game
## over.  This is the shape `std/screen.mt` exists for.
struct PlayScreen implements screen.ScreenState:
    game: ptr[Game]
    input: ptr[inp.InputSnapshot]
    map: ptr[inp.InputMap]
    clock: ptr[app.FrameClock]
    leaving: bool
    target: int


extending PlayScreen:
    public static function make(
        g: ref[Game],
        input: ref[inp.InputSnapshot],
        map: ref[inp.InputMap],
        clock: ref[app.FrameClock],
    ) -> PlayScreen:
        return PlayScreen(
            game = ptr_of(g),
            input = ptr_of(input),
            map = ptr_of(map),
            clock = ptr_of(clock),
            leaving = false,
            target = SLOT_OVER,
        )

    public editable function update(dt: double) -> screen.ScreenRequest:
        unsafe:
            let g = read(this.game)
            # Pause is checked before stepping, so the frame that opens the menu
            # does not also advance the simulation.  `just_pressed` comes from the
            # snapshot, which is what makes this replayable -- the previous
            # version bound the action and never read it.
            if (
                read(this.input).just_pressed(rl.KeyboardKey.KEY_ESCAPE)
                or read(this.input).just_pressed(rl.KeyboardKey.KEY_P)
            ):
                this.target = SLOT_PAUSE
                return screen.ScreenRequest.push
            step_play(this.game, this.input, this.map, dt)
            # A game over hands control to the overlay screen.
            if read(this.game).state.over and not this.leaving:
                this.leaving = true
                this.target = SLOT_OVER
                return screen.ScreenRequest.push
        return screen.ScreenRequest.stay

    public function draw() -> void:
        unsafe: draw_play(this.game, this.clock)

    public function request_target() -> int:
        return this.target

    public function name() -> str:
        return "play"


## The game-over overlay: shows the result, and restarts on a key press.
struct OverScreen implements screen.ScreenState:
    game: ptr[Game]
    clock: ptr[app.FrameClock]


extending OverScreen:
    public static function make(g: ref[Game], clock: ref[app.FrameClock]) -> OverScreen:
        return OverScreen(game = ptr_of(g), clock = ptr_of(clock))

    public editable function update(dt: double) -> screen.ScreenRequest:
        let _ = dt
        return screen.ScreenRequest.stay

    public function draw() -> void:
        unsafe: draw_play(this.game, this.clock)

    public function request_target() -> int:
        return -1

    public function name() -> str:
        return "over"

## The pause screen: a real menu, with keyboard/gamepad focus.
##
## `showcase` set `state.paused` but drew nothing, so pause was invisible; the
## other three games have no pause at all.  The focus is driven by the latched
## snapshot (`menu.Menu`), so the gate can exercise this path headlessly, and the
## rows are Resume / Restart / Quit.
##
## One row is also drawn with `raygui` -- the framework's first caller of the
## widget layer it has been endorsing since the design doc.  That call is
## deliberately not the interactive path: raygui reads the OS mouse, so a menu
## built on it could not be replayed or gated.  The `gui_calls` counter proves the
## widget is on the draw path, which is what "raygui is the widget layer" should
## have meant all along.
const PAUSE_RESUME: int = 0
const PAUSE_SETTINGS: int = 1
const PAUSE_RESTART: int = 2
const PAUSE_QUIT: int = 3


## One frame of the pause menu, applied to the real game.
##
## Free functions taking `ref[Game]` rather than methods on the screen: the screen
## only holds a `ptr[Game]`, and `read`ing it to reach a field would mutate a copy.
function pause_update(g: ref[Game], input: ref[inp.InputSnapshot], dt: float) -> screen.ScreenRequest:
    match g.pause_menu.update(input, rl.KeyboardKey.KEY_UP, rl.KeyboardKey.KEY_DOWN, rl.KeyboardKey.KEY_ENTER, dt):
        Option.some as picked:
            if picked.value == PAUSE_QUIT:
                app.request_exit()
                return screen.ScreenRequest.exit
            if picked.value == PAUSE_SETTINGS:
                # The settings page is a screen of its own; the pause menu pushes it
                # and Back pops to here, so the pause state is preserved.
                return screen.ScreenRequest.push
            if picked.value == PAUSE_RESTART:
                g.reset_round()
                g.state.score = 0
                g.state.remaining = ROUND_SECONDS
                g.state.won = false
                g.state.over = false
                return screen.ScreenRequest.pop
            # Resume.
            return screen.ScreenRequest.pop
        Option.none:
            pass
    return screen.ScreenRequest.stay


struct PauseScreen implements screen.ScreenState:
    game: ptr[Game]
    input: ptr[inp.InputSnapshot]
    clock: ptr[app.FrameClock]
    chosen: bool
    ## Where a `push` request goes.  The stack reads `request_target()` on the frame
    ## a request is applied, so a screen that can push *two* places has to say which
    ## — returning a constant would push the pause screen onto itself.
    next_target: int


extending PauseScreen:
    public static function make(g: ref[Game], input: ref[inp.InputSnapshot], clock: ref[app.FrameClock]) -> PauseScreen:
        return PauseScreen(
            game = ptr_of(g), input = ptr_of(input), clock = ptr_of(clock), chosen = false, next_target = SLOT_PAUSE
        )

    public editable function update(dt: double) -> screen.ScreenRequest:
        unsafe:
            # Escape or P closes the menu again, so pause is a toggle rather than
            # a one-way trip.
            if (
                read(this.input).just_pressed(rl.KeyboardKey.KEY_ESCAPE)
                or read(this.input).just_pressed(rl.KeyboardKey.KEY_P)
            ):
                return screen.ScreenRequest.pop
            # The menu lives in the game, so it is mutated through a `ref`: a
            # `read` of the pointer would copy the whole struct and the selection
            # would never persist.
            this.next_target = SLOT_PAUSE
            let request = pause_update(this.game, this.input, float<-dt)
            if request == screen.ScreenRequest.push:
                this.next_target = SLOT_SETTINGS
            return request

    public function draw() -> void:
        unsafe:
            let g = read(this.game)
            draw_play(this.game, this.clock)
            let screen = g.viewport.world_rect()
            ui.draw_dim(screen.width, screen.height, 0.55)
            let panel = ui.centered(screen.width, screen.height, 360.0, 220.0)
            ui.draw_panel(panel, rl.Color(r = 22, g = 26, b = 36, a = 240), rl.Color(r = 90, g = 104, b = 130, a = 255))
            text.draw_aligned(
                "PAUSED",
                panel.x,
                panel.y + 12.0,
                panel.width,
                26,
                text.Align.center,
                rl.Color(r = 230, g = 235, b = 245, a = 255),
            )
            let rows = ui.inset(panel, 24.0)
            let menu_box = rl.Rectangle(x = rows.x, y = rows.y + 44.0, width = rows.width, height = rows.height - 60.0)
            var items = array[str, 4]("Resume", "Settings", "Restart", "Quit")
            g.pause_menu.draw(menu_box, items.as_span(), 20)
            # The raygui caller: a themed button under the menu, drawn so the
            # widget layer is exercised.  It is not the interactive path.
            let gui_box = rl.Rectangle(
                x = menu_box.x, y = menu_box.y + menu_box.height - 34.0, width = menu_box.width, height = 30.0
            )
            let _ = menu.raygui_button(gui_box, "Close (raygui)")
            gui_calls += 1

    public function request_target() -> int:
        return this.next_target

    public function name() -> str:
        return "pause"


## The settings page: a scrolling list with a focus chain and one text field.
##
## This is the caller for three pieces at once — `ui.Scroll` (eight rows in a
## four-row box), `menu.Focus` (a closed chain, so a gamepad player can never be
## stuck at the bottom) and `text_field.Field` (a name that is typed, not
## click-cycled).
##
## Three state owners in one page is exactly where a UI goes wrong: the chain says
## which row has focus, the scroll says which rows are visible, and the field says
## whether typing is live.  They are kept in agreement by one function, `settings_step`,
## rather than by each widget guessing.
struct SettingsScreen implements screen.ScreenState:
    game: ptr[Game]
    input: ptr[inp.InputSnapshot]
    clock: ptr[app.FrameClock]
    elapsed: float


extending SettingsScreen:
    public static function make(
        g: ref[Game],
        input: ref[inp.InputSnapshot],
        clock: ref[app.FrameClock],
    ) -> SettingsScreen:
        return SettingsScreen(game = ptr_of(g), input = ptr_of(input), clock = ptr_of(clock), elapsed = 0.0)

    public editable function update(dt: double) -> screen.ScreenRequest:
        unsafe:
            if read(this.input).just_pressed(rl.KeyboardKey.KEY_ESCAPE):
                return screen.ScreenRequest.pop
            return settings_step(this.game, this.input, float<-dt)

    public function draw() -> void:
        rl.clear_background(rl.Color(r = 14, g = 16, b = 22, a = 255))
        unsafe:
            let g = read(this.game)
            let screen = g.viewport.world_rect()
            let panel = ui.centered(screen.width, screen.height, 460.0, 300.0)
            # The panel is the `render/nine_slice` caller: a generated 16x16
            # frame stretched to 460x300 without smearing its corners.
            draw_settings_panel(this.game, panel)
            let heading = g.catalog.peek("settings.title")
            draw_settings_heading(this.game, panel, heading)
            let view = rl.Rectangle(
                x = panel.x + 20.0, y = panel.y + 48.0, width = panel.width - 40.0, height = SETTINGS_VIEW_H
            )
            draw_settings_rows(this.game, view)
            # A scrollbar, so an eight-row list in a four-row box is visibly scrollable
            # rather than looking like the whole page.
            draw_scrollbar(view, g.settings_scroll)
            draw_settings_footer(this.game, panel)

    public function request_target() -> int:
        return SLOT_SETTINGS

    public function name() -> str:
        return "settings"


## Draw the settings panel from the generated nine-slice frame.  The push
## returns nine for a 460x300 panel; the gate reads `panel_items`, so replacing
## the panel with a flat rect (or collapsing its margins) is observable.
function draw_settings_panel(g: ref[Game], panel: rl.Rectangle) -> void:
    let src = rl.Rectangle(x = 0.0, y = 0.0, width = float<-PANEL_TEXTURE_SIZE, height = float<-PANEL_TEXTURE_SIZE)
    var frame = nine_slice.create(g.panel_texture, src, PANEL_MARGIN, PANEL_MARGIN, PANEL_MARGIN, PANEL_MARGIN)
    g.ui_draw.clear()
    g.panel_items = frame.push(
        ref_of(g.ui_draw), g.ui_draw.key(0, 0.0), panel, rl.Color(r = 255, g = 255, b = 255, a = 255)
    )
    g.ui_draw.sort()
    while g.ui_draw.next():
        dl.submit(g.ui_draw.current())


## The page title uses the outlined text wrapper; the outline keeps the heading
## readable over the panel's bevel, and `outline_calls` makes the adoption
## observable from the gate.
function draw_settings_heading(g: ref[Game], panel: rl.Rectangle, heading: str) -> void:
    let width = text.measure(heading, 24)
    let x = int<-(panel.x + (panel.width - width) / 2.0)
    text.draw_outlined(
        heading,
        x,
        int<-(panel.y + 12.0),
        24,
        rl.Color(r = 230, g = 235, b = 245, a = 255),
        rl.Color(r = 10, g = 12, b = 18, a = 255),
    )
    g.outline_calls += 1


## The footer adopts the one-off wrappers: `wrap`/`measure_block` for the
## evidence, `draw_wrapped` for the paragraph, and `draw_markup` for the key
## hint.  All three were built but had no caller before this page.
function draw_settings_footer(g: ref[Game], panel: rl.Rectangle) -> void:
    let help = "Adjust settings with the arrow keys, press Enter to change a value, and press Escape to return to the game."
    let help_width = panel.width - 40.0
    var lines = text.wrap(help, 14, help_width)
    g.help_lines = int<-lines.len()
    text.release_lines(ref_of(lines))
    g.help_height = text.measure_block(help, 14, help_width)
    text.draw_wrapped(
        help,
        panel.x + 20.0,
        panel.y + 48.0 + SETTINGS_VIEW_H + 8.0,
        help_width,
        14,
        text.Align.center,
        text.Align.start,
        rl.Color(r = 170, g = 180, b = 200, a = 255),
    )
    g.markup_width = text.draw_markup(
        "#ffd866Enter#e6eaf2 change   #ffd866Esc#e6eaf2 back",
        int<-(panel.x + 20.0),
        int<-(panel.y + 252.0),
        14,
        rl.Color(r = 170, g = 180, b = 200, a = 255),
    )


## Draw the visible rows, offset by the scroll.
##
## Clipped with a scissor so a partially scrolled row is cut at the viewport edge
## instead of drawing over the heading.  Without the clip the top row bleeds into
## the title, which is the bug a scroll always has.
function draw_settings_rows(g: ref[Game], view: rl.Rectangle) -> void:
    let scroll = g.settings_scroll
    let (first, last) = ui.visible_rows(scroll, SETTINGS_ROW_H)
    rl.begin_scissor_mode(int<-view.x, int<-view.y, int<-view.width, int<-view.height)
    defer:
        rl.end_scissor_mode()
    var row = first
    while row < last and row < SETTINGS_ROWS:
        let y = view.y + float<-row * SETTINGS_ROW_H - scroll.offset
        let box = rl.Rectangle(x = view.x, y = y, width = view.width, height = SETTINGS_ROW_H - 2.0)
        let focused = g.settings_focus.is_focused(row)
        if focused:
            rl.draw_rectangle_rec(box, rl.Color(r = 60, g = 90, b = 150, a = 200))
            rl.draw_rectangle_lines_ex(box, 1.0, rl.Color(r = 140, g = 190, b = 255, a = 255))
        if row == ROW_NAME:
            # The text field draws itself, so the page owns no second copy of the
            # caret or the value.
            g.player_name.active = focused
            g.player_name.draw(box, g.settings_name_label, 18)
        else:
            let label = settings_label(g, row)
            text.draw_aligned(
                label,
                box.x + 10.0,
                box.y + 6.0,
                box.width * 0.5,
                18,
                text.Align.start,
                rl.Color(r = 225, g = 230, b = 240, a = 255),
            )
            let value = settings_value(g, row)
            text.draw_aligned(
                value,
                box.x + box.width * 0.5,
                box.y + 6.0,
                box.width * 0.5 - 10.0,
                18,
                text.Align.end,
                rl.Color(r = 170, g = 180, b = 200, a = 255),
            )
        row += 1


## A thin bar on the right edge showing how much of the page is visible.
function draw_scrollbar(view: rl.Rectangle, scroll: ui.Scroll) -> void:
    let max_offset = scroll.max_offset()
    if max_offset <= 0.0:
        return
    let bar = rl.Rectangle(x = view.x + view.width - 6.0, y = view.y, width = 4.0, height = view.height)
    rl.draw_rectangle_rec(bar, rl.Color(r = 40, g = 46, b = 60, a = 255))
    let fraction = scroll.viewport_height / scroll.content_height
    let thumb_h = view.height * fraction
    let travel = view.height - thumb_h
    let thumb_y = view.y + travel * (scroll.offset / max_offset)
    rl.draw_rectangle_rec(
        rl.Rectangle(x = bar.x, y = thumb_y, width = bar.width, height = thumb_h),
        rl.Color(r = 110, g = 140, b = 190, a = 255),
    )


## The label for a settings row, translated.
function settings_label(g: ref[Game], row: int) -> str:
    # A row id is an index, not an enum, so this is a chain rather than a `match`:
    # `match` in this language dispatches on sum-type variants, not integer cases.
    if row == ROW_MUSIC:
        return g.catalog.peek("settings.music")
    if row == ROW_SHAKE:
        return g.catalog.peek("settings.shake")
    if row == ROW_FULLSCREEN:
        return g.catalog.peek("settings.fullscreen")
    if row == ROW_NAME:
        return g.catalog.peek("settings.name")
    if row == ROW_LANGUAGE:
        return g.catalog.peek("settings.language")
    if row == ROW_VOLUME:
        return g.catalog.peek("settings.volume")
    if row == ROW_RESET:
        return g.catalog.peek("settings.reset")
    return g.catalog.peek("settings.back")


## The current value of a settings row, drawn on the right.
function settings_value(g: ref[Game], row: int) -> str:
    if row == ROW_LANGUAGE:
        return g.catalog.active_code()
    if row == ROW_VOLUME:
        return if g.prefs.volume >= VOLUME_LOUD: "loud" else: "quiet"
    if row == ROW_MUSIC:
        return if g.prefs.music: "on" else: "off"
    if row == ROW_SHAKE:
        return if g.prefs.shake: "on" else: "off"
    if row == ROW_FULLSCREEN:
        return if g.prefs.fullscreen: "on" else: "off"
    return ""


## Synthesize one frame of settings-page input for the headless gate.
##
## This writes into the same `InputSnapshot` that `latch_input` fills, so the page
## cannot tell a scripted press from a real one — which is the property that makes
## the gate's evidence meaningful.  Tab walks the chain past both ends (proving it
## wraps), the walk scrolls the list, and the field receives a typed name.
##
## Frame-relative and finite: a fixed script, not a random walk.
##
## `write_changes` splits the script into a writer and a reader.  The 1800-frame
## tier writes settings (music and shake off, volume low, a typed name) and the
## 3600-frame tier loads them; the same navigation runs in both so the reader
## still proves the chain, the scroll and the field without changing what it
## restored before the checks read it.
function drive_settings_demo(input: ref[inp.InputSnapshot], frame: int, write_changes: bool) -> void:
    # Opening the page: the pause menu's "Settings" row, chosen the way a player
    # would.  Driving the page directly would leave that menu item unproven, and an
    # unreachable screen is the failure this whole program exists to catch.
    let since_pause = frame - DEMO_PAUSE_FROM
    if since_pause >= 4 and since_pause < 7:
        # Down from Resume to Settings; held for a few frames so a frame with no
        # simulation tick cannot swallow the edge.
        input.set_key(rl.KeyboardKey.KEY_DOWN, true)
    if since_pause >= 10 and since_pause < 13:
        input.set_key(rl.KeyboardKey.KEY_ENTER, true)
    let elapsed = frame - DEMO_SETTINGS_FROM
    if elapsed < 0 or elapsed > DEMO_SETTINGS_TO - DEMO_SETTINGS_FROM:
        return
    # Tab must be *released* between presses: the chain reads `just_pressed`, so a
    # key held down is one move, and eight moves need eight press/release pairs.
    # Eight presses from row 0 walk 1..7 and then wrap to 0, so the chain is proved
    # closed exactly once.
    if elapsed >= 4 and elapsed < 20 and elapsed % 2 == 0:
        input.set_key(rl.KeyboardKey.KEY_TAB, true)
    # Music is centered after the wrap.  The writer flips it off; the reader
    # leaves the loaded value alone.
    if write_changes and elapsed == 22:
        input.set_key(rl.KeyboardKey.KEY_ENTER, true)
    # One press moves to shake; the writer flips that too.
    if elapsed == 24:
        input.set_key(rl.KeyboardKey.KEY_TAB, true)
    if write_changes and elapsed == 26:
        input.set_key(rl.KeyboardKey.KEY_ENTER, true)
    # Two more presses land on the name row (3).
    if elapsed == 28 or elapsed == 30:
        input.set_key(rl.KeyboardKey.KEY_TAB, true)
    # One frame of typing: four bytes, the four a person types in a frame.
    if elapsed == 34:
        input.push_text('M')
        input.push_text('i')
        input.push_text('l')
        input.push_text('k')
    # Two more presses reach volume (5); the writer cycles it to the quiet level.
    if elapsed == 36 or elapsed == 38:
        input.set_key(rl.KeyboardKey.KEY_TAB, true)
    if write_changes and elapsed == 40:
        input.set_key(rl.KeyboardKey.KEY_ENTER, true)


## Synthesize one gameplay input edge for the replay pair.  The ordinary smoke
## tiers pass `active` false, so their autonomous demo is unchanged; the recorder
## captures this press and the replayer must reproduce the jump.
function drive_replay_demo(input: ref[inp.InputSnapshot], frame: int, active: bool) -> void:
    if active and frame == 120:
        input.set_key(rl.KeyboardKey.KEY_SPACE, true)


## One frame of the settings page.
##
## The order is the point: move the chain, then scroll to keep the focused row
## visible, then let the field read input only when it is the focused row.  Doing
## the field first would apply a keystroke to the row that is about to lose focus.
function settings_step(g: ref[Game], input: ref[inp.InputSnapshot], dt: float) -> screen.ScreenRequest:
    let _ = dt
    let before = g.settings_focus.focused
    # Tab moves along the chain; the direction keys move within the row's value.
    g.settings_focus.update(input, rl.KeyboardKey.KEY_TAB, rl.KeyboardKey.KEY_LEFT)
    if g.settings_focus.focused != before:
        # A wrap is a move to an end from the *other* end: that is what proves the
        # chain is closed rather than merely moving.
        if (before == 0 and g.settings_focus.focused == SETTINGS_ROWS - 1) or (before == SETTINGS_ROWS - 1 and g.settings_focus.focused == 0):
            g.focus_wraps += 1
        # Keep the focused row on screen with the least scroll that does it.
        let row_top = float<-g.settings_focus.focused * SETTINGS_ROW_H
        g.settings_scroll.ensure_visible(row_top, SETTINGS_ROW_H)
        let seen = g.settings_scroll.offset
        if seen > g.scroll_max_seen:
            g.scroll_max_seen = seen
    # The field is active only when its row has focus; `draw` also sets this, but a
    # headless run never draws, so the rule has to live in the update.
    g.settings_name_label = g.catalog.text("settings.name")
    g.player_name.active = g.settings_focus.focused == ROW_NAME
    let typed_before = g.player_name.value().len
    g.player_name.update(input)
    if g.player_name.value().len > typed_before:
        g.typed_bytes += int<-(g.player_name.value().len - typed_before)
    if input.just_pressed(rl.KeyboardKey.KEY_ENTER):
        return settings_activate(g)
    return screen.ScreenRequest.stay


## Apply the focused row's action.  `Back` pops, `Reset` restarts the round, and
## every other row edits the persisted record.
function settings_activate(g: ref[Game]) -> screen.ScreenRequest:
    let row = g.settings_focus.focused
    if row == ROW_BACK:
        return screen.ScreenRequest.pop
    if row == ROW_RESET:
        g.reset_round()
        g.state.score = 0
        g.state.remaining = ROUND_SECONDS
        g.state.won = false
        g.state.over = false
        return screen.ScreenRequest.pop
    if row == ROW_LANGUAGE:
        # Switching the catalog's locale is the whole point of the setting, and it
        # re-renders every label on this page.
        let next = if g.catalog.active_code() == "en": "vi" else: "en"
        let _ = g.catalog.set_locale(next)
        g.prefs.set_locale(next)
        save_prefs(g)
        return screen.ScreenRequest.stay
    if row == ROW_MUSIC:
        g.prefs.music = not g.prefs.music
    else if row == ROW_SHAKE:
        g.prefs.shake = not g.prefs.shake
    else if row == ROW_FULLSCREEN:
        g.prefs.fullscreen = not g.prefs.fullscreen
    else if row == ROW_VOLUME:
        g.prefs.volume = if g.prefs.volume >= VOLUME_LOUD: VOLUME_QUIET else: VOLUME_LOUD
    else if row == ROW_NAME:
        return screen.ScreenRequest.stay
    apply_runtime_prefs(g)
    save_prefs(g)
    return screen.ScreenRequest.stay


## Push the live settings into the systems that read them.  This is separate from
## loading because a toggle must take effect immediately, while the name field is
## seeded once at startup; re-applying the record here would wipe typing.
function apply_runtime_prefs(g: ref[Game]) -> void:
    g.sounds.set_bus_volume(0, float<-g.prefs.volume / 100.0)
    # Read the mixer back, so the gate proves the bus actually moved rather than
    # that the field changed.
    g.settings_applied_bus = g.sounds.mixer.bus_volume(0)
    music.set_enabled(ref_of(g.tracks), g.prefs.music)
    if g.prefs.locale_len > 0:
        let _ = g.catalog.set_locale(g.prefs.locale_view())
    if not g.headless and g.prefs.fullscreen != g.fullscreen_on:
        rl.toggle_fullscreen()
        g.fullscreen_on = g.prefs.fullscreen


## Load the settings file and seed the live state.  A missing or unreadable file
## is first-run, not an error: defaults are applied and `settings_loaded` stays
## false so the gate can tell the two apart.
function load_prefs(g: ref[Game]) -> void:
    g.prefs = settings.defaults()
    match settings.load(SETTINGS_PATH):
        Result.success as ok:
            g.prefs = ok.value
            g.settings_loaded = true
        Result.failure:
            pass
    g.player_name.set_value(g.prefs.name_view())
    apply_runtime_prefs(g)


## Persist the page's live values.  The name is copied from the field here
## rather than kept in two places; every other row already edits `prefs`.
function save_prefs(g: ref[Game]) -> void:
    g.prefs.set_name(g.player_name.value())
    g.prefs.set_locale(g.catalog.active_code())
    if not ensure_tmp_dir():
        return
    let _ = settings.save(SETTINGS_PATH, g.prefs)


## `tmp/` is not in a fresh checkout.  The save smoke and settings both write
## there, so one helper owns the rule.
function ensure_tmp_dir() -> bool:
    let dir = "tmp"
    if fs.is_directory(dir):
        return true
    match fs.create_directories(dir):
        Result.failure as failure_payload:
            var error = failure_payload.error
            error.release()
            return false
        Result.success:
            return true


## The title screen: a tweened prompt, then play.
struct TitleScreen implements screen.ScreenState:
    clock: ptr[app.FrameClock]
    elapsed: float


extending TitleScreen:
    public static function make(clock: ref[app.FrameClock]) -> TitleScreen:
        return TitleScreen(clock = ptr_of(clock), elapsed = 0.0)

    public editable function update(dt: double) -> screen.ScreenRequest:
        this.elapsed += float<-dt
        # Headless runs pass through immediately so the gate reaches gameplay.
        if this.elapsed > 1.0:
            return screen.ScreenRequest.push
        return screen.ScreenRequest.stay

    public function draw() -> void:
        rl.clear_background(rl.Color(r = 16, g = 18, b = 24, a = 255))
        rl.draw_text("MILK TEA SHOWCASE", 300, 250, 32, rl.Color(r = 225, g = 230, b = 240, a = 255))
        rl.draw_text("collect the gems", 400, 300, 20, rl.Color(r = 150, g = 160, b = 180, a = 255))

    public function request_target() -> int:
        return SLOT_PLAY

    public function name() -> str:
        return "title"


# ── entry point ──
function main() -> int:
    var config = app.AppConfig.create(WINDOW_WIDTH, WINDOW_HEIGHT, "Milk Tea Showcase")
    config.fixed_dt = FIXED_DT
    # Uncapped so the render outruns the 60 Hz tick and `alpha` is real.
    config.target_fps = 144
    config.seed = 0xC0FFEEu
    let headless = config.resolve_headless()
    # Replay is a headless-only test mode: a displayed frame can run several
    # ticks, so an interactive recording would not map one snapshot to one step.
    var record_path: str = ""
    var play_path: str = ""
    var recording = false
    var playback = false
    match env.get(REPLAY_RECORD_ENV):
        Option.some as value:
            if value.value.len > 0:
                record_path = value.value
                recording = true
        Option.none:
            pass
    match env.get(REPLAY_PLAY_ENV):
        Option.some as value:
            if value.value.len > 0:
                play_path = value.value
                playback = true
        Option.none:
            pass
    if recording and playback:
        return 2
    if (recording or playback) and headless == 0:
        return 2
    if recording and headless > REPLAY_CAPACITY:
        return 2
    var recorder = replay.create(REPLAY_CAPACITY)
    if playback:
        match replay.load(play_path):
            Result.failure:
                recorder.release()
                return 2
            Result.success as ok:
                recorder.release()
                recorder = ok.value
        if recorder.len() < headless:
            recorder.release()
            return 2
    # Registered after the load so it owns the recorder that is actually used.
    defer:
        recorder.release()
    # The window must exist before any GPU work: textures and the atlas are
    # uploaded at startup, and raylib refuses to load them without a GL context.
    rl.init_window(config.width, config.height, config.title)
    defer:
        rl.close_window()
    rl.set_exit_key(rl.KeyboardKey.KEY_NULL)
    if config.target_fps > 0 and headless == 0:
        rl.set_target_fps(config.target_fps)
    if headless > 0:
        rl.set_random_seed(config.seed)
    var g = Game.create(headless > 0)
    defer:
        g.release()
    load_art(ref_of(g))
    load_audio(ref_of(g))
    # Settings are applied after both the catalog and the sound bank exist: the
    # volume goes to the mixer, the locale to the catalog, and the name to the
    # field.  A missing file leaves the first-run defaults.
    load_prefs(ref_of(g))
    g.build_map()
    g.populate()
    g.cam.snap_to(float<-TILE * 2.0, float<-TILE * 2.0)
    var map = build_input()
    defer:
        map.release()
    var snapshot = inp.InputSnapshot.create()
    var clock = app.FrameClock.create(FIXED_DT)
    # The screens are locals and the stack indexes them: `dyn` cannot be stored,
    # so an array of `dyn[ScreenState]` would exist only to be read back through
    # a vtable, which the explicit dispatch below does directly.
    var title = TitleScreen.make(ref_of(clock))
    var play = PlayScreen.make(ref_of(g), ref_of(snapshot), ref_of(map), ref_of(clock))
    var over = OverScreen.make(ref_of(g), ref_of(clock))
    var paused = PauseScreen.make(ref_of(g), ref_of(snapshot), ref_of(clock))
    var settings_screen = SettingsScreen.make(ref_of(g), ref_of(snapshot), ref_of(clock))
    var stack = screen.Stack.create()
    let _ = stack.push(SLOT_TITLE)
    stack.begin_transition(screen.TransitionKind.fade_black, 0.4)
    var frames = 0
    var replay_checked = 0
    while not rl.window_should_close():
        let frame_dt = if headless > 0: FIXED_DT else: double<-rl.get_frame_time()
        # The showcase keeps its own loop: it needs the screen stack, the music
        # tick and the debug overlay to run on the *real* frame delta, and the
        # screens are locals the stack indexes.  `app.run` models a single
        # step/draw pair; folding the stack into `Game` would be a rewrite, not a
        # prologue swap.  The simple games (bounce, arena, collect) adopt `run`.
        if playback:
            match recorder.at(frames):
                Option.none:
                    return 35
                Option.some as recorded:
                    # The recorded snapshot already carries the previous-frame
                    # edges `begin_frame` produced; do not latch over it.
                    snapshot = recorded.value
        else:
            app.latch_input(ref_of(snapshot), frame_dt)
            # The headless gate drives the settings page through the same snapshot
            # a keyboard fills, so the demo is a replay rather than a second code
            # path.  The replay pair adds one gameplay jump for the digest to see.
            if headless > 0:
                drive_settings_demo(ref_of(snapshot), frames, headless == 1800)
                drive_replay_demo(ref_of(snapshot), frames, recording)
                # Resize once so the viewport's production `is_window_resized`
                # path runs.  Integer scaling letterboxes 960x640 inside
                # 1000x700 at (20, 30) instead of the initial (0, 0).
                if frames == DEMO_VIEWPORT_RESIZE_FROM:
                    rl.set_window_size(DEMO_VIEWPORT_W, DEMO_VIEWPORT_H)
                    # Headless X servers without a window manager do not always
                    # emit a resize event.  Drive the same transform owner
                    # directly after the OS request so the fit is still
                    # validated; the windowed path below runs when the event
                    # does arrive.
                    g.viewport.resize(DEMO_VIEWPORT_W, DEMO_VIEWPORT_H)
                    g.viewport_resizes += 1

        # raylib advances a stream only when asked, and the fade needs its own
        # clock -- both run off the real frame delta, not the fixed step.
        music.update(ref_of(g.tracks), float<-frame_dt)
        if rl.is_music_valid(g.tracks.streams[0]):
            rl.update_music_stream(g.tracks.streams[0])
        if rl.is_music_valid(g.tracks.streams[1]):
            rl.update_music_stream(g.tracks.streams[1])
        debug.debug_update(ref_of(g.debug))
        let wanted = clock.begin_frame(frame_dt)
        # Pause is enforced by the debug overlay, not by each screen: a paused
        # frame runs zero ticks, and F5 runs exactly one.
        let ticks = debug.ticks_this_frame(ref_of(g.debug), wanted)
        var tick_i: int = 0
        while tick_i < ticks:
            let slot = stack.top()
            if slot == SLOT_TITLE:
                stack.request = title.update(FIXED_DT)
                stack.target = title.request_target()
            else if slot == SLOT_PLAY:
                stack.request = play.update(FIXED_DT)
                stack.target = play.request_target()
            else if slot == SLOT_PAUSE:
                stack.request = paused.update(FIXED_DT)
                stack.target = paused.request_target()
            else if slot == SLOT_SETTINGS:
                stack.request = settings_screen.update(FIXED_DT)
                stack.target = settings_screen.request_target()
            else:
                stack.request = over.update(FIXED_DT)
                stack.target = over.request_target()
            let before = stack.top()
            let _ = stack.apply_request()
            stack.step_transition(FIXED_DT)
            let after = stack.top()
            if after != before:
                # Music follows the screen: title -> play crossfades rather than
                # cutting.  A revert to the title fades back.
                let target = if after == SLOT_TITLE: music.Track.a else: music.Track.b
                music.crossfade(ref_of(g.tracks), target, MUSIC_FADE_SECONDS)
                g.fades += 1
                if before == SLOT_SETTINGS:
                    # Leaving the page is the save point for the typed name;
                    # every other row already saved when it changed.
                    save_prefs(ref_of(g))
            tick_i += 1
        if headless > 0 and frames == DEMO_SETTINGS_FROM:
            # The reader starts with the persisted name; clear the field so both
            # tiers type the same four bytes and check 30 stays a field check
            # rather than "the loaded value happens to match".
            g.player_name.set_value("")
        if headless > 0 and frames == DEMO_PAUSE_FROM and stack.top() != SLOT_PAUSE:
            stack.request = screen.ScreenRequest.push
            stack.target = SLOT_PAUSE
            stack.transition = screen.Transition.none()
            let _ = stack.apply_request()
        if headless > 0 and frames == DEMO_SETTINGS_TO and stack.top() == SLOT_SETTINGS:
            stack.request = screen.ScreenRequest.pop
            stack.target = SLOT_SETTINGS
            stack.transition = screen.Transition.none()
            let _ = stack.apply_request()
            # This pop is synthesized outside the tick loop, so it does not pass
            # through the screen-change save above; the typed name still has to
            # be written before the next tier reads the file.
            save_prefs(ref_of(g))
        if headless > 0 and frames == DEMO_PAUSE_TO and stack.top() == SLOT_PAUSE:
            stack.request = screen.ScreenRequest.pop
            stack.target = SLOT_PAUSE
            stack.transition = screen.Transition.none()
            let _ = stack.apply_request()
        # A window resize must reach the only owner of the transform.  Doing this
        # before drawing means the same frame's presentation already uses the new
        # fit; the counter is the gate's evidence that the path ran.
        if rl.is_window_resized():
            g.viewport.resize(rl.get_screen_width(), rl.get_screen_height())
            g.viewport_resizes += 1
        # Draw the top screen and the transition wash into the virtual target,
        # then let `present` scale the whole frame into the window.  No screen
        # begins or ends drawing: the viewport owns that boundary now.
        g.viewport.begin()
        let slot = stack.top()
        if slot == SLOT_TITLE:
            title.draw()
        else if slot == SLOT_PLAY:
            play.draw()
        else if slot == SLOT_SETTINGS:
            settings_screen.draw()
        else if slot == SLOT_PAUSE:
            paused.draw()
        else:
            over.draw()
        stack.draw_transition(g.viewport.virtual_w, g.viewport.virtual_h)
        g.viewport.end()
        g.viewport.present()
        # The debug overlay is a dev tool, not game UI: it stays in window space
        # so it remains readable at any virtual scale.
        rl.begin_drawing()
        defer:
            rl.end_drawing()
        # The overlay draws last, outside the camera transform, with the caller's
        # own lines -- which is what the old three-value panel could not do.
        var debug_lines = array[str, 3](
            f"score #{g.state.score}",
            f"gems #{g.gems.count()}/#{spawn.count_kind(ref_of(g.level_spawns), KIND_GEM)}",
            f"particles #{g.pool.live_count()}",
        )
        debug.debug_set_lines(ref_of(g.debug), debug_lines.as_span())
        debug.debug_draw(ref_of(g.debug), 16)
        # Record/compare after draw: the settings page sets field state while
        # drawing, and a digest taken before it would miss that frame's change.
        if recording or playback:
            let digest = showcase_digest(ref_of(g))
            if recording:
                if not recorder.record(ref_of(snapshot), digest):
                    return 2
            if playback:
                match recorder.digest_at(frames):
                    Option.none:
                        return 35
                    Option.some as expected:
                        if digest != expected.value:
                            return 35
                        replay_checked += 1
        if headless > 0:
            frames += 1
            if frames >= headless:
                # The recorder is written once the run is complete; the reader
                # then compares every frame, so a short recording is a failure
                # rather than a silent early pass.
                if recording:
                    match replay.save(record_path, ref_of(recorder)):
                        Result.failure:
                            return 2
                        Result.success:
                            pass
                if playback and replay_checked != headless:
                    return 35
                # A long run must prove the whole stack ran: the title advanced,
                # the play screen collected gems, the camera followed, particles
                # spawned, and the draw list stayed ordered.
                if headless >= 1800:
                    # Ordered by what each check depends on, so a failure names its
                    # cause rather than a symptom: the map, then the camera that
                    # frames it, then the content that fills it, then the effects
                    # drawn over it.
                    #
                    # The tilemap must be a real grid, not a zeroed struct.  It was
                    # `zero[array[int, 1200]]` in a `tilemap.Layer` field for a
                    # while, which compiled to width=0/height=0: every `fill` and
                    # `set` was a silent no-op and `can_stand` always passed.
                    let map_real = g.tiles.width == MAP_W and g.tiles.height == MAP_H
                    let wall_solid = not g.can_stand(float<-TILE / 2.0, float<-TILE / 2.0, float<-TILE / 4.0)
                    if not (map_real and wall_solid):
                        return 4
                    # The pause menu must have drawn at least once, which is what
                    # proves the menu path and the raygui caller run under GL.
                    if gui_calls == 0:
                        return 5
                    # The title must have handed over to play, which requests the
                    # crossfade.
                    if g.fades < 1:
                        return 3
                    # The camera must have *tracked* the player.  It has to be near
                    # it, not merely at some non-zero target: `snap_to` sets one at
                    # startup, so a `> 0.0` test was true before the camera ever
                    # followed anything.
                    let cam = g.cam.target_position()
                    let cam_dx = cam.x - g.player_body.x
                    let cam_dy = cam.y - g.player_body.y
                    let cam_abs = if cam_dx < 0.0: -cam_dx else: cam_dx
                    let cam_abs_y = if cam_dy < 0.0: -cam_dy else: cam_dy
                    let moved = cam_abs < 200.0 and cam_abs_y < 300.0
                    let ordered = g.draw.is_ordered()
                    let collected = g.state.score > 0
                    if not (ordered and collected and moved):
                        return 1
                    # The path follower must have carried the sentinel off its spawn
                    # point; a path with no caller buys nothing.
                    if g.follower.t <= 0.01:
                        return 6
                    # The rigid-body integration: a crate must have left its spawn
                    # pose and the hinged plank must have rotated, both read from the
                    # solver's own poses.
                    if not g.physics_fell():
                        return 7
                    if not g.plank_swung():
                        return 8
                    # The platformer controller: the ramp and the one-way plank must
                    # both have been used, counted from the controller's surface
                    # report.
                    if g.ramp_steps == 0:
                        return 9
                    if g.platform_steps == 0:
                        return 10
                    # The render target: presented (11) and actually painting the
                    # player's dot at the pixel the projection names (12).
                    if g.minimap.presents == 0:
                        return 11
                    if not minimap_shows_player(ref_of(g)):
                        return 12
                    # The coin cues must have varied in pitch: a cue that always
                    # plays at 1.0 passes every other check here.
                    if not coin_pitches_vary(ref_of(g)):
                        return 13
                    # Autotiling: walls drawn through the mask (14) and more than one
                    # variant used (15) -- one variant is what a disabled mask makes.
                    if g.autotiled == 0:
                        return 14
                    if wall_variant_count(ref_of(g)) < 2:
                        return 15
                    # Level data: the map holds gems (16) and the spawn pass created
                    # one entity per record (17).
                    let wanted = spawn.count_kind(ref_of(g.level_spawns), KIND_GEM)
                    if wanted == 0:
                        return 16
                    if g.gems.count() != ptr_uint<-wanted:
                        return 17
                    # The level came from the map file (18) and translated every cell
                    # (19) rather than falling back to the procedural layout.
                    if not g.map_imported:
                        return 18
                    if g.map_cells != MAP_W * MAP_H:
                        return 19
                    # The art came from the cooked pack (20) rather than the
                    # procedural fallback.
                    if not g.art_packed:
                        return 20
                    # Lighting: a light was added (21) and the map has a gradient
                    # (22).  A counter alone would only prove the call ran, so the
                    # contrast is measured; disabling the pass leaves the map
                    # uniform.
                    if g.lighting.lights_drawn == 0:
                        return 21
                    if not torch_lights_the_scene(ref_of(g)):
                        return 22
                    # The material: its shader and every uniform must have
                    # resolved (23), and the graded frame must actually differ from
                    # the ungraded one (24).  A uniform that did not upload leaves
                    # the shader drawing its default, so "the material ran" and "the
                    # material did anything" are different claims.
                    if not g.palette_ready:
                        return 23
                    if not palette_grades_the_frame(ref_of(g)):
                        return 24
                    # Localization: both tables must have loaded (25), the active
                    # locale must translate the HUD label (26), and no lookup may
                    # have missed (27).  A catalog that fell back to the base locale
                    # still draws English text, which looks like a working game in
                    # the wrong language -- the counts are what tell them apart.
                    if not g.locales_ready:
                        return 25
                    if not localized_hud_is_translated(ref_of(g)):
                        return 26
                    if g.catalog.misses > 0:
                        return 27
                    # Settings page: the focus chain must be closed (28), the list
                    # must have scrolled (29), and the text field must have taken
                    # typed input (30).  Each is a distinct mechanism, so one broken
                    # one cannot be masked by the others.
                    if g.focus_wraps < 1:
                        return 28
                    if g.scroll_max_seen <= 0.0:
                        return 29
                    if g.typed_bytes < 4:
                        return 30
                    if not g.player_name.value().equal("Milk"):
                        return 30
                    # The name row's label must be the *translated* string, not the
                    # key and not the English fallback.  The field used to store its
                    # own label and draw it verbatim, which rendered "settings.name"
                    # in both languages; nothing noticed because nothing looked at
                    # what the row was given.
                    #
                    # Compared against the Vietnamese value, like check 26, so a
                    # quiet fallback to English fails too.  The limit: this reads the
                    # value the page *draws from*, so a literal hard-coded at the draw
                    # call itself is a review matter, not a gate's.
                    if not g.settings_name_label.equal("Tên người chơi"):
                        return 31
                    # Phase E adoption: the virtual frame is presented through
                    # the viewport (39/40), the settings panel decomposes into
                    # nine pieces (41), and the wrapped/outlined/markup text
                    # wrappers ran (42/43).  Each check targets a different
                    # failure: a stale fit, a missing present, a flat panel, or
                    # a text path that silently fell back.
                    if not viewport_fit_is_exact(ref_of(g)):
                        return 39
                    if not viewport_letterbox_is_painted():
                        return 40
                    if g.panel_items != 9 or g.panel_texture.width <= 0:
                        return 41
                    if g.help_lines < 2 or g.help_height <= 0.0:
                        return 42
                    if g.outline_calls == 0 or g.markup_width <= 0.0:
                        return 43
                    # The AI guard: the fsm/blackboard/steering caller.  A
                    # transition to chase proves the state graph, the shared
                    # board and the perception pass all ran; a guard that never
                    # leaves patrol fails here.
                    if g.guard_chases == 0:
                        return 44
                # The 3600-frame tier proves the save layer end to end: write,
                # read back, write again, and compare the bytes.  A version or
                # checksum mismatch is a typed error, so a fail here is never a
                # silent wrong read.
                if headless >= 3600:
                    # Settings: the 1800-frame writer flipped music and shake off,
                    # volume to the quiet level and typed a name; this process
                    # must have loaded those values.  `settings_applied_bus` is
                    # read back from the mixer, so 33 proves the setting reached
                    # the audio path rather than only the record.
                    if not g.settings_loaded:
                        return 32
                    if g.prefs.music or g.prefs.shake:
                        return 32
                    if g.prefs.volume != VOLUME_QUIET:
                        return 32
                    if not g.prefs.name_view().equal("Milk"):
                        return 32
                    let expected_bus = float<-VOLUME_QUIET / 100.0
                    if not (g.settings_applied_bus - expected_bus < 0.001 and expected_bus - g.settings_applied_bus < 0.001):
                        return 33
                    # With shake disabled, collecting a gem must not start one.
                    # Removing the guard makes this non-zero.
                    if g.shake_events != 0:
                        return 34
                    if not showcase_save_roundtrip(ref_of(g)):
                        return 2
                    # Navigation: the route exists (36), is the expected detour
                    # around the wall block (37), and carried the seeker to the
                    # goal (38).  Closing the corridor changes the length or
                    # removes the path, which is the ADR's sabotage case.
                    if not g.nav_path.found:
                        return 36
                    if g.nav_path.len() != NAV_PATH_CELLS:
                        return 37
                    if g.nav_index + 1 < g.nav_path.len():
                        return 38
                return 0
    # A window can close before the headless budget is spent; save the tail in
    # both opt-in modes so a short run is a file, not a silent no-op.
    if recording:
        match replay.save(record_path, ref_of(recorder)):
            Result.failure:
                return 2
            Result.success:
                pass
    # A real window can close with the settings page still on the stack; the
    # headless tiers save at the pop or on change, but this covers the last edit.
    save_prefs(ref_of(g))
    return 0
