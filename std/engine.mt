## MilkTea game engine — Tier-A façade and explicit `EngineContext` lifecycle.
##
## The engine wraps SDL3-backed subsystems under `std.engine.*`:
## - pure foundation: `std.engine.handle`, `types`, `clock`, `input`, `events`
## - platform/graphics/audio: `std.engine.window`, `gfx.*`, `audio`
## - asset pipeline: `std.engine.vfs`, `assets`
##
## Canonical APIs take `ref[EngineContext]`; the Tier-A convenience functions
## use the single thread-local active context pointer. All other state lives
## inside `EngineContext`.

import std.engine.audio as audio_mod
import std.engine.assets as assets_mod
import std.engine.context as context_mod
import std.engine.events as events_mod
import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.camera as camera_mod
import std.engine.gfx.renderer3d as renderer3d_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.text as text_mod
import std.engine.handle as handle_mod
import std.engine.input as engine_input
import std.engine.scene as scene_mod
import std.engine.types as types_mod
import std.engine.window as window_mod
import std.input as input_mod
import std.mem.heap as heap
import std.sdl3 as sdl

public const BUS_MASTER: int = 0
public const BUS_SFX: int = 1
public const BUS_MUSIC: int = 2
public const BUS_UI: int = 3
public const BUS_VOICE: int = 4

public const FMT_RGBA8: int = 4
public const FMT_RGBA16F: int = 29
public const FMT_DEPTH32F: int = 60

public const SWAPCHAIN: handle_mod.Handle[resources_mod.RenderTarget] = handle_mod.Handle[
    resources_mod.RenderTarget
](raw = 0)

public type Color = types_mod.Color
public type EngineConfig = context_mod.EngineConfig

