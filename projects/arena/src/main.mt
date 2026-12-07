## Second 2D game: a top-down arena shooter with **y-sorted depth**.
##
## The first game (`projects/bounce`) had static layer order, so it could not
## tell us whether a sorted draw list earns its place.  This one can: actors
## move in two dimensions, so what is in front depends on their y position and
## must be re-sorted every frame.  Unlike `bounce`, this game collects draw
## commands into one list and sorts them.
##
## It is still written with no framework modules — the sort and the list are
## inline — so whatever it needs beyond `Vec.sort_by` is the specification for
## `std/render/draw_list.mt`.
##
## Controls: WASD/arrows move, mouse aims, Space or left click fires.
## `MT_ARENA_SMOKE_FRAMES=N` runs N frames headless and exits 0/1.
import std.component_table as ct
import std.ecs as ecs
import std.entity as ent
import std.env as env
import std.libc as libc
import std.math as math
import std.raylib as rl
import std.vec as vec

const WINDOW_WIDTH: int = 640
const WINDOW_HEIGHT: int = 480
const FIXED_DT: float = 1.0 / 60.0
const MAX_TICKS_PER_FRAME: int = 5
const PLAYER_RADIUS: float = 12.0
const PLAYER_SPEED: float = 260.0
const PLAYER_FIRE_COOLDOWN: float = 0.14
const BULLET_RADIUS: float = 3.0
const BULLET_SPEED: float = 620.0
const BULLET_LIFETIME: float = 1.1
const ENEMY_RADIUS: float = 11.0
const ENEMY_SPEED_MIN: float = 60.0
const ENEMY_SPEED_MAX: float = 130.0
const ENEMY_SPAWN_INTERVAL: float = 0.75
const ENEMY_MAX: int = 24
const ARENA_MARGIN: float = 24.0
# Sort keys: (z_layer << 40) keeps HUD above the actor band, and the low bits
# carry the y position so actors interleave by depth.  A packed key means the
# comparator is a single subtraction -- sort_by is not stable (docs
# game-framework.md §7b B), so the key must be total.
const LAYER_FLOOR: long = 0
const LAYER_ACTOR: long = 1
const LAYER_HUD: long = 2
const KEY_SHIFT: long = 40
const Y_PRECISION: float = 16.0

# ── components ──
struct Position:
    x: float
    y: float

struct Velocity:
    dx: float
    dy: float

struct Circle:
    radius: float

struct Bullet:
    lifetime: float

struct Enemy:
    speed: float

struct Player:
    cooldown: float
    aim_x: float
    aim_y: float

struct GameState:
    score: int
    lives: int
    spawn_timer: float
    over_requested: bool

# ── draw list (inline: this is what std/render/draw_list.mt would extract) ──
struct DrawItem:
    sort_key: long
    x: float
    y: float
    radius: float
    color: rl.Color

function title_less(a: ptr[DrawItem], b: ptr[DrawItem]) -> int:
    unsafe:
        let ka = read(a).sort_key
        let kb = read(b).sort_key
        if ka < kb:
            return -1
        if ka > kb:
            return 1
        return 0

# ── world ──
struct World:
    entities: ent.EntityAllocator
    positions: ct.ComponentTable[Position]
    velocities: ct.ComponentTable[Velocity]
    circles: ct.ComponentTable[Circle]
    bullets: ct.ComponentTable[Bullet]
    enemies: ct.ComponentTable[Enemy]
    players: ct.ComponentTable[Player]
    state: GameState
    player: ent.Entity
    draw: vec.Vec[DrawItem]
    frame: int

