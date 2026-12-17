## Async asset loading through SDL_AsyncIO, placeholder fallbacks, handle
## stability across swaps, and dev-mode mtime hot reload.

import std.bytes as bytes
import std.engine.gfx.device as device_mod
import std.engine.gfx.renderer3d as renderer3d_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.shaders as shaders_mod
import std.engine.handle as handle_mod
import std.engine.vfs as vfs_mod
import std.fs as fs
import std.image as image_mod
import std.mem.arena as arena
import std.sdl3 as sdl
import std.str as text_ops
import std.string as string
import std.vec as vec
import std.engine.audio as audio_mod

public const FILE_REQUEST_TAG: ubyte = 7ub
public const SHADER_ASSET_TAG: ubyte = 8ub
public const SHADER_KEY_BASE: ulong = 0x5348414400000000
public const HOT_RELOAD_INTERVAL: float = 0.25

public enum LoadState: ubyte
    pending = 0
    ready = 1
    failed = 2

public enum AssetKind: ubyte
    file = 0
    texture = 1
    audio_clip = 2

public enum WatchKind: ubyte
    texture = 0
    shader = 1
    audio_clip = 2

public struct FileRequest:
    path: string.String
    state: LoadState
    data: bytes.Bytes
    kind: AssetKind
    target_raw: ulong
    applied: bool

public struct ShaderAsset:
    key: ulong
    path: string.String
    vertex_entry: string.String
    fragment_entry: string.String
    source: string.String

public struct WatchEntry:
    kind: WatchKind
    source_path: string.String
    target_raw: ulong
    modified_seconds: ptr_int
    modified_nanoseconds: ptr_int
    has_baseline: bool

public struct AssetStatus:
    kind: AssetKind
    target_raw: ulong
    state: LoadState

public enum AssetType: ubyte
    file = 0
    texture = 1
    audio_clip = 2
    audio_stream = 3
    shader = 4
    font = 5

public struct AssetEntry:
    name: string.String
    path: string.String
    kind: AssetType

public struct AssetLocator:
    path: str
    kind: AssetType

public struct AssetCatalog:
    entries: vec.Vec[AssetEntry]


function parse_manifest_kind(token: str) -> Option[AssetType]:
    if token.equal("file"):
        return Option[AssetType].some(value = AssetType.file)
    if token.equal("texture"):
        return Option[AssetType].some(value = AssetType.texture)
    if token.equal("audio_clip"):
        return Option[AssetType].some(value = AssetType.audio_clip)
    if token.equal("audio_stream"):
        return Option[AssetType].some(value = AssetType.audio_stream)
    if token.equal("shader"):
        return Option[AssetType].some(value = AssetType.shader)
    if token.equal("font"):
        return Option[AssetType].some(value = AssetType.font)
    return Option[AssetType].none


