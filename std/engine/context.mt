## `EngineConfig` and `EngineContext` — the single owner of all engine state
## (frame arena, clock, input, events, window, GPU device/resources, shaders,
## 2D renderer, audio, and later assets).
##
## `EngineContext.create` builds a headless context (no display, GPU, or audio
## device required) for deterministic simulation and tests; `create_windowed`
## adds the SDL window, event pump, GPU device, built-in resources, 2D renderer,
## and tries to open the default audio playback device (falling back to silent
## state if unavailable). `EngineContext` owns heap allocations and must not be
## copied; allocate it with `std.box`/heap and pass it as `ref[EngineContext]`.
## `EngineConfig.title` is a borrowed `str` view whose storage must outlive the
## context (string literals are always safe).

import std.engine.assets as assets_mod
import std.engine.audio as audio_mod
import std.engine.clock as clock_mod
import std.engine.events as events_mod
import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.camera as camera_mod
import std.engine.gfx.device as device_mod
import std.engine.gfx.renderer3d as renderer3d_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.shaders as shaders_mod
import std.engine.gfx.text as text_mod
import std.engine.handle as handle_mod
import std.engine.input as input_mod
import std.engine.scene as scene_mod
import std.engine.types as types_mod
import std.engine.vfs as vfs_mod
import std.engine.window as window_mod
import std.mem.arena as arena
import std.sdl3 as sdl

public const DEFAULT_WIDTH: int = 1280
public const DEFAULT_HEIGHT: int = 720
public const DEFAULT_TICK_HZ: double = 60.0
public const DEFAULT_FRAME_ARENA_BYTES: ptr_uint = 4194304

public struct EngineConfig:
    title: str
    width: int
    height: int
    tick_hz: double
    max_fixed_steps: ptr_uint
    frame_arena_bytes: ptr_uint
    debug_gpu: bool
    hot_reload: bool
    resizable: bool
    high_dpi: bool


extending EngineConfig:
    public static function create() -> EngineConfig:
        return EngineConfig(
            title = "MilkTea Engine",
            width = DEFAULT_WIDTH,
            height = DEFAULT_HEIGHT,
            tick_hz = DEFAULT_TICK_HZ,
            max_fixed_steps = clock_mod.DEFAULT_MAX_STEPS_PER_FRAME,
            frame_arena_bytes = DEFAULT_FRAME_ARENA_BYTES,
            debug_gpu = false,
            hot_reload = false,
            resizable = true,
            high_dpi = true,
        )

    public function validate() -> void:
        if this.width <= 0 or this.height <= 0:
            fatal(c"engine config requires positive window dimensions")
        if this.tick_hz <= 0.0:
            fatal(c"engine config requires a positive tick rate")
        if this.max_fixed_steps == 0:
            fatal(c"engine config requires a positive fixed-step cap")

public struct EngineContext:
    config: EngineConfig
    frame_arena: arena.Arena
    clock: clock_mod.Clock
    input: input_mod.FrameInput
    window: window_mod.Window
    gpu: device_mod.GpuDevice
    resources: resources_mod.Resources
    shader_cache: shaders_mod.ShaderCache
    batch2d: batch2d_mod.Batch2D
    renderer3d: renderer3d_mod.Renderer3D
    audio: audio_mod.AudioBackend
    events: events_mod.EventQueue
    vfs: vfs_mod.Vfs
    assets: assets_mod.AssetManager
    catalog: assets_mod.AssetCatalog
    scene: scene_mod.Scene
    running: bool


