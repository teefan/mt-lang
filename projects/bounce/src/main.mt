## A playable 2D game written against the primitives that already exist.
##
## This is the acceptance test for the 2D framework design
## (`docs/game-framework.md` §6): it deliberately uses NO framework modules.
## The fixed timestep is inline, the world is a struct of component tables, and
## drawing goes straight to raylib.  Whatever it has to hand-roll is the
## specification for what `std/` should extract later.
##
## Controls: A/D or arrows to steer, Space to shoot.
## `MT_BOUNCE_SMOKE_FRAMES=N` runs N frames headless and exits 0/1.

import std.component_table as ct
import std.ecs as ecs
import std.entity as ent
import std.env as env
import std.libc as libc
import std.math as math
import std.raylib as rl

const WINDOW_WIDTH: int = 480
const WINDOW_HEIGHT: int = 640
const FIXED_DT: float = 1.0 / 60.0
const MAX_TICKS_PER_FRAME: int = 5

const PLAYER_WIDTH: float = 48.0
const PLAYER_HEIGHT: float = 16.0
const PLAYER_SPEED: float = 420.0
const PLAYER_Y: float = 584.0

const BALL_RADIUS: float = 7.0
const BALL_START_SPEED: float = 260.0
const BALL_SPEEDUP: float = 1.04
const BALL_MAX_SPEED: float = 620.0

const BRICK_COLUMNS: int = 10
const BRICK_ROWS: int = 6
const BRICK_WIDTH: float = 44.0
const BRICK_HEIGHT: float = 22.0
const BRICK_GAP: float = 2.0
const BRICK_TOP: float = 72.0
const BRICK_LEFT: float = 10.0

const LAYER_BRICK: long = 10
const LAYER_BALL: long = 20
const LAYER_PLAYER: long = 30
const LAYER_HUD: long = 40

const MAX_BOUNCES_PER_TICK: int = 4
const BRICK_COUNT_TOTAL: ptr_uint = 60

# ── components ──

struct Position:
    x: float
    y: float

struct Velocity:
    dx: float
    dy: float

struct Collider:
    half_width: float
    half_height: float


struct Brick:
    row: int


struct GameState:
    lives: int
    score: int
    balls: int
    clear_requested: bool
    exit_requested: bool


# ── world ──

struct World:
    entities: ent.EntityAllocator
    positions: ct.ComponentTable[Position]
    velocities: ct.ComponentTable[Velocity]
    colliders: ct.ComponentTable[Collider]
    bricks: ct.ComponentTable[Brick]
    state: GameState
    player: ent.Entity
    ball: ent.Entity


extending World:
    public static function create() -> World:
        var w = World(
            entities = ent.EntityAllocator.create(),
            positions = ct.ComponentTable[Position].create(),
            velocities = ct.ComponentTable[Velocity].create(),
            colliders = ct.ComponentTable[Collider].create(),
            bricks = ct.ComponentTable[Brick].create(),
            state = GameState(lives = 3, score = 0, balls = 0, clear_requested = false, exit_requested = false),
            player = ent.Entity(index = 0u, generation = 0u),
            ball = ent.Entity(index = 0u, generation = 0u)
        )
        # Reserve the working set once so a pass never grows a table while a
        # pointer from get() is held (docs/game-framework.md §7b A).
        w.positions.reserve(256)
        w.velocities.reserve(256)
        w.colliders.reserve(256)
        w.bricks.reserve(128)
        w.player = w.spawn_box(
            (WINDOW_WIDTH - int<-PLAYER_WIDTH) / 2,
            int<-PLAYER_Y,
            PLAYER_WIDTH,
            PLAYER_HEIGHT
        )
        # The ball needs its own entity: without this, `reset_ball` would write
        # to the player's index and the two would alias.
        w.ball = w.spawn_box(
            WINDOW_WIDTH / 2,
            int<-PLAYER_Y - 24,
            BALL_RADIUS * 2.0,
            BALL_RADIUS * 2.0
        )
        w.reset_ball()
        w.build_bricks()
        return w

    public editable function release() -> void:
        this.entities.release()
        this.positions.release()
        this.velocities.release()
        this.colliders.release()
        this.bricks.release()

    public editable function spawn_box(x: int, y: int, width: float, height: float) -> ent.Entity:
        let e = this.entities.spawn()
        this.positions.set(e.index, Position(x = float<-x, y = float<-y))
        this.colliders.set(e.index, Collider(half_width = width / 2.0, half_height = height / 2.0))
        return e

    public editable function reset_ball() -> void:
        if this.state.lives <= 0:
            return
        this.positions.set(this.ball.index, Position(x = float<-WINDOW_WIDTH / 2.0, y = PLAYER_Y - 24.0))
        let angle = -0.65
        this.velocities.set(
            this.ball.index,
            Velocity(dx = BALL_START_SPEED * math_cos(angle), dy = BALL_START_SPEED * math_sin(angle))
        )
        this.state.balls = 1

    public editable function build_bricks() -> void:
        var row: int = 0
        while row < BRICK_ROWS:
            var col: int = 0
            while col < BRICK_COLUMNS:
                let e = this.entities.spawn()
                let x = float<-BRICK_LEFT + float<-col * (BRICK_WIDTH + BRICK_GAP) + BRICK_WIDTH / 2.0
                let y = BRICK_TOP + float<-row * (BRICK_HEIGHT + BRICK_GAP) + BRICK_HEIGHT / 2.0
                this.positions.set(e.index, Position(x = x, y = y))
                this.colliders.set(e.index, Collider(half_width = BRICK_WIDTH / 2.0, half_height = BRICK_HEIGHT / 2.0))
                this.bricks.set(e.index, Brick(row = row))
                col += 1
            row += 1

    public function brick_count() -> ptr_uint:
        return this.bricks.count()


