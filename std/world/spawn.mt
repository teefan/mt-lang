## Spawn records: a level's entities as data instead of as code.
##
## A level that hard-codes its gems in a spawn function is a level a designer
## cannot edit.  Even without an editor — which ADR-001 puts out of scope — the
## difference matters: data can be authored by a cook step (Phase B3) and diffed,
## while a `while i < 12:` loop in `populate` cannot.
##
## **A fixed-capacity list, not a growable one.**  `std.serialize` packs POD only,
## which is a deliberate restriction (a save file must not smuggle behaviour in).
## A `vec.Vec[T]` is three pointers and cannot be written; a `count` plus an
## `array[T, N]` can, and it round-trips byte-for-byte.  The capacity is the
## level's budget, and `push` reports a full list rather than silently dropping —
## a spawn record that vanishes is a level that silently loses content.
##
## **A record says what to make, not how to make it.**  The kind is an integer the
## game interprets; this module does not know what a gem is.  That keeps the level
## data independent of the game's component layout, which is the whole reason it
## can live in a file.
##
##   var records = spawn.List.create()
##   let _ = records.push(spawn.Spawn(kind = GEM, x = 96.0, y = 320.0, tag = 0))
##   ...
##   # later, from a loaded save
##   for each record: handle(record.kind, record.x, record.y)
##
## `Spawn` is `@[packed]` so its size is the sum of its fields and a save written
## by one build reads in the next.
import std.vec as vec

## The default capacity of a `List`.  A level with more entities than this raises
## it explicitly, so the limit is a decision rather than an accident.
public const LIST_CAPACITY: int = 64

## One thing to create.
##
## `kind` is the game's own enum value; `x`/`y` are world coordinates; `tag` is a
## spare integer for whatever the game needs (a colour index, a patrol id, a
## variant) so that adding a field later does not have to change the record's
## layout for every use.
@[packed]
@[serializable]
public struct Spawn:
    kind: int
    x: float
    y: float
    tag: int

## A level's spawn records: a count and fixed-capacity storage.
##
## The count is stored rather than derived from a sentinel, because `kind = 0` is
## a legitimate kind and a zeroed slot is indistinguishable from a real record
## with zeroed fields.
@[packed]
@[serializable]
public struct List:
    count: int
    items: array[Spawn, LIST_CAPACITY]

## Build an empty list.
public function create() -> List:
    return List(count = 0, items = zero[array[Spawn, LIST_CAPACITY]])

extending List:
    public editable function push(record: Spawn) -> bool:
        ## Append a record.  False when the list is full, which a caller must
        ## check: a silently dropped spawn is a level that lost content.
        if this.count >= LIST_CAPACITY:
            return false
        this.items[this.count] = record
        this.count += 1
        return true

    public function at(index: int) -> Option[Spawn]:
        ## The record at `index`, or none when it is out of range.
        if index < 0 or index >= this.count:
            return Option[Spawn].none
        return Option[Spawn].some(value = this.items[index])

    public function is_empty() -> bool:
        return this.count <= 0

    public function len() -> int:
        return this.count

    public editable function clear() -> void:
        this.count = 0

## How many records of `kind` the list holds.  The check a spawn pass uses to know
## it created what the data asked for.
public function count_kind(list: ref[List], kind: int) -> int:
    var total = 0
    var i = 0
    while i < list.count:
        if list.items[i].kind == kind:
            total += 1
        i += 1
    return total

## True when the list holds no record outside `kind`'s range.  A cook step can use
## this to reject data the game would not know how to spawn.
public function all_kinds_below(list: ref[List], kind_count: int) -> bool:
    var i = 0
    while i < list.count:
        let k = list.items[i].kind
        if k < 0 or k >= kind_count:
            return false
        i += 1
    return true

## Parse a record list from a flat byte span (kind, x, y, tag interleaved as
## little-endian `int`, `float`, `float`, `int`).
##
## The cook step (Phase B3) produces this shape; having the parser here means the
## writer and the reader agree by construction rather than by a shared document.
## Returns the number of records read, or -1 when the span is not a whole number of
## records or does not fit — a partial record is a corrupt file, not a short level.
public const RECORD_BYTES: ptr_uint = 16

public function parse(bytes: span[ubyte]) -> Result[List, int]:
    if bytes.len % RECORD_BYTES != 0:
        return Result[List, int].failure(error = -1)
    let total = int<-(bytes.len / RECORD_BYTES)
    if total > LIST_CAPACITY:
        return Result[List, int].failure(error = -2)
    var list = create()
    var i = 0
    while i < total:
        let base = ptr_uint<-i * RECORD_BYTES
        let record = Spawn(
            kind = read_i32(bytes, base),
            x = read_f32(bytes, base + 4),
            y = read_f32(bytes, base + 8),
            tag = read_i32(bytes, base + 12)
        )
        let _ = list.push(record)
        i += 1
    return Result[List, int].success(value = list)

## Serialise a list to its flat byte form.  The inverse of `parse`, and the shape
## a cook step writes.
public function encode(list: ref[List]) -> vec.Vec[ubyte]:
    var encoded = vec.Vec[ubyte].create()
    encoded.reserve(ptr_uint<-list.count * RECORD_BYTES)
    var i = 0
    while i < list.count:
        let record = list.items[i]
        push_i32(ref_of(encoded), record.kind)
        push_f32(ref_of(encoded), record.x)
        push_f32(ref_of(encoded), record.y)
        push_i32(ref_of(encoded), record.tag)
        i += 1
    return encoded

## Little-endian 32-bit reads.  Written out rather than reusing `std.binary` so the
## byte order is this module's contract and cannot drift with a helper's default.
function read_i32(bytes: span[ubyte], offset: ptr_uint) -> int:
    var value: uint = 0u
    var i: ptr_uint = 0
    while i < 4:
        value = value | uint<-(unsafe: read(bytes.data + offset + i)) << uint<-(i * 8)
        i += 1
    return int<-value

function read_f32(bytes: span[ubyte], offset: ptr_uint) -> float:
    let bits = read_i32(bytes, offset)
    return unsafe: reinterpret[float](bits)

function push_i32(encoded: ref[vec.Vec[ubyte]], value: int) -> void:
    let bits = uint<-value
    var i: ptr_uint = 0
    while i < 4:
        encoded.push(ubyte<-((bits >> uint<-(i * 8)) & 0xFFu))
        i += 1

function push_f32(encoded: ref[vec.Vec[ubyte]], value: float) -> void:
    push_i32(encoded, unsafe: reinterpret[int](value))