public const KEY_ESCAPE: int = engine_input.KEY_ESCAPE
public const KEY_RETURN: int = engine_input.KEY_RETURN
public const KEY_BACKSPACE: int = engine_input.KEY_BACKSPACE
public const KEY_TAB: int = engine_input.KEY_TAB
public const KEY_SPACE: int = engine_input.KEY_SPACE
public const KEY_DELETE: int = engine_input.KEY_DELETE
public const KEY_LEFT: int = engine_input.KEY_LEFT
public const KEY_RIGHT: int = engine_input.KEY_RIGHT
public const KEY_DOWN: int = engine_input.KEY_DOWN
public const KEY_UP: int = engine_input.KEY_UP
public const KEY_PAGEUP: int = engine_input.KEY_PAGEUP
public const KEY_PAGEDOWN: int = engine_input.KEY_PAGEDOWN
public const KEY_HOME: int = engine_input.KEY_HOME
public const KEY_END: int = engine_input.KEY_END
public const KEY_LCTRL: int = engine_input.KEY_LCTRL
public const KEY_LSHIFT: int = engine_input.KEY_LSHIFT
public const KEY_LALT: int = engine_input.KEY_LALT
public const KEY_RCTRL: int = engine_input.KEY_RCTRL
public const KEY_RSHIFT: int = engine_input.KEY_RSHIFT
public const KEY_RALT: int = engine_input.KEY_RALT
public const KEY_A: int = engine_input.KEY_A
public const KEY_B: int = engine_input.KEY_B
public const KEY_C: int = engine_input.KEY_C
public const KEY_D: int = engine_input.KEY_D
public const KEY_E: int = engine_input.KEY_E
public const KEY_F: int = engine_input.KEY_F
public const KEY_G: int = engine_input.KEY_G
public const KEY_H: int = engine_input.KEY_H
public const KEY_I: int = engine_input.KEY_I
public const KEY_J: int = engine_input.KEY_J
public const KEY_K: int = engine_input.KEY_K
public const KEY_L: int = engine_input.KEY_L
public const KEY_M: int = engine_input.KEY_M
public const KEY_N: int = engine_input.KEY_N
public const KEY_O: int = engine_input.KEY_O
public const KEY_P: int = engine_input.KEY_P
public const KEY_Q: int = engine_input.KEY_Q
public const KEY_R: int = engine_input.KEY_R
public const KEY_S: int = engine_input.KEY_S
public const KEY_T: int = engine_input.KEY_T
public const KEY_U: int = engine_input.KEY_U
public const KEY_V: int = engine_input.KEY_V
public const KEY_W: int = engine_input.KEY_W
public const KEY_X: int = engine_input.KEY_X
public const KEY_Y: int = engine_input.KEY_Y
public const KEY_Z: int = engine_input.KEY_Z
public const KEY_0: int = engine_input.KEY_0
public const KEY_1: int = engine_input.KEY_1
public const KEY_2: int = engine_input.KEY_2
public const KEY_3: int = engine_input.KEY_3
public const KEY_4: int = engine_input.KEY_4
public const KEY_5: int = engine_input.KEY_5
public const KEY_6: int = engine_input.KEY_6
public const KEY_7: int = engine_input.KEY_7
public const KEY_8: int = engine_input.KEY_8
public const KEY_9: int = engine_input.KEY_9
public const MOUSE_BUTTON_LEFT: int = engine_input.MOUSE_BUTTON_LEFT
public const MOUSE_BUTTON_MIDDLE: int = engine_input.MOUSE_BUTTON_MIDDLE
public const MOUSE_BUTTON_RIGHT: int = engine_input.MOUSE_BUTTON_RIGHT
public const MOUSE_BUTTON_X1: int = engine_input.MOUSE_BUTTON_X1
public const MOUSE_BUTTON_X2: int = engine_input.MOUSE_BUTTON_X2
public const GAMEPAD_BUTTON_SOUTH: int = engine_input.GAMEPAD_BUTTON_SOUTH
public const GAMEPAD_BUTTON_EAST: int = engine_input.GAMEPAD_BUTTON_EAST
public const GAMEPAD_BUTTON_WEST: int = engine_input.GAMEPAD_BUTTON_WEST
public const GAMEPAD_BUTTON_NORTH: int = engine_input.GAMEPAD_BUTTON_NORTH
public const GAMEPAD_BUTTON_BACK: int = engine_input.GAMEPAD_BUTTON_BACK
public const GAMEPAD_BUTTON_GUIDE: int = engine_input.GAMEPAD_BUTTON_GUIDE
public const GAMEPAD_BUTTON_START: int = engine_input.GAMEPAD_BUTTON_START
public const GAMEPAD_BUTTON_LEFT_STICK: int = engine_input.GAMEPAD_BUTTON_LEFT_STICK
public const GAMEPAD_BUTTON_RIGHT_STICK: int = engine_input.GAMEPAD_BUTTON_RIGHT_STICK
public const GAMEPAD_BUTTON_LEFT_SHOULDER: int = engine_input.GAMEPAD_BUTTON_LEFT_SHOULDER
public const GAMEPAD_BUTTON_RIGHT_SHOULDER: int = engine_input.GAMEPAD_BUTTON_RIGHT_SHOULDER
public const GAMEPAD_BUTTON_DPAD_UP: int = engine_input.GAMEPAD_BUTTON_DPAD_UP
public const GAMEPAD_BUTTON_DPAD_DOWN: int = engine_input.GAMEPAD_BUTTON_DPAD_DOWN
public const GAMEPAD_BUTTON_DPAD_LEFT: int = engine_input.GAMEPAD_BUTTON_DPAD_LEFT
public const GAMEPAD_BUTTON_DPAD_RIGHT: int = engine_input.GAMEPAD_BUTTON_DPAD_RIGHT
public const GAMEPAD_AXIS_LEFTX: int = engine_input.GAMEPAD_AXIS_LEFTX
public const GAMEPAD_AXIS_LEFTY: int = engine_input.GAMEPAD_AXIS_LEFTY
public const GAMEPAD_AXIS_RIGHTX: int = engine_input.GAMEPAD_AXIS_RIGHTX
public const GAMEPAD_AXIS_RIGHTY: int = engine_input.GAMEPAD_AXIS_RIGHTY
public const GAMEPAD_AXIS_LEFT_TRIGGER: int = engine_input.GAMEPAD_AXIS_LEFT_TRIGGER
public const GAMEPAD_AXIS_RIGHT_TRIGGER: int = engine_input.GAMEPAD_AXIS_RIGHT_TRIGGER

