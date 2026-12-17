import std.engine.assets as assets_mod
import std.engine.context as context_mod
import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.text as text_mod
import std.engine.input as input_mod
import std.engine.types as types_mod
import std.engine.window as window_mod
import std.env as env
import std.input as inp
import std.parse as parse
import std.stdio as stdio

const MAX_ENEMIES: int = 32
const MAX_BULLETS: int = 32
const PLAYER_RADIUS: float = 16.0
const PLAYER_SPEED: float = 260.0
const ENEMY_RADIUS: float = 16.0
const ENEMY_SPEED: float = 90.0
const BULLET_SPEED: float = 520.0
const SPAWN_INTERVAL: double = 0.65
const FIRE_INTERVAL: double = 0.16
const START_HEALTH: int = 3


struct Enemy:
    active: bool
    position: vec2


struct Bullet:
    active: bool
    position: vec2


function clamp_axis(value: float, low: float, high: float) -> float:
    if value < low:
        return low
    if value > high:
        return high
    return value


function draw_label(
    ctx: ref[context_mod.EngineContext],
    font: text_mod.Font,
    message: str,
    x: float,
    y: float,
    size: float,
    color: types_mod.Color,
) -> void:
    var desc = batch2d_mod.TextDesc.create()
    desc.position = vec2(x = x, y = y)
    desc.size = size
    desc.color = color
    ctx.draw_text_font(font, message, desc)


