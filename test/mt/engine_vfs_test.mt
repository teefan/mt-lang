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


function listing_has(listing: ref[vfs_mod.DirectoryListing], name: str) -> bool:
    var index: ptr_uint = 0
    while index < listing.len():
        match listing.get(index):
            Option.some as payload:
                if payload.value.equal(name):
                    return true
            Option.none:
                pass
        index += 1
    return false


function expect_listing(vfs: ref[vfs_mod.Vfs], path: str, names: const_span[str]) -> void:
    match vfs.list_directory(path):
        Result.success as payload:
            var listing = payload.value
            defer: listing.release()
            expect(listing.len() >= names.len, path)
            var index: ptr_uint = 0
            while index < names.len:
                expect(listing_has(ref_of(listing), names[index]), names[index])
                index += 1
        Result.failure:
            expect(false, path)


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

    expect_listing(ref_of(vfs), "assets://", ("hello.txt", "sub"))
    expect_listing(ref_of(vfs), "assets://sub", ("hello.txt", "nested.txt"))
    match vfs.list_directory("assets://hello.txt"):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.not_directory)
        Result.success:
            expect(false, "file listing should fail")
    match vfs.list_directory("assets://missing"):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.not_found)
        Result.success:
            expect(false, "missing listing should fail")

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
    expect_listing(ref_of(vfs), "game://", ("assets",))
    expect_listing(ref_of(vfs), "game://assets", ("hello.txt", "nested.txt"))
    expect_read_error(ref_of(vfs), "game://assets/missing.txt", vfs_mod.Error.not_found)

    match vfs.mount_archive("bad://", "/no/such/archive.mtpack"):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.invalid_archive)
        Result.success:
            expect(false, "missing archive should fail")
    expect(vfs.unmount(handle))
    expect_eq(vfs.mount_count(), 0)
    expect_read_error(ref_of(vfs), "game://assets/hello.txt", vfs_mod.Error.not_found)


function zip_push_u16(archive: ref[vec.Vec[ubyte]], value: uint) -> void:
    archive.push(ubyte<-(value & 0xFFu))
    archive.push(ubyte<-((value >> 8) & 0xFFu))


function zip_push_u32(archive: ref[vec.Vec[ubyte]], value: uint) -> void:
    archive.push(ubyte<-(value & 0xFFu))
    archive.push(ubyte<-((value >> 8) & 0xFFu))
    archive.push(ubyte<-((value >> 16) & 0xFFu))
    archive.push(ubyte<-((value >> 24) & 0xFFu))


function zip_push_str(archive: ref[vec.Vec[ubyte]], text: str) -> void:
    var index: ptr_uint = 0
    while index < text.len:
        archive.push(text.byte_at(index))
        index += 1


function zip_append_entry(
    archive: ref[vec.Vec[ubyte]],
    name: str,
    method: uint,
    payload: const_span[ubyte],
    uncompressed_size: uint,
) -> uint:
    let local_offset = uint<-archive.len()
    zip_push_u32(archive, 0x04034b50u)
    zip_push_u16(archive, 20u)
    zip_push_u16(archive, 0u)
    zip_push_u16(archive, method)
    zip_push_u16(archive, 0u)
    zip_push_u16(archive, 0u)
    zip_push_u32(archive, 0u)
    zip_push_u32(archive, uint<-payload.len)
    zip_push_u32(archive, uncompressed_size)
    zip_push_u16(archive, uint<-name.len)
    zip_push_u16(archive, 0u)
    zip_push_str(archive, name)
    archive.append_span(payload)
    return local_offset


function zip_push_central(
    archive: ref[vec.Vec[ubyte]],
    name: str,
    method: uint,
    compressed_size: uint,
    uncompressed_size: uint,
    local_offset: uint,
) -> void:
    zip_push_u32(archive, 0x02014b50u)
    zip_push_u16(archive, 20u)
    zip_push_u16(archive, 20u)
    zip_push_u16(archive, 0u)
    zip_push_u16(archive, method)
    zip_push_u16(archive, 0u)
    zip_push_u16(archive, 0u)
    zip_push_u32(archive, 0u)
    zip_push_u32(archive, compressed_size)
    zip_push_u32(archive, uncompressed_size)
    zip_push_u16(archive, uint<-name.len)
    zip_push_u16(archive, 0u)
    zip_push_u16(archive, 0u)
    zip_push_u16(archive, 0u)
    zip_push_u16(archive, 0u)
    zip_push_u32(archive, 0u)
    zip_push_u32(archive, local_offset)
    zip_push_str(archive, name)