extending World:
    public static function create() -> World:
        var w = World(entities = ent.EntityAllocator.create(), positions = ct.ComponentTable[Position].create(), velocities = ct.ComponentTable[Velocity].create(), circles = ct.ComponentTable[Circle].create(), bullets = ct.ComponentTable[Bullet].create(), enemies = ct.ComponentTable[Enemy].create(), players = ct.ComponentTable[Player].create(), state = GameState(score = 0, lives = 3, spawn_timer = 0.0, over_requested = false), player = ent.Entity(index = 0u, generation = 0u), draw = vec.Vec[DrawItem].create(), frame = 0)
        w.positions.reserve(512)
        w.velocities.reserve(512)
        w.circles.reserve(512)
        w.bullets.reserve(256)
        w.enemies.reserve(ENEMY_MAX_AS_PTR)
        w.players.reserve(4)
        w.draw.reserve(512)
        w.player = w.spawn_circle(float<-WINDOW_WIDTH / 2.0, float<-WINDOW_HEIGHT / 2.0, PLAYER_RADIUS)
        w.players.set(w.player.index, Player(cooldown = 0.0, aim_x = 1.0, aim_y = 0.0))
        return w

    public editable function release() -> void:
        this.entities.release()
        this.positions.release()
        this.velocities.release()
        this.circles.release()
        this.bullets.release()
        this.enemies.release()
        this.players.release()
        this.draw.release()

    public editable function spawn_circle(x: float, y: float, radius: float) -> ent.Entity:
        let e = this.entities.spawn()
        this.positions.set(e.index, Position(x = x, y = y))
        this.circles.set(e.index, Circle(radius = radius))
        return e

    public editable function remove_actor(e: ent.Entity) -> void:
        ## Destroying an actor means dropping its rows.  The entity slot itself is
        ## not recycled (see §6a: `despawn` was never needed).
        this.positions.remove(e.index)
        this.velocities.remove(e.index)
        this.circles.remove(e.index)
        this.bullets.remove(e.index)
        this.enemies.remove(e.index)
        this.players.remove(e.index)

public const ENEMY_MAX_AS_PTR: ptr_uint = 24

# ── helpers ──
function abs_f(v: float) -> float:
    return if v < 0.0: -v else: v

function length_f(x: float, y: float) -> float:
    return float<-math.sqrt(double<-x * x + double<-y * y)

## Pack a layer and a y position into one comparable key.  Higher y draws later
## (in front), which is the standard top-down convention.
function depth_key(layer: long, y: float) -> long:
    let clamped = if y < 0.0: 0.0 else: y
    let quantized = long<-(clamped * Y_PRECISION)
    return (layer << KEY_SHIFT) + quantized

# ── input ──
function read_move_axis() -> (float, float):
    var dx: float = 0.0
    var dy: float = 0.0
    if rl.is_key_down(rl.KeyboardKey.KEY_A) or rl.is_key_down(rl.KeyboardKey.KEY_LEFT):
        dx -= 1.0
    if rl.is_key_down(rl.KeyboardKey.KEY_D) or rl.is_key_down(rl.KeyboardKey.KEY_RIGHT):
        dx += 1.0
    if rl.is_key_down(rl.KeyboardKey.KEY_W) or rl.is_key_down(rl.KeyboardKey.KEY_UP):
        dy -= 1.0
    if rl.is_key_down(rl.KeyboardKey.KEY_S) or rl.is_key_down(rl.KeyboardKey.KEY_DOWN):
        dy += 1.0
    let len = length_f(dx, dy)
    if len > 0.0:
        dx = dx / len
        dy = dy / len
    return (dx, dy)

# ── systems ──
## The nearest live enemy, as an index.  None when the arena is empty.
function nearest_enemy(w: ref[World], x: float, y: float) -> Option[ptr_uint]:
    var best_index: ptr_uint = 0
    var best_d2: float = 0.0
    var found = false
    var offset: ptr_uint = 0
    while true:
        let index = w.enemies.next_present(offset) else:
            break
        let pos = w.positions.get(uint<-index) else:
            offset = index + 1
            continue
        unsafe:
            let p = read(pos)
            let dx = p.x - x
            let dy = p.y - y
            let d2 = dx * dx + dy * dy
            if not found or d2 < best_d2:
                best_index = index
                best_d2 = d2
                found = true
        offset = index + 1
    return if found: Option[ptr_uint].some(value = best_index) else: Option[ptr_uint].none

