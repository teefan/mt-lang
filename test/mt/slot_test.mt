## Save slots, listing, and the version-migration hook.
## Run via `mtc test test/mt/`.
##
## The slot path format and the per-slot enumeration are the parts a game must
## not re-derive: a file name is a contract that changes once and then cannot.
## The migration tests are the important ones — a version header without an
## upgrade path means the first schema change erases every save.
import std.binary as bin
import std.fs as fs
import std.string as string
import std.serialize as serialize
import std.world.level as level

## The current payload layout.
@[packed]
@[serializable]
struct SaveV1:
    score: int
    lives: int

## One field longer: the upgrade a migration has to perform.
@[packed]
@[serializable]
struct SaveV2:
    score: int
    lives: int
    checkpoint: uint


## A unique prefix under the system temp dir.  The slot path appends
## `slot-<n>.save`, so the prefix needs to end in something unique per test.
function temp_prefix(tag: str) -> string.String:
    let dir = fs.create_temporary_directory_in_system_temp("mtc_slots_") else:
        fatal(c"no temp dir")
    var owned = string.String.from_str(dir.as_str())
    var slash = string.String.from_str(dir.as_str())
    slash.release()
    owned.append("/")
    owned.append(tag)
    owned.append("-")
    return owned


# ── the path contract ──
@[test]
function test_slot_path_is_prefix_number_extension() -> void:
    var p = level.slot_path("saves/", 3)
    defer:
        p.release()
    expect(equal_text(p.as_str(), "saves/slot-3.save"), p.as_str())


@[test]
function test_slot_zero_and_multi_digit() -> void:
    var a = level.slot_path("s/", 0)
    defer:
        a.release()
    expect(equal_text(a.as_str(), "s/slot-0.save"), a.as_str())
    var b = level.slot_path("s/", 12)
    defer:
        b.release()
    expect(equal_text(b.as_str(), "s/slot-12.save"), b.as_str())


@[test]
function test_a_negative_slot_clamps_to_zero() -> void:
    # A load screen that computes an index can go negative; writing
    # `slot--1.save` would be worse than clamping.
    var p = level.slot_path("s/", -5)
    defer:
        p.release()
    expect(equal_text(p.as_str(), "s/slot-0.save"), p.as_str())


## `str` has no `==` that a test can rely on without `std.str`, so compare bytes.
function equal_text(a: str, b: str) -> bool:
    if a.len != b.len:
        return false
    var i: ptr_uint = 0
    while i < a.len:
        if a.byte_at(i) != b.byte_at(i):
            return false
        i += 1
    return true


# ── round-trip per slot ──
@[test]
function test_a_slot_round_trips_independently() -> void:
    var prefix = temp_prefix("rt")
    defer:
        prefix.release()
    var one = SaveV2(score = 10, lives = 3, checkpoint = 1u)
    var two = SaveV2(score = 20, lives = 1, checkpoint = 7u)
    let _ = level.save_slot(prefix.as_str(), 1, ref_of(one))
    let _ = level.save_slot(prefix.as_str(), 2, ref_of(two))
    match level.load_slot[SaveV2](prefix.as_str(), 1):
        Result.failure as f:
            expect(false, level.error_text(f.error))
            return
        Result.success as ok:
            expect_eq(ok.value.score, 10, "slot 1 keeps its own value")
            expect_eq(int<-ok.value.checkpoint, 1)
    match level.load_slot[SaveV2](prefix.as_str(), 2):
        Result.failure as f:
            expect(false, level.error_text(f.error))
            return
        Result.success as ok:
            expect_eq(ok.value.score, 20, "slot 2 keeps its own value")
    # Clean up.
    let _ = level.delete_slot(prefix.as_str(), 1)
    let _ = level.delete_slot(prefix.as_str(), 2)


@[test]
function test_slot_exists_and_delete() -> void:
    var prefix = temp_prefix("ex")
    defer:
        prefix.release()
    expect(not level.slot_exists(prefix.as_str(), 0), "nothing written yet")
    var value = SaveV2(score = 1, lives = 1, checkpoint = 0u)
    let _ = level.save_slot(prefix.as_str(), 0, ref_of(value))
    expect(level.slot_exists(prefix.as_str(), 0), "written")
    expect(level.delete_slot(prefix.as_str(), 0), "delete succeeds")
    expect(not level.slot_exists(prefix.as_str(), 0), "gone")
    # Deleting an absent slot is a success, not an error to special-case.
    expect(level.delete_slot(prefix.as_str(), 0), "deleting an absent slot is a no-op success")


@[test]
function test_a_missing_slot_is_an_io_error() -> void:
    var prefix = temp_prefix("missing")
    defer:
        prefix.release()
    match level.load_slot[SaveV2](prefix.as_str(), 4):
        Result.failure as f:
            expect(f.error == level.LoadError.io, "missing file is io")
        Result.success:
            expect(false, "an absent slot must not load")


