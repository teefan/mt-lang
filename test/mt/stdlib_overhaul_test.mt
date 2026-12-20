import std.asset_pack as pack
import std.bytes as bytes
import std.fs as fs
import std.json as json
import std.mem.heap as heap
import std.mem.tracking as tracking
import std.path as path_ops
import std.pool as pool
import std.string as string
import std.toml as toml
import std.vec as vec


struct Pool_item:
    value: int


function release_string_vec(items: ref[vec.Vec[string.String]]) -> void:
    var i: ptr_uint = 0
    while i < items.len():
        let item = items.get(i) else:
            break
        unsafe:
            read(item).release()
        i += 1
    items.release()


function cleanup_dir(dir: ref[string.String]) -> void:
    match fs.remove_tree(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    dir.release()


function write_text_file(path: str, content: str) -> bool:
    match fs.write_text(path, content):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success:
            return true


@[test]
function test_vec_empty_binary_search_returns_none() -> void:
    var values = vec.Vec[int].create()
    defer: values.release()
    var target: int = 1
    expect(values.binary_search(ptr_of(target)).is_none(), "empty binary_search returns none")
    let compare = proc(left: ptr[int], right: ptr[int]) -> int:
        unsafe:
            return read(left) - read(right)
    expect(values.binary_search_by(ptr_of(target), compare).is_none(), "empty binary_search_by returns none")


@[test]
function test_string_empty_delimiter_operations() -> void:
    var source = string.String.from_str("a,b")
    defer: source.release()

    var parts = source.split("")
    defer: release_string_vec(ref_of(parts))
    expect_eq(int<-parts.len(), 1)
    let only = parts.get(0) else:
        expect(false, "split returned no element")
        return
    unsafe:
        expect_eq(read(only).as_str(), "a,b")

    var replaced = source.replace("", "X")
    defer: replaced.release()
    expect_eq(replaced.as_str(), "a,b")


@[test]
function test_tracking_report_does_not_leak_format_buffers() -> void:
    var tracker = tracking.create()
    defer: tracker.release()
    let p = tracking.alloc_bytes(ref_of(tracker), 16, "report_probe") else:
        expect(false, "tracking allocation failed")
        return
    tracker.report()
    tracking.release_bytes(ref_of(tracker), p)
    expect(tracker.is_empty(), "tracking entry removed")


@[test]
function test_json_value_release_accepts_owning_values() -> void:
    var parsed = json.parse("{\"a\":[1,2,{\"s\":\"x\"}]}").unwrap()
    expect(not parsed.is_null(), "parsed object is not null")
    parsed.release()

    var array_value = json.parse("[true, null, \"text\"]").unwrap()
    array_value.release()


@[test]
function test_toml_value_release_delegates_to_release_value() -> void:
    var value = toml.Value(
        kind = toml.ValueKind.string_,
        string_value = string.String.from_str("hello"),
        integer_value = 0,
        boolean_value = false,
        array_value = null,
        object_value = null,
    )
    value.release()


@[test]
function test_bytes_is_empty_helper() -> void:
    let empty = bytes.Bytes.empty()
    expect(empty.is_empty(), "empty bytes reports empty")
    var source = array[ubyte, 2](65, 66)
    var owned = bytes.Bytes.copy(unsafe: span[ubyte](data = ptr_of(source[0]), len = 2))
    expect(not owned.is_empty(), "non-empty bytes is not empty")
    owned.release()
    expect(owned.is_empty(), "released bytes reports empty")


@[test]
function test_pool_release_resets_storage() -> void:
    var p = pool.Pool[Pool_item].create(2)
    p.release()
    expect_eq(int<-p.capacity, 0)
    expect(p.objects == null, "pool objects cleared")
    expect(p.available() == 0, "pool free stack cleared")
    expect(p.get(0) == null, "released pool returns no objects")


@[test]
function test_region_release_alias_frees_blocks() -> void:
    var region = heap.create_region()
    let previous = heap.begin_region(ptr_of(region))
    let data = heap.must_alloc[int](4)
    let raw = unsafe: ptr[void]<-data
    heap.end_region(previous)
    expect(region.contains(raw), "region owns its allocation before release")
    region.release()
    expect(not region.contains(raw), "region no longer owns released allocation")
    expect_eq(int<-region.block_count, 0)


@[test]
function test_asset_pack_reader_release_closes() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_stdlib_ap_") else:
        expect(false, "temporary directory")
        return
    defer: cleanup_dir(ref_of(root))

    var assets = path_ops.join(root.as_str(), "assets")
    defer: assets.release()
    match fs.create_directories(assets.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "create assets directory")
            return
        Result.success:
            pass

    var hello = path_ops.join(assets.as_str(), "hello.txt")
    defer: hello.release()
    expect(write_text_file(hello.as_str(), "hello"), "write hello.txt")

    var sources = vec.Vec[string.String].create()
    defer: release_string_vec(ref_of(sources))
    sources.push(string.String.from_str(assets.as_str()))

    var pack_path = path_ops.join(root.as_str(), "assets.mtpack")
    defer: pack_path.release()
    let published = pack.write(pack_path.as_str(), sources.as_span()).unwrap()
    expect(published, "pack written")

    var reader = pack.open(pack_path.as_str()).unwrap()
    reader.release()
    expect(reader.read_bytes("assets/hello.txt").is_failure(), "released reader is closed")
