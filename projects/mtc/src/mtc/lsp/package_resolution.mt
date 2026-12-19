## LSP package-dependency resolution.
##
## Resolves the dependency source roots declared by the nearest `package.toml`
## (using `package.lock` according to `milkTea.lsp.dependencyResolution`) so
## imports from dependency namespaces — e.g. `import teaengine.game_api` — are
## visible to diagnostics, hover, definitions, completion and the workspace
## index.

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.packages.graph as graph
import mtc.packages.lock as package_lock
import mtc.packages.manifest as manifest
import mtc.packages.source as pkg_source


struct FileStamp:
    exists: bool
    seconds: ptr_int
    nanos: ptr_int

public struct PackageStamps:
    manifest_exists: bool
    manifest_seconds: ptr_int
    manifest_nanos: ptr_int
    lock_exists: bool
    lock_seconds: ptr_int
    lock_nanos: ptr_int

public struct PackageResolutionResult:
    roots: vec.Vec[string.String]
    error_text: string.String
    has_error: bool

public struct PackageRootsEntry:
    package_root: string.String
    mode: string.String
    roots: vec.Vec[string.String]
    error_text: string.String
    has_error: bool
    stamps: PackageStamps

public struct PackageRootsCache:
    entries: vec.Vec[PackageRootsEntry]


function read_stamp(path: str) -> FileStamp:
    match fs.metadata(path):
        Result.success as payload:
            let metadata = payload.value
            return FileStamp(
                exists = true,
                seconds = metadata.modified_seconds,
                nanos = metadata.modified_nanoseconds,
            )
        Result.failure as failure:
            var error = failure.error
            error.release()
            return FileStamp(exists = false, seconds = 0, nanos = 0)


function stamps_for(package_root: str) -> PackageStamps:
    var manifest_path = path_ops.join(package_root, "package.toml")
    defer: manifest_path.release()
    var lock_path = path_ops.join(package_root, "package.lock")
    defer: lock_path.release()
    let manifest_stamp = read_stamp(manifest_path.as_str())
    let lock_stamp = read_stamp(lock_path.as_str())
    return PackageStamps(
        manifest_exists = manifest_stamp.exists,
        manifest_seconds = manifest_stamp.seconds,
        manifest_nanos = manifest_stamp.nanos,
        lock_exists = lock_stamp.exists,
        lock_seconds = lock_stamp.seconds,
        lock_nanos = lock_stamp.nanos,
    )


function stamps_match(left: PackageStamps, right: PackageStamps) -> bool:
    return left.manifest_exists == right.manifest_exists and
        left.manifest_seconds == right.manifest_seconds and
        left.manifest_nanos == right.manifest_nanos and
        left.lock_exists == right.lock_exists and
        left.lock_seconds == right.lock_seconds and
        left.lock_nanos == right.lock_nanos


public function normalize_mode(mode_label: str) -> str:
    if mode_label.equal("live") or mode_label.equal("locked") or
        mode_label.equal("frozen") or mode_label.equal("auto"):
        return mode_label
    return "auto"


public function package_root_for_path(path: str) -> Option[string.String]:
    match manifest.resolve_manifest_path(path):
        Result.success as payload:
            var location = payload.value
            location.manifest_path.release()
            return Option[string.String].some(value = location.root_dir)
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none


## Resolve dependency source roots for `package_root` under `mode_label`.
## `live` resolves local path dependencies through live manifests;
## `locked` uses `package.lock` when present; `frozen` requires a current
## lockfile; `auto` uses the lockfile when current and otherwise falls back to
## live manifests.  Cache-backed dependencies resolve from the existing source
## cache only (the LSP never fetches).
public function resolve_dependency_roots(
    package_root: str,
    mode_label: str,
) -> PackageResolutionResult:
    let mode = normalize_mode(mode_label)
    var use_locked = false
    if mode.equal("frozen"):
        match package_lock.ensure_current(package_root, true):
            Result.failure as failure:
                return PackageResolutionResult(
                    roots = vec.Vec[string.String].create(),
                    error_text = failure.error,
                    has_error = true,
                )
            Result.success:
                use_locked = true
    else if mode.equal("locked"):
        var lock_path = path_ops.join(package_root, "package.lock")
        use_locked = fs.is_file(lock_path.as_str())
        lock_path.release()
    else if mode.equal("auto"):
        match package_lock.ensure_current(package_root, true):
            Result.failure as failure:
                var ignored = failure.error
                ignored.release()
            Result.success:
                use_locked = true

    var resolver = pkg_source.create_resolver(pkg_source.ResolutionMode.reject)
    defer: resolver.release()
    var loaded_result: Result[graph.PackageGraph, string.String]
    if use_locked:
        loaded_result = package_lock.load_graph(package_root, ref_of(resolver))
    else:
        loaded_result = graph.load(package_root, ref_of(resolver))
    match loaded_result:
        Result.failure as failure:
            return PackageResolutionResult(
                roots = vec.Vec[string.String].create(),
                error_text = failure.error,
                has_error = true,
            )
        Result.success as payload:
            var loaded = payload.value
            defer: loaded.release()
            let roots = graph.source_roots(ref_of(loaded))
            return PackageResolutionResult(
                roots = roots,
                error_text = string.String.create(),
                has_error = false,
            )