# ── listing ──
@[test]
function test_listing_reports_presence_and_header() -> void:
    var prefix = temp_prefix("list")
    defer:
        prefix.release()
    var value = SaveV2(score = 5, lives = 2, checkpoint = 3u)
    let _ = level.save_slot(prefix.as_str(), 0, ref_of(value))
    let _ = level.save_slot(prefix.as_str(), 2, ref_of(value))
    var slots = level.list_slots(prefix.as_str(), 4)
    defer:
        slots.release()
    expect_eq(int<-slots.len(), 4, "every requested slot is reported")
    let s0_ptr = slots.get(0) else:
        expect(false, "no slot 0")
        return
    let s0 = unsafe: read(s0_ptr)
    expect(s0.exists, "slot 0 exists")
    expect_eq(int<-s0.version, int<-level.FORMAT_VERSION)
    expect(s0.size > 0, "size comes from the header")
    let s1_ptr = slots.get(1) else:
        expect(false, "no slot 1")
        return
    let s1 = unsafe: read(s1_ptr)
    expect(not s1.exists, "slot 1 is empty")
    let s2_ptr = slots.get(2) else:
        expect(false, "no slot 2")
        return
    let s2 = unsafe: read(s2_ptr)
    expect(s2.exists, "slot 2 exists")
    let _ = level.delete_slot(prefix.as_str(), 0)
    let _ = level.delete_slot(prefix.as_str(), 2)


@[test]
function test_one_corrupt_slot_does_not_fail_the_listing() -> void:
    # A load menu must still render when one slot's file is junk.
    var prefix = temp_prefix("corrupt")
    defer:
        prefix.release()
    var good = SaveV2(score = 9, lives = 1, checkpoint = 0u)
    let _ = level.save_slot(prefix.as_str(), 0, ref_of(good))
    # Write junk straight to slot 1's path.
    var junk_path = level.slot_path(prefix.as_str(), 1)
    defer:
        junk_path.release()
    let junk: array[ubyte, 24] = zero[array[ubyte, 24]]
    let _ = fs.write_bytes(junk_path.as_str(), junk.as_span())
    var slots = level.list_slots(prefix.as_str(), 2)
    defer:
        slots.release()
    let s0_ptr = slots.get(0) else:
        expect(false, "no slot 0")
        return
    let s0 = unsafe: read(s0_ptr)
    let s1_ptr = slots.get(1) else:
        expect(false, "no slot 1")
        return
    let s1 = unsafe: read(s1_ptr)
    expect(s0.exists and s0.version == level.FORMAT_VERSION, "the good slot is described")
    expect(s1.exists, "the junk file exists")
    expect_eq(int<-s1.version, 0, "and its version is unreadable, not fatal")
    let _ = level.delete_slot(prefix.as_str(), 0)
    let _ = level.delete_slot(prefix.as_str(), 1)


# ── migration ──
@[test]
function test_an_exact_version_payload_loads_as_itself() -> void:
    # The primitive the migration builds on: `load_payload` accepts the version
    # the header declares, not just the current one.
    var prefix = temp_prefix("ver")
    defer:
        prefix.release()
    # A current-version save, read back through load_payload at that version.
    var value = SaveV2(score = 4, lives = 1, checkpoint = 2u)
    let _ = level.save_slot(prefix.as_str(), 0, ref_of(value))
    var path = level.slot_path(prefix.as_str(), 0)
    defer:
        path.release()
    match level.load_payload[SaveV2](path.as_str(), level.FORMAT_VERSION):
        Result.failure as f:
            expect(false, level.error_text(f.error))
            return
        Result.success as ok:
            expect_eq(ok.value.score, 4)
    let _ = level.delete_slot(prefix.as_str(), 0)


@[test]
function test_load_payload_rejects_the_wrong_version() -> void:
    var prefix = temp_prefix("wrongver")
    defer:
        prefix.release()
    var value = SaveV2(score = 4, lives = 1, checkpoint = 2u)
    let _ = level.save_slot(prefix.as_str(), 0, ref_of(value))
    var path = level.slot_path(prefix.as_str(), 0)
    defer:
        path.release()
    match level.load_payload[SaveV2](path.as_str(), 99u):
        Result.failure as f:
            expect(f.error == level.LoadError.version_mismatch, "wrong version is typed")
        Result.success:
            expect(false, "a mismatched version must not load")
    let _ = level.delete_slot(prefix.as_str(), 0)


