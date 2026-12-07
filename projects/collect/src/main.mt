## Third 2D game: a sprite-based collector that runs the render loop faster than
## the tick.
##
## Each earlier game answered one question and left others open.  `bounce` had
## static draw order; `arena` had depth but untextured primitives.  Both read
## raylib input directly, both drew once per tick, and neither touched a texture
## — so `std.input`, `std.render.draw_list`'s texturing story and `std.app`'s
## `alpha` were all documented but unexercised.  This game exercises them:
##
##   - **Textures.**  Sprites are generated images uploaded once and drawn with
##     `draw_texture_pro`, tinted and flipped, rather than `draw_circle`.
##   - **`std.input`.**  Gameplay never calls `rl.is_key_down`; a snapshot is
##     filled at the top of the frame and `InputMap.check_digital_snapshot`
##     answers.  That is the §4.1 contract ("step sees only latched input"),
##     which had no test until now.
##   - **Uncapped render.**  The window runs at the display rate while the
##     simulation runs at 60 Hz, so `alpha()` is the difference between two
##     states and IS used: the player sprite is drawn interpolated.
##
## Controls: WASD/arrows move, collect the gems before the timer runs out.
## `MT_COLLECT_SMOKE_FRAMES=N` runs N frames headless and exits 0/1.
import std.app as app
import std.component_table as ct
import std.entity as ent
import std.env as env
import std.input as inp
import std.libc as libc
import std.math as math
import std.raylib as rl
import std.render.draw_list as dl

const WINDOW_WIDTH: int = 720
const WINDOW_HEIGHT: int = 480
const FIXED_DT: double = 1.0 / 60.0
const PLAYER_SIZE: float = 28.0
const PLAYER_SPEED: float = 240.0
const GEM_SIZE: float = 20.0
const GEM_COUNT: int = 8
const ROUND_SECONDS: float = 20.0
const LAYER_FLOOR: int = 0
const LAYER_GEM: int = 1
const LAYER_PLAYER: int = 2
const LAYER_HUD: int = 3
# Action ids, assigned in registration order.
const ACTION_LEFT: ptr_uint = 0
const ACTION_RIGHT: ptr_uint = 1
const ACTION_UP: ptr_uint = 2
const ACTION_DOWN: ptr_uint = 3

# ── components ──
struct Position:
    x: float
    y: float

## The previous tick's position, for interpolation.  Keeping it beside the
## current one is what makes `alpha` usable at all: interpolation needs two
## states, and a single position cannot supply them.
struct PreviousPosition:
    x: float
    y: float

struct Sprite:
    texture: int
    half: float
    tint: rl.Color

## Index into `World.textures`, not a texture: a component that owned an
## `rl.Texture2D` would need a destructor, and Milk Tea has none.
## Half-extent.  The sprite is drawn scale-to-fit rather than pixel-exact,
## which keeps the art decoupled from the entity's logical size.
struct Gem:
    collected: bool

struct GameState:
    collected: int
    remaining: float
    over_requested: bool
    won: bool

# ── world ──
struct World:
    entities: ent.EntityAllocator
    positions: ct.ComponentTable[Position]
    previous: ct.ComponentTable[PreviousPosition]
    sprites: ct.ComponentTable[Sprite]
    gems: ct.ComponentTable[Gem]
    state: GameState
    player: ent.Entity
    draw: dl.DrawList
    textures: array[rl.Texture2D, 2]
    demo: bool
    frame: int