extending AssetCatalog:
    public static function create() -> AssetCatalog:
        return AssetCatalog(entries = vec.Vec[AssetEntry].create())

    public editable function clear() -> void:
        var index: ptr_uint = 0
        while index < this.entries.len():
            let entry = this.entries.get(index) else:
                break
            unsafe:
                read(entry).name.release()
                read(entry).path.release()
            index += 1
        this.entries.clear()

    public editable function release() -> void:
        this.clear()
        this.entries.release()

    public function count() -> ptr_uint:
        return this.entries.len()

    public editable function add(name: str, path: str, kind: AssetType) -> bool:
        if name.len == 0 or path.len == 0:
            return false
        if this.find(name).is_some():
            return false
        this.entries.push(AssetEntry(
            name = string.String.from_str(name),
            path = string.String.from_str(path),
            kind = kind,
        ))
        return true

    public function find(name: str) -> Option[AssetLocator]:
        var index: ptr_uint = 0
        while index < this.entries.len():
            let entry = this.entries.get(index) else:
                break
            let item = unsafe: read(entry)
            if item.name.as_str().equal(name):
                return Option[AssetLocator].some(value = AssetLocator(
                    path = item.path.as_str(),
                    kind = item.kind,
                ))
            index += 1
        return Option[AssetLocator].none

    public editable function parse(text: str) -> bool:
        this.clear()
        var line_start: ptr_uint = 0
        while line_start <= text.len:
            var line_end = line_start
            while line_end < text.len and text.byte_at(line_end) != 10ub:
                line_end += 1
            let line = text.slice(line_start, line_end - line_start)
            var cursor: ptr_uint = 0
            while cursor < line.len:
                let value = line.byte_at(cursor)
                if value == 32ub or value == 9ub or value == 13ub:
                    cursor += 1
                else:
                    break
            if cursor < line.len and line.byte_at(cursor) != 35ub:
                let kind_start = cursor
                while cursor < line.len and line.byte_at(cursor) != 32ub and line.byte_at(cursor) != 9ub:
                    cursor += 1
                let kind_token = line.slice(kind_start, cursor - kind_start)
                while cursor < line.len and (line.byte_at(cursor) == 32ub or line.byte_at(cursor) == 9ub):
                    cursor += 1
                let name_start = cursor
                while cursor < line.len and line.byte_at(cursor) != 32ub and line.byte_at(cursor) != 9ub:
                    cursor += 1
                if cursor == name_start:
                    this.clear()
                    return false
                let name_token = line.slice(name_start, cursor - name_start)
                while cursor < line.len and (line.byte_at(cursor) == 32ub or line.byte_at(cursor) == 9ub):
                    cursor += 1
                let path_start = cursor
                while cursor < line.len and line.byte_at(cursor) != 32ub and line.byte_at(cursor) != 9ub:
                    cursor += 1
                if cursor == path_start:
                    this.clear()
                    return false
                let path_token = line.slice(path_start, cursor - path_start)
                while cursor < line.len:
                    let value = line.byte_at(cursor)
                    if value == 32ub or value == 9ub or value == 13ub:
                        cursor += 1
                    else:
                        break
                if cursor < line.len:
                    this.clear()
                    return false
                let kind_opt = parse_manifest_kind(kind_token)
                match kind_opt:
                    Option.some as payload:
                        if not this.add(name_token, path_token, payload.value):
                            this.clear()
                            return false
                    Option.none:
                        this.clear()
                        return false
            if line_end >= text.len:
                break
            line_start = line_end + 1
        return true

public struct AssetManager:
    queue: ptr[sdl.AsyncIOQueue]?
    files: handle_mod.SlotMap[FileRequest]
    shaders: handle_mod.SlotMap[ShaderAsset]
    watches: vec.Vec[WatchEntry]
    asset_states: vec.Vec[AssetStatus]
    hot_reload_enabled: bool
    reload_accumulator: float
    next_shader_key: ulong


function raw_handle[T](raw: ulong) -> handle_mod.Handle[T]:
    return handle_mod.Handle[T](raw = raw)


function resolve_asset_path(vfs: ref[vfs_mod.Vfs], path: str) -> Option[string.String]:
    let resolved = vfs.resolve_os_path(path)
    match resolved:
        Option.some as payload:
            return Option[string.String].some(value = payload.value)
        Option.none:
            if fs.exists(path):
                return Option[string.String].some(value = string.String.from_str(path))
            return Option[string.String].none


function read_asset_bytes(vfs: ref[vfs_mod.Vfs], path: str) -> Option[bytes.Bytes]:
    let resolved = resolve_asset_path(vfs, path)
    match resolved:
        Option.some as payload:
            var actual = payload.value
            defer: actual.release()
            match fs.read_bytes(actual.as_str()):
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    return Option[bytes.Bytes].none
                Result.success as read_payload:
                    return Option[bytes.Bytes].some(value = read_payload.value)
        Option.none:
            match vfs.read_bytes(path):
                Result.failure as failure:
                    return Option[bytes.Bytes].none
                Result.success as read_payload:
                    return Option[bytes.Bytes].some(value = read_payload.value)


function read_asset_text(vfs: ref[vfs_mod.Vfs], path: str) -> Option[string.String]:
    let bytes_opt = read_asset_bytes(vfs, path)
    let bytes_value = bytes_opt else:
        return Option[string.String].none
    var data = bytes_value
    let span = data.as_span()
    let span_const = unsafe: const_span[ubyte](data = const_ptr[ubyte]<-span.data, len = span.len)
    let text_opt = text_ops.utf8_byte_span_as_str(span_const)
    var result = Option[string.String].none
    match text_opt:
        Option.some as payload:
            result = Option[string.String].some(value = string.String.from_str(payload.value))
        Option.none:
            pass
    data.release()
    return result


