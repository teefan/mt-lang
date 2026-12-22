## Build cache for compiled binaries (`mtc build` / `mtc run`), mirroring the
## user-visible behavior of Ruby's BuildCache in minimal form: an unchanged
## program rebuilds to a byte-identical binary, so the second build reuses the
## cached one and reports `[cached]`.
##
## A cache entry is correct by construction: the full key material — the mtc
## executable's own content hash, the C compiler identity, the build
## configuration, and every loaded module's path and source — is stored beside
## the binary and compared byte-for-byte on lookup.  The FNV-1a hash only names
## the entry directory; a hash collision degrades to a cache miss, never to a
## wrong binary.  `--no-cache` bypasses both lookup and store.

import std.fs as fs
import std.libc as libc
import std.path as path_ops
import std.process as process
import std.str as text
import std.string as string
import std.vec as vec

import mtc.debug_map as debug_map
import mtc.loader.interface_store as interface_store
import mtc.loader.module_loader as loader


## FNV-1a 64-bit over raw bytes, rendered as 16 lowercase hex digits.
function fnv64_hex(data: const_span[ubyte]) -> string.String:
    var h: ulong = 14695981039346656037
    let prime: ulong = 1099511628211
    var i: ptr_uint = 0
    while i < data.len:
        unsafe:
            h = (h ^ ulong<-read(data.data + i)) * prime
        i += 1

    var rendered = string.String.create()
    var shift: int = 60
    while shift >= 0:
        let nibble = ubyte<-((h >> ulong<-shift) & 15)
        if nibble < 10:
            rendered.push_byte('0' + nibble)
        else:
            rendered.push_byte('a' + (nibble - 10))
        shift -= 4
    return rendered


## Append a non-negative integer as decimal digits.
function append_decimal(target: ref[string.String], value: ptr_uint) -> void:
    if value == 0:
        target.push_byte('0')
        return
    var digits: array[ubyte, 20]
    var count: ptr_uint = 0
    var remaining = value
    while remaining > 0 and count < 20:
        digits[count] = ubyte<-(remaining % 10) + '0'
        remaining /= 10
        count += 1
    while count > 0:
        count -= 1
        target.push_byte(digits[count])


## The cache root: `$XDG_CACHE_HOME/milk_tea/mtc-cache`, falling back to
## `~/.cache/milk_tea/mtc-cache`.
function cache_root() -> string.String:
    # The host's `MilkTea.data_root`: the source tree when the compiler runs
    # from its checkout (the usual case), otherwise the XDG cache directory
    # (an installed gem).  Locate the checkout the same way module roots do:
    # the nearest ancestor of the running binary containing `std/`.
    match fs.canonicalize("/proc/self/exe"):
        Result.success as exe_payload:
            var exe = exe_payload.value
            defer: exe.release()
            match fs.find_ancestor_containing(exe.as_str(), "std"):
                Option.some as root_payload:
                    var data_root = root_payload.value
                    defer: data_root.release()
                    return path_ops.join(data_root.as_str(), "tmp/mtc-cache")
                Option.none:
                    pass
        Result.failure as exe_failure:
            var exe_error = exe_failure.error
            exe_error.release()

    let xdg = libc.get_environment_variable("XDG_CACHE_HOME")
    if xdg != null:
        let xdg_path = text.cstr_as_str(xdg)
        if xdg_path.len > 0:
            return path_ops.join(xdg_path, "milk_tea/mtc-cache")

    let home = libc.get_environment_variable("HOME")
    if home != null:
        let home_path = text.cstr_as_str(home)
        if home_path.len > 0:
            return path_ops.join(home_path, ".cache/milk_tea/mtc-cache")

    return string.String.from_str("/tmp/milk_tea-mtc-cache")


## Content hash of the running mtc executable, so a rebuilt compiler never
## reuses output cached by an older one.  Shared with the `.mti` interface store
## so both caches use one identity.
public function compiler_identity() -> string.String:
    return interface_store.compiler_identity()


## Identity of the C compiler (`<cc> --version` output), so switching or
## upgrading compilers invalidates cached binaries.
public function cc_identity(c_compiler: str) -> string.String:
    var argv = vec.Vec[str].create()
    defer: argv.release()
    argv.push(c_compiler)
    argv.push("--version")
    match process.capture(argv.as_span()):
        Result.success as captured:
            var result = captured.value
            let version_opt = result.stdout_text()
            var rendered = string.String.create()
            match version_opt:
                Option.some as version:
                    rendered.append(version.value)
                Option.none:
                    rendered.append(c_compiler)
            result.release()
            return rendered
        Result.failure as failure:
            var launch_error = failure.error
            launch_error.release()
            return string.String.from_str(c_compiler)