# ── math helpers (no std framework: raylib's raymath only exposes vec ops) ──

function math_cos(radians: float) -> float:
    return float<-math.cos(double<-radians)


function math_sin(radians: float) -> float:
    return float<-math.sin(double<-radians)


# ── systems ──

function step_player(w: ref[World], dt: float) -> void:
    var dir: float = 0.0
    if rl.is_key_down(rl.KeyboardKey.KEY_A) or rl.is_key_down(rl.KeyboardKey.KEY_LEFT):
        dir -= 1.0
    if rl.is_key_down(rl.KeyboardKey.KEY_D) or rl.is_key_down(rl.KeyboardKey.KEY_RIGHT):
        dir += 1.0
    let p = w.positions.get(w.player.index) else:
        return
    let c = w.colliders.get(w.player.index) else:
        return
    unsafe:
        let half = read(c).half_width
        var x = read(p).x + dir * PLAYER_SPEED * dt
        if x - half < 0.0:
            x = half
        if x + half > float<-WINDOW_WIDTH:
            x = float<-WINDOW_WIDTH - half
        read(p).x = x


function step_ball(w: ref[World], dt: float) -> void:
    if w.state.balls == 0:
        return
    let bp = w.positions.get(w.ball.index) else:
        return
    let bv = w.velocities.get(w.ball.index) else:
        return
    unsafe:
        let r = BALL_RADIUS
        var x = read(bp).x + read(bv).dx * dt
        var y = read(bp).y + read(bv).dy * dt
        var dx = read(bv).dx
        var dy = read(bv).dy

        # Walls: reflect and clamp so the ball never tunnels out.
        if x - r < 0.0:
            x = r
            dx = abs_f(dx)
        if x + r > float<-WINDOW_WIDTH:
            x = float<-WINDOW_WIDTH - r
            dx = -abs_f(dx)
        if y - r < 0.0:
            y = r
            dy = abs_f(dy)

        # Paddle.
        if collides_with(w, w.player, x, y, r):
            y = PLAYER_Y - PLAYER_HEIGHT / 2.0 - r
            dy = -abs_f(dy)
            # Steer by contact offset, the classic brick-breaker feel.
            let pp = w.positions.get(w.player.index) else:
                return
            let offset = (x - read(pp).x) / (PLAYER_WIDTH / 2.0)
            dx = dx + offset * BALL_START_SPEED * 0.55
            # Keep the speed bounded as the game progresses.
            let speed = length_f(dx, dy)
            let target = clamp_f(speed * BALL_SPEEDUP, BALL_START_SPEED, BALL_MAX_SPEED)
            let scale = target / speed
            dx = dx * scale
            dy = dy * scale

        # Bricks: one reflection per tick is enough at this speed.
        if bounce_brick(w, x, y, r, ref_of(dx), ref_of(dy)):
            w.state.score += 10

        unsafe:
            read(bp).x = x
            read(bp).y = y
            read(bv).dx = dx
            read(bv).dy = dy

        # Lost the ball.
        if y - r > float<-WINDOW_HEIGHT:
            w.state.lives -= 1
            w.state.balls = 0
            if w.state.lives <= 0:
                w.state.clear_requested = true
            else:
                w.reset_ball()