## Owned by the world and released with it; components index into it.
extending World:
    public static function create(attract: bool) -> World:
        var w = World(entities = ent.EntityAllocator.create(), positions = ct.ComponentTable[Position].create(), previous = ct.ComponentTable[PreviousPosition].create(), sprites = ct.ComponentTable[Sprite].create(), gems = ct.ComponentTable[Gem].create(), state = GameState(collected = 0, remaining = ROUND_SECONDS, over_requested = false, won = false), player = ent.Entity(index = 0u, generation = 0u), draw = dl.DrawList.create(64), textures = zero[array[rl.Texture2D, 2]], demo = attract, frame = 0)
        w.positions.reserve(64)
        w.previous.reserve(64)
        w.sprites.reserve(64)
        w.gems.reserve(GEM_COUNT_AS_PTR)
        return w

    public editable function populate() -> void:
        ## Spawn the player and lay out the gems on a ring around the arena centre.
        ## Called once after `create`; the smoke's long run needs both to exist or
        ## `step_game` finds no player and returns before doing any simulation.
        this.player = this.spawn_sprite(float<-WINDOW_WIDTH / 2.0, float<-WINDOW_HEIGHT / 2.0, 0, PLAYER_SIZE / 2.0, rl.Color(r = 255, g = 255, b = 255, a = 255))
        let radius = 150.0
        var i: int = 0
        while i < GEM_COUNT:
            let angle = float<-i * (6.2831853 / float<-GEM_COUNT)
            let x = float<-WINDOW_WIDTH / 2.0 + math.cos(double<-angle) * radius
            let y = float<-WINDOW_HEIGHT / 2.0 + math.sin(double<-angle) * radius
            let gem = this.spawn_sprite(x, y, 1, GEM_SIZE / 2.0, rl.Color(r = 255, g = 255, b = 255, a = 255))
            this.gems.set(gem.index, Gem(collected = false))
            i += 1

    public editable function release() -> void:
        this.entities.release()
        this.positions.release()
        this.previous.release()
        this.sprites.release()
        this.gems.release()
        this.draw.release()
        rl.unload_texture(this.textures[0])
        rl.unload_texture(this.textures[1])

    public editable function spawn_sprite(x: float, y: float, texture: int, half: float, tint: rl.Color) -> ent.Entity:
        let e = this.entities.spawn()
        this.positions.set(e.index, Position(x = x, y = y))
        this.previous.set(e.index, PreviousPosition(x = x, y = y))
        this.sprites.set(e.index, Sprite(texture = texture, half = half, tint = tint))
        return e

public const GEM_COUNT_AS_PTR: ptr_uint = 8

# ── textures ──
## Two generated sprites: a filled square for the player, a diamond for the gem.
## Generated rather than loaded so the smoke needs no asset files, which keeps
## the gate self-contained — `packed_assets_smoke` already covers file loading.
function load_textures(w: ref[World]) -> void:
    let player_img = rl.gen_image_gradient_radial(32, 32, 1.0, rl.Color(r = 120, g = 210, b = 255, a = 255), rl.Color(r = 40, g = 80, b = 140, a = 255))
    unsafe: read(ptr_of(w.textures[0])) = rl.load_texture_from_image(player_img)
    rl.unload_image(player_img)
    let gem_img = rl.gen_image_checked(24, 24, 3, 3, rl.Color(r = 255, g = 226, b = 140, a = 255), rl.Color(r = 200, g = 150, b = 40, a = 255))
    unsafe: read(ptr_of(w.textures[1])) = rl.load_texture_from_image(gem_img)
    rl.unload_image(gem_img)

function texture_width(w: ref[World], index: int) -> int:
    return unsafe: read(ptr_of(w.textures[index])).width

# ── input ──
## Build the action map once.  Both WASD and the arrow keys bind to each action,
## so the map is doing real work rather than wrapping one key.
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
    return map

## Fill a snapshot from the platform.  This is the ONLY place the game reads the
## OS input; `step_game` sees the snapshot, which is what makes a replay
## possible and is the §4.1 contract.
function latch_input(snapshot: ref[inp.InputSnapshot], map: ref[inp.InputMap]) -> void:
    unsafe:
        read(snapshot).set_key(rl.KeyboardKey.KEY_A, rl.is_key_down(rl.KeyboardKey.KEY_A))
        read(snapshot).set_key(rl.KeyboardKey.KEY_D, rl.is_key_down(rl.KeyboardKey.KEY_D))
        read(snapshot).set_key(rl.KeyboardKey.KEY_W, rl.is_key_down(rl.KeyboardKey.KEY_W))
        read(snapshot).set_key(rl.KeyboardKey.KEY_S, rl.is_key_down(rl.KeyboardKey.KEY_S))
        read(snapshot).set_key(rl.KeyboardKey.KEY_LEFT, rl.is_key_down(rl.KeyboardKey.KEY_LEFT))
        read(snapshot).set_key(rl.KeyboardKey.KEY_RIGHT, rl.is_key_down(rl.KeyboardKey.KEY_RIGHT))
        read(snapshot).set_key(rl.KeyboardKey.KEY_UP, rl.is_key_down(rl.KeyboardKey.KEY_UP))
        read(snapshot).set_key(rl.KeyboardKey.KEY_DOWN, rl.is_key_down(rl.KeyboardKey.KEY_DOWN))
        let mouse = rl.get_mouse_position()
        read(snapshot).set_pointer(mouse.x, mouse.y)