extending AssetManager:
    public static function create(hot_reload: bool = false) -> AssetManager:
        return AssetManager(
            queue = null,
            files = handle_mod.SlotMap[FileRequest].create(FILE_REQUEST_TAG),
            shaders = handle_mod.SlotMap[ShaderAsset].create(SHADER_ASSET_TAG),
            watches = vec.Vec[WatchEntry].create(),
            asset_states = vec.Vec[AssetStatus].create(),
            hot_reload_enabled = hot_reload,
            reload_accumulator = 0.0,
            next_shader_key = SHADER_KEY_BASE + 1ul,
        )

    public editable function set_hot_reload(enabled: bool) -> void:
        this.hot_reload_enabled = enabled

    editable function ensure_io_queue() -> ptr[sdl.AsyncIOQueue]?:
        if this.queue == null:
            let created_option = sdl.create_async_io_queue()
            let created = created_option else:
                return null
            this.queue = created
        return this.queue

    editable function begin_request(
        vfs: ref[vfs_mod.Vfs],
        path: str,
        request_handle: handle_mod.Handle[FileRequest],
    ) -> void:
        let entry_ptr = this.files.get(request_handle) else:
            return
        let resolved = resolve_asset_path(vfs, path)
        match resolved:
            Option.some as payload:
                var os_path = payload.value
                defer: os_path.release()
                let queue_opt = this.ensure_io_queue()
                let queue = queue_opt else:
                    unsafe: read(entry_ptr).state = LoadState.failed
                    return
                var temp = arena.create(os_path.len + 1)
                let file_cstr = temp.to_cstr(os_path.as_str())
                let encoded = ptr_uint<-request_handle.raw_id()
                let userdata = unsafe: reinterpret[ptr[void]](encoded)
                let started = sdl.load_file_async(file_cstr, queue, userdata)
                temp.release()
                if not started:
                    unsafe: read(entry_ptr).state = LoadState.failed
            Option.none:
                match vfs.read_bytes(path):
                    Result.failure:
                        unsafe: read(entry_ptr).state = LoadState.failed
                    Result.success as read_payload:
                        unsafe:
                            read(entry_ptr).state = LoadState.ready
                            read(entry_ptr).data = read_payload.value

    public editable function file_load_async(
        vfs: ref[vfs_mod.Vfs],
        path: str,
    ) -> handle_mod.Handle[FileRequest]:
        let request_handle = this.files.insert(FileRequest(
            path = string.String.from_str(path),
            state = LoadState.pending,
            data = bytes.Bytes.empty(),
            kind = AssetKind.file,
            target_raw = 0ul,
            applied = true,
        ))
        this.begin_request(vfs, path, request_handle)
        return request_handle

    public editable function texture_load(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        vfs: ref[vfs_mod.Vfs],
        path: str,
    ) -> handle_mod.Handle[resources_mod.Texture]:
        if not device.is_open():
            return handle_mod.Handle[resources_mod.Texture].invalid()
        let bytes_opt = read_asset_bytes(vfs, path)
        let bytes_value = bytes_opt else:
            return handle_mod.Handle[resources_mod.Texture].invalid()
        var data = bytes_value
        defer: data.release()
        match image_mod.load_from_memory(data.as_span(), 4):
            Result.failure as failure:
                var error = failure.error
                error.release()
                return handle_mod.Handle[resources_mod.Texture].invalid()
            Result.success as image_payload:
                var image = image_payload.value
                defer: image.release()
                let texture_handle = resources.create_rgba_texture_with_data(
                    device,
                    uint<-image.width,
                    uint<-image.height,
                    image.as_span(),
                )
                if this.hot_reload_enabled:
                    let _ = this.watch_texture(vfs, path, texture_handle)
                return texture_handle

    public editable function load_texture_async(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        vfs: ref[vfs_mod.Vfs],
        path: str,
    ) -> handle_mod.Handle[resources_mod.Texture]:
        if not device.is_open():
            return handle_mod.Handle[resources_mod.Texture].invalid()
        let placeholder = resources.create_checker_texture(device)
        let request_handle = this.files.insert(FileRequest(
            path = string.String.from_str(path),
            state = LoadState.pending,
            data = bytes.Bytes.empty(),
            kind = AssetKind.texture,
            target_raw = placeholder.raw_id(),
            applied = false,
        ))
        this.begin_request(vfs, path, request_handle)
        if this.hot_reload_enabled:
            let _ = this.watch_texture(vfs, path, placeholder)
        this.asset_states.push(AssetStatus(
            kind = AssetKind.texture,
            target_raw = placeholder.raw_id(),
            state = LoadState.pending,
        ))
        return placeholder

    public editable function audio_load_async(
        audio: ref[audio_mod.AudioBackend],
        vfs: ref[vfs_mod.Vfs],
        path: str,
    ) -> handle_mod.Handle[audio_mod.AudioClip]:
        let placeholder = audio.create_clip_placeholder()
        let request_handle = this.files.insert(FileRequest(
            path = string.String.from_str(path),
            state = LoadState.pending,
            data = bytes.Bytes.empty(),
            kind = AssetKind.audio_clip,
            target_raw = placeholder.raw_id(),
            applied = false,
        ))
        this.begin_request(vfs, path, request_handle)
        if this.hot_reload_enabled:
            let _ = this.watch_audio_clip(vfs, path, placeholder)
        this.asset_states.push(AssetStatus(
            kind = AssetKind.audio_clip,
            target_raw = placeholder.raw_id(),
            state = LoadState.pending,
        ))
        return placeholder

    public function file_state(
        request_handle: handle_mod.Handle[FileRequest],
    ) -> LoadState:
        let entry_ptr = this.files.get(request_handle) else:
            return LoadState.failed
        return unsafe: read(entry_ptr).state

    public function file_bytes(
        request_handle: handle_mod.Handle[FileRequest],
    ) -> Option[bytes.Bytes]:
        let entry_ptr = this.files.get(request_handle) else:
            return Option[bytes.Bytes].none
        let request = unsafe: read(entry_ptr)
        if request.state != LoadState.ready:
            return Option[bytes.Bytes].none
        return Option[bytes.Bytes].some(value = bytes.Bytes.copy(request.data.as_span()))

    public function file_text(
        request_handle: handle_mod.Handle[FileRequest],
    ) -> Option[string.String]:
        let bytes_opt = this.file_bytes(request_handle)
        let bytes_value = bytes_opt else:
            return Option[string.String].none
        var data = bytes_value
        let span = data.as_span()
        let span_const = unsafe: const_span[ubyte](data = const_ptr[ubyte]<-span.data, len = span.len)
        let text_opt = text_ops.utf8_byte_span_as_str(span_const)
        var result = Option[string.String].none
        match text_opt:
            Option.some as payload:
                result = Option[string.String].some(value = string.String.from_str(payload.value))
            Option.none:
                pass
        data.release()
        return result

    public editable function release_file(
        request_handle: handle_mod.Handle[FileRequest],
    ) -> bool:
        let entry_ptr = this.files.get(request_handle) else:
            return false
        if unsafe: read(entry_ptr).state == LoadState.pending:
            return false
        let removed = this.files.remove(request_handle)
        match removed:
            Option.some as payload:
                var request = payload.value
                request.path.release()
                request.data.release()
                return true
            Option.none:
                return false

    editable function set_asset_state(kind: AssetKind, target_raw: ulong, state: LoadState) -> void:
        var index: ptr_uint = 0
        while index < this.asset_states.len():
            let entry = this.asset_states.get(index) else:
                break
            if unsafe: read(entry).kind == kind and read(entry).target_raw == target_raw:
                unsafe: read(entry).state = state
                return
            index += 1
        this.asset_states.push(AssetStatus(kind = kind, target_raw = target_raw, state = state))

    public function target_state(kind: AssetKind, target_raw: ulong) -> Option[LoadState]:
        var index: ptr_uint = 0
        while index < this.asset_states.len():
            let entry = this.asset_states.get(index) else:
                break
            if unsafe: read(entry).kind == kind and read(entry).target_raw == target_raw:
                return Option[LoadState].some(value = unsafe: read(entry).state)
            index += 1
        return Option[LoadState].none

    public editable function drop_asset_status(kind: AssetKind, target_raw: ulong) -> bool:
        var index: ptr_uint = 0
        while index < this.asset_states.len():
            let entry = this.asset_states.get(index) else:
                break
            if unsafe: read(entry).kind == kind and read(entry).target_raw == target_raw:
                let _ = this.asset_states.swap_remove(index)
                return true
            index += 1
        return false

    editable function finish_asset_request(slot: ptr_uint) -> void:
        let generation_ptr = this.files.generations.get(slot) else:
            return
        let generation = unsafe: read(generation_ptr)
        let request_handle = handle_mod.Handle[FileRequest].from_parts(
            uint<-slot,
            generation,
            FILE_REQUEST_TAG,
        )
        let removed = this.files.remove(request_handle) else:
            return
        var finished = removed
        finished.path.release()
        finished.data.release()

    public function watch_count() -> ptr_uint:
        return this.watches.len()

    public editable function drop_watches(target_raw: ulong) -> ptr_uint:
        var removed_count: ptr_uint = 0
        var index = this.watches.len()
        while index > 0:
            index -= 1
            let entry = this.watches.get(index) else:
                break
            if unsafe: read(entry).target_raw == target_raw:
                match this.watches.swap_remove(index):
                    Option.some as payload:
                        var watch = payload.value
                        watch.source_path.release()
                        removed_count += 1
                    Option.none:
                        pass
        return removed_count

    public editable function remove_shader_asset(
        shader_handle: handle_mod.Handle[ShaderAsset],
    ) -> bool:
        let removed = this.shaders.remove(shader_handle) else:
            return false
        var asset = removed
        asset.path.release()
        asset.vertex_entry.release()
        asset.fragment_entry.release()
        asset.source.release()
        let _ = this.drop_watches(shader_handle.raw_id())
        return true

    public editable function poll() -> void:
        let existing = this.queue
        let queue = existing else:
            return
        var outcome = zero[sdl.AsyncIOOutcome]
        while sdl.get_async_io_result(queue, ptr_of(outcome)):
            if outcome.type == sdl.AsyncIOTaskType.SDL_ASYNCIO_TASK_READ:
                let encoded = unsafe: reinterpret[ptr_uint](outcome.userdata)
                let request_handle = raw_handle[FileRequest](ulong<-encoded)
                let entry_ptr = this.files.get(request_handle) else:
                    sdl.free(outcome.buffer)
                    continue
                if outcome.result == sdl.AsyncIOResult.SDL_ASYNCIO_COMPLETE:
                    unsafe: read(entry_ptr).state = LoadState.ready
                    if outcome.bytes_transferred > 0:
                        let source_ptr = unsafe: ptr[ubyte]<-outcome.buffer
                        let copied = bytes.Bytes.copy(unsafe: const_span[ubyte](
                            data = const_ptr[ubyte]<-source_ptr,
                            len = outcome.bytes_transferred,
                        ))
                        unsafe: read(entry_ptr).data = copied
                else:
                    unsafe: read(entry_ptr).state = LoadState.failed
                sdl.free(outcome.buffer)

    editable function apply_asset_requests(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        audio: ref[audio_mod.AudioBackend],
    ) -> void:
        var slot: ptr_uint = 0
        let slots = this.files.slot_count()
        while slot < slots:
            let occupied = this.files.occupied.get(slot) else:
                break
            if unsafe: read(occupied):
                let entry_ptr = this.files.items.get(slot) else:
                    break
                let request = unsafe: read(entry_ptr)
                if request.target_raw != 0ul and not request.applied:
                    if request.state == LoadState.ready:
                        var completed = true
                        var replaced = true
                        if request.kind == AssetKind.texture:
                            if not device.is_open():
                                completed = false
                            else:
                                match image_mod.load_from_memory(request.data.as_span(), 4):
                                    Result.success as image_payload:
                                        var image = image_payload.value
                                        replaced = resources.replace_rgba_texture(
                                            device,
                                            raw_handle[resources_mod.Texture](request.target_raw),
                                            image.as_span(),
                                            uint<-image.width,
                                            uint<-image.height,
                                        )
                                        image.release()
                                    Result.failure as failure:
                                        var error = failure.error
                                        error.release()
                                        replaced = false
                        else:
                            replaced = audio.replace_clip_from_bytes(
                                raw_handle[audio_mod.AudioClip](request.target_raw),
                                request.data.as_span(),
                                request.path.as_str(),
                            )
                        if completed:
                            let final_state = if replaced: LoadState.ready else: LoadState.failed
                            this.set_asset_state(request.kind, request.target_raw, final_state)
                            this.finish_asset_request(slot)
                    else:
                        if request.state == LoadState.failed:
                            this.set_asset_state(request.kind, request.target_raw, LoadState.failed)
                            this.finish_asset_request(slot)
            slot += 1

    editable function capture_mtime(watch_ptr: ptr[WatchEntry], source_path: str) -> bool:
        match fs.metadata(source_path):
            Result.failure as failure:
                var error = failure.error
                error.release()
                return false
            Result.success as metadata_payload:
                let metadata = metadata_payload.value
                unsafe:
                    read(watch_ptr).modified_seconds = metadata.modified_seconds
                    read(watch_ptr).modified_nanoseconds = metadata.modified_nanoseconds
                    read(watch_ptr).has_baseline = true
                return true

    editable function watch_texture(
        vfs: ref[vfs_mod.Vfs],
        path: str,
        texture_handle: handle_mod.Handle[resources_mod.Texture],
    ) -> bool:
        let source_opt = resolve_asset_path(vfs, path)
        var source_path = source_opt else:
            return false
        defer: source_path.release()
        let watch = WatchEntry(
            kind = WatchKind.texture,
            source_path = string.String.from_str(source_path.as_str()),
            target_raw = texture_handle.raw_id(),
            modified_seconds = 0,
            modified_nanoseconds = 0,
            has_baseline = false,
        )
        this.watches.push(watch)
        let watch_ptr = this.watches.get(this.watches.len() - 1) else:
            return false
        return this.capture_mtime(watch_ptr, source_path.as_str())

    editable function watch_shader(
        vfs: ref[vfs_mod.Vfs],
        path: str,
        shader_handle: handle_mod.Handle[ShaderAsset],
    ) -> bool:
        let source_opt = resolve_asset_path(vfs, path)
        var source_path = source_opt else:
            return false
        defer: source_path.release()
        let watch = WatchEntry(
            kind = WatchKind.shader,
            source_path = string.String.from_str(source_path.as_str()),
            target_raw = shader_handle.raw_id(),
            modified_seconds = 0,
            modified_nanoseconds = 0,
            has_baseline = false,
        )
        this.watches.push(watch)
        let watch_ptr = this.watches.get(this.watches.len() - 1) else:
            return false
        return this.capture_mtime(watch_ptr, source_path.as_str())

    editable function watch_audio_clip(
        vfs: ref[vfs_mod.Vfs],
        path: str,
        clip_handle: handle_mod.Handle[audio_mod.AudioClip],
    ) -> bool:
        let source_opt = resolve_asset_path(vfs, path)
        var source_path = source_opt else:
            return false
        defer: source_path.release()
        let watch = WatchEntry(
            kind = WatchKind.audio_clip,
            source_path = string.String.from_str(source_path.as_str()),
            target_raw = clip_handle.raw_id(),
            modified_seconds = 0,
            modified_nanoseconds = 0,
            has_baseline = false,
        )
        this.watches.push(watch)
        let watch_ptr = this.watches.get(this.watches.len() - 1) else:
            return false
        return this.capture_mtime(watch_ptr, source_path.as_str())

    public editable function shader_load_file(
        device: ref[device_mod.GpuDevice],
        cache: ref[shaders_mod.ShaderCache],
        vfs: ref[vfs_mod.Vfs],
        path: str,
        vertex_entry: str,
        fragment_entry: str,
    ) -> handle_mod.Handle[ShaderAsset]:
        let source_opt = read_asset_text(vfs, path)
        let source_value = source_opt else:
            return handle_mod.Handle[ShaderAsset].invalid()
        var source = source_value
        let key = this.next_shader_key
        this.next_shader_key += 1ul
        var temp = arena.create(source.len + vertex_entry.len + fragment_entry.len + 3)
        let source_cstr = temp.to_cstr(source.as_str())
        let vertex_cstr = temp.to_cstr(vertex_entry)
        let fragment_cstr = temp.to_cstr(fragment_entry)
        let compiled = cache.get_or_compile_hlsl(
            device,
            key,
            source_cstr,
            vertex_cstr,
            source_cstr,
            fragment_cstr,
        ) else:
            temp.release()
            source.release()
            return handle_mod.Handle[ShaderAsset].invalid()
        temp.release()
        let shader_handle = this.shaders.insert(ShaderAsset(
            key = key,
            path = string.String.from_str(path),
            vertex_entry = string.String.from_str(vertex_entry),
            fragment_entry = string.String.from_str(fragment_entry),
            source = source,
        ))
        if this.hot_reload_enabled:
            let _ = this.watch_shader(vfs, path, shader_handle)
        return shader_handle

    public function shader_key(shader_handle: handle_mod.Handle[ShaderAsset]) -> Option[ulong]:
        let entry_ptr = this.shaders.get(shader_handle) else:
            return Option[ulong].none
        return Option[ulong].some(value = unsafe: read(entry_ptr).key)

    public function shader_source(shader_handle: handle_mod.Handle[ShaderAsset]) -> Option[str]:
        let entry_ptr = this.shaders.get(shader_handle) else:
            return Option[str].none
        return Option[str].some(value = unsafe: read(entry_ptr).source.as_str())

    public function shader_vertex_entry(shader_handle: handle_mod.Handle[ShaderAsset]) -> Option[str]:
        let entry_ptr = this.shaders.get(shader_handle) else:
            return Option[str].none
        return Option[str].some(value = unsafe: read(entry_ptr).vertex_entry.as_str())

    public function shader_fragment_entry(shader_handle: handle_mod.Handle[ShaderAsset]) -> Option[str]:
        let entry_ptr = this.shaders.get(shader_handle) else:
            return Option[str].none
        return Option[str].some(value = unsafe: read(entry_ptr).fragment_entry.as_str())

    editable function reload_texture_watch(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        watch: WatchEntry,
    ) -> bool:
        if not device.is_open():
            return false
        match fs.read_bytes(watch.source_path.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
                return false
            Result.success as read_payload:
                var data = read_payload.value
                match image_mod.load_from_memory(data.as_span(), 4):
                    Result.failure as failure:
                        var error = failure.error
                        error.release()
                        data.release()
                        return false
                    Result.success as image_payload:
                        var image = image_payload.value
                        let replaced = resources.replace_rgba_texture(
                            device,
                            raw_handle[resources_mod.Texture](watch.target_raw),
                            image.as_span(),
                            uint<-image.width,
                            uint<-image.height,
                        )
                        image.release()
                        data.release()
                        return replaced

    editable function reload_shader_watch(
        device: ref[device_mod.GpuDevice],
        cache: ref[shaders_mod.ShaderCache],
        renderer: ref[renderer3d_mod.Renderer3D],
        watch: WatchEntry,
    ) -> bool:
        let shader_handle = raw_handle[ShaderAsset](watch.target_raw)
        let entry_ptr = this.shaders.get(shader_handle) else:
            return false
        let asset = unsafe: read(entry_ptr)
        match fs.read_text(watch.source_path.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
                return false
            Result.success as text_payload:
                var source = text_payload.value
                var temp = arena.create(
                    source.len + asset.vertex_entry.len + asset.fragment_entry.len + 3
                )
                let source_cstr = temp.to_cstr(source.as_str())
                let vertex_cstr = temp.to_cstr(asset.vertex_entry.as_str())
                let fragment_cstr = temp.to_cstr(asset.fragment_entry.as_str())
                let compiled = shaders_mod.compile_hlsl_program_auto(
                    device,
                    source_cstr,
                    vertex_cstr,
                    source_cstr,
                    fragment_cstr,
                ) else:
                    temp.release()
                    source.release()
                    return false
                temp.release()
                let _ = renderer.drop_shader_pipelines(device, asset.key)
                cache.replace_pair(device, asset.key, compiled)
                unsafe:
                    read(entry_ptr).source.release()
                    read(entry_ptr).source = source
                return true

    editable function reload_audio_watch(
        audio: ref[audio_mod.AudioBackend],
        watch: WatchEntry,
    ) -> bool:
        match fs.read_bytes(watch.source_path.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
                return false
            Result.success as read_payload:
                var data = read_payload.value
                let replaced = audio.replace_clip_from_bytes(
                    raw_handle[audio_mod.AudioClip](watch.target_raw),
                    data.as_span(),
                    watch.source_path.as_str(),
                )
                data.release()
                return replaced

    editable function poll_hot_reload(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        cache: ref[shaders_mod.ShaderCache],
        renderer: ref[renderer3d_mod.Renderer3D],
        audio: ref[audio_mod.AudioBackend],
    ) -> void:
        var index: ptr_uint = 0
        while index < this.watches.len():
            let watch_ptr = this.watches.get(index) else:
                break
            let watch = unsafe: read(watch_ptr)
            match fs.metadata(watch.source_path.as_str()):
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    index += 1
                    continue
                Result.success as metadata_payload:
                    let metadata = metadata_payload.value
                    if not watch.has_baseline:
                        unsafe:
                            read(watch_ptr).modified_seconds = metadata.modified_seconds
                            read(watch_ptr).modified_nanoseconds = metadata.modified_nanoseconds
                            read(watch_ptr).has_baseline = true
                        index += 1
                        continue
                    if (
                        watch.modified_seconds == metadata.modified_seconds
                        and watch.modified_nanoseconds == metadata.modified_nanoseconds
                    ):
                        index += 1
                        continue
                    var reloaded = false
                    if watch.kind == WatchKind.texture:
                        reloaded = this.reload_texture_watch(device, resources, watch)
                    else if watch.kind == WatchKind.shader:
                        reloaded = this.reload_shader_watch(device, cache, renderer, watch)
                    else:
                        reloaded = this.reload_audio_watch(audio, watch)
                    if reloaded:
                        unsafe:
                            read(watch_ptr).modified_seconds = metadata.modified_seconds
                            read(watch_ptr).modified_nanoseconds = metadata.modified_nanoseconds
            index += 1

    public editable function update(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        cache: ref[shaders_mod.ShaderCache],
        renderer: ref[renderer3d_mod.Renderer3D],
        audio: ref[audio_mod.AudioBackend],
        dt_sec: float,
    ) -> void:
        this.poll()
        this.apply_asset_requests(device, resources, audio)
        if not this.hot_reload_enabled:
            return
        this.reload_accumulator += dt_sec
        if this.reload_accumulator < HOT_RELOAD_INTERVAL:
            return
        this.reload_accumulator = 0.0
        this.poll_hot_reload(device, resources, cache, renderer, audio)

    public editable function release() -> void:
        this.poll()
        if this.queue != null:
            let queue = this.queue else:
                return
            sdl.destroy_async_io_queue(queue)
            this.queue = null
        var file_slot: ptr_uint = 0
        let file_slots = this.files.slot_count()
        while file_slot < file_slots:
            let occupied = this.files.occupied.get(file_slot) else:
                break
            if unsafe: read(occupied):
                let item = this.files.items.get(file_slot) else:
                    break
                unsafe:
                    read(item).path.release()
                    read(item).data.release()
            file_slot += 1
        this.files.release()
        var shader_slot: ptr_uint = 0
        let shader_slots = this.shaders.slot_count()
        while shader_slot < shader_slots:
            let occupied = this.shaders.occupied.get(shader_slot) else:
                break
            if unsafe: read(occupied):
                let item = this.shaders.items.get(shader_slot) else:
                    break
                unsafe:
                    read(item).path.release()
                    read(item).vertex_entry.release()
                    read(item).fragment_entry.release()
                    read(item).source.release()
            shader_slot += 1
        this.shaders.release()
        var watch_index: ptr_uint = 0
        while watch_index < this.watches.len():
            let item = this.watches.get(watch_index) else:
                break
            unsafe: read(item).source_path.release()
            watch_index += 1
        this.watches.release()
        this.asset_states.release()