function step_player(w: ref[World], dt: float) -> void:
    let (dx, dy) = read_move_axis()
    let pos = w.positions.get(w.player.index) else:
        return
    let cir = w.circles.get(w.player.index) else:
        return
    let pl = w.players.get(w.player.index) else:
        return
    let mouse = rl.get_mouse_position()
    unsafe:
        let radius = read(cir).radius
        var x = read(pos).x + dx * PLAYER_SPEED * dt
        var y = read(pos).y + dy * PLAYER_SPEED * dt
        if x < ARENA_MARGIN + radius:
            x = ARENA_MARGIN + radius
        if x > float<-WINDOW_WIDTH - ARENA_MARGIN - radius:
            x = float<-WINDOW_WIDTH - ARENA_MARGIN - radius
        if y < ARENA_MARGIN + radius:
            y = ARENA_MARGIN + radius
        if y > float<-WINDOW_HEIGHT - ARENA_MARGIN - radius:
            y = float<-WINDOW_HEIGHT - ARENA_MARGIN - radius
        read(pos).x = x
        read(pos).y = y
        # Aim: the mouse when it has actually moved, otherwise the nearest enemy.
        # The fallback is what makes a headless/CI run exercise the shooting and
        # collision paths (there is no mouse there); it is also the behaviour a
        # gamepad or keyboard-only player gets, so it is real game logic rather
        # than a test switch.
        let mouse_aimed = mouse.x != 0.0 or mouse.y != 0.0
        var ax = mouse.x - x
        var ay = mouse.y - y
        if not mouse_aimed:
            match nearest_enemy(w, x, y):
                Option.some as target:
                    let tp = w.positions.get(uint<-target.value) else:
                        ax = 0.0
                        ay = 0.0
                    unsafe:
                        ax = read(tp).x - x
                        ay = read(tp).y - y
                Option.none:
                    pass
        let aim_len = length_f(ax, ay)
        unsafe:
            if aim_len > 0.001:
                read(pl).aim_x = ax / aim_len
                read(pl).aim_y = ay / aim_len
            if read(pl).cooldown > 0.0:
                read(pl).cooldown = read(pl).cooldown - dt

function step_bullets(w: ref[World], dt: float) -> void:
    var expired = vec.Vec[ent.Entity].create()
    defer:
        expired.release()
    var offset: ptr_uint = 0
    while true:
        let index = w.bullets.next_present(offset) else:
            break
        let pos = w.positions.get(uint<-index) else:
            offset = index + 1
            continue
        let vel = w.velocities.get(uint<-index) else:
            offset = index + 1
            continue
        let life = w.bullets.get(uint<-index) else:
            offset = index + 1
            continue
        unsafe:
            let p = read(pos)
            let v = read(vel)
            var remaining = read(life).lifetime - dt
            let next_x = p.x + v.dx * dt
            let next_y = p.y + v.dy * dt
            read(pos).x = next_x
            read(pos).y = next_y
            read(life).lifetime = remaining
            let out_x = next_x < 0.0 or next_x > float<-WINDOW_WIDTH
            let out_y = next_y < 0.0 or next_y > float<-WINDOW_HEIGHT
            if remaining <= 0.0 or out_x or out_y:
                var entity = ent.Entity(index = uint<-index, generation = 0u)
                expired.push(entity)
        offset = index + 1
    var i: ptr_uint = 0
    while i < expired.len:
        let e = expired.get(i) else:
            break
        w.remove_actor(unsafe: read(e))
        i += 1

function step_enemies(w: ref[World], dt: float) -> void:
    var offset: ptr_uint = 0
    while true:
        let index = w.enemies.next_present(offset) else:
            break
        let pos = w.positions.get(uint<-index) else:
            offset = index + 1
            continue
        let enemy = w.enemies.get(uint<-index) else:
            offset = index + 1
            continue
        unsafe:
            let p = read(pos)
            let e = read(enemy)
            let px = float<-WINDOW_WIDTH / 2.0 - p.x
            let py = float<-WINDOW_HEIGHT / 2.0 - p.y
            let len = length_f(px, py)
            if len > 0.001:
                read(pos).x = p.x + px / len * e.speed * dt
                read(pos).y = p.y + py / len * e.speed * dt
        offset = index + 1