## The full key material for a program build.  Any changed byte — in the
## compiler, the C compiler, the configuration, or any module source — produces
## a different key.  Module entries embed the source length so concatenation
## boundaries are unambiguous.
public function compute_key(
    program: ref[loader.Program],
    c_compiler: str,
    platform_name: str,
    profile: str,
    sanitize: bool,
    debug_guards: bool,
    header_fingerprint: str,
    target_material: str,
) -> string.String:
    var key = string.String.create()
    key.append("mtc-exe:")
    var exe_digest = compiler_identity()
    key.append(exe_digest.as_str())
    exe_digest.release()
    key.append("\ncc:")
    key.append(c_compiler)
    key.append("\ncc-version:")
    var compiler_version = cc_identity(c_compiler)
    key.append(compiler_version.as_str())
    compiler_version.release()
    key.append("\nplatform:")
    key.append(platform_name)
    # The cached artifact is the compiled binary, so the profile, sanitizer,
    # and guard settings are part of the key (otherwise a release build could
    # reuse a debug binary and vice versa).
    key.append("\nprofile:")
    key.append(profile)
    key.append("\nsanitize:")
    if sanitize:
        key.append("1")
    else:
        key.append("0")
    key.append("\ndebug-guards:")
    if debug_guards:
        key.append("1")
    else:
        key.append("0")
    key.append("\nheaders:\n")
    key.append(header_fingerprint)
    if target_material.len > 0:
        key.append("\ntarget:\n")
        key.append(target_material)
    key.append("\n")

    var i: ptr_uint = 0
    while i < program.modules.len():
        let module_ptr = program.modules.get(i) else:
            break
        unsafe:
            key.append("module:")
            key.append(read(module_ptr).path.as_str())
            key.append(":")
            append_decimal(ref_of(key), read(module_ptr).source.len())
            key.append("\n")
            key.append(read(module_ptr).source.as_str())
            key.append("\n")
        i += 1
    return key


## The absolute path of a cached binary whose stored key material matches
## `key` exactly, or none.
public function lookup(key: str) -> Option[string.String]:
    var root = cache_root()
    defer: root.release()
    var entry_name = fnv64_hex(text.as_byte_span(key))
    defer: entry_name.release()
    var entry_dir = path_ops.join(root.as_str(), entry_name.as_str())
    defer: entry_dir.release()
    var key_path = path_ops.join(entry_dir.as_str(), "key")
    defer: key_path.release()
    var binary_path = path_ops.join(entry_dir.as_str(), "binary")

    if not fs.is_file(key_path.as_str()) or not fs.is_file(binary_path.as_str()):
        binary_path.release()
        return Option[string.String].none

    match fs.read_text(key_path.as_str()):
        Result.failure as failure:
            var read_error = failure.error
            read_error.release()
            binary_path.release()
            return Option[string.String].none
        Result.success as payload:
            var stored = payload.value
            let matches = stored.as_str().equal(key)
            stored.release()
            if matches:
                return Option[string.String].some(value = binary_path)
            binary_path.release()
            return Option[string.String].none