function write_zip_fixture(path: str) -> bool:
    let stored_name = "zipdir/hello.txt"
    let stored_text = "zip stored"
    let deflated_name = "deflated.txt"
    let deflated_payload = array[ubyte, 13](
        171ub,
        202ub,
        44ub,
        80ub,
        72ub,
        73ub,
        77ub,
        203ub,
        73ub,
        44ub,
        73ub,
        5ub,
        0ub,
    )
    var archive = vec.Vec[ubyte].create()
    defer: archive.release()
    let stored_offset = zip_append_entry(
        ref_of(archive),
        stored_name,
        0u,
        text_ops.as_byte_span(stored_text),
        uint<-stored_text.len,
    )
    let deflated_offset = zip_append_entry(
        ref_of(archive),
        deflated_name,
        8u,
        deflated_payload.as_span(),
        11u,
    )
    let central_offset = uint<-archive.len()
    zip_push_central(
        ref_of(archive),
        stored_name,
        0u,
        uint<-stored_text.len,
        uint<-stored_text.len,
        stored_offset,
    )
    zip_push_central(
        ref_of(archive),
        deflated_name,
        8u,
        13u,
        11u,
        deflated_offset,
    )
    let central_size = uint<-archive.len() - central_offset
    zip_push_u32(ref_of(archive), 0x06054b50u)
    zip_push_u16(ref_of(archive), 0u)
    zip_push_u16(ref_of(archive), 0u)
    zip_push_u16(ref_of(archive), 2u)
    zip_push_u16(ref_of(archive), 2u)
    zip_push_u32(ref_of(archive), central_size)
    zip_push_u32(ref_of(archive), central_offset)
    zip_push_u16(ref_of(archive), 0u)
    match fs.write_bytes(path, archive.as_span()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success:
            return true


@[test]
function test_vfs_zip_archive_mount() -> void:
    var root = create_temp_dir("mtc_vfs_zip_")
    defer: cleanup_dir(ref_of(root))
    var zip_path = path_ops.join(root.as_str(), "archive.zip")
    defer: zip_path.release()
    expect(write_zip_fixture(zip_path.as_str()), "write zip fixture")

    var vfs = vfs_mod.Vfs.create()
    defer: vfs.release()
    let handle = vfs.mount_zip("zip://", zip_path.as_str()).unwrap()
    expect(handle.is_valid())
    expect_text(ref_of(vfs), "zip://zipdir/hello.txt", "zip stored")
    expect_text(ref_of(vfs), "zip://deflated.txt", "zip deflate")
    expect(vfs.exists("zip://zipdir/hello.txt"))
    expect(vfs.exists("zip://zipdir"))
    expect(not vfs.exists("zip://missing.txt"))
    match vfs.stat("zip://deflated.txt"):
        Result.success as payload:
            expect(payload.value.kind == vfs_mod.EntryKind.file)
            expect_eq(payload.value.size, 11)
        Result.failure:
            expect(false, "zip file stat")
    match vfs.stat("zip://zipdir"):
        Result.success as payload:
            expect(payload.value.kind == vfs_mod.EntryKind.directory)
        Result.failure:
            expect(false, "zip directory stat")
    expect_listing(ref_of(vfs), "zip://", ("deflated.txt", "zipdir"))
    expect_listing(ref_of(vfs), "zip://zipdir", ("hello.txt",))
    expect_read_error(ref_of(vfs), "zip://zipdir", vfs_mod.Error.is_directory)
    expect_read_error(ref_of(vfs), "zip://missing.txt", vfs_mod.Error.not_found)

    match vfs.mount_zip("zip://", zip_path.as_str()):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.already_mounted)
        Result.success:
            expect(false, "duplicate zip mount")

    var bad_path = path_ops.join(root.as_str(), "bad.zip")
    defer: bad_path.release()
    let garbage = array[ubyte, 8](1ub, 2ub, 3ub, 4ub, 5ub, 6ub, 7ub, 8ub)
    match fs.write_bytes(bad_path.as_str(), garbage.as_span()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "write invalid zip")
    match vfs.mount_zip("badzip://", bad_path.as_str()):
        Result.failure as failure:
            expect(failure.error == vfs_mod.Error.invalid_archive)
        Result.success:
            expect(false, "invalid zip should fail")

    expect(vfs.unmount(handle))
    expect_eq(vfs.mount_count(), 0)
    expect_read_error(ref_of(vfs), "zip://deflated.txt", vfs_mod.Error.not_found)


@[test]
function test_vfs_resolve_os_path() -> void:
    var root = create_temp_dir("mtc_vfs_resolve_")
    defer: cleanup_dir(ref_of(root))
    var hello = path_ops.join(root.as_str(), "hello.txt")
    defer: hello.release()
    expect(write_text_file(hello.as_str(), "resolve me"))
    var vfs = vfs_mod.Vfs.create()
    defer: vfs.release()
    let handle = vfs.mount_directory("assets://", root.as_str()).unwrap()
    match vfs.resolve_os_path("assets://hello.txt"):
        Option.some as payload:
            var resolved = payload.value
            expect(resolved.as_str().equal(hello.as_str()))
            resolved.release()
        Option.none:
            expect(false, "resolve directory path")
    match vfs.resolve_os_path("assets://missing.txt"):
        Option.some as payload:
            var resolved = payload.value
            resolved.release()
        Option.none:
            pass
    let mem_handle = vfs.mount_memory("mem://blob.bin", text_ops.as_byte_span(hello.as_str())).unwrap()
    expect(mem_handle.is_valid())
    match vfs.resolve_os_path("mem://blob.bin"):
        Option.some as payload:
            var resolved = payload.value
            resolved.release()
            expect(false, "memory mount has no OS path")
        Option.none:
            pass
    expect(vfs.unmount(mem_handle))
    expect(vfs.unmount(handle))