public const WHITE: types_mod.Color = types_mod.WHITE
public const BLACK: types_mod.Color = types_mod.BLACK
public const RED: types_mod.Color = types_mod.RED
public const GREEN: types_mod.Color = types_mod.GREEN
public const BLUE: types_mod.Color = types_mod.BLUE
public const YELLOW: types_mod.Color = types_mod.YELLOW
public const CYAN: types_mod.Color = types_mod.CYAN
public const MAGENTA: types_mod.Color = types_mod.MAGENTA
public const TRANSPARENT: types_mod.Color = types_mod.TRANSPARENT


public function rgb(r: ubyte, g: ubyte, b: ubyte) -> types_mod.Color:
    return types_mod.rgb(r, g, b)


public function rgba(r: ubyte, g: ubyte, b: ubyte, a: ubyte) -> types_mod.Color:
    return types_mod.rgba(r, g, b, a)

var active_tls: sdl.TLSID = zero[sdl.TLSID]


function tls_noop(_value: ptr[void]) -> void:
    pass


function active_context() -> ptr[context_mod.EngineContext]?:
    let raw = sdl.get_tls(ptr_of(active_tls)) else:
        return null
    unsafe:
        return ptr[context_mod.EngineContext]<-raw


function set_active_context(context: ptr[context_mod.EngineContext]?) -> void:
    if context == null:
        let cleared = zero[const_ptr[void]]
        if not sdl.set_tls(ptr_of(active_tls), cleared, tls_noop):
            fatal(f"engine: could not clear active context: #{sdl.get_error()}")
        return
    let raw = unsafe: ptr[void]<-context
    let value: const_ptr[void] = unsafe: const_ptr[void]<-raw
    if not sdl.set_tls(ptr_of(active_tls), value, tls_noop):
        fatal(f"engine: could not store active context: #{sdl.get_error()}")


function require_context() -> ptr[context_mod.EngineContext]:
    let context = active_context() else:
        fatal(c"engine: no active context; call engine.init first")
    return context


public function is_initialized() -> bool:
    return active_context() != null


public function init(
    title: str = "MilkTea Engine",
    width: int = 1280,
    height: int = 720,
    tick_hz: double = 60.0,
) -> void:
    var config = context_mod.EngineConfig.create()
    config.title = title
    config.width = width
    config.height = height
    config.tick_hz = tick_hz
    init_with_config(config)


public function init_with_config(config: context_mod.EngineConfig) -> void:
    if active_context() != null:
        fatal(c"engine.init_with_config called while an engine is already active")
    let context = context_mod.EngineContext.create_windowed(config)
    let storage = heap.must_alloc[context_mod.EngineContext](1)
    read(storage) = move_value(context)
    let raw = unsafe: ptr[context_mod.EngineContext]<-storage
    set_active_context(raw)


public function shutdown() -> void:
    let context = active_context() else:
        return
    unsafe:
        context.release()
    heap.release(context)
    set_active_context(null)


public function begin_frame() -> bool:
    let context = require_context()
    unsafe:
        return context.begin_frame(window_mod.ticks_ns())


public function step_fixed() -> bool:
    let context = require_context()
    unsafe:
        return context.step_fixed()


public function end_frame() -> void:
    let context = require_context()
    unsafe:
        context.end_frame()


public function clear(color: types_mod.Color) -> void:
    let context = require_context()
    let color_f = types_mod.ColorF.from_color(color)
    unsafe:
        context.clear(color_f)


public function clear_color(color: types_mod.ColorF) -> void:
    let context = require_context()
    unsafe:
        context.clear(color)


public function has_swapchain() -> bool:
    let context = require_context()
    unsafe:
        return context.has_swapchain()


public function gpu_raw_device() -> ptr[sdl.GPUDevice]?:
    let context = require_context()
    unsafe:
        return context.gpu_raw_device()


public function gpu_raw_command_buffer() -> ptr[sdl.GPUCommandBuffer]?:
    let context = require_context()
    unsafe:
        return context.gpu_raw_command_buffer()