function release_paths(paths: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < paths.len():
        let entry = paths.get(index) else:
            break
        unsafe: read(entry).release()
        index += 1
    paths.release()


function release_entry_ptr(entry_ptr: ptr[PackageRootsEntry]) -> void:
    unsafe:
        read(entry_ptr).package_root.release()
        read(entry_ptr).mode.release()
        read(entry_ptr).error_text.release()
        var roots = read(entry_ptr).roots
        release_paths(ref_of(roots))


public function create_cache() -> PackageRootsCache:
    return PackageRootsCache(entries = vec.Vec[PackageRootsEntry].create())


public function clear_cache(cache: ref[PackageRootsCache]) -> void:
    var index: ptr_uint = 0
    while index < cache.entries.len():
        let entry_ptr = cache.entries.get(index) else:
            break
        index += 1
        release_entry_ptr(entry_ptr)
    cache.entries.clear()


public function release_cache(cache: ref[PackageRootsCache]) -> void:
    clear_cache(cache)
    cache.entries.release()


function ensure_entry(
    cache: ref[PackageRootsCache],
    package_root: str,
    mode_label: str,
) -> ptr[PackageRootsEntry]?:
    let mode = normalize_mode(mode_label)
    let current_stamps = stamps_for(package_root)
    var existing_index: Option[ptr_uint] = Option[ptr_uint].none
    var index: ptr_uint = 0
    while index < cache.entries.len():
        let entry_ptr = cache.entries.get(index) else:
            break
        let matches = unsafe: read(entry_ptr).package_root.as_str().equal(package_root) and
            read(entry_ptr).mode.as_str().equal(mode)
        if matches:
            existing_index = Option[ptr_uint].some(value = index)
            break
        index += 1

    match existing_index:
        Option.some as index_payload:
            let entry_ptr = cache.entries.get(index_payload.value) else:
                return null
            let same = unsafe: stamps_match(read(entry_ptr).stamps, current_stamps)
            if same:
                return entry_ptr
            release_entry_ptr(entry_ptr)
            let resolution = resolve_dependency_roots(package_root, mode)
            let replacement = PackageRootsEntry(
                package_root = string.String.from_str(package_root),
                mode = string.String.from_str(mode),
                roots = resolution.roots,
                error_text = resolution.error_text,
                has_error = resolution.has_error,
                stamps = current_stamps,
            )
            unsafe: read(entry_ptr) = replacement
            return entry_ptr
        Option.none:
            let resolution = resolve_dependency_roots(package_root, mode)
            let entry = PackageRootsEntry(
                package_root = string.String.from_str(package_root),
                mode = string.String.from_str(mode),
                roots = resolution.roots,
                error_text = resolution.error_text,
                has_error = resolution.has_error,
                stamps = current_stamps,
            )
            cache.entries.push(entry)
            if cache.entries.len() == 0:
                return null
            return cache.entries.get(cache.entries.len() - 1z)


public function entry_for_path(
    cache: ref[PackageRootsCache],
    path: str,
    mode_label: str,
) -> Option[ptr[PackageRootsEntry]]:
    let root_opt = package_root_for_path(path)
    var package_root = root_opt else:
        return Option[ptr[PackageRootsEntry]].none()
    defer: package_root.release()
    let entry_ptr = ensure_entry(cache, package_root.as_str(), mode_label) else:
        return Option[ptr[PackageRootsEntry]].none()
    return Option[ptr[PackageRootsEntry]].some(value = entry_ptr)