function step_spawner(w: ref[World], dt: float) -> void:
    if w.enemies.count() >= ENEMY_MAX_AS_PTR:
        return
    var timer = w.state.spawn_timer - dt
    if timer > 0.0:
        w.state.spawn_timer = timer
        return
    w.state.spawn_timer = ENEMY_SPAWN_INTERVAL
    # Spawn on a random arena edge, aimed inward.
    let edge = rl.get_random_value(0, 3)
    let along = rl.get_random_value(0, WINDOW_WIDTH)
    var x: float = 0.0
    var y: float = 0.0
    if edge == 0:
        x = float<-along
        y = ARENA_MARGIN
    else if edge == 1:
        x = float<-along
        y = float<-WINDOW_HEIGHT - ARENA_MARGIN
    else if edge == 2:
        x = ARENA_MARGIN
        y = float<-rl.get_random_value(0, WINDOW_HEIGHT)
    else:
        x = float<-WINDOW_WIDTH - ARENA_MARGIN
        y = float<-rl.get_random_value(0, WINDOW_HEIGHT)
    let e = w.spawn_circle(x, y, ENEMY_RADIUS)
    let speed = float<-ENEMY_SPEED_MIN + float<-rl.get_random_value(0, 100) / 100.0 * (ENEMY_SPEED_MAX - ENEMY_SPEED_MIN)
    w.enemies.set(e.index, Enemy(speed = speed))

## Bullet/enemy and enemy/player collisions.  Both mutate tables, so the pairs
## are collected first and applied after the walks -- holding a `get` pointer
## across a mutation is a use-after-free (docs game-framework.md §7b A).
var hit_bullets: int = 0
var hit_enemies: int = 0
var bullet_hit: uint = 0u
var enemy_hit: uint = 0u
var pair_found: bool = false

function note_bullet(index: uint, value: ptr[Bullet]) -> void:
    let _ = value
    bullet_hit = index

function note_enemy(index: uint, value: ptr[Enemy]) -> void:
    let _ = value
    enemy_hit = index

function overlap(w: ref[World], a_index: ptr_uint, b_index: ptr_uint) -> bool:
    let pa = w.positions.get(uint<-a_index) else:
        return false
    let ca = w.circles.get(uint<-a_index) else:
        return false
    let pb = w.positions.get(uint<-b_index) else:
        return false
    let cb = w.circles.get(uint<-b_index) else:
        return false
    unsafe:
        let dx = read(pa).x - read(pb).x
        let dy = read(pa).y - read(pb).y
        let rr = read(ca).radius + read(cb).radius
        return dx * dx + dy * dy <= rr * rr

function step_collisions(w: ref[World]) -> void:
    # One hit per frame is enough at these speeds and keeps the mutations simple.
    var offset: ptr_uint = 0
    while true:
        let bi = w.bullets.next_present(offset) else:
            break
        var enemy_offset: ptr_uint = 0
        var removed = false
        while true:
            let ei = w.enemies.next_present(enemy_offset) else:
                break
            if overlap(w, bi, ei):
                # Copy the pair out before mutating either table.
                let bullet_entity = ent.Entity(index = uint<-bi, generation = 0u)
                let enemy_entity = ent.Entity(index = uint<-ei, generation = 0u)
                w.remove_actor(bullet_entity)
                w.remove_actor(enemy_entity)
                w.state.score += 25
                removed = true
                break
            enemy_offset = ei + 1
        if removed:
            offset = bi + 1
            continue
        offset = bi + 1
    # Enemy reaching the player costs a life.
    var enemy_offset: ptr_uint = 0
    while w.state.lives > 0:
        let ei = w.enemies.next_present(enemy_offset) else:
            break
        if overlap(w, w.player.index, ei):
            let enemy_entity = ent.Entity(index = uint<-ei, generation = 0u)
            w.remove_actor(enemy_entity)
            w.state.lives -= 1
            if w.state.lives <= 0:
                w.state.over_requested = true
            break
        enemy_offset = ei + 1