public function gpu_raw_cmdbuf() -> ptr[sdl.GPUCommandBuffer]?:
    return gpu_raw_command_buffer()


public function set_camera(camera: camera_mod.Camera2D) -> void:
    let context = require_context()
    unsafe:
        context.set_camera(camera)


public function reset_camera() -> void:
    let context = require_context()
    unsafe:
        context.use_default_camera()


public function set_scissor(rect: types_mod.Rect) -> void:
    let context = require_context()
    unsafe:
        context.set_scissor(rect)


public function clear_scissor() -> void:
    let context = require_context()
    unsafe:
        context.clear_scissor()


public function texture_load(path: str) -> handle_mod.Handle[resources_mod.Texture]:
    let context = require_context()
    unsafe:
        return context.texture_load(path)


public function texture_load_async(path: str) -> handle_mod.Handle[resources_mod.Texture]:
    let context = require_context()
    unsafe:
        return context.texture_load_async(path)


public function catalog_load_text(text: str) -> bool:
    let context = require_context()
    unsafe:
        return context.catalog_load_text(text)


public function catalog_load(path: str) -> bool:
    let context = require_context()
    unsafe:
        return context.catalog_load(path)


public function catalog_texture(name: str) -> handle_mod.Handle[resources_mod.Texture]:
    let context = require_context()
    unsafe:
        return context.catalog_texture(name)


public function catalog_texture_async(name: str) -> handle_mod.Handle[resources_mod.Texture]:
    let context = require_context()
    unsafe:
        return context.catalog_texture_async(name)


public function catalog_audio_clip_async(
    name: str,
) -> handle_mod.Handle[audio_mod.AudioClip]:
    let context = require_context()
    unsafe:
        return context.catalog_audio_clip_async(name)


public function catalog_audio_stream(
    name: str,
) -> handle_mod.Handle[audio_mod.AudioStream]:
    let context = require_context()
    unsafe:
        return context.catalog_audio_stream(name)


public function catalog_shader_load(
    name: str,
    vertex_entry: str,
    fragment_entry: str,
) -> handle_mod.Handle[assets_mod.ShaderAsset]:
    let context = require_context()
    unsafe:
        return context.catalog_shader_load(name, vertex_entry, fragment_entry)


public function catalog_font_load(
    name: str,
    pixel_size: float,
    ranges: const_span[text_mod.FontRange],
) -> Option[text_mod.Font]:
    let context = require_context()
    unsafe:
        return context.catalog_font_load(name, pixel_size, ranges)


public function draw_sprite(
    texture: handle_mod.Handle[resources_mod.Texture],
    x: float = 0.0,
    y: float = 0.0,
    scale: float = 1.0,
    rotation: float = 0.0,
    layer: uint = 0u,
    order: uint = 0u,
) -> void:
    let context = require_context()
    let white = types_mod.Color(r = 255ub, g = 255ub, b = 255ub, a = 255ub)
    unsafe:
        context.draw_sprite_scaled(texture, x, y, scale, rotation, white, layer, order)


public function draw_sprite_colored(
    texture: handle_mod.Handle[resources_mod.Texture],
    color: types_mod.Color,
    x: float = 0.0,
    y: float = 0.0,
    scale: float = 1.0,
    rotation: float = 0.0,
    layer: uint = 0u,
    order: uint = 0u,
) -> void:
    let context = require_context()
    unsafe:
        context.draw_sprite_scaled(texture, x, y, scale, rotation, color, layer, order)


public function draw_sprite_sheet(
    sheet: batch2d_mod.SpriteSheet,
    frame_index: uint,
    desc: batch2d_mod.SpriteDesc,
) -> void:
    let context = require_context()
    context.draw_sprite_sheet(sheet, frame_index, desc)


public function draw_rect(
    x: float,
    y: float,
    width: float,
    height: float,
    color: types_mod.Color,
    rotation: float = 0.0,
    layer: uint = 0u,
    order: uint = 0u,
) -> void:
    let context = require_context()
    var desc = batch2d_mod.RectDesc.create()
    desc.position = vec2(x = x, y = y)
    desc.size = vec2(x = width, y = height)
    desc.color = color
    desc.rotation = rotation
    desc.layer = layer
    desc.order = order
    unsafe:
        context.draw_rect(desc)