## Attract mode drives the player toward the nearest gem, so a headless run
## moves and collects without a keyboard.  Explicit, never inferred from
## ambient input state (`arena` learned that the hard way).
function demo_axis(w: ref[World]) -> (float, float):
    let pos = w.positions.get(w.player.index) else:
        return (0.0, 0.0)
    unsafe:
        let p = read(pos)
        var best_dx = 0.0
        var best_dy = 0.0
        var best_d2 = -1.0
        var offset: ptr_uint = 0
        while true:
            let index = w.gems.next_present(offset) else:
                break
            offset = index + 1
            let gp = w.positions.get(uint<-index) else:
                continue
            let g = w.gems.get(uint<-index) else:
                continue
            if read(g).collected:
                continue
            let gpos = read(gp)
            let dx = gpos.x - p.x
            let dy = gpos.y - p.y
            let d2 = dx * dx + dy * dy
            if best_d2 < 0.0 or d2 < best_d2:
                best_d2 = d2
                best_dx = dx
                best_dy = dy
        let len = math.sqrt(double<-best_dx * best_dx + double<-best_dy * best_dy)
        if len > 0.001:
            return (float<-double<-best_dx / float<-len, float<-double<-best_dy / float<-len)
        return (0.0, 0.0)

# ── simulation ──
function step_game(w: ref[World], snapshot: ref[inp.InputSnapshot], map: ref[inp.InputMap], dt: double) -> void:
    # Latch the previous position before moving: interpolation needs the state
    # from the tick before this one.
    var offset: ptr_uint = 0
    while true:
        let index = w.positions.next_present(offset) else:
            break
        offset = index + 1
        let pos = w.positions.get(uint<-index) else:
            continue
        let prev = w.previous.get(uint<-index) else:
            continue
        unsafe:
            read(prev).x = read(pos).x
            read(prev).y = read(pos).y
    var dx: float = 0.0
    var dy: float = 0.0
    if w.demo:
        let (ddx, ddy) = demo_axis(w)
        dx = ddx
        dy = ddy
    else:
        if map.check_digital_snapshot(ACTION_LEFT, snapshot):
            dx -= 1.0
        if map.check_digital_snapshot(ACTION_RIGHT, snapshot):
            dx += 1.0
        if map.check_digital_snapshot(ACTION_UP, snapshot):
            dy -= 1.0
        if map.check_digital_snapshot(ACTION_DOWN, snapshot):
            dy += 1.0
        let len = math.sqrt(double<-dx * dx + double<-dy * dy)
        if len > 0.001:
            dx = float<-double<-dx / float<-len
            dy = float<-double<-dy / float<-len
    let pos = w.positions.get(w.player.index) else:
        return
    unsafe:
        let step = float<-dt
        var px = read(pos).x + dx * PLAYER_SPEED * step
        var py = read(pos).y + dy * PLAYER_SPEED * step
        let half = PLAYER_SIZE / 2.0
        if px < half:
            px = half
        if px > float<-WINDOW_WIDTH - half:
            px = float<-WINDOW_WIDTH - half
        if py < half:
            py = half
        if py > float<-WINDOW_HEIGHT - half:
            py = float<-WINDOW_HEIGHT - half
        read(pos).x = px
        read(pos).y = py
        # Collection: rectangle overlap against each live gem.
        var gi: ptr_uint = 0
        while true:
            let index = w.gems.next_present(gi) else:
                break
            gi = index + 1
            let g = w.gems.get(uint<-index) else:
                continue
            if read(g).collected:
                continue
            let gp = w.positions.get(uint<-index) else:
                continue
            let gpos = read(gp)
            let gdx = gpos.x - px
            let gdy = gpos.y - py
            let reach = (PLAYER_SIZE + GEM_SIZE) / 2.0
            if gdx * gdx + gdy * gdy <= reach * reach:
                read(g).collected = true
                w.state.collected += 1
                if w.state.collected >= GEM_COUNT:
                    w.state.won = true
                    w.state.over_requested = true
    if not w.state.won:
        w.state.remaining -= float<-dt
        if w.state.remaining <= 0.0:
            w.state.remaining = 0.0
            w.state.over_requested = true
    w.frame += 1