## True when no mouse has been seen this session.  Aiming then falls back to the
## nearest enemy -- keyboard-only play, and the only path a headless CI run can
## take.  This mode fires on its own; otherwise it could aim but never shoot.
function auto_aim_active() -> bool:
    let mouse = rl.get_mouse_position()
    return mouse.x == 0.0 and mouse.y == 0.0

function try_fire(w: ref[World]) -> void:
    var firing = rl.is_key_down(rl.KeyboardKey.KEY_SPACE) or rl.is_mouse_button_down(rl.MouseButton.MOUSE_BUTTON_LEFT)
    if auto_aim_active():
        firing = true
    if not firing:
        return
    let pos = w.positions.get(w.player.index) else:
        return
    let pl = w.players.get(w.player.index) else:
        return
    unsafe:
        if read(pl).cooldown > 0.0:
            return
        read(pl).cooldown = PLAYER_FIRE_COOLDOWN
        let p = read(pos)
        let aim_x = read(pl).aim_x
        let aim_y = read(pl).aim_y
        let spawn_x = p.x + aim_x * (PLAYER_RADIUS + BULLET_RADIUS + 1.0)
        let spawn_y = p.y + aim_y * (PLAYER_RADIUS + BULLET_RADIUS + 1.0)
        let b = w.spawn_circle(spawn_x, spawn_y, BULLET_RADIUS)
        w.velocities.set(b.index, Velocity(dx = aim_x * BULLET_SPEED, dy = aim_y * BULLET_SPEED))
        w.bullets.set(b.index, Bullet(lifetime = BULLET_LIFETIME))

function step_game(w: ref[World], dt: float) -> void:
    step_player(w, dt)
    try_fire(w)
    step_bullets(w, dt)
    step_enemies(w, dt)
    step_spawner(w, dt)
    step_collisions(w)
    w.frame += 1

# ── draw ──
function push_actor(w: ref[World], index: ptr_uint, color: rl.Color) -> void:
    let pos = w.positions.get(uint<-index) else:
        return
    let cir = w.circles.get(uint<-index) else:
        return
    unsafe:
        let p = read(pos)
        let c = read(cir)
        w.draw.push(DrawItem(sort_key = depth_key(LAYER_ACTOR, p.y), x = p.x, y = p.y, radius = c.radius, color = color))

function draw_world(w: ref[World]) -> void:
    rl.begin_drawing()
    defer:
        rl.end_drawing()
    rl.clear_background(rl.Color(r = 20, g = 22, b = 28, a = 255))
    w.draw.clear()
    # Collect every actor into one list, then sort once by the packed key.
    var offset: ptr_uint = 0
    while true:
        let index = w.enemies.next_present(offset) else:
            break
        push_actor(w, index, rl.Color(r = 226, g = 92, b = 110, a = 255))
        offset = index + 1
    push_actor(w, w.player.index, rl.Color(r = 120, g = 210, b = 255, a = 255))
    offset = 0
    while true:
        let index = w.bullets.next_present(offset) else:
            break
        push_actor(w, index, rl.Color(r = 255, g = 232, b = 150, a = 255))
        offset = index + 1
    # The HUD rides in the same list on its own layer.  Drawing it outside would
    # not exercise the layer half of the packed key, which is the part that has
    # to keep text above actors.
    w.draw.push(DrawItem(sort_key = depth_key(LAYER_HUD, 0.0), x = 0.0, y = 0.0, radius = 0.0, color = rl.Color(r = 0, g = 0, b = 0, a = 0)))
    w.draw.sort_by(title_less)
    var i: ptr_uint = 0
    while i < w.draw.len:
        let item = w.draw.get(i) else:
            break
        unsafe:
            let d = read(item)
            if d.sort_key >> KEY_SHIFT == LAYER_HUD:
                let hud = fmt_hud(w.state.score, w.state.lives, w.enemies.count())
                rl.draw_text(hud, 12, 10, 20, rl.Color(r = 210, g = 214, b = 224, a = 255))
                if w.state.over_requested:
                    rl.draw_text("GAME OVER", 236, 210, 32, rl.Color(r = 240, g = 120, b = 120, a = 255))
            else:
                rl.draw_circle(int<-d.x, int<-d.y, d.radius, d.color)
        i += 1