public function draw_rounded_rect(
    x: float,
    y: float,
    width: float,
    height: float,
    radius: float,
    color: types_mod.Color,
    layer: uint = 0u,
    order: uint = 0u,
) -> void:
    let context = require_context()
    var desc = batch2d_mod.RoundedRectDesc.create()
    desc.position = vec2(x = x, y = y)
    desc.size = vec2(x = width, y = height)
    desc.radius = radius
    desc.color = color
    desc.layer = layer
    desc.order = order
    unsafe:
        context.draw_rounded_rect(desc)


public function scene_begin_tick() -> void:
    let context = require_context()
    unsafe:
        context.scene_begin_tick()


public function draw_scene(alpha: float = 1.0) -> ptr_uint:
    let context = require_context()
    unsafe:
        return context.draw_scene(alpha)


public function draw_scene_instance(scene: ref[scene_mod.Scene], alpha: float = 1.0) -> ptr_uint:
    let context = require_context()
    unsafe:
        return context.draw_scene_instance(scene, alpha)


public function draw_circle(
    x: float,
    y: float,
    radius: float,
    color: types_mod.Color,
    layer: uint = 0u,
    order: uint = 0u,
) -> void:
    let context = require_context()
    var desc = batch2d_mod.CircleDesc.create()
    desc.center = vec2(x = x, y = y)
    desc.radius = radius
    desc.color = color
    desc.layer = layer
    desc.order = order
    unsafe:
        context.draw_circle(desc)


public function draw_line(
    x1: float,
    y1: float,
    x2: float,
    y2: float,
    color: types_mod.Color,
    thickness: float = 1.0,
    layer: uint = 0u,
    order: uint = 0u,
) -> void:
    let context = require_context()
    var desc = batch2d_mod.LineDesc.create()
    desc.from = vec2(x = x1, y = y1)
    desc.to = vec2(x = x2, y = y2)
    desc.thickness = thickness
    desc.color = color
    desc.layer = layer
    desc.order = order
    unsafe:
        context.draw_line(desc)


public function draw_text(
    input_text: str,
    x: float,
    y: float,
    size: float,
    color: types_mod.Color,
    layer: uint = 0u,
    order: uint = 0u,
) -> void:
    let context = require_context()
    var desc = batch2d_mod.TextDesc.create()
    desc.position = vec2(x = x, y = y)
    desc.size = size
    desc.color = color
    desc.layer = layer
    desc.order = order
    unsafe:
        context.draw_text(input_text, desc)


public function poll_event() -> Option[events_mod.Event]:
    let context = require_context()
    unsafe:
        return context.poll_event()


public function request_quit() -> void:
    let context = require_context()
    unsafe:
        context.request_quit()


public function dt() -> double:
    let context = require_context()
    unsafe:
        return context.dt()


public function fixed_dt() -> double:
    let context = require_context()
    unsafe:
        return context.fixed_dt()


public function interp_alpha() -> float:
    let context = require_context()
    unsafe:
        return context.interp_alpha()


public function key_down(code: int) -> bool:
    let context = require_context()
    unsafe:
        return context.input.key_down(code)


public function key_pressed(code: int) -> bool:
    let context = require_context()
    unsafe:
        return context.input.key_pressed(code)


public function key_released(code: int) -> bool:
    let context = require_context()
    unsafe:
        return context.input.key_released(code)


public function mouse_button_down(button: int) -> bool:
    let context = require_context()
    unsafe:
        return context.input.mouse_button_down(button)


public function mouse_button_pressed(button: int) -> bool:
    let context = require_context()
    unsafe:
        return context.input.mouse_button_pressed(button)


public function mouse_button_released(button: int) -> bool:
    let context = require_context()
    unsafe:
        return context.input.mouse_button_released(button)


public function mouse_position() -> vec2:
    let context = require_context()
    unsafe:
        return context.input.mouse_position()


public function mouse_position_render() -> vec2:
    let context = require_context()
    return context.mouse_position_render()


public function window_to_render(point: vec2) -> vec2:
    let context = require_context()
    return context.window_to_render(point)


