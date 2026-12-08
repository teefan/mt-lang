## `std/world/spawn`: the record list a level is authored as.
## Run via `mtc test test/mt/`.
##
## The point of the module is that level content survives a round trip through
## bytes, so the tests exercise both the in-memory list and the flat encoding.  A
## list that packs and unpacks into itself but not through a file is a list that
## loses a level at save time.
import std.serialize as serialize
import std.world.spawn as spawn

function sample(kind: int, x: float, y: float, tag: int) -> spawn.Spawn:
    return spawn.Spawn(kind = kind, x = x, y = y, tag = tag)

# ── the list ──
@[test]
function test_create_is_empty() -> void:
    var list = spawn.create()
    expect(list.is_empty(), "a new list holds nothing")
    expect_eq(list.len(), 0)

@[test]
function test_push_and_at() -> void:
    var list = spawn.create()
    expect(list.push(sample(1, 10.0, 20.0, 0)), "first push fits")
    expect(list.push(sample(2, -3.5, 4.25, 7)), "second push fits")
    expect_eq(list.len(), 2)
    let first = list.at(0) else:
        expect(false, "record 0 exists")
        return
    expect_eq(first.kind, 1)
    expect_eq(first.x, 10.0)
    let second = list.at(1) else:
        expect(false, "record 1 exists")
        return
    expect_eq(second.tag, 7)
    expect_eq(second.y, 4.25)

@[test]
function test_at_out_of_range_is_none() -> void:
    var list = spawn.create()
    let _ = list.push(sample(1, 0.0, 0.0, 0))
    expect(list.at(-1) == Option[spawn.Spawn].none, "negative index")
    expect(list.at(1) == Option[spawn.Spawn].none, "one past the end")

@[test]
function test_a_full_list_reports_instead_of_dropping() -> void:
    ## The failure mode this prevents: a level that silently loses its last gems
    ## because the capacity was smaller than the data.
    var list = spawn.create()
    var i = 0
    while i < spawn.LIST_CAPACITY:
        expect(list.push(sample(1, 0.0, 0.0, i)), "push within capacity")
        i += 1
    expect(not list.push(sample(1, 0.0, 0.0, 999)), "the push past capacity fails")
    expect_eq(list.len(), spawn.LIST_CAPACITY, "the count did not grow")

@[test]
function test_clear_keeps_the_storage() -> void:
    var list = spawn.create()
    let _ = list.push(sample(1, 0.0, 0.0, 0))
    list.clear()
    expect(list.is_empty(), "cleared")
    expect(list.push(sample(2, 0.0, 0.0, 0)), "push works after clear")

@[test]
function test_count_kind() -> void:
    var list = spawn.create()
    let _ = list.push(sample(1, 0.0, 0.0, 0))
    let _ = list.push(sample(2, 0.0, 0.0, 0))
    let _ = list.push(sample(1, 0.0, 0.0, 0))
    expect_eq(spawn.count_kind(ref_of(list), 1), 2)
    expect_eq(spawn.count_kind(ref_of(list), 2), 1)
    expect_eq(spawn.count_kind(ref_of(list), 3), 0)

@[test]
function test_all_kinds_below_rejects_an_unknown_kind() -> void:
    ## A cook step's validation: data the game cannot spawn is a data error.
    var list = spawn.create()
    let _ = list.push(sample(0, 0.0, 0.0, 0))
    let _ = list.push(sample(4, 0.0, 0.0, 0))
    expect(spawn.all_kinds_below(ref_of(list), 5), "all in range")
    expect(not spawn.all_kinds_below(ref_of(list), 4), "4 is out of a 4-kind range")
    let _ = list.push(sample(-1, 0.0, 0.0, 0))
    expect(not spawn.all_kinds_below(ref_of(list), 5), "a negative kind is out of range")

# ── the save round trip ──
@[test]
function test_list_is_pod_and_round_trips_through_serialize() -> void:
    ## This is the reason `List` is a count plus a fixed array rather than a
    ## `vec.Vec`: only POD packs, so only POD survives a save file.
    var list = spawn.create()
    let _ = list.push(sample(3, 96.0, 320.0, 12))
    let _ = list.push(sample(5, -17.5, 0.25, 0))
    var packed = serialize.pack(ref_of(list))
    match serialize.unpack[spawn.List](packed.as_span()):
        Result.success as ok:
            expect_eq(ok.value.count, 2, "count survived")
            expect_eq(ok.value.items[0].kind, 3)
            expect_eq(ok.value.items[0].x, 96.0)
            expect_eq(ok.value.items[0].tag, 12)
            expect_eq(ok.value.items[1].y, 0.25)
        Result.failure:
            expect(false, "a POD list must unpack")
    expect_eq(packed.as_span().len, ptr_uint<-size_of(spawn.List), "packed size is the struct size")

# ── the flat byte form ──
@[test]
function test_encode_and_parse_round_trip() -> void:
    ## The cook-step format.  A field order mismatch between writer and reader
    ## would still round-trip in `encode`/`parse` if both were wrong the same way,
    ## so the byte count and one explicit offset are asserted too.
    var list = spawn.create()
    let _ = list.push(sample(3, 96.0, 320.0, 12))
    let _ = list.push(sample(5, -17.5, 0.25, 0))
    var encoded = spawn.encode(ref_of(list))
    expect_eq(encoded.len(), ptr_uint<-2 * spawn.RECORD_BYTES, "two records of 16 bytes")
    match spawn.parse(encoded.as_span()):
        Result.success as ok:
            expect_eq(ok.value.count, 2)
            expect_eq(ok.value.items[0].kind, 3)
            expect_eq(ok.value.items[0].x, 96.0)
            expect_eq(ok.value.items[0].y, 320.0)
            expect_eq(ok.value.items[0].tag, 12)
            expect_eq(ok.value.items[1].kind, 5)
            expect_eq(ok.value.items[1].x, -17.5)
            expect_eq(ok.value.items[1].tag, 0)
        Result.failure:
            expect(false, "a well-formed span parses")

@[test]
function test_parse_rejects_a_partial_record() -> void:
    var list = spawn.create()
    let _ = list.push(sample(1, 1.0, 2.0, 3))
    var encoded = spawn.encode(ref_of(list))
    # Drop one byte: a truncated file, not a short level.
    match spawn.parse(encoded.as_span()[0..encoded.len() - 1]):
        Result.success:
            expect(false, "a partial record must not parse")
        Result.failure as err:
            expect_eq(err.error, -1, "reported as a malformed span")

@[test]
function test_parse_rejects_more_than_capacity() -> void:
    ## A file promising more records than the level budget must be rejected, not
    ## truncated: silently spawning the first 64 of 100 would look like a level.
    var bytes = zero[array[ubyte, 1040]]
    match spawn.parse(bytes.as_span()):
        Result.success:
            expect(false, "an oversized span must not parse")
        Result.failure as err:
            expect_eq(err.error, -2, "reported as over capacity")

# ── the game's use ──
@[test]
function test_a_level_can_be_counted_before_spawning() -> void:
    ## What a spawn pass does first: know how many of each kind to expect, so
    ## "the level spawned" is checkable against the data rather than against a
    ## hard-coded number in the game.
    var list = spawn.create()
    var i = 0
    while i < 12:
        let _ = list.push(sample(1, float<-i * 32.0, 100.0, 0))
        i += 1
    expect_eq(spawn.count_kind(ref_of(list), 1), 12, "twelve gems in the data")
    expect_eq(list.len(), 12)