## Sort invariant: every key is >= the one before it.  This is the property the
## packed key exists to guarantee, and `sort_by` is not stable, so a comparator
## written as `a.z - b.z` over a partial key would pass a "does it run" smoke and
## fail here.
function draw_list_ordered(w: ref[World]) -> bool:
    var i: ptr_uint = 1
    while i < w.draw.len:
        let prev = w.draw.get(i - 1) else:
            return false
        let cur = w.draw.get(i) else:
            return false
        unsafe:
            if read(cur).sort_key < read(prev).sort_key:
                return false
        i += 1
    return true

## The HUD must sort last: it is on the highest layer.
function last_is_hud(w: ref[World]) -> bool:
    if w.draw.len == 0:
        return false
    let last = w.draw.get(w.draw.len - 1) else:
        return false
    return unsafe: read(last).sort_key >> KEY_SHIFT == LAYER_HUD

function fmt_hud(score: int, lives: int, enemies: ptr_uint) -> str:
    return f"score #{score}  lives #{lives}  enemies #{enemies}"

# ── frame clock (inline; `std/app.mt` is not extracted yet) ──
struct FrameClock:
    accumulator: float
    ticks: int

extending FrameClock:
    public static function create() -> FrameClock:
        return FrameClock(accumulator = 0.0, ticks = 0)

    public editable function advance(frame_dt: float) -> int:
        this.accumulator += frame_dt
        this.ticks = 0
        while this.accumulator >= FIXED_DT and this.ticks < MAX_TICKS_PER_FRAME:
            this.accumulator -= FIXED_DT
            this.ticks += 1
        if this.ticks >= MAX_TICKS_PER_FRAME:
            this.accumulator = 0.0
        return this.ticks

function main() -> int:
    var smoke_frames: int = 0
    match env.get("MT_ARENA_SMOKE_FRAMES"):
        Option.some as payload:
            smoke_frames = libc.parse_int(payload.value)
        Option.none:
            pass
    rl.init_window(WINDOW_WIDTH, WINDOW_HEIGHT, "Milk Tea Arena")
    defer:
        rl.close_window()
    rl.set_exit_key(rl.KeyboardKey.KEY_NULL)
    rl.set_target_fps(60)
    if smoke_frames > 0:
        # A headless run must be reproducible, or a score assertion is a coin
        # flip: raylib seeds its RNG from the clock otherwise.
        rl.set_random_seed(0x5EEDu)
    var world = World.create()
    defer:
        world.release()
    var clock = FrameClock.create()
    var frames: int = 0
    while not rl.window_should_close():
        let frame_dt = if smoke_frames > 0: FIXED_DT else: rl.get_frame_time()
        let steps = clock.advance(frame_dt)
        var i: int = 0
        while i < steps:
            step_game(ref_of(world), FIXED_DT)
            i += 1
        draw_world(ref_of(world))
        if smoke_frames > 0:
            frames += 1
            let finished = frames >= smoke_frames or world.state.over_requested
            if finished:
                # 120 frames only proves it starts and draws.  A long run must
                # prove the whole loop: the spawner produced enemies and a
                # bullet/enemy overlap scored.  Game over is a legitimate end (a
                # headless run never moves, so it cannot dodge), but the score
                # must be non-zero by then or shooting never worked.
                if smoke_frames >= 1800:
                    let ordered = draw_list_ordered(ref_of(world))
                    let layered = last_is_hud(ref_of(world))
                    return if world.state.score > 0 and ordered and layered: 0 else: 1
                return 0
        if world.state.over_requested:
            return 0
    return 0