public function render_to_window(point: vec2) -> vec2:
    let context = require_context()
    return context.render_to_window(point)


public function mouse_delta() -> vec2:
    let context = require_context()
    unsafe:
        return context.input.mouse_delta()


public function gamepad_button_down(device: int, button: int) -> bool:
    let context = require_context()
    unsafe:
        return context.input.gamepad_button_down(device, button)


public function gamepad_button_pressed(device: int, button: int) -> bool:
    let context = require_context()
    unsafe:
        return context.input.gamepad_button_pressed(device, button)


public function gamepad_button_released(device: int, button: int) -> bool:
    let context = require_context()
    unsafe:
        return context.input.gamepad_button_released(device, button)


public function gamepad_axis(device: int, axis: int) -> float:
    let context = require_context()
    unsafe:
        return context.input.gamepad_axis(device, axis)


public function action_down(action_id: input_mod.ActionId, map: ref[input_mod.InputMap]) -> bool:
    let context = require_context()
    unsafe:
        return context.input.action_down(action_id, map)


public function action_pressed(action_id: input_mod.ActionId, map: ref[input_mod.InputMap]) -> bool:
    let context = require_context()
    unsafe:
        return context.input.action_pressed(action_id, map)


public function action_released(action_id: input_mod.ActionId, map: ref[input_mod.InputMap]) -> bool:
    let context = require_context()
    unsafe:
        return context.input.action_released(action_id, map)


public function action_axis(action_id: input_mod.ActionId, map: ref[input_mod.InputMap]) -> float:
    let context = require_context()
    unsafe:
        return context.input.action_axis(action_id, map)


public function action_vector(
    action_x: input_mod.ActionId,
    action_y: input_mod.ActionId,
    map: ref[input_mod.InputMap],
) -> vec2:
    let context = require_context()
    unsafe:
        return context.input.action_vector(action_x, action_y, map)


public function action_pressed_buffered(
    action_id: input_mod.ActionId,
    map: ref[input_mod.InputMap],
    window_sec: float,
) -> bool:
    let context = require_context()
    unsafe:
        return context.input.action_pressed_buffered(action_id, map, window_sec)


public function consume_action(action_id: input_mod.ActionId) -> bool:
    let context = require_context()
    unsafe:
        return context.input.consume_action(action_id)


public function load_clip(path: str) -> handle_mod.Handle[audio_mod.AudioClip]:
    let context = require_context()
    unsafe:
        return context.audio.load_clip(path)


public function load_clip_async(path: str) -> handle_mod.Handle[audio_mod.AudioClip]:
    let context = require_context()
    unsafe:
        return context.audio_load_async(path)


public function load_stream(path: str) -> handle_mod.Handle[audio_mod.AudioStream]:
    let context = require_context()
    unsafe:
        return context.audio.load_stream(path)


public function create_clip_from_pcm(
    samples: const_span[float],
    sample_rate: int = 48000,
) -> handle_mod.Handle[audio_mod.AudioClip]:
    let context = require_context()
    unsafe:
        return context.audio.create_clip_from_pcm(samples, sample_rate)


public function create_stream_from_pcm(
    samples: const_span[float],
    sample_rate: int = 48000,
) -> handle_mod.Handle[audio_mod.AudioStream]:
    let context = require_context()
    unsafe:
        return context.audio.create_stream_from_pcm(samples, sample_rate)


public function play_sound(
    clip: handle_mod.Handle[audio_mod.AudioClip],
    volume: float = 1.0,
    pitch: float = 1.0,
    pan: float = 0.0,
    priority: int = 0,
) -> handle_mod.Handle[audio_mod.Voice]:
    let context = require_context()
    unsafe:
        return context.audio.play_sound(clip, volume, pitch, pan, priority)


public function play_music(
    stream: handle_mod.Handle[audio_mod.AudioStream],
    volume: float = 1.0,
    pitch: float = 1.0,
    looping: bool = true,
    priority: int = 100,
) -> handle_mod.Handle[audio_mod.Voice]:
    let context = require_context()
    unsafe:
        return context.audio.play_music(stream, volume, pitch, looping, priority)


