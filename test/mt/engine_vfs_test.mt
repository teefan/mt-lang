import std.asset_pack as asset_pack
import std.engine.vfs as vfs_mod
import std.fs as fs
import std.path as path_ops
import std.str as text_ops
import std.string as string
import std.vec as vec


function cleanup_dir(dir: ref[string.String]) -> void:
    match fs.remove_tree(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    dir.release()


function create_temp_dir(prefix: str) -> string.String:
    match fs.create_temporary_directory_in_system_temp(prefix):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "create temporary directory")
            return string.String.create()
        Result.success as payload:
            return payload.value


function ensure_directory(path: ref[string.String]) -> void:
    match fs.create_directories(path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "create directory")
        Result.success:
            pass


function write_text_file(path: str, content: str) -> bool:
    match fs.write_text(path, content):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success:
            return true


function release_sources(sources: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < sources.len():
        let source = sources.get(index) else:
            break
        unsafe:
            read(source).release()
        index += 1
    sources.release()


function expect_normalized(input_path: str, expected: str) -> void:
    match vfs_mod.normalize_virtual_path(input_path):
        Result.success as payload:
            var normalized = payload.value
            expect(normalized.as_str().equal(expected), input_path)
            normalized.release()
        Result.failure:
            expect(false, input_path)


function expect_invalid_path(input_path: str) -> void:
    match vfs_mod.normalize_virtual_path(input_path):
        Result.success as payload:
            var normalized = payload.value
            normalized.release()
            expect(false, input_path)
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.invalid_path)


function expect_text(vfs: ref[vfs_mod.Vfs], path: str, expected: str) -> void:
    match vfs.read_text(path):
        Result.success as payload:
            var text = payload.value
            expect(text.as_str().equal(expected), path)
            text.release()
        Result.failure:
            expect(false, path)


function expect_read_error(vfs: ref[vfs_mod.Vfs], path: str, expected: vfs_mod.Error) -> void:
    match vfs.read_bytes(path):
        Result.success as payload:
            var data = payload.value
            data.release()
            expect(false, path)
        Result.failure as failure:
            expect(failure.error == expected, path)


@[test]
function test_vfs_normalizes_virtual_paths() -> void:
    expect_normalized("assets://sprites//hero.png", "assets://sprites/hero.png")
    expect_normalized("assets://sprites/../ui/./icon.png", "assets://ui/icon.png")
    expect_normalized("assets://", "assets://")
    expect_normalized("/sprites//hero.png", "/sprites/hero.png")
    expect_normalized("/a/b/../c", "/a/c")
    expect_normalized("sprites/ui/icon.png", "/sprites/ui/icon.png")
    expect_normalized("/", "/")
    expect_normalized("/sprites\\ui\\icon.png", "/sprites/ui/icon.png")

    expect_invalid_path("")
    expect_invalid_path("../outside.png")
    expect_invalid_path("assets://../outside.png")
    expect_invalid_path("/a/../../outside.png")


@[test]
function test_vfs_directory_mount_and_nested_mount() -> void:
    var root = create_temp_dir("mtc_vfs_dir_")
    defer: cleanup_dir(ref_of(root))
    var sub = path_ops.join(root.as_str(), "sub")
    defer: sub.release()
    ensure_directory(ref_of(sub))
    var hello = path_ops.join(root.as_str(), "hello.txt")
    defer: hello.release()
    var nested = path_ops.join(sub.as_str(), "nested.txt")
    defer: nested.release()
    var sub_hello = path_ops.join(sub.as_str(), "hello.txt")
    defer: sub_hello.release()
    expect(write_text_file(hello.as_str(), "hello directory"))
    expect(write_text_file(nested.as_str(), "nested file"))
    expect(write_text_file(sub_hello.as_str(), "outer sub hello"))

    var vfs = vfs_mod.Vfs.create()
    defer: vfs.release()
    let root_handle = vfs.mount_directory("assets://", root.as_str()).unwrap()
    expect(root_handle.is_valid())
    expect_eq(vfs.mount_count(), 1)

    expect_text(ref_of(vfs), "assets://hello.txt", "hello directory")
    expect_text(ref_of(vfs), "assets://sub/../hello.txt", "hello directory")
    expect_text(ref_of(vfs), "assets://sub/nested.txt", "nested file")
    expect(vfs.exists("assets://hello.txt"))
    expect(vfs.exists("assets://sub"))
    expect(not vfs.exists("assets://missing.txt"))

    match vfs.stat("assets://hello.txt"):
        Result.success as payload:
            expect(payload.value.kind == vfs_mod.EntryKind.file)
            expect_eq(payload.value.size, 15)
            expect(payload.value.modified_seconds > 0)
        Result.failure:
            expect(false, "stat file")
    match vfs.stat("assets://sub"):
        Result.success as payload:
            expect(payload.value.kind == vfs_mod.EntryKind.directory)
        Result.failure:
            expect(false, "stat directory")

    expect_read_error(ref_of(vfs), "assets://sub", vfs_mod.Error.is_directory)
    expect_read_error(ref_of(vfs), "assets://missing.txt", vfs_mod.Error.not_found)
    expect_read_error(ref_of(vfs), "assets://../escape.txt", vfs_mod.Error.invalid_path)

    match vfs.mount_directory("assets://", root.as_str()):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.already_mounted)
        Result.success:
            expect(false, "duplicate mount")
    match vfs.mount_directory("/invalid", hello.as_str()):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.not_directory)
        Result.success:
            expect(false, "file as directory mount")
    match vfs.mount_directory("/missing", "/no/such/vfs/root"):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.invalid_mount)
        Result.success:
            expect(false, "missing root mount")

    var nested_root = create_temp_dir("mtc_vfs_nested_")
    defer: cleanup_dir(ref_of(nested_root))
    var nested_hello = path_ops.join(nested_root.as_str(), "hello.txt")
    defer: nested_hello.release()
    expect(write_text_file(nested_hello.as_str(), "shadow sub hello"))
    let nested_handle = vfs.mount_directory("assets://sub", nested_root.as_str()).unwrap()
    expect(nested_handle.is_valid())
    expect_eq(vfs.mount_count(), 2)
    expect_text(ref_of(vfs), "assets://sub/hello.txt", "shadow sub hello")
    expect_text(ref_of(vfs), "assets://hello.txt", "hello directory")

    expect(vfs.unmount(nested_handle))
    expect(not vfs.unmount(nested_handle))
    expect_eq(vfs.mount_count(), 1)
    expect_text(ref_of(vfs), "assets://sub/hello.txt", "outer sub hello")
    expect(vfs.unmount(root_handle))
    expect_eq(vfs.mount_count(), 0)
    expect_read_error(ref_of(vfs), "assets://hello.txt", vfs_mod.Error.not_found)


