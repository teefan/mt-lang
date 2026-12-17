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
import std.engine.context as context_mod
import std.engine.events as events_mod
import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.camera as camera_mod
import std.engine.gfx.renderer3d as renderer3d_mod
import std.engine.gfx.resources as resources_mod
import std.engine.handle as handle_mod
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
    if active_context() != null:
        fatal(c"engine.init called while an engine is already active")

    var config = context_mod.EngineConfig.create()
    config.title = title
    config.width = width
    config.height = height
    config.tick_hz = tick_hz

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


public function action_down(action_id: ptr_uint, map: ref[input_mod.InputMap]) -> bool:
    let context = require_context()
    unsafe:
        return context.input.action_down(action_id, map)


public function action_pressed(action_id: ptr_uint, map: ref[input_mod.InputMap]) -> bool:
    let context = require_context()
    unsafe:
        return context.input.action_pressed(action_id, map)


public function action_released(action_id: ptr_uint, map: ref[input_mod.InputMap]) -> bool:
    let context = require_context()
    unsafe:
        return context.input.action_released(action_id, map)


public function action_axis(action_id: ptr_uint, map: ref[input_mod.InputMap]) -> float:
    let context = require_context()
    unsafe:
        return context.input.action_axis(action_id, map)


public function action_vector(
    action_x: ptr_uint,
    action_y: ptr_uint,
    map: ref[input_mod.InputMap],
) -> vec2:
    let context = require_context()
    unsafe:
        return context.input.action_vector(action_x, action_y, map)


public function action_pressed_buffered(
    action_id: ptr_uint,
    map: ref[input_mod.InputMap],
    window_sec: float,
) -> bool:
    let context = require_context()
    unsafe:
        return context.input.action_pressed_buffered(action_id, map, window_sec)


public function consume_action(action_id: ptr_uint) -> bool:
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
