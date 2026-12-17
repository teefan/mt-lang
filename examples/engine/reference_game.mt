import std.engine.assets as assets_mod
import std.engine.context as context_mod
import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.text as text_mod
import std.engine.input as input_mod
import std.engine.scene as scene_mod
import std.engine.types as types_mod
import std.engine.ui as ui_mod
import std.engine.window as window_mod
import std.entity as entity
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


function clamp_axis(value: float, low: float, high: float) -> float:
    if value < low:
        return low
    if value > high:
        return high
    return value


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
    var ui = ui_mod.Ui.create()
    ui.set_font(font)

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
    let player_entity = ctx.scene.spawn_at(vec2(x = width_f * 0.5, y = height_f - 120.0))
    var enemy_entities = zero[array[entity.Entity, MAX_ENEMIES]]
    var enemy_active = zero[array[bool, MAX_ENEMIES]]
    var bullet_entities = zero[array[entity.Entity, MAX_BULLETS]]
    var bullet_active = zero[array[bool, MAX_BULLETS]]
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
            ctx.scene_begin_tick()
            let step = float<-ctx.fixed_dt()
            let player_transform = ctx.scene.transform(player_entity).unwrap()
            let axis_x = (
                ctx.input.action_axis(act_right, ref_of(map))
                - ctx.input.action_axis(act_left, ref_of(map))
            )
            let axis_y = (
                ctx.input.action_axis(act_down, ref_of(map))
                - ctx.input.action_axis(act_up, ref_of(map))
            )
            let direction = inp.radial_deadzone(axis_x, axis_y, 0.2)
            let next_x = player_transform.position.x + direction.x * PLAYER_SPEED * step
            let next_y = player_transform.position.y + direction.y * PLAYER_SPEED * step
            let next_player_position = vec2(
                x = clamp_axis(next_x, PLAYER_RADIUS, width_f - PLAYER_RADIUS),
                y = clamp_axis(next_y, PLAYER_RADIUS, height_f - PLAYER_RADIUS),
            )
            let _ = ctx.scene.set_position(player_entity, next_player_position)

            fire_timer -= ctx.fixed_dt()
            if ctx.input.action_pressed_buffered(act_fire, ref_of(map), 0.12):
                let _ = ctx.input.consume_action(act_fire)
                if fire_timer <= 0.0:
                    fire_timer = FIRE_INTERVAL
                    var bullet_slot = -1
                    var find_index = 0
                    while find_index < MAX_BULLETS:
                        if not bullet_active[find_index]:
                            bullet_slot = find_index
                            break
                        find_index += 1
                    if bullet_slot >= 0:
                        var bullet_sprite = scene_mod.Sprite2D.create(resources_mod.TEX_WHITE)
                        bullet_sprite.size = vec2(x = 4.0, y = 16.0)
                        bullet_sprite.pivot = vec2(x = 0.5, y = 0.5)
                        bullet_sprite.color = types_mod.rgba(120ub, 230ub, 255ub, 255ub)
                        let bullet_entity = ctx.scene.spawn_sprite(
                            scene_mod.Transform2D.at(vec2(
                                x = next_player_position.x,
                                y = next_player_position.y - PLAYER_RADIUS,
                            )),
                            bullet_sprite,
                        )
                        bullet_entities[bullet_slot] = bullet_entity
                        bullet_active[bullet_slot] = true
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
                    if not enemy_active[search_index]:
                        enemy_slot = search_index
                        break
                    search_index += 1
                if enemy_slot >= 0:
                    var enemy_sprite = scene_mod.Sprite2D.create(enemy_texture)
                    enemy_sprite.size = vec2(x = 32.0, y = 32.0)
                    enemy_sprite.pivot = vec2(x = 0.5, y = 0.5)
                    enemy_sprite.color = types_mod.rgba(255ub, 205ub, 220ub, 255ub)
                    let enemy_entity = ctx.scene.spawn_sprite(
                        scene_mod.Transform2D.at(vec2(
                            x = 48.0 + rand_unit * (width_f - 96.0),
                            y = -24.0,
                        )),
                        enemy_sprite,
                    )
                    enemy_entities[enemy_slot] = enemy_entity
                    enemy_active[enemy_slot] = true

            var bullet_index = 0
            while bullet_index < MAX_BULLETS:
                if bullet_active[bullet_index]:
                    let bullet_transform = ctx.scene.transform(bullet_entities[bullet_index]).unwrap()
                    let bullet_pos = vec2(
                        x = bullet_transform.position.x,
                        y = bullet_transform.position.y - BULLET_SPEED * step,
                    )
                    if bullet_pos.y < -24.0:
                        let _ = ctx.scene.destroy(bullet_entities[bullet_index])
                        bullet_active[bullet_index] = false
                    else:
                        let _ = ctx.scene.set_position(bullet_entities[bullet_index], bullet_pos)
                bullet_index += 1

            let player_position = ctx.scene.transform(player_entity).unwrap().position
            var enemy_index = 0
            while enemy_index < MAX_ENEMIES:
                if enemy_active[enemy_index]:
                    let enemy_transform = ctx.scene.transform(enemy_entities[enemy_index]).unwrap()
                    let enemy_pos = vec2(
                        x = enemy_transform.position.x,
                        y = enemy_transform.position.y + ENEMY_SPEED * step,
                    )
                    let _ = ctx.scene.set_position(enemy_entities[enemy_index], enemy_pos)

                    var hit = false
                    var check_bullet = 0
                    while check_bullet < MAX_BULLETS:
                        if bullet_active[check_bullet]:
                            let bullet_pos = ctx.scene.transform(bullet_entities[check_bullet]).unwrap().position
                            let dx = bullet_pos.x - enemy_pos.x
                            let dy = bullet_pos.y - enemy_pos.y
                            if dx * dx + dy * dy < 484.0:
                                let _ = ctx.scene.destroy(bullet_entities[check_bullet])
                                bullet_active[check_bullet] = false
                                hit = true
                                break
                        check_bullet += 1
                    if hit:
                        let _ = ctx.scene.destroy(enemy_entities[enemy_index])
                        enemy_active[enemy_index] = false
                        score += 10
                        if ctx.audio_clip_state(hit_clip) == assets_mod.LoadState.ready:
                            let _ = ctx.audio.play_sound(hit_clip, volume = 0.5, priority = 10)
                    else:
                        let dx = player_position.x - enemy_pos.x
                        let dy = player_position.y - enemy_pos.y
                        if dx * dx + dy * dy < 1024.0 or enemy_pos.y > height_f + 24.0:
                            let _ = ctx.scene.destroy(enemy_entities[enemy_index])
                            enemy_active[enemy_index] = false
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
                                    if enemy_active[clear_index]:
                                        let _ = ctx.scene.destroy(enemy_entities[clear_index])
                                        enemy_active[clear_index] = false
                                    clear_index += 1
                                clear_index = 0
                                while clear_index < MAX_BULLETS:
                                    if bullet_active[clear_index]:
                                        let _ = ctx.scene.destroy(bullet_entities[clear_index])
                                        bullet_active[clear_index] = false
                                    clear_index += 1
                enemy_index += 1

        let alpha = ctx.interp_alpha()
        ctx.clear(types_mod.ColorF.from_rgba(0.04, 0.06, 0.10, 1.0))

        var backdrop = batch2d_mod.RectDesc.create()
        backdrop.position = vec2(x = 0.0, y = height_f - 72.0)
        backdrop.size = vec2(x = width_f, y = 72.0)
        backdrop.color = types_mod.rgba(10ub, 16ub, 28ub, 255ub)
        ctx.draw_rect(backdrop)

        let _ = ctx.draw_scene(alpha)

        let draw_player = ctx.scene.render_transform(player_entity, alpha).unwrap().position
        var player_desc = batch2d_mod.CircleDesc.create()
        player_desc.center = draw_player
        player_desc.radius = PLAYER_RADIUS
        player_desc.color = types_mod.rgba(250ub, 240ub, 210ub, 255ub)
        player_desc.layer = 1u
        ctx.draw_circle(player_desc)

        ui.begin(ref_of(ctx))
        let hud = ui.card(
            ref_of(ctx),
            12.0,
            12.0,
            330.0,
            96.0,
            "REFERENCE GAME",
            ui.theme.accent,
        )
        ui.label(
            ref_of(ctx),
            f"Score: #{score}   Lives: #{health}",
            hud.x,
            hud.y,
            hud.width,
            ui.theme.font_size,
            ui.theme.text,
        )
        ui.progress_bar(
            ref_of(ctx),
            hud.x,
            hud.y + 24.0,
            hud.width,
            12.0,
            float<-health,
            float<-START_HEALTH,
            "",
            ui.theme.good,
        )
        ui.label(
            ref_of(ctx),
            "Arrows/WASD move, Space/click shoots, Esc quits",
            20.0,
            height_f - 30.0,
            420.0,
            ui.theme.small_size,
            ui.theme.muted,
        )
        ui.end(ref_of(ctx))

        ctx.end_frame()
        frames += 1ul
        if smoke_frames > 0 and frames >= smoke_frames:
            ctx.request_quit()

    stdio.print_line(f"reference_game: frames=#{frames} score=#{score}")
    return 0