public function stop_voice(voice: handle_mod.Handle[audio_mod.Voice]) -> void:
    let context = require_context()
    unsafe:
        context.audio.stop_voice(voice)


public function fade_voice_out(
    voice: handle_mod.Handle[audio_mod.Voice],
    duration_sec: float,
) -> void:
    let context = require_context()
    unsafe:
        context.audio.fade_voice_out(voice, duration_sec)


public function set_voice_volume(
    voice: handle_mod.Handle[audio_mod.Voice],
    volume: float,
) -> void:
    let context = require_context()
    unsafe:
        context.audio.set_voice_volume(voice, volume)


public function set_voice_pitch(
    voice: handle_mod.Handle[audio_mod.Voice],
    pitch: float,
) -> void:
    let context = require_context()
    unsafe:
        context.audio.set_voice_pitch(voice, pitch)


public function set_voice_pan(
    voice: handle_mod.Handle[audio_mod.Voice],
    pan: float,
) -> void:
    let context = require_context()
    unsafe:
        context.audio.set_voice_pan(voice, pan)


public function set_voice_position_2d(
    voice: handle_mod.Handle[audio_mod.Voice],
    source: vec2,
    listener: vec2,
    max_distance: float = 100.0,
) -> void:
    let context = require_context()
    unsafe:
        context.audio.set_voice_position_2d(voice, source, listener, max_distance)


public function set_voice_position_3d(
    voice: handle_mod.Handle[audio_mod.Voice],
    source: vec3,
    listener: vec3,
    max_distance: float = 100.0,
) -> void:
    let context = require_context()
    unsafe:
        context.audio.set_voice_position_3d(voice, source, listener, max_distance)


public function set_listener_2d(position: vec2) -> void:
    let context = require_context()
    unsafe:
        context.set_listener_2d(position)


public function set_listener_3d(position: vec3, forward: vec3, up: vec3) -> void:
    let context = require_context()
    unsafe:
        context.set_listener_3d(position, forward, up)


public function set_voice_listener_2d(
    voice: handle_mod.Handle[audio_mod.Voice],
    source: vec2,
    max_distance: float = 100.0,
) -> void:
    let context = require_context()
    unsafe:
        context.set_voice_listener_2d(voice, source, max_distance)


public function set_voice_listener_3d(
    voice: handle_mod.Handle[audio_mod.Voice],
    source: vec3,
    max_distance: float = 100.0,
) -> void:
    let context = require_context()
    unsafe:
        context.set_voice_listener_3d(voice, source, max_distance)


public function set_voice_low_pass(
    voice: handle_mod.Handle[audio_mod.Voice],
    cutoff_hz: float,
) -> void:
    let context = require_context()
    unsafe:
        context.set_voice_low_pass(voice, cutoff_hz)


public function set_bus_low_pass(bus: int, cutoff_hz: float) -> void:
    let context = require_context()
    unsafe:
        context.set_bus_low_pass(bus, cutoff_hz)


public function is_voice_active(voice: handle_mod.Handle[audio_mod.Voice]) -> bool:
    let context = require_context()
    unsafe:
        return context.audio.is_voice_active(voice)


public function active_voice_count() -> ptr_uint:
    let context = require_context()
    unsafe:
        return context.audio.active_voice_count()


public function set_master_volume(volume: float) -> void:
    let context = require_context()
    unsafe:
        context.audio.set_master_volume(volume)


public function set_master_muted(muted: bool) -> void:
    let context = require_context()
    unsafe:
        context.audio.set_master_muted(muted)


public function set_bus_volume(bus: int, volume: float) -> void:
    let context = require_context()
    unsafe:
        context.audio.set_bus_volume(bus, volume)


public function set_bus_muted(bus: int, muted: bool) -> void:
    let context = require_context()
    unsafe:
        context.audio.set_bus_muted(bus, muted)


public function bus_volume(bus: int) -> float:
    let context = require_context()
    unsafe:
        return context.audio.bus_volume(bus)


public function bus_muted(bus: int) -> bool:
    let context = require_context()
    unsafe:
        return context.audio.bus_muted(bus)