function abs_f(v: float) -> float:
    return if v < 0.0: -v else: v


function clamp_f(v: float, lo: float, hi: float) -> float:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


function length_f(x: float, y: float) -> float:
    return float<-math.sqrt(double<-x * x + double<-y * y)


function collides_with(w: ref[World], e: ent.Entity, x: float, y: float, r: float) -> bool:
    let p = w.positions.get(e.index) else:
        return false
    let c = w.colliders.get(e.index) else:
        return false
    unsafe:
        let pos = read(p)
        let col = read(c)
        let nx = clamp_f(x, pos.x - col.half_width, pos.x + col.half_width)
        let ny = clamp_f(y, pos.y - col.half_height, pos.y + col.half_height)
        let ddx = x - nx
        let ddy = y - ny
        return ddx * ddx + ddy * ddy <= r * r


var brick_hit_index: uint = 0u
var brick_hit_found: bool = false

function note_brick(index: uint, value: ptr[Brick]) -> void:
    let _ = value
    if not brick_hit_found:
        brick_hit_index = index
        brick_hit_found = true


function bounce_brick(w: ref[World], x: float, y: float, r: float, dx: ref[float], dy: ref[float]) -> bool:
    # `for_each` pointers live only for the callback, so this is safe; the hit
    # is recorded and the removal happens after the walk (see §7b A).
    brick_hit_found = false
    w.bricks.for_each(note_brick)
    if not brick_hit_found:
        return false
    # Re-scan for the first brick the ball actually overlaps.
    var offset: ptr_uint = 0
    while true:
        let index = w.bricks.next_present(offset) else:
            return false
        let bp = w.positions.get(uint<-index) else:
            offset = index + 1
            continue
        let bc = w.colliders.get(uint<-index) else:
            offset = index + 1
            continue
        unsafe:
            let pos = read(bp)
            let col = read(bc)
            let overlaps_x = x + r >= pos.x - col.half_width and x - r <= pos.x + col.half_width
            let overlaps_y = y + r >= pos.y - col.half_height and y - r <= pos.y + col.half_height
            if overlaps_x and overlaps_y:
                # Reflect on the smaller penetration axis.
                let overlap_x = col.half_width + r - abs_f(x - pos.x)
                let overlap_y = col.half_height + r - abs_f(y - pos.y)
                unsafe:
                    if overlap_x < overlap_y:
                        read(dx) = if read(dx) < 0.0: abs_f(read(dx)) else: -abs_f(read(dx))
                    else:
                        read(dy) = if read(dy) < 0.0: abs_f(read(dy)) else: -abs_f(read(dy))
                w.bricks.remove(uint<-index)
                return true
        offset = index + 1
    return false


function step_game(w: ref[World], dt: float) -> void:
    step_player(w, dt)
    step_ball(w, dt)
    if w.brick_count() == 0:
        w.state.clear_requested = true


# ── draw ──