## Store a built binary under `key`.  Failures are silently ignored: the cache
## is an optimization, never a correctness dependency.
public function store(key: str, binary_path: str) -> void:
    var root = cache_root()
    defer: root.release()
    var entry_name = fnv64_hex(text.as_byte_span(key))
    defer: entry_name.release()
    var entry_dir = path_ops.join(root.as_str(), entry_name.as_str())
    defer: entry_dir.release()

    match fs.create_directories(entry_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
            return
        Result.success:
            pass

    var cached_binary = path_ops.join(entry_dir.as_str(), "binary")
    defer: cached_binary.release()
    if not copy_file_atomic(binary_path, entry_dir.as_str(), cached_binary.as_str(), 493):
        return

    var key_path = path_ops.join(entry_dir.as_str(), "key")
    defer: key_path.release()
    if not write_text_atomic(entry_dir.as_str(), key_path.as_str(), key, 420):
        return

    # Carry the debug-map sidecar with the binary so a cache hit still maps
    # frames (the host skips the map on program-cache hits).
    var sidecar = debug_map.sidecar_path_for(binary_path)
    defer: sidecar.release()
    if fs.is_file(sidecar.as_str()):
        var cached_map = path_ops.join(entry_dir.as_str(), "debug-map.json")
        defer: cached_map.release()
        let _copied_map = copy_file_atomic(
            sidecar.as_str(), entry_dir.as_str(), cached_map.as_str(), 420
        )


## Copy a cached binary to the requested output path with mode 0755.  Returns
## false when the copy failed (callers then fall back to a full build).  A
## cached debug-map sidecar is restored next to the output when present.
public function materialize(cached_path: str, output_path: str) -> bool:
    if not copy_binary(cached_path, output_path):
        return false

    let cached_dir = path_ops.dirname(cached_path)
    var cached_map = path_ops.join(cached_dir, "debug-map.json")
    defer: cached_map.release()
    if fs.is_file(cached_map.as_str()):
        var sidecar = debug_map.sidecar_path_for(output_path)
        defer: sidecar.release()
        let _copied_map = copy_file_with_mode(cached_map.as_str(), sidecar.as_str(), 420)
    return true


function copy_binary(source_path: str, destination_path: str) -> bool:
    return copy_file_with_mode(source_path, destination_path, 493)


function copy_file_with_mode(source_path: str, destination_path: str, mode: int) -> bool:
    match fs.read_bytes(source_path):
        Result.failure as read_failure:
            var read_error = read_failure.error
            read_error.release()
            return false
        Result.success as payload:
            var content = payload.value
            defer: content.release()
            match fs.write_bytes(destination_path, content.as_span()):
                Result.failure as write_failure:
                    var write_error = write_failure.error
                    write_error.release()
                    return false
                Result.success:
                    pass
            match fs.set_permissions(destination_path, mode):
                Result.failure as perm_failure:
                    var perm_error = perm_failure.error
                    perm_error.release()
                    return false
                Result.success:
                    return true


function discard_temporary(path: str) -> void:
    match fs.remove(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


## Write bytes to a uniquely named sibling temp file and atomically rename it
## over `destination_path`.  Concurrent builds sharing the cache must never
## observe or truncate a partially written entry (nor an inode hard-linked
## into another process's live object).
function write_bytes_atomic(
    directory: str,
    destination_path: str,
    content: const_span[ubyte],
    mode: int,
) -> bool:
    var staged: string.String
    match fs.create_temporary_file(directory, "mtc-cache-", ".tmp"):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success as payload:
            staged = payload.value
    defer: staged.release()
    match fs.write_bytes(staged.as_str(), content):
        Result.failure as failure:
            var error = failure.error
            error.release()
            discard_temporary(staged.as_str())
            return false
        Result.success:
            pass
    match fs.set_permissions(staged.as_str(), mode):
        Result.failure as failure:
            var error = failure.error
            error.release()
            discard_temporary(staged.as_str())
            return false
        Result.success:
            pass
    match fs.rename(staged.as_str(), destination_path):
        Result.failure as failure:
            var error = failure.error
            error.release()
            discard_temporary(staged.as_str())
            return false
        Result.success:
            return true


function write_text_atomic(directory: str, destination_path: str, content: str, mode: int) -> bool:
    return write_bytes_atomic(directory, destination_path, text.as_byte_span(content), mode)


function copy_file_atomic(
    source_path: str,
    directory: str,
    destination_path: str,
    mode: int,
) -> bool:
    match fs.read_bytes(source_path):
        Result.failure as read_failure:
            var read_error = read_failure.error
            read_error.release()
            return false
        Result.success as payload:
            var content = payload.value
            defer: content.release()
            return write_bytes_atomic(directory, destination_path, content.as_span(), mode)


## The cache root directory path.
public function cache_root_path() -> string.String:
    return cache_root()


## Delete every cached entry, returning the path of the (now-empty) cache root.
public function purge() -> Result[string.String, string.String]:
    let root = cache_root()
    if not fs.exists(root.as_str()):
        return Result[string.String, string.String].success(value = root)
    match fs.remove_tree(root.as_str()):
        Result.failure as failure:
            var msg = failure.error.message
            defer: msg.release()
            return Result[string.String, string.String].failure(error = string.String.from_str(msg.as_str()))
        Result.success:
            pass
    return Result[string.String, string.String].success(value = root)


struct CacheStatus:
    programs: ptr_uint
    binaries: ptr_uint
    objects: ptr_uint
    unit_sources: ptr_uint
    interfaces: ptr_uint
    total_bytes: ptr_uint


function count_entries_ending(dir: str, suffix: str) -> ptr_uint:
    var count: ptr_uint = 0
    match fs.list_entries(dir):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success as entries_payload:
            var entries = entries_payload.value
            defer: entries.release()
            var i: ptr_uint = 0
            while i < entries.len():
                let name = entries.get(i) else:
                    break
                if name.ends_with(suffix):
                    count += 1
                i += 1
    return count


function add_tree_size(dir: str, total: ref[ptr_uint]) -> void:
    match fs.list_entries(dir):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success as entries_payload:
            var entries = entries_payload.value
            defer: entries.release()
            var i: ptr_uint = 0
            while i < entries.len():
                let name = entries.get(i) else:
                    break
                var child = path_ops.join(dir, name)
                match fs.metadata(child.as_str()):
                    Result.success as meta_payload:
                        let meta = meta_payload.value
                        match meta.kind:
                            fs.MetadataKind.directory:
                                add_tree_size(child.as_str(), total)
                            fs.MetadataKind.file:
                                read(total) += meta.size
                            _:
                                pass
                    Result.failure as meta_failure:
                        var error = meta_failure.error
                        error.release()
                child.release()
                i += 1


## Count the flat cache entries (`<root>/<hash>/{key,binary,debug-map.json}`),
## the persistent unit-source and interface stores, and the total bytes of the
## cache tree.  `programs` counts entries with a `key` file; `binaries` counts
## entries with a `binary` file.
public function status() -> CacheStatus:
    var root = cache_root()
    defer: root.release()
    if not fs.is_directory(root.as_str()):
        return CacheStatus(
            programs = 0, binaries = 0, objects = 0, unit_sources = 0, interfaces = 0, total_bytes = 0
        )

    var total_bytes: ptr_uint = 0
    var programs: ptr_uint = 0
    var binaries: ptr_uint = 0
    var unit_sources: ptr_uint = 0
    var interfaces: ptr_uint = 0
    match fs.list_entries(root.as_str()):
        Result.failure as failure:
            var err = failure.error
            err.release()
            return CacheStatus(
                programs = 0, binaries = 0, objects = 0, unit_sources = 0, interfaces = 0, total_bytes = 0
            )
        Result.success as entries_payload:
            var entries = entries_payload.value
            defer: entries.release()
            var i: ptr_uint = 0
            while i < entries.len():
                let name = entries.get(i) else:
                    break
                var entry_path = path_ops.join(root.as_str(), name)
                match fs.metadata(entry_path.as_str()):
                    Result.success as meta_payload:
                        let meta = meta_payload.value
                        match meta.kind:
                            fs.MetadataKind.directory:
                                if name == "unit-sources":
                                    unit_sources = count_entries_ending(entry_path.as_str(), ".c")
                                else if name == "interfaces":
                                    interfaces = count_entries_ending(entry_path.as_str(), ".mti")
                                else:
                                    var key_path = path_ops.join(entry_path.as_str(), "key")
                                    if fs.is_file(key_path.as_str()):
                                        programs += 1
                                    key_path.release()
                                    var binary_path = path_ops.join(entry_path.as_str(), "binary")
                                    if fs.is_file(binary_path.as_str()):
                                        binaries += 1
                                    binary_path.release()
                                add_tree_size(entry_path.as_str(), ref_of(total_bytes))
                            fs.MetadataKind.file:
                                total_bytes += meta.size
                            _:
                                pass
                    Result.failure as meta_failure:
                        var error = meta_failure.error
                        error.release()
                entry_path.release()
                i += 1

    let object_stats = object_status()
    return CacheStatus(
        programs = programs,
        binaries = binaries,
        objects = object_stats.objects,
        unit_sources = unit_sources,
        interfaces = interfaces,
        total_bytes = total_bytes,
    )

## Object-cache entries: one `.o` plus a `.key` beside it.  The `.key` stores a
## version tag, the object content hash, and the compact material (base name
## plus source, not the multi-megabyte base blob) so an FNV collision degrades
## to a miss, never a wrong object.  The base blob itself lives once under
## `objects/bases/`.
const OBJECT_CACHE_MAX_OBJECTS: ptr_uint = 512
const OBJECT_CACHE_MAX_BYTES: ptr_uint = 536870912
const OBJECT_BASE_MAX_ENTRIES: ptr_uint = 8

public struct ObjectCacheStatus:
    objects: ptr_uint
    total_bytes: ptr_uint


struct ObjectEntry:
    path: string.String
    size: ptr_uint
    mtime: ptr_int


function objects_dir() -> string.String:
    var root = cache_root()
    defer: root.release()
    return path_ops.join(root.as_str(), "objects")


function objects_base_dir() -> string.String:
    var dir = objects_dir()
    defer: dir.release()
    return path_ops.join(dir.as_str(), "bases")


## Store the shared key material for one split build and return the name that
## per-object keys reference.  The base is written once (about 2.4 MB) instead
## of once per object.  A missing or unwritable base disables the object cache
## for the build; stale objects then miss on their base name.
public function object_base_prepare(base_key: str) -> Option[string.String]:
    var dir = objects_base_dir()
    defer: dir.release()
    match fs.create_directories(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none
        Result.success:
            pass

    var name = fnv64_hex(text.as_byte_span(base_key))
    var path = path_ops.join(dir.as_str(), name.as_str())
    defer: path.release()
    if fs.is_file(path.as_str()):
        match fs.read_text(path.as_str()):
            Result.success as payload:
                var stored = payload.value
                let same = stored.as_str().equal(base_key)
                stored.release()
                if same:
                    return Option[string.String].some(value = name)
            Result.failure as failure:
                var error = failure.error
                error.release()

    if not write_text_atomic(dir.as_str(), path.as_str(), base_key, 420):
        name.release()
        return Option[string.String].none
    return Option[string.String].some(value = name)


public function object_status() -> ObjectCacheStatus:
    var dir = objects_dir()
    defer: dir.release()
    if not fs.is_directory(dir.as_str()):
        return ObjectCacheStatus(objects = 0, total_bytes = 0)
    var count: ptr_uint = 0
    var total: ptr_uint = 0
    match fs.list_entries(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()
            var i: ptr_uint = 0
            while i < entries.len():
                let name = entries.get(i) else:
                    break
                if name.ends_with(".o"):
                    var path = path_ops.join(dir.as_str(), name)
                    match fs.metadata(path.as_str()):
                        Result.success as meta_payload:
                            let meta = meta_payload.value
                            count += 1
                            total += meta.size
                        Result.failure:
                            pass
                    path.release()
                i += 1
    return ObjectCacheStatus(objects = count, total_bytes = total)


function append_signed_decimal(target: ref[string.String], value: ptr_int) -> void:
    if value < 0:
        target.push_byte('-')
        append_decimal(target, ptr_uint<-(-value))
        return
    append_decimal(target, ptr_uint<-value)


function object_stamp(path: str) -> Option[string.String]:
    match fs.metadata(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none
        Result.success as payload:
            let meta = payload.value
            var stamp = string.String.create()
            append_decimal(ref_of(stamp), meta.size)
            stamp.push_byte(':')
            append_signed_decimal(ref_of(stamp), meta.modified_seconds)
            stamp.push_byte(':')
            append_signed_decimal(ref_of(stamp), meta.modified_nanoseconds)
            return Option[string.String].some(value = stamp)


## The cached object whose material matches `key` (the compact base name plus
## source), or none.  The stored size/mtime stamp avoids hashing unchanged
## objects on warm builds; a changed stamp falls back to the recorded content
## hash so a replaced or truncated object is still a miss.
public function object_lookup(key: str) -> Option[string.String]:
    var dir = objects_dir()
    defer: dir.release()
    var name = fnv64_hex(text.as_byte_span(key))
    defer: name.release()
    var object_name = string.String.create()
    defer: object_name.release()
    object_name.append(name.as_str())
    object_name.append(".o")
    var key_name = string.String.create()
    defer: key_name.release()
    key_name.append(name.as_str())
    key_name.append(".key")
    var object_path = path_ops.join(dir.as_str(), object_name.as_str())
    var key_path = path_ops.join(dir.as_str(), key_name.as_str())
    if not fs.is_file(object_path.as_str()) or not fs.is_file(key_path.as_str()):
        object_path.release()
        key_path.release()
        return Option[string.String].none
    match fs.read_text(key_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            object_path.release()
        Result.success as payload:
            var stored = payload.value
            var matches = false
            if stored.as_str().starts_with("v3:"):
                match stored.as_str().find_byte(10):
                    Option.some as hash_end:
                        if hash_end.value > 3:
                            let stored_hash = stored.as_str().slice(3, hash_end.value - 3)
                            let stamp_start = hash_end.value + 1
                            let remainder = stored.as_str().slice(stamp_start, stored.len - stamp_start)
                            match remainder.find_byte(10):
                                Option.some as stamp_rel:
                                    let stored_stamp = remainder.slice(0, stamp_rel.value)
                                    let stored_key = remainder.slice(
                                        stamp_rel.value + 1,
                                        remainder.len - stamp_rel.value - 1,
                                    )
                                    matches = stored_key.equal(key)
                                    if matches:
                                        var stamp_matches = false
                                        match object_stamp(object_path.as_str()):
                                            Option.some as current_stamp:
                                                stamp_matches = current_stamp.value.as_str().equal(stored_stamp)
                                                current_stamp.value.release()
                                            Option.none:
                                                pass
                                        if stamp_matches:
                                            matches = true
                                        else:
                                            match object_content_hash(object_path.as_str()):
                                                Option.some as object_hash:
                                                    matches = object_hash.value.as_str().equal(stored_hash)
                                                    object_hash.value.release()
                                                Option.none:
                                                    matches = false
                                Option.none:
                                    pass
                    Option.none:
                        pass
            stored.release()
            if matches:
                key_path.release()
                return Option[string.String].some(value = object_path)
            # A corrupt/truncated entry is a miss, and is removed so the next
            # build does not trip over it again.
            match fs.remove(object_path.as_str()):
                Result.success:
                    pass
                Result.failure:
                    pass
            match fs.remove(key_path.as_str()):
                Result.success:
                    pass
                Result.failure:
                    pass
            object_path.release()
    key_path.release()
    return Option[string.String].none


function object_content_hash(path: str) -> Option[string.String]:
    match fs.read_bytes(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none
        Result.success as payload:
            var bytes = payload.value
            let hash = fnv64_hex(bytes.as_span())
            bytes.release()
            return Option[string.String].some(value = hash)


public function object_materialize(cached_path: str, destination_path: str) -> bool:
    match fs.hardlink(cached_path, destination_path):
        Result.success:
            return true
        Result.failure as failure:
            var error = failure.error
            error.release()
    return copy_file_with_mode(cached_path, destination_path, 420)


public function object_store(key: str, object_path: str) -> void:
    var dir = objects_dir()
    defer: dir.release()
    match fs.create_directories(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return
        Result.success:
            pass
    var name = fnv64_hex(text.as_byte_span(key))
    defer: name.release()
    var object_name = string.String.create()
    defer: object_name.release()
    object_name.append(name.as_str())
    object_name.append(".o")
    var key_name = string.String.create()
    defer: key_name.release()
    key_name.append(name.as_str())
    key_name.append(".key")
    match object_lookup(key):
        Option.some as existing:
            existing.value.release()
            return
        Option.none:
            pass
    var cached_object = path_ops.join(dir.as_str(), object_name.as_str())
    defer: cached_object.release()
    if not copy_file_atomic(object_path, dir.as_str(), cached_object.as_str(), 420):
        return
    var key_path = path_ops.join(dir.as_str(), key_name.as_str())
    defer: key_path.release()
    match object_content_hash(object_path):
        Option.none:
            return
        Option.some as object_digest:
            var stamp = object_stamp(cached_object.as_str()) else:
                object_digest.value.release()
                return
            var metadata = string.String.create()
            metadata.append("v3:")
            metadata.append(object_digest.value.as_str())
            metadata.push_byte('\n')
            metadata.append(stamp.as_str())
            metadata.push_byte('\n')
            metadata.append(key)
            stamp.release()
            object_digest.value.release()
            let _stored = write_text_atomic(dir.as_str(), key_path.as_str(), metadata.as_str(), 420)
            metadata.release()
    evict_objects()


function compare_object_entries(left: ptr[ObjectEntry], right: ptr[ObjectEntry]) -> int:
    let l = unsafe: read(left).mtime
    let r = unsafe: read(right).mtime
    if l < r:
        return -1
    if l > r:
        return 1
    return 0


## Bound the object cache by count and total bytes, dropping the oldest entries
## first.  Eviction failures are ignored: the cache is only an optimization.
public function object_prune() -> void:
    evict_objects()
    evict_bases()


function evict_objects() -> void:
    var dir = objects_dir()
    defer: dir.release()
    var entries = vec.Vec[ObjectEntry].create()
    match fs.list_entries(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return
        Result.success as payload:
            var names = payload.value
            defer: names.release()
            var i: ptr_uint = 0
            while i < names.len():
                let name = names.get(i) else:
                    break
                if name.ends_with(".o"):
                    var path = path_ops.join(dir.as_str(), name)
                    match fs.metadata(path.as_str()):
                        Result.success as meta_payload:
                            let meta = meta_payload.value
                            var key_size: ptr_uint = 0
                            var side_key = string.String.create()
                            side_key.append(path.as_str().slice(0, path.len - 2))
                            side_key.append(".key")
                            match fs.metadata(side_key.as_str()):
                                Result.success as key_meta_payload:
                                    let key_meta = key_meta_payload.value
                                    key_size = key_meta.size
                                Result.failure:
                                    pass
                            side_key.release()
                            entries.push(ObjectEntry(
                                path = path,
                                size = meta.size + key_size,
                                mtime = meta.modified_seconds,
                            ))
                        Result.failure:
                            path.release()
                i += 1
    # Newest first: keep entries until either bound is reached, then delete the
    # rest (and their key sidecars).
    entries.sort_by(compare_object_entries)
    var kept: ptr_uint = 0
    var kept_bytes: ptr_uint = 0
    var idx = entries.len()
    while idx > 0:
        idx -= 1
        let entry_ptr = entries.get(idx) else:
            break
        let entry = unsafe: read(entry_ptr)
        let fits = kept < OBJECT_CACHE_MAX_OBJECTS and kept_bytes + entry.size <= OBJECT_CACHE_MAX_BYTES
        if fits:
            kept += 1
            kept_bytes += entry.size
        else:
            match fs.remove(entry.path.as_str()):
                Result.success:
                    pass
                Result.failure:
                    pass
            var key_path = string.String.create()
            if entry.path.len >= 2:
                key_path.append(entry.path.as_str().slice(0, entry.path.len - 2))
            key_path.append(".key")
            match fs.remove(key_path.as_str()):
                Result.success:
                    pass
                Result.failure:
                    pass
            key_path.release()
    var rel: ptr_uint = 0
    while rel < entries.len():
        let entry_ptr = entries.get(rel) else:
            break
        unsafe: read(entry_ptr).path.release()
        rel += 1
    entries.release()


## Keep only the newest base blobs.  A split build writes one base per distinct
## toolchain/layout identity; objects whose base is evicted miss and recompile
## rather than return a wrong object.
function evict_bases() -> void:
    var dir = objects_base_dir()
    defer: dir.release()
    if not fs.is_directory(dir.as_str()):
        return

    var entries = vec.Vec[ObjectEntry].create()
    defer:
        var rel: ptr_uint = 0
        while rel < entries.len():
            let entry_ptr = entries.get(rel) else:
                break
            unsafe: read(entry_ptr).path.release()
            rel += 1
        entries.release()

    match fs.list_entries(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return
        Result.success as payload:
            var names = payload.value
            defer: names.release()
            var i: ptr_uint = 0
            while i < names.len():
                let name = names.get(i) else:
                    break
                var path = path_ops.join(dir.as_str(), name)
                match fs.metadata(path.as_str()):
                    Result.success as meta_payload:
                        let meta = meta_payload.value
                        entries.push(ObjectEntry(
                            path = path,
                            size = meta.size,
                            mtime = meta.modified_seconds,
                        ))
                    Result.failure as meta_failure:
                        var meta_error = meta_failure.error
                        meta_error.release()
                        path.release()
                i += 1

    entries.sort_by(compare_object_entries)
    var idx = entries.len()
    var kept: ptr_uint = 0
    while idx > 0:
        idx -= 1
        let entry_ptr = entries.get(idx) else:
            break
        let entry = unsafe: read(entry_ptr)
        if kept < OBJECT_BASE_MAX_ENTRIES:
            kept += 1
        else:
            match fs.remove(entry.path.as_str()):
                Result.success:
                    pass
                Result.failure:
                    pass

# =============================================================================
#  Persistent per-module generated unit-source cache
# =============================================================================

## Cached generated C source for one module/unit key plus its metadata block
## (newline-delimited `symbols=<name>` records and `parallel=0|1`).
public struct CachedUnitSource:
    source: string.String
    metadata: string.String


function unit_sources_dir() -> string.String:
    var root = cache_root()
    defer: root.release()
    return path_ops.join(root.as_str(), "unit-sources")


function unit_source_entry_base(key: str) -> string.String:
    return fnv64_hex(text.as_byte_span(key))


## Look up a compiled module-unit source keyed by the exact unit context key.
## Returns none when any file is absent, the stored key differs, or the source
## content hash no longer matches the metadata header.
public function unit_source_lookup(key: str) -> Option[CachedUnitSource]:
    var dir = unit_sources_dir()
    defer: dir.release()
    var name = unit_source_entry_base(key)
    defer: name.release()
    var source_name = string.String.create()
    defer: source_name.release()
    source_name.append(name.as_str())
    source_name.append(".c")
    var key_name = string.String.create()
    defer: key_name.release()
    key_name.append(name.as_str())
    key_name.append(".key")
    var meta_name = string.String.create()
    defer: meta_name.release()
    meta_name.append(name.as_str())
    meta_name.append(".meta")
    var source_path = path_ops.join(dir.as_str(), source_name.as_str())
    var key_path = path_ops.join(dir.as_str(), key_name.as_str())
    var meta_path = path_ops.join(dir.as_str(), meta_name.as_str())
    if (
        not fs.is_file(source_path.as_str())
        or not fs.is_file(key_path.as_str())
        or not fs.is_file(meta_path.as_str())
    ):
        source_path.release()
        key_path.release()
        meta_path.release()
        return Option[CachedUnitSource].none
    match fs.read_text(key_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            source_path.release()
            key_path.release()
            meta_path.release()
            return Option[CachedUnitSource].none
        Result.success as key_payload:
            var stored_key = key_payload.value
            let key_matches = stored_key.as_str().equal(key)
            stored_key.release()
            if not key_matches:
                source_path.release()
                key_path.release()
                meta_path.release()
                return Option[CachedUnitSource].none
    var metadata = string.String.create()
    match fs.read_text(meta_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            source_path.release()
            key_path.release()
            meta_path.release()
            metadata.release()
            return Option[CachedUnitSource].none
        Result.success as meta_payload:
            metadata.release()
            metadata = meta_payload.value
    # Verify the source content hash recorded in the first metadata line.
    var stored_hash = string.String.create()
    var newline = metadata.as_str().find_byte(10)
    match newline:
        Option.some as nl:
            if metadata.as_str().starts_with("v1:") and nl.value > 3:
                stored_hash.append(metadata.as_str().slice(3, nl.value - 3))
        Option.none:
            pass
    match fs.read_text(source_path.as_str()):
        Result.success as text_payload:
            var source_text = text_payload.value
            var actual_hash = fnv64_hex(text.as_byte_span(source_text.as_str()))
            let hash_ok = stored_hash.as_str().equal(actual_hash.as_str())
            actual_hash.release()
            stored_hash.release()
            if hash_ok:
                source_path.release()
                key_path.release()
                meta_path.release()
                # Strip the leading `v1:<hash>\n` header from metadata.
                var body = string.String.create()
                match newline:
                    Option.some as nl2:
                        if nl2.value + 1 < metadata.len:
                            body.append(metadata.as_str().slice(nl2.value + 1, metadata.len - nl2.value - 1))
                    Option.none:
                        pass
                metadata.release()
                return Option[CachedUnitSource].some(value = CachedUnitSource(
                    source = source_text,
                    metadata = body,
                ))
            source_text.release()
        Result.failure as failure:
            var error = failure.error
            error.release()
            stored_hash.release()
    source_path.release()
    key_path.release()
    meta_path.release()
    metadata.release()
    return Option[CachedUnitSource].none


## Store one module unit's generated C source and metadata under `key`.
## Failures are ignored: the cache is an optimization only.
public function unit_source_store(key: str, source: str, metadata: str) -> void:
    var dir = unit_sources_dir()
    defer: dir.release()
    match fs.create_directories(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return
        Result.success:
            pass
    var name = unit_source_entry_base(key)
    defer: name.release()
    var source_name = string.String.create()
    defer: source_name.release()
    source_name.append(name.as_str())
    source_name.append(".c")
    var key_name = string.String.create()
    defer: key_name.release()
    key_name.append(name.as_str())
    key_name.append(".key")
    var meta_name = string.String.create()
    defer: meta_name.release()
    meta_name.append(name.as_str())
    meta_name.append(".meta")
    var source_path = path_ops.join(dir.as_str(), source_name.as_str())
    defer: source_path.release()
    var key_path = path_ops.join(dir.as_str(), key_name.as_str())
    defer: key_path.release()
    var meta_path = path_ops.join(dir.as_str(), meta_name.as_str())
    defer: meta_path.release()

    var source_hash = fnv64_hex(text.as_byte_span(source))
    defer: source_hash.release()
    var meta_full = string.String.create()
    defer: meta_full.release()
    meta_full.append("v1:")
    meta_full.append(source_hash.as_str())
    meta_full.push_byte('\n')
    meta_full.append(metadata)

    if not write_text_atomic(dir.as_str(), source_path.as_str(), source, 420):
        return
    if not write_text_atomic(dir.as_str(), key_path.as_str(), key, 420):
        return
    let _stored_meta = write_text_atomic(dir.as_str(), meta_path.as_str(), meta_full.as_str(), 420)