@[test]
function test_migration_upgrades_an_old_slot() -> void:
    # A v0 slot holding the old layout, migrated to the current one.
    var prefix = temp_prefix("mig")
    defer:
        prefix.release()
    var old_path = level.slot_path(prefix.as_str(), 0)
    defer:
        old_path.release()
    # Hand-write the old file: a v0 header over a SaveV1 payload.  The game would
    # have written this with an older build, and `save` now writes the current
    # version, so the test constructs it directly.
    match write_old_save(old_path.as_str(), SaveV1(score = 77, lives = 2)):
        Result.failure:
            expect(false, "could not write the old save")
            return
        Result.success:
            pass
    # First: the strict load must reject it, which is the behaviour the migration
    # exists to replace.
    match level.load_slot[SaveV2](prefix.as_str(), 0):
        Result.failure as f:
            expect(f.error == level.LoadError.version_mismatch, "strict load rejects v0")
        Result.success:
            expect(false, "strict load must not accept v0")
    # Then: the migrating load upgrades it.
    match level.load_slot_migrated[SaveV1, SaveV2](prefix.as_str(), 0, 0u, upgrade):
        Result.failure as f:
            expect(false, level.error_text(f.error))
            return
        Result.success as ok:
            expect_eq(ok.value.score, 77, "score carried over")
            expect_eq(ok.value.lives, 2, "lives carried over")
            expect_eq(int<-ok.value.checkpoint, 0, "the new field starts at zero")
    let _ = level.delete_slot(prefix.as_str(), 0)


@[test]
function test_migration_accepts_a_current_version_slot_unchanged() -> void:
    # The same call site must work before and after the upgrade, so a
    # current-version file loads as `New` without calling the converter.
    var prefix = temp_prefix("mignew")
    defer:
        prefix.release()
    var value = SaveV2(score = 12, lives = 3, checkpoint = 5u)
    let _ = level.save_slot(prefix.as_str(), 0, ref_of(value))
    match level.load_slot_migrated[SaveV1, SaveV2](prefix.as_str(), 0, 0u, upgrade):
        Result.failure as f:
            expect(false, level.error_text(f.error))
            return
        Result.success as ok:
            expect_eq(ok.value.score, 12)
            expect_eq(int<-ok.value.checkpoint, 5, "the current field is preserved")
    let _ = level.delete_slot(prefix.as_str(), 0)


@[test]
function test_migration_refuses_an_unknown_version() -> void:
    var prefix = temp_prefix("migbad")
    defer:
        prefix.release()
    var old_path = level.slot_path(prefix.as_str(), 0)
    defer:
        old_path.release()
    # v0 on disk, but the caller says it can only migrate from v5.
    let _ = write_old_save(old_path.as_str(), SaveV1(score = 1, lives = 1))
    match level.load_slot_migrated[SaveV1, SaveV2](prefix.as_str(), 0, 5u, upgrade):
        Result.failure as f:
            expect(f.error == level.LoadError.version_mismatch, "unknown version is typed")
        Result.success:
            expect(false, "an unknown version must not migrate")
    let _ = level.delete_slot(prefix.as_str(), 0)


## The v0 -> current upgrade a game would write.
function upgrade(old: ref[SaveV1]) -> SaveV2:
    return SaveV2(score = old.score, lives = old.lives, checkpoint = 0u)


## Write a save at an arbitrary version, the way an older build would have.
##
## `level.save` always writes `FORMAT_VERSION`, so an upgrade test cannot use it
## to produce the old file.  This mirrors the header layout exactly.
function write_old_save(path: str, value: SaveV1) -> Result[bool, level.LoadError]:
    var payload = serialize.pack(ref_of(value))
    defer:
        payload.release()
    let span = payload.as_span()
    var header = level.Header(
        magic = header_magic(), version = 0u, payload_len = uint<-span.len, payload_hash = fnv(span)
    )
    var header_bytes = serialize.pack(ref_of(header))
    defer:
        header_bytes.release()
    var writer = bin.Writer.create()
    defer:
        writer.release()
    writer.write_bytes(header_bytes.as_span())
    writer.write_bytes(span)
    match fs.write_bytes(path, writer.as_span()):
        Result.failure as f:
            var e = f.error
            e.release()
            return Result[bool, level.LoadError].failure(error = level.LoadError.io)
        Result.success:
            return Result[bool, level.LoadError].success(value = true)


## The header's magic as an integer, matching `level`'s private computation.
function header_magic() -> uint:
    var value: uint = 0u
    var i: ptr_uint = 0
    while i < level.MAGIC.len:
        value = value | uint<-level.MAGIC.byte_at(i) << uint<-(i * 8)
        i += 1
    return value


## FNV-1a, matching `level`'s private checksum.
function fnv(data: span[ubyte]) -> uint:
    var h: uint = 2166136261u
    var i: ptr_uint = 0
    while i < data.len:
        h = h ^ uint<-(unsafe: read(data.data + i))
        h = h * 16777619u
        i += 1
    return h