function draw_world(w: ref[World]) -> void:
    rl.begin_drawing()
    defer: rl.end_drawing()
    rl.clear_background(rl.Color(r = 18, g = 18, b = 24, a = 255))

    # Bricks.
    var offset: ptr_uint = 0
    while true:
        let index = w.bricks.next_present(offset) else:
            break
        let bp = w.positions.get(uint<-index) else:
            offset = index + 1
            continue
        let brick = w.bricks.get(uint<-index) else:
            offset = index + 1
            continue
        unsafe:
            let pos = read(bp)
            let b = read(brick)
            let tint = brick_tint(b.row)
            rl.draw_rectangle(
                int<-pos.x - int<-BRICK_WIDTH / 2,
                int<-pos.y - int<-BRICK_HEIGHT / 2,
                int<-BRICK_WIDTH,
                int<-BRICK_HEIGHT,
                tint
            )
        offset = index + 1

    # Paddle.
    let pp = w.positions.get(w.player.index) else:
        return
    unsafe:
        let pos = read(pp)
        rl.draw_rectangle(
            int<-pos.x - int<-PLAYER_WIDTH / 2,
            int<-pos.y - int<-PLAYER_HEIGHT / 2,
            int<-PLAYER_WIDTH,
            int<-PLAYER_HEIGHT,
            rl.Color(r = 220, g = 220, b = 235, a = 255)
        )

    # Ball.
    if w.state.balls > 0:
        let bp = w.positions.get(w.ball.index) else:
            return
        unsafe:
            let pos = read(bp)
            rl.draw_circle(int<-pos.x, int<-pos.y, BALL_RADIUS, rl.Color(r = 250, g = 210, b = 120, a = 255))

    # HUD.  `draw_text`'s parameter is declared `str as cstr`, so the boundary
    # conversion is implicit; a separate `.as_cstr()` is not needed (and does
    # not work on a plain `str`).
    let hud = fmt_hud(w.state.score, w.state.lives)
    rl.draw_text(hud, 10, 10, 20, rl.Color(r = 200, g = 200, b = 210, a = 255))


function fmt_hud(score: int, lives: int) -> str:
    return f"score #{score}  lives #{lives}"


function brick_tint(row: int) -> rl.Color:
    match row:
        0:
            return rl.Color(r = 232, g = 92, b = 92, a = 255)
        1:
            return rl.Color(r = 232, g = 148, b = 92, a = 255)
        2:
            return rl.Color(r = 226, g = 206, b = 92, a = 255)
        3:
            return rl.Color(r = 122, g = 210, b = 122, a = 255)
        4:
            return rl.Color(r = 110, g = 176, b = 232, a = 255)
        _:
            return rl.Color(r = 176, g = 132, b = 226, a = 255)


# ── frame clock (inline: this is what step 3 of §6 would extract) ──

struct FrameClock:
    accumulator: float
    ticks: int


extending FrameClock:
    public static function create() -> FrameClock:
        return FrameClock(accumulator = 0.0, ticks = 0)

    ## Advance by one rendered frame.  Returns the number of fixed steps to run.
    public editable function advance(frame_dt: float) -> int:
        this.accumulator += frame_dt
        this.ticks = 0
        while this.accumulator >= FIXED_DT and this.ticks < MAX_TICKS_PER_FRAME:
            this.accumulator -= FIXED_DT
            this.ticks += 1
        if this.ticks >= MAX_TICKS_PER_FRAME:
            # Drop the backlog rather than spiral.
            this.accumulator = 0.0
        return this.ticks


function main() -> int:
    var smoke_frames: int = 0
    match env.get("MT_BOUNCE_SMOKE_FRAMES"):
        Option.some as payload:
            smoke_frames = libc.parse_int(payload.value)
        Option.none:
            pass

    rl.init_window(WINDOW_WIDTH, WINDOW_HEIGHT, "Milk Tea Bounce")
    defer: rl.close_window()
    rl.set_exit_key(rl.KeyboardKey.KEY_NULL)
    rl.set_target_fps(60)

    var world = World.create()
    defer: world.release()
    var clock = FrameClock.create()

    var frames: int = 0
    while not rl.window_should_close():
        # Deterministic headless stepping: no wall clock in a smoke run.
        let frame_dt = if smoke_frames > 0: FIXED_DT else: rl.get_frame_time()
        let steps = clock.advance(frame_dt)
        var i: int = 0
        while i < steps:
            step_game(ref_of(world), FIXED_DT)
            i += 1

        draw_world(ref_of(world))

        if world.state.clear_requested:
            return 0

        if smoke_frames > 0:
            frames += 1
            if frames >= smoke_frames:
                # Headless acceptance, scaled to the requested length so both
                # the cheap "does it run" smoke and the long "does it simulate"
                # smoke are meaningful.  The ball needs a few hundred fixed
                # steps to cross the field and reach the first brick row.
                return if smoke_frames >= 1800:
                    if world.brick_count() < BRICK_COUNT_TOTAL: 0 else: 1
                else:
                    0

    return 0