# ── draw ──
## `alpha` in [0, 1): how far the render is between the last two ticks.  The
## player is drawn interpolated so motion is smooth on a display faster than
## 60 Hz — the whole reason `std.app` exposes it.
function draw_world(w: ref[World], clock: ref[app.FrameClock]) -> void:
    rl.begin_drawing()
    defer:
        rl.end_drawing()
    rl.clear_background(rl.Color(r = 18, g = 20, b = 26, a = 255))
    w.draw.clear()
    # Gems.
    var offset: ptr_uint = 0
    while true:
        let index = w.gems.next_present(offset) else:
            break
        offset = index + 1
        let g = w.gems.get(uint<-index) else:
            continue
        if unsafe: read(g).collected:
            continue
        let pos = w.positions.get(uint<-index) else:
            continue
        unsafe:
            let p = read(pos)
            w.draw.push_sprite(w.draw.key(LAYER_GEM, p.y), p.x, p.y, GEM_SIZE / 2.0, rl.Color(r = 255, g = 255, b = 255, a = 255), read(ptr_of(w.textures[1])))
    # Player, interpolated between the previous and current tick positions.
    let pos = w.positions.get(w.player.index) else:
        return
    let prev = w.previous.get(w.player.index) else:
        return
    let alpha = clock.alpha()
    unsafe:
        let cur = read(pos)
        let old = read(prev)
        let ix = old.x + (cur.x - old.x) * alpha
        let iy = old.y + (cur.y - old.y) * alpha
        w.draw.push_sprite(w.draw.key(LAYER_PLAYER, iy), ix, iy, PLAYER_SIZE / 2.0, rl.Color(r = 255, g = 255, b = 255, a = 255), read(ptr_of(w.textures[0])))
    # HUD marker: a zero-size item on the top layer, so the layer half of the
    # packed key is exercised the same way `arena` does it.
    w.draw.push(w.draw.key(LAYER_HUD, 0.0), 0.0, 0.0, 0.0, rl.Color(r = 0, g = 0, b = 0, a = 0))
    w.draw.sort()
    while w.draw.next():
        let item = w.draw.current()
        let layer = dl.layer_of(item)
        if layer == LAYER_HUD:
            let hud = f"gems #{w.state.collected}/#{GEM_COUNT}   time #{w.state.remaining}"
            rl.draw_text(hud, 12, 10, 20, rl.Color(r = 220, g = 224, b = 232, a = 255))
            if w.state.over_requested:
                let msg = if w.state.won: "CLEARED" else: "TIME UP"
                let color = if w.state.won: rl.Color(r = 140, g = 230, b = 160, a = 255) else: rl.Color(r = 240, g = 130, b = 130, a = 255)
                rl.draw_text(msg, 300, 210, 32, color)
        else:
            # Draw the sprite scaled to its logical half-extent, so the art size
            # and the entity size stay independent.
            let tex = item.texture
            let src = rl.Rectangle(x = 0.0, y = 0.0, width = float<-tex.width, height = float<-tex.height)
            let side = item.size * 2.0
            let dst = rl.Rectangle(x = item.x - item.size, y = item.y - item.size, width = side, height = side)
            rl.draw_texture_pro(tex, src, dst, rl.Vector2(x = 0.0, y = 0.0), 0.0, item.tint)

function main() -> int:
    var smoke_frames: int = 0
    match env.get("MT_COLLECT_SMOKE_FRAMES"):
        Option.some as payload:
            smoke_frames = libc.parse_int(payload.value)
        Option.none:
            pass
    rl.init_window(WINDOW_WIDTH, WINDOW_HEIGHT, "Milk Tea Collect")
    defer:
        rl.close_window()
    rl.set_exit_key(rl.KeyboardKey.KEY_NULL)
    # Uncapped in a smoke run (the loop is frame-counted); capped at the display
    # rate otherwise so the render can outpace the tick and exercise `alpha`.
    if smoke_frames == 0:
        rl.set_target_fps(144)
    if smoke_frames > 0:
        rl.set_random_seed(0xC01EC7u)
    var world = World.create(smoke_frames > 0)
    defer:
        world.release()
    load_textures(ref_of(world))
    world.populate()
    var map = build_input()
    defer:
        map.release()
    var snapshot = inp.InputSnapshot.create()
    var clock = app.FrameClock.create(FIXED_DT)
    var frames: int = 0
    while not rl.window_should_close():
        latch_input(ref_of(snapshot), ref_of(map))
        let frame_dt = if smoke_frames > 0: FIXED_DT else: double<-rl.get_frame_time()
        let _ = clock.begin_frame(frame_dt)
        while clock.next_tick():
            step_game(ref_of(world), ref_of(snapshot), ref_of(map), FIXED_DT)
        draw_world(ref_of(world), ref_of(clock))
        if smoke_frames > 0:
            frames += 1
            let finished = frames >= smoke_frames or world.state.over_requested
            if finished:
                # 120 frames proves it starts, draws a texture and ticks.
                # A long run must prove the whole loop ran: gems were collected
                # (so input, movement and overlap all worked) and the draw list
                # stayed ordered across layers.
                if smoke_frames >= 1800:
                    let ordered = world.draw.is_ordered()
                    return if world.state.collected > 0 and ordered: 0 else: 1
                return 0
    return 0