function main() -> int:
    var config = context_mod.EngineConfig.create()
    config.title = "MilkTea Engine Reference Game"
    config.width = 960
    config.height = 540
    config.hot_reload = true

    var ctx = context_mod.EngineContext.create_windowed(config)
    defer: ctx.release()

    let assets_mount = ctx.vfs.mount_directory("assets://", "examples/raylib/resources").unwrap()
    let _ = assets_mount

    var font_data = ctx.vfs.read_bytes("assets://anonymous_pro_bold.ttf").unwrap()
    defer: font_data.release()
    let ranges = text_mod.default_ranges()
    var font = ctx.font_load_ttf(font_data.as_span(), 24.0, ranges.as_span()) else:
        fatal(c"reference_game: could not build TTF font")
    defer: ctx.font_release(ref_of(font))

    let enemy_texture = ctx.texture_load_async("assets://cat.png")
    let shot_clip = ctx.audio_load_async("assets://boom.wav")
    let hit_clip = ctx.audio_load_async("assets://coin.wav")

    let music = ctx.audio.load_stream("examples/raylib/resources/target.ogg")
    if music.is_valid():
        let _ = ctx.audio.play_music(music, volume = 0.35, looping = true)

    var map = inp.InputMap.create()
    defer: map.release()
    let act_left = map.add_action("left")
    let act_right = map.add_action("right")
    let act_up = map.add_action("up")
    let act_down = map.add_action("down")
    let act_fire = map.add_action("fire")

    map.bind_key(act_left, input_mod.KEY_A)
    map.bind_key(act_left, input_mod.KEY_LEFT)
    map.bind_key(act_right, input_mod.KEY_D)
    map.bind_key(act_right, input_mod.KEY_RIGHT)
    map.bind_key(act_up, input_mod.KEY_W)
    map.bind_key(act_up, input_mod.KEY_UP)
    map.bind_key(act_down, input_mod.KEY_S)
    map.bind_key(act_down, input_mod.KEY_DOWN)
    map.bind_key(act_fire, input_mod.KEY_SPACE)
    map.bind_mouse(act_fire, input_mod.MOUSE_BUTTON_LEFT)
    map.bind_gamepad(act_left, 0, input_mod.GAMEPAD_BUTTON_DPAD_LEFT)
    map.bind_gamepad(act_right, 0, input_mod.GAMEPAD_BUTTON_DPAD_RIGHT)
    map.bind_gamepad(act_up, 0, input_mod.GAMEPAD_BUTTON_DPAD_UP)
    map.bind_gamepad(act_down, 0, input_mod.GAMEPAD_BUTTON_DPAD_DOWN)
    map.bind_gamepad(act_fire, 0, input_mod.GAMEPAD_BUTTON_SOUTH)

    var smoke_frames: ulong = 0
    match env.get("MT_ENGINE_SMOKE_FRAMES"):
        Option.some as payload:
            smoke_frames = ulong<-parse.parse_int(payload.value, 10)
        Option.none:
            pass

    let width_f = float<-config.width
    let height_f = float<-config.height
    var player = vec2(x = width_f * 0.5, y = height_f - 120.0)
    var player_previous = player
    var enemies = zero[array[Enemy, MAX_ENEMIES]]
    var bullets = zero[array[Bullet, MAX_BULLETS]]
    var score: int = 0
    var health: int = START_HEALTH
    var spawn_timer: double = 0.0
    var fire_timer: double = 0.0
    var rng: ulong = 0x123456789ABCDEF0ul
    var frames: ulong = 0

    while ctx.begin_frame(window_mod.ticks_ns()):
        if ctx.input.key_pressed(input_mod.KEY_ESCAPE):
            ctx.request_quit()

        while ctx.step_fixed():
            let step = float<-ctx.fixed_dt()
            player_previous = player
            let axis_x = (
                ctx.input.action_axis(act_right, ref_of(map))
                - ctx.input.action_axis(act_left, ref_of(map))
            )
            let axis_y = (
                ctx.input.action_axis(act_down, ref_of(map))
                - ctx.input.action_axis(act_up, ref_of(map))
            )
            let direction = inp.radial_deadzone(axis_x, axis_y, 0.2)
            let next_x = player.x + direction.x * PLAYER_SPEED * step
            let next_y = player.y + direction.y * PLAYER_SPEED * step
            player = vec2(
                x = clamp_axis(next_x, PLAYER_RADIUS, width_f - PLAYER_RADIUS),
                y = clamp_axis(next_y, PLAYER_RADIUS, height_f - PLAYER_RADIUS),
            )

            fire_timer -= ctx.fixed_dt()
            if ctx.input.action_pressed_buffered(act_fire, ref_of(map), 0.12):
                let _ = ctx.input.consume_action(act_fire)
                if fire_timer <= 0.0:
                    fire_timer = FIRE_INTERVAL
                    var bullet_slot = -1
                    var find_index = 0
                    while find_index < MAX_BULLETS:
                        if not bullets[find_index].active:
                            bullet_slot = find_index
                            break
                        find_index += 1
                    if bullet_slot >= 0:
                        bullets[bullet_slot] = Bullet(
                            active = true,
                            position = vec2(x = player.x, y = player.y - PLAYER_RADIUS),
                        )
                    if ctx.audio_clip_state(shot_clip) == assets_mod.LoadState.ready:
                        let _ = ctx.audio.play_sound(
                            shot_clip,
                            volume = 0.45,
                            pitch = 1.0 + float<-(frames % 5ul) * 0.04,
                            priority = 5,
                        )

            spawn_timer += ctx.fixed_dt()
            while spawn_timer >= SPAWN_INTERVAL:
                spawn_timer -= SPAWN_INTERVAL
                rng = rng * 6364136223846793005ul + 1442695040888963407ul
                let rand_unit = float<-((rng >> 33) % 1000ul) / 1000.0
                var enemy_slot = -1
                var search_index = 0
                while search_index < MAX_ENEMIES:
                    if not enemies[search_index].active:
                        enemy_slot = search_index
                        break
                    search_index += 1
                if enemy_slot >= 0:
                    enemies[enemy_slot] = Enemy(
                        active = true,
                        position = vec2(x = 48.0 + rand_unit * (width_f - 96.0), y = -24.0),
                    )

            var bullet_index = 0
            while bullet_index < MAX_BULLETS:
                if bullets[bullet_index].active:
                    var bullet_pos = bullets[bullet_index].position
                    bullet_pos.y -= BULLET_SPEED * step
                    bullets[bullet_index].position = bullet_pos
                    if bullet_pos.y < -24.0:
                        bullets[bullet_index].active = false
                bullet_index += 1

            var enemy_index = 0
            while enemy_index < MAX_ENEMIES:
                if enemies[enemy_index].active:
                    var enemy_pos = enemies[enemy_index].position
                    enemy_pos.y += ENEMY_SPEED * step
                    enemies[enemy_index].position = enemy_pos

                    var hit = false
                    var check_bullet = 0
                    while check_bullet < MAX_BULLETS:
                        if bullets[check_bullet].active:
                            let bullet_pos = bullets[check_bullet].position
                            let dx = bullet_pos.x - enemy_pos.x
                            let dy = bullet_pos.y - enemy_pos.y
                            if dx * dx + dy * dy < 484.0:
                                bullets[check_bullet].active = false
                                hit = true
                                break
                        check_bullet += 1
                    if hit:
                        enemies[enemy_index].active = false
                        score += 10
                        if ctx.audio_clip_state(hit_clip) == assets_mod.LoadState.ready:
                            let _ = ctx.audio.play_sound(hit_clip, volume = 0.5, priority = 10)
                    else:
                        let dx = player.x - enemy_pos.x
                        let dy = player.y - enemy_pos.y
                        if dx * dx + dy * dy < 1024.0 or enemy_pos.y > height_f + 24.0:
                            enemies[enemy_index].active = false
                            health -= 1
                            if ctx.audio_clip_state(shot_clip) == assets_mod.LoadState.ready:
                                let _ = ctx.audio.play_sound(
                                    shot_clip,
                                    volume = 0.6,
                                    pitch = 0.75,
                                    priority = 1,
                                )
                            if health <= 0:
                                health = START_HEALTH
                                score = 0
                                var clear_index = 0
                                while clear_index < MAX_ENEMIES:
                                    enemies[clear_index].active = false
                                    clear_index += 1
                enemy_index += 1

        let alpha = ctx.interp_alpha()
        let draw_player = vec2(
            x = player_previous.x + (player.x - player_previous.x) * alpha,
            y = player_previous.y + (player.y - player_previous.y) * alpha,
        )

        ctx.clear(types_mod.ColorF.from_rgba(0.04, 0.06, 0.10, 1.0))

        var backdrop = batch2d_mod.RectDesc.create()
        backdrop.position = vec2(x = 0.0, y = height_f - 72.0)
        backdrop.size = vec2(x = width_f, y = 72.0)
        backdrop.color = types_mod.rgba(10ub, 16ub, 28ub, 255ub)
        ctx.draw_rect(backdrop)

        var enemy_desc = batch2d_mod.SpriteDesc.create()
        enemy_desc.size = vec2(x = 32.0, y = 32.0)
        enemy_desc.color = types_mod.rgba(255ub, 205ub, 220ub, 255ub)
        var sprite_index = 0
        while sprite_index < MAX_ENEMIES:
            if enemies[sprite_index].active:
                let pos = enemies[sprite_index].position
                enemy_desc.position = vec2(x = pos.x - 16.0, y = pos.y - 16.0)
                ctx.draw_sprite(enemy_texture, enemy_desc)
            sprite_index += 1

        var bullet_desc = batch2d_mod.RectDesc.create()
        bullet_desc.size = vec2(x = 4.0, y = 16.0)
        bullet_desc.color = types_mod.rgba(120ub, 230ub, 255ub, 255ub)
        var draw_bullet = 0
        while draw_bullet < MAX_BULLETS:
            if bullets[draw_bullet].active:
                let pos = bullets[draw_bullet].position
                bullet_desc.position = vec2(x = pos.x - 2.0, y = pos.y - 8.0)
                ctx.draw_rect(bullet_desc)
            draw_bullet += 1

        var player_desc = batch2d_mod.CircleDesc.create()
        player_desc.center = draw_player
        player_desc.radius = PLAYER_RADIUS
        player_desc.color = types_mod.rgba(250ub, 240ub, 210ub, 255ub)
        ctx.draw_circle(player_desc)

        draw_label(ref_of(ctx), font, f"Score: #{score}   Lives: #{health}", 20.0, 18.0, 24.0, types_mod.WHITE)
        draw_label(
            ref_of(ctx),
            font,
            "Arrows/WASD move, Space/click shoots, Esc quits",
            20.0,
            50.0,
            18.0,
            types_mod.rgba(170ub, 200ub, 230ub, 255ub),
        )

        ctx.end_frame()
        frames += 1ul
        if smoke_frames > 0 and frames >= smoke_frames:
            ctx.request_quit()

    stdio.print_line(f"reference_game: frames=#{frames} score=#{score}")
    return 0