extending EngineContext:
    public static function create(config: EngineConfig) -> EngineContext:
        config.validate()
        var clock = clock_mod.Clock.from_tick_hz(config.tick_hz)
        clock.set_max_steps(config.max_fixed_steps)
        return EngineContext(
            config = config,
            frame_arena = arena.create(config.frame_arena_bytes),
            clock = clock,
            input = input_mod.FrameInput.create(),
            window = window_mod.Window.closed(),
            gpu = device_mod.GpuDevice.closed(),
            resources = resources_mod.Resources.empty(),
            shader_cache = shaders_mod.ShaderCache.create(),
            batch2d = batch2d_mod.Batch2D.closed(),
            renderer3d = renderer3d_mod.Renderer3D.create(),
            audio = audio_mod.AudioBackend.empty(),
            events = events_mod.EventQueue.with_capacity(events_mod.DEFAULT_EVENT_CAPACITY),
            vfs = vfs_mod.Vfs.create(),
            assets = assets_mod.AssetManager.create(config.hot_reload),
            catalog = assets_mod.AssetCatalog.create(),
            scene = scene_mod.Scene.create(),
            running = true,
        )

    public static function create_windowed(config: EngineConfig) -> EngineContext:
        var context = EngineContext.create(config)
        context.open_window()
        context.open_gpu()
        context.open_audio()
        return context

    public editable function open_window() -> void:
        if this.window.is_open():
            return
        this.window = window_mod.Window.create(
            this.config.title,
            this.config.width,
            this.config.height,
            this.config.resizable,
            this.config.high_dpi,
        )

    public editable function open_gpu() -> void:
        if this.gpu.is_open():
            return
        if not this.window.is_open():
            fatal(c"engine.open_gpu requires an open window")
        this.gpu = device_mod.GpuDevice.create(
            ref_of(this.window),
            device_mod.DEFAULT_TRANSFER_BUFFER_BYTES,
            this.config.debug_gpu,
        )
        this.resources = resources_mod.Resources.create(ref_of(this.gpu))
        this.shader_cache = shaders_mod.ShaderCache.create()
        this.batch2d = batch2d_mod.Batch2D.create(
            ref_of(this.gpu),
            ref_of(this.resources),
            ref_of(this.shader_cache),
        )
        if not this.renderer3d.ready:
            this.renderer3d = renderer3d_mod.Renderer3D.create()

    public editable function open_audio() -> void:
        if this.audio.is_attempted():
            return
        this.audio.release()
        this.audio = audio_mod.AudioBackend.create()

    public editable function release() -> void:
        this.events.release()
        this.input.release()
        this.scene.release()
        this.catalog.release()
        this.assets.release()
        this.vfs.release()
        this.renderer3d.release(ref_of(this.gpu))
        this.batch2d.release(ref_of(this.gpu))
        this.shader_cache.release(ref_of(this.gpu))
        this.resources.release(ref_of(this.gpu))
        this.gpu.destroy()
        this.audio.release()
        this.window.destroy()
        this.frame_arena.release()

    public editable function reset_frame_arena() -> void:
        this.frame_arena.reset(0)

    public editable function begin_frame(now_ns: ulong) -> bool:
        if not this.running:
            return false
        this.events.clear()
        let dt = this.clock.begin_frame(now_ns)
        this.input.begin_frame(float<-dt)
        if this.window.is_open():
            if this.window.pump_events(ref_of(this.events), ref_of(this.frame_arena), ref_of(this.input)):
                this.running = false
                return false
        if this.audio.is_ready():
            let event_count = this.events.len()
            var event_index: ptr_uint = 0
            while event_index < event_count:
                let maybe_event = this.events.event_at(event_index)
                match maybe_event:
                    Option.some as payload:
                        match payload.value:
                            events_mod.Event.audio_device as audio_event:
                                this.audio.handle_audio_device_event(audio_event.value.recording)
                            _:
                                pass
                    Option.none:
                        pass
                event_index += 1
        this.assets.update(
            ref_of(this.gpu),
            ref_of(this.resources),
            ref_of(this.shader_cache),
            ref_of(this.renderer3d),
            ref_of(this.audio),
            float<-dt,
        )
        if this.gpu.is_open():
            if not this.gpu.begin_frame():
                sdl.delay(16u)
            if this.batch2d.is_ready():
                this.batch2d.begin_frame()
        return true

    public editable function step_fixed() -> bool:
        return this.clock.step_fixed()

    public editable function end_frame() -> void:
        if this.gpu.is_open():
            this.pass_end()
            this.renderer3d.compute_end()
            if this.batch2d.is_ready():
                this.batch2d.flush(ref_of(this.gpu), ref_of(this.resources))
            this.gpu.end_frame()
        if this.audio.is_ready():
            this.audio.update(float<-this.clock.dt_sec)
        this.events.clear()
        this.reset_frame_arena()

    public editable function clear(color: types_mod.ColorF) -> void:
        if this.batch2d.is_ready():
            this.batch2d.clear(color)
        else:
            this.gpu.clear(color)

    public function has_swapchain() -> bool:
        return this.gpu.has_swapchain()

    public function gpu_raw_device() -> ptr[sdl.GPUDevice]?:
        return this.gpu.raw_device()

    public function gpu_raw_command_buffer() -> ptr[sdl.GPUCommandBuffer]?:
        return this.gpu.raw_command_buffer()

    public function gpu_raw_render_pass() -> ptr[sdl.GPURenderPass]?:
        return this.renderer3d.active_pass

    public editable function render_target_create(
        width: uint,
        height: uint,
        color_format: int,
        with_depth: bool = true,
        depth_format: int = 60,
    ) -> handle_mod.Handle[resources_mod.RenderTarget]:
        return this.resources.create_render_target(
            ref_of(this.gpu),
            width,
            height,
            color_format,
            with_depth,
            depth_format,
        )

    public editable function render_target_create_hdr(
        width: uint,
        height: uint,
    ) -> handle_mod.Handle[resources_mod.RenderTarget]:
        return this.resources.create_render_target_hdr(ref_of(this.gpu), width, height)

    public function render_target_color_texture(
        target: handle_mod.Handle[resources_mod.RenderTarget],
    ) -> handle_mod.Handle[resources_mod.Texture]:
        return this.resources.render_target_color_texture(target)

    public editable function pass_begin(
        target: handle_mod.Handle[resources_mod.RenderTarget],
        clear_color: types_mod.ColorF,
        clear: bool = true,
    ) -> void:
        if this.renderer3d.active_pass != null:
            this.pass_end()
        if this.renderer3d.active_compute_pass != null:
            this.renderer3d.compute_end()
        if this.batch2d.is_ready() and (this.batch2d.command_count > 0 or this.batch2d.clear_requested):
            this.batch2d.flush(ref_of(this.gpu), ref_of(this.resources))
        this.renderer3d.pass_begin(
            ref_of(this.gpu),
            ref_of(this.resources),
            ref_of(this.shader_cache),
            target,
            clear_color,
            clear,
        )

    public editable function pass_end() -> void:
        if not this.gpu.is_open():
            this.renderer3d.pass_end()
            return
        if this.renderer3d.active_pass != null:
            if this.batch2d.is_ready():
                if this.batch2d.has_pending_draws():
                    this.renderer3d.pause_pass()
                    let uploaded = this.batch2d.upload_instances(
                        ref_of(this.gpu),
                        ref_of(this.resources),
                    )
                    if uploaded and this.renderer3d.resume_pass():
                        let render_pass = this.renderer3d.active_pass else:
                            fatal(c"engine pass_end could not resume render pass")
                        this.batch2d.draw_instances(
                            ref_of(this.gpu),
                            ref_of(this.resources),
                            render_pass,
                            this.renderer3d.active_color_format,
                            if this.renderer3d.active_has_depth:
                                this.renderer3d.active_depth_format
                            else:
                                sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID,
                            this.renderer3d.active_has_depth,
                            this.renderer3d.active_width,
                            this.renderer3d.active_height,
                        )
                this.batch2d.consume_draws()
            this.renderer3d.pass_end()

    public editable function shader_invalidate(key: ulong) -> bool:
        return this.renderer3d.invalidate_shader(ref_of(this.gpu), ref_of(this.shader_cache), key)

    public editable function shader_compile_hlsl(
        key: ulong,
        vertex_source: cstr,
        vertex_entrypoint: cstr,
        fragment_source: cstr,
        fragment_entrypoint: cstr,
    ) -> Option[shaders_mod.ShaderPair]:
        return this.shader_cache.get_or_compile_hlsl(
            ref_of(this.gpu),
            key,
            vertex_source,
            vertex_entrypoint,
            fragment_source,
            fragment_entrypoint,
        )

    public editable function texture_load(
        path: str,
    ) -> handle_mod.Handle[resources_mod.Texture]:
        return this.assets.texture_load(
            ref_of(this.gpu),
            ref_of(this.resources),
            ref_of(this.vfs),
            path,
        )

    public editable function texture_load_async(
        path: str,
    ) -> handle_mod.Handle[resources_mod.Texture]:
        return this.assets.load_texture_async(
            ref_of(this.gpu),
            ref_of(this.resources),
            ref_of(this.vfs),
            path,
        )

    public function texture_state(
        texture_handle: handle_mod.Handle[resources_mod.Texture],
    ) -> assets_mod.LoadState:
        let state = this.assets.target_state(assets_mod.AssetKind.texture, texture_handle.raw_id())
        match state:
            Option.some as payload:
                return payload.value
            Option.none:
                pass
        if this.resources.texture_info(texture_handle).is_none():
            return assets_mod.LoadState.failed
        return assets_mod.LoadState.ready

    public editable function texture_release(
        texture_handle: handle_mod.Handle[resources_mod.Texture],
    ) -> bool:
        let _ = this.assets.drop_watches(texture_handle.raw_id())
        let _ = this.assets.drop_asset_status(assets_mod.AssetKind.texture, texture_handle.raw_id())
        return this.resources.destroy_texture(ref_of(this.gpu), texture_handle)

    public editable function render_target_release(
        target_handle: handle_mod.Handle[resources_mod.RenderTarget],
    ) -> bool:
        return this.resources.destroy_render_target(ref_of(this.gpu), target_handle)

    public editable function mesh_release(mesh: renderer3d_mod.Mesh) -> void:
        let _ = this.resources.destroy_buffer(ref_of(this.gpu), mesh.vertex_buffer)
        let _ = this.resources.destroy_buffer(ref_of(this.gpu), mesh.index_buffer)

    public editable function shader_release(
        shader_handle: handle_mod.Handle[assets_mod.ShaderAsset],
    ) -> bool:
        let key_opt = this.assets.shader_key(shader_handle)
        var released = false
        match key_opt:
            Option.some as payload:
                let dropped = this.renderer3d.drop_shader_pipelines(
                    ref_of(this.gpu),
                    payload.value,
                )
                let invalidated = this.shader_cache.invalidate(
                    ref_of(this.gpu),
                    payload.value,
                )
                released = dropped or invalidated
            Option.none:
                pass
        let removed = this.assets.remove_shader_asset(shader_handle)
        return released or removed

    public editable function file_load_async(
        path: str,
    ) -> handle_mod.Handle[assets_mod.FileRequest]:
        return this.assets.file_load_async(ref_of(this.vfs), path)

    public editable function audio_load_async(
        path: str,
    ) -> handle_mod.Handle[audio_mod.AudioClip]:
        return this.assets.audio_load_async(
            ref_of(this.audio),
            ref_of(this.vfs),
            path,
        )

    public function audio_clip_state(
        clip_handle: handle_mod.Handle[audio_mod.AudioClip],
    ) -> assets_mod.LoadState:
        let state = this.assets.target_state(
            assets_mod.AssetKind.audio_clip,
            clip_handle.raw_id(),
        )
        match state:
            Option.some as payload:
                return payload.value
            Option.none:
                pass
        if not this.audio.has_clip(clip_handle):
            return assets_mod.LoadState.failed
        return assets_mod.LoadState.ready

    public editable function audio_clip_release(
        clip_handle: handle_mod.Handle[audio_mod.AudioClip],
    ) -> bool:
        let _ = this.assets.drop_watches(clip_handle.raw_id())
        let _ = this.assets.drop_asset_status(
            assets_mod.AssetKind.audio_clip,
            clip_handle.raw_id(),
        )
        return this.audio.unload_clip(clip_handle)

    public editable function audio_stream_release(
        stream_handle: handle_mod.Handle[audio_mod.AudioStream],
    ) -> bool:
        return this.audio.unload_stream(stream_handle)

    public editable function set_listener_2d(position: vec2) -> void:
        this.audio.set_listener_2d(position)

    public editable function set_listener_3d(position: vec3, forward: vec3, up: vec3) -> void:
        this.audio.set_listener_3d(position, forward, up)

    public editable function set_voice_listener_2d(
        voice: handle_mod.Handle[audio_mod.Voice],
        source: vec2,
        max_distance: float = 100.0,
    ) -> void:
        this.audio.set_voice_listener_2d(voice, source, max_distance)

    public editable function set_voice_listener_3d(
        voice: handle_mod.Handle[audio_mod.Voice],
        source: vec3,
        max_distance: float = 100.0,
    ) -> void:
        this.audio.set_voice_listener_3d(voice, source, max_distance)

    public editable function set_voice_low_pass(
        voice: handle_mod.Handle[audio_mod.Voice],
        cutoff_hz: float,
    ) -> void:
        this.audio.set_voice_low_pass(voice, cutoff_hz)

    public editable function set_bus_low_pass(bus: int, cutoff_hz: float) -> void:
        this.audio.set_bus_low_pass(bus, cutoff_hz)

    public editable function catalog_load_text(text: str) -> bool:
        return this.catalog.parse(text)

    public editable function catalog_load(path: str) -> bool:
        match this.vfs.read_text(path):
            Result.failure:
                return false
            Result.success as payload:
                var text = payload.value
                defer: text.release()
                return this.catalog.parse(text.as_str())

    public editable function catalog_texture(
        name: str,
    ) -> handle_mod.Handle[resources_mod.Texture]:
        let locator = this.catalog.find(name) else:
            return handle_mod.Handle[resources_mod.Texture].invalid()
        if locator.kind != assets_mod.AssetType.texture:
            return handle_mod.Handle[resources_mod.Texture].invalid()
        return this.texture_load(locator.path)

    public editable function catalog_texture_async(
        name: str,
    ) -> handle_mod.Handle[resources_mod.Texture]:
        let locator = this.catalog.find(name) else:
            return handle_mod.Handle[resources_mod.Texture].invalid()
        if locator.kind != assets_mod.AssetType.texture:
            return handle_mod.Handle[resources_mod.Texture].invalid()
        return this.texture_load_async(locator.path)

    public editable function catalog_audio_clip_async(
        name: str,
    ) -> handle_mod.Handle[audio_mod.AudioClip]:
        let locator = this.catalog.find(name) else:
            return handle_mod.Handle[audio_mod.AudioClip].invalid()
        if locator.kind != assets_mod.AssetType.audio_clip:
            return handle_mod.Handle[audio_mod.AudioClip].invalid()
        return this.audio_load_async(locator.path)

    public editable function catalog_audio_stream(
        name: str,
    ) -> handle_mod.Handle[audio_mod.AudioStream]:
        let locator = this.catalog.find(name) else:
            return handle_mod.Handle[audio_mod.AudioStream].invalid()
        if locator.kind != assets_mod.AssetType.audio_stream:
            return handle_mod.Handle[audio_mod.AudioStream].invalid()
        let resolved = this.vfs.resolve_os_path(locator.path)
        match resolved:
            Option.some as payload:
                var os_path = payload.value
                defer: os_path.release()
                return this.audio.load_stream(os_path.as_str())
            Option.none:
                return this.audio.load_stream(locator.path)

    public editable function catalog_shader_load(
        name: str,
        vertex_entry: str,
        fragment_entry: str,
    ) -> handle_mod.Handle[assets_mod.ShaderAsset]:
        let locator = this.catalog.find(name) else:
            return handle_mod.Handle[assets_mod.ShaderAsset].invalid()
        if locator.kind != assets_mod.AssetType.shader:
            return handle_mod.Handle[assets_mod.ShaderAsset].invalid()
        return this.shader_load_file(locator.path, vertex_entry, fragment_entry)

    public editable function catalog_font_load(
        name: str,
        pixel_size: float,
        ranges: const_span[text_mod.FontRange],
    ) -> Option[text_mod.Font]:
        let locator = this.catalog.find(name) else:
            return Option[text_mod.Font].none
        if locator.kind != assets_mod.AssetType.font:
            return Option[text_mod.Font].none
        match this.vfs.read_bytes(locator.path):
            Result.failure:
                return Option[text_mod.Font].none
            Result.success as payload:
                var data = payload.value
                defer: data.release()
                return this.font_load_ttf(data.as_span(), pixel_size, ranges)

    public editable function shader_load_file(
        path: str,
        vertex_entry: str,
        fragment_entry: str,
    ) -> handle_mod.Handle[assets_mod.ShaderAsset]:
        return this.assets.shader_load_file(
            ref_of(this.gpu),
            ref_of(this.shader_cache),
            ref_of(this.vfs),
            path,
            vertex_entry,
            fragment_entry,
        )

    public editable function draw_fullscreen_shader_asset(
        shader: handle_mod.Handle[assets_mod.ShaderAsset],
        texture: handle_mod.Handle[resources_mod.Texture],
        sampler: handle_mod.Handle[resources_mod.Sampler],
    ) -> void:
        let key = this.assets.shader_key(shader) else:
            return
        let source = this.assets.shader_source(shader) else:
            return
        let vertex_entry = this.assets.shader_vertex_entry(shader) else:
            return
        let fragment_entry = this.assets.shader_fragment_entry(shader) else:
            return
        let source_cstr = this.frame_arena.to_cstr(source)
        let vertex_cstr = this.frame_arena.to_cstr(vertex_entry)
        let fragment_cstr = this.frame_arena.to_cstr(fragment_entry)
        this.draw_fullscreen_shader(
            key,
            source_cstr,
            vertex_cstr,
            source_cstr,
            fragment_cstr,
            texture,
            sampler,
        )

    public editable function shader_reload_hlsl(
        key: ulong,
        vertex_source: cstr,
        vertex_entrypoint: cstr,
        fragment_source: cstr,
        fragment_entrypoint: cstr,
    ) -> Option[shaders_mod.ShaderPair]:
        let pair = shaders_mod.compile_hlsl_program_auto(
            ref_of(this.gpu),
            vertex_source,
            vertex_entrypoint,
            fragment_source,
            fragment_entrypoint,
        ) else:
            return Option[shaders_mod.ShaderPair].none
        let _ = this.renderer3d.drop_shader_pipelines(ref_of(this.gpu), key)
        this.shader_cache.replace_pair(ref_of(this.gpu), key, pair)
        return Option[shaders_mod.ShaderPair].some(value = pair)

    public editable function mesh_create(
        vertices: const_span[renderer3d_mod.MeshVertex],
        indices: const_span[uint],
    ) -> renderer3d_mod.Mesh:
        return renderer3d_mod.Mesh.create(
            ref_of(this.gpu),
            ref_of(this.resources),
            vertices,
            indices,
        )

    public editable function mesh_create_cube() -> renderer3d_mod.Mesh:
        return renderer3d_mod.Mesh.create_cube(ref_of(this.gpu), ref_of(this.resources))

    public editable function draw_mesh(
        mesh: renderer3d_mod.Mesh,
        material: renderer3d_mod.Material,
        camera: camera_mod.Camera3D,
        model: mat4,
    ) -> void:
        this.renderer3d.draw_mesh(
            ref_of(this.gpu),
            ref_of(this.resources),
            ref_of(this.shader_cache),
            mesh,
            material,
            camera,
            model,
        )

    public editable function draw_fullscreen_shader(
        shader_key: ulong,
        vertex_source: cstr,
        vertex_entrypoint: cstr,
        fragment_source: cstr,
        fragment_entrypoint: cstr,
        texture: handle_mod.Handle[resources_mod.Texture],
        sampler: handle_mod.Handle[resources_mod.Sampler],
    ) -> void:
        this.renderer3d.draw_fullscreen_shader(
            ref_of(this.gpu),
            ref_of(this.resources),
            ref_of(this.shader_cache),
            shader_key,
            vertex_source,
            vertex_entrypoint,
            fragment_source,
            fragment_entrypoint,
            texture,
            sampler,
        )

    public editable function create_compute_pipeline(
        source: cstr,
        entrypoint: cstr,
    ) -> handle_mod.Handle[renderer3d_mod.ComputePipelineResource]:
        return this.renderer3d.create_compute_pipeline(ref_of(this.gpu), source, entrypoint)

    public editable function compute_begin() -> void:
        if this.renderer3d.active_pass != null:
            this.pass_end()
        this.renderer3d.compute_begin(ref_of(this.gpu))

    public editable function compute_begin_with_buffers(
        buffers: const_span[handle_mod.Handle[resources_mod.Buffer]],
    ) -> void:
        if this.renderer3d.active_pass != null:
            this.pass_end()
        this.renderer3d.compute_begin_with_buffers(
            ref_of(this.gpu),
            ref_of(this.resources),
            buffers,
        )

    public editable function compute_bind_pipeline(
        pipeline: handle_mod.Handle[renderer3d_mod.ComputePipelineResource],
    ) -> void:
        this.renderer3d.compute_bind_pipeline(pipeline)

    public editable function compute_bind_storage_buffers(
        first_slot: uint,
        buffers: const_span[handle_mod.Handle[resources_mod.Buffer]],
    ) -> void:
        this.renderer3d.compute_bind_storage_buffers(
            ref_of(this.resources),
            first_slot,
            buffers,
        )

    public editable function compute_bind_storage_texture(
        first_slot: uint,
        texture: handle_mod.Handle[resources_mod.Texture],
    ) -> void:
        this.renderer3d.compute_bind_storage_texture(ref_of(this.resources), first_slot, texture)

    public function compute_push_uniform(slot: uint, data: const_span[ubyte]) -> void:
        this.renderer3d.compute_push_uniform(slot, data)

    public function compute_dispatch(x: uint, y: uint, z: uint) -> void:
        this.renderer3d.compute_dispatch(x, y, z)

    public editable function compute_end() -> void:
        this.renderer3d.compute_end()

    public editable function set_camera(camera: camera_mod.Camera2D) -> void:
        this.batch2d.set_camera(camera)

    public editable function use_default_camera() -> void:
        this.batch2d.use_default_camera()

    public editable function set_scissor(rect: types_mod.Rect) -> void:
        this.batch2d.set_scissor(rect)

    public editable function clear_scissor() -> void:
        this.batch2d.clear_scissor()

    public editable function draw_sprite(
        texture_handle: handle_mod.Handle[resources_mod.Texture],
        desc: batch2d_mod.SpriteDesc,
    ) -> void:
        this.batch2d.draw_sprite(ref_of(this.resources), texture_handle, desc)

    public editable function draw_sprite_scaled(
        texture_handle: handle_mod.Handle[resources_mod.Texture],
        x: float,
        y: float,
        scale: float,
        rotation: float,
        color: types_mod.Color,
        layer: uint = 0u,
        order: uint = 0u,
    ) -> void:
        if not this.batch2d.is_ready():
            return
        let info = this.resources.texture_info(texture_handle) else:
            return
        var desc = batch2d_mod.SpriteDesc.create()
        desc.position = vec2(x = x, y = y)
        desc.size = vec2(x = float<-info.width * scale, y = float<-info.height * scale)
        desc.rotation = rotation
        desc.color = color
        desc.layer = layer
        desc.order = order
        this.batch2d.draw_sprite(ref_of(this.resources), texture_handle, desc)

    public editable function draw_rect(desc: batch2d_mod.RectDesc) -> void:
        this.batch2d.draw_rect(desc)

    public editable function draw_rounded_rect(desc: batch2d_mod.RoundedRectDesc) -> void:
        this.batch2d.draw_rounded_rect(desc)

    public editable function scene_begin_tick() -> void:
        this.scene.begin_tick()

    public editable function draw_scene(alpha: float = 1.0) -> ptr_uint:
        return this.scene.render(ref_of(this.batch2d), ref_of(this.resources), alpha)

    public editable function draw_scene_instance(
        scene: ref[scene_mod.Scene],
        alpha: float = 1.0,
    ) -> ptr_uint:
        return scene.render(ref_of(this.batch2d), ref_of(this.resources), alpha)

    public editable function draw_sprite_sheet(
        sheet: batch2d_mod.SpriteSheet,
        frame_index: uint,
        desc: batch2d_mod.SpriteDesc,
    ) -> void:
        if not this.batch2d.is_ready():
            return
        let framed = sheet.frame_uv(frame_index) else:
            return
        var framed_desc = desc
        framed_desc.uv = framed
        if framed_desc.size.x == 0.0 and framed_desc.size.y == 0.0:
            framed_desc.size = sheet.frame_size()
        this.batch2d.draw_sprite(ref_of(this.resources), sheet.texture, framed_desc)

    public editable function draw_circle(desc: batch2d_mod.CircleDesc) -> void:
        this.batch2d.draw_circle(desc)

    public editable function draw_line(desc: batch2d_mod.LineDesc) -> void:
        this.batch2d.draw_line(desc)

    public editable function draw_text(input_text: str, desc: batch2d_mod.TextDesc) -> void:
        if this.batch2d.is_ready():
            this.batch2d.draw_text(this.batch2d.default_font, input_text, desc)

    public editable function draw_text_font(
        font: text_mod.Font,
        input_text: str,
        desc: batch2d_mod.TextDesc,
    ) -> void:
        if this.batch2d.is_ready():
            this.batch2d.draw_text(font, input_text, desc)

    public editable function font_load_ttf(
        data: const_span[ubyte],
        pixel_size: float,
        ranges: const_span[text_mod.FontRange],
    ) -> Option[text_mod.Font]:
        return text_mod.Font.load_ttf(
            ref_of(this.gpu),
            ref_of(this.resources),
            data,
            pixel_size,
            ranges,
        )

    public editable function font_release(font: ref[text_mod.Font]) -> void:
        font.release(ref_of(this.gpu), ref_of(this.resources))

    public editable function poll_event() -> Option[events_mod.Event]:
        return this.events.poll_event()

    public editable function request_quit() -> void:
        this.running = false

    public function is_running() -> bool:
        return this.running

    public function dt() -> double:
        return this.clock.dt_sec

    public function fixed_dt() -> double:
        return this.clock.fixed_dt_sec

    public function interp_alpha() -> float:
        return this.clock.interp_alpha

    public function mouse_position_render() -> vec2:
        let position = this.input.mouse_position()
        if this.window.is_open():
            return this.window.logical_to_pixel(position)
        return position

    public function window_to_render(point: vec2) -> vec2:
        if this.window.is_open():
            return this.window.logical_to_pixel(point)
        return point

    public function render_to_window(point: vec2) -> vec2:
        if this.window.is_open():
            return this.window.pixel_to_logical(point)
        return point