@[test]
function test_vfs_memory_blob_mount() -> void:
    var vfs = vfs_mod.Vfs.create()
    defer: vfs.release()
    let greeting_bytes = array[ubyte, 5](104ub, 101ub, 108ub, 108ub, 111ub)
    let handle = vfs.mount_memory("assets://greeting.txt", greeting_bytes.as_span()).unwrap()
    expect(handle.is_valid())
    expect_text(ref_of(vfs), "assets://greeting.txt", "hello")
    match vfs.read_bytes("assets://greeting.txt"):
        Result.success as payload:
            var data = payload.value
            let bytes_span = data.as_span()
            expect_eq(bytes_span.len, 5)
            expect_eq(bytes_span[0], 104ub)
            expect_eq(bytes_span[4], 111ub)
            data.release()
        Result.failure:
            expect(false, "memory read")
    match vfs.stat("assets://greeting.txt"):
        Result.success as payload:
            expect(payload.value.kind == vfs_mod.EntryKind.file)
            expect_eq(payload.value.size, 5)
        Result.failure:
            expect(false, "memory stat")
    expect(not vfs.exists("assets://greeting.txt/sub"))
    expect_read_error(ref_of(vfs), "assets://greeting.txt/sub", vfs_mod.Error.not_found)

    let binary_bytes = array[ubyte, 2](255ub, 0ub)
    let binary_handle = vfs.mount_memory("assets://binary.bin", binary_bytes.as_span()).unwrap()
    expect(binary_handle.is_valid())
    match vfs.read_text("assets://binary.bin"):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.invalid_utf8)
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "binary blob should not decode as UTF-8")

    match vfs.mount_memory("assets://greeting.txt", greeting_bytes.as_span()):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.already_mounted)
        Result.success:
            expect(false, "duplicate memory mount")

    expect(vfs.unmount(handle))
    expect(not vfs.exists("assets://greeting.txt"))
    expect(vfs.unmount(binary_handle))
    expect_eq(vfs.mount_count(), 0)


@[test]
function test_vfs_mtap_archive_mount() -> void:
    var root = create_temp_dir("mtc_vfs_pack_")
    defer: cleanup_dir(ref_of(root))
    var assets = path_ops.join(root.as_str(), "assets")
    defer: assets.release()
    ensure_directory(ref_of(assets))
    var hello = path_ops.join(assets.as_str(), "hello.txt")
    defer: hello.release()
    var nested = path_ops.join(assets.as_str(), "nested.txt")
    defer: nested.release()
    expect(write_text_file(hello.as_str(), "hello pack"))
    expect(write_text_file(nested.as_str(), "nested pack"))

    var sources = vec.Vec[string.String].create()
    defer: release_sources(ref_of(sources))
    sources.push(string.String.from_str(assets.as_str()))
    var pack_path = path_ops.join(root.as_str(), "assets.mtpack")
    defer: pack_path.release()
    expect(asset_pack.write(pack_path.as_str(), sources.as_span()).unwrap())

    var vfs = vfs_mod.Vfs.create()
    defer: vfs.release()
    let handle = vfs.mount_archive("game://", pack_path.as_str()).unwrap()
    expect(handle.is_valid())
    expect_text(ref_of(vfs), "game://assets/hello.txt", "hello pack")
    expect_text(ref_of(vfs), "game://assets/../assets/nested.txt", "nested pack")
    expect(vfs.exists("game://assets/hello.txt"))
    expect(not vfs.exists("game://assets/missing.txt"))
    match vfs.stat("game://assets/nested.txt"):
        Result.success as payload:
            expect(payload.value.kind == vfs_mod.EntryKind.file)
            expect_eq(payload.value.size, 11)
        Result.failure:
            expect(false, "archive stat")
    expect_read_error(ref_of(vfs), "game://assets/missing.txt", vfs_mod.Error.not_found)

    match vfs.mount_archive("bad://", "/no/such/archive.mtpack"):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.invalid_archive)
        Result.success:
            expect(false, "missing archive should fail")
    expect(vfs.unmount(handle))
    expect_eq(vfs.mount_count(), 0)
    expect_read_error(ref_of(vfs), "game://assets/hello.txt", vfs_mod.Error.not_found)