public function effective_bus_gain(bus: int) -> float:
    let context = require_context()
    unsafe:
        return context.audio.effective_bus_gain(bus)


public function render_target_create(
    width: uint,
    height: uint,
    color_format: int = FMT_RGBA8,
    with_depth: bool = true,
    depth_format: int = FMT_DEPTH32F,
) -> handle_mod.Handle[resources_mod.RenderTarget]:
    let context = require_context()
    unsafe:
        return context.render_target_create(width, height, color_format, with_depth, depth_format)


public function render_target_create_hdr(
    width: uint,
    height: uint,
) -> handle_mod.Handle[resources_mod.RenderTarget]:
    let context = require_context()
    unsafe:
        return context.render_target_create_hdr(width, height)


public function render_target_color_texture(
    target: handle_mod.Handle[resources_mod.RenderTarget],
) -> handle_mod.Handle[resources_mod.Texture]:
    let context = require_context()
    unsafe:
        return context.render_target_color_texture(target)


public function render_target_release(
    target: handle_mod.Handle[resources_mod.RenderTarget],
) -> bool:
    let context = require_context()
    unsafe:
        return context.render_target_release(target)


public function mesh_create(
    vertices: const_span[renderer3d_mod.MeshVertex],
    indices: const_span[uint],
) -> renderer3d_mod.Mesh:
    let context = require_context()
    unsafe:
        return context.mesh_create(vertices, indices)


public function mesh_create_cube() -> renderer3d_mod.Mesh:
    let context = require_context()
    unsafe:
        return context.mesh_create_cube()


public function mesh_release(mesh: renderer3d_mod.Mesh) -> void:
    let context = require_context()
    unsafe:
        context.mesh_release(mesh)


public function draw_mesh(
    mesh: renderer3d_mod.Mesh,
    material: renderer3d_mod.Material,
    camera: camera_mod.Camera3D,
    model: mat4,
) -> void:
    let context = require_context()
    unsafe:
        context.draw_mesh(mesh, material, camera, model)


public function shader_load_file(
    path: str,
    vertex_entry: str,
    fragment_entry: str,
) -> handle_mod.Handle[assets_mod.ShaderAsset]:
    let context = require_context()
    unsafe:
        return context.shader_load_file(path, vertex_entry, fragment_entry)


public function draw_fullscreen_shader_asset(
    shader: handle_mod.Handle[assets_mod.ShaderAsset],
    texture: handle_mod.Handle[resources_mod.Texture],
    sampler: handle_mod.Handle[resources_mod.Sampler],
) -> void:
    let context = require_context()
    unsafe:
        context.draw_fullscreen_shader_asset(shader, texture, sampler)


public function shader_release(shader: handle_mod.Handle[assets_mod.ShaderAsset]) -> bool:
    let context = require_context()
    unsafe:
        return context.shader_release(shader)


public function texture_state(
    texture: handle_mod.Handle[resources_mod.Texture],
) -> assets_mod.LoadState:
    let context = require_context()
    return context.texture_state(texture)


public function audio_clip_state(
    clip: handle_mod.Handle[audio_mod.AudioClip],
) -> assets_mod.LoadState:
    let context = require_context()
    return context.audio_clip_state(clip)


public function texture_release(
    texture: handle_mod.Handle[resources_mod.Texture],
) -> bool:
    let context = require_context()
    unsafe:
        return context.texture_release(texture)


public function audio_clip_release(clip: handle_mod.Handle[audio_mod.AudioClip]) -> bool:
    let context = require_context()
    unsafe:
        return context.audio_clip_release(clip)


public function audio_stream_release(stream: handle_mod.Handle[audio_mod.AudioStream]) -> bool:
    let context = require_context()
    unsafe:
        return context.audio_stream_release(stream)


public function font_load_ttf(
    data: const_span[ubyte],
    pixel_size: float,
    ranges: const_span[text_mod.FontRange],
) -> Option[text_mod.Font]:
    let context = require_context()
    unsafe:
        return context.font_load_ttf(data, pixel_size, ranges)


public function font_release(font: ref[text_mod.Font]) -> void:
    let context = require_context()
    unsafe:
        context.font_release(font)
