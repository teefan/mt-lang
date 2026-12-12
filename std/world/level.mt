## Levels and save files: versioned POD data written atomically.
##
## `std/` had the ingredients — `std.serialize` for POD bytes, `std.fs` for I/O,
## `std.zstd` for compression — but no save *subsystem*, so every game would have
## re-derived the three things that are easy to get wrong:
##
## **A version in the file.**  Without one, the first format change produces a
## save that loads into the wrong struct silently.  `Header` is written first and
## checked on load; a mismatch is a typed error, not a crash.
##
## **An atomic write.**  Writing in place means a crash or a full disk leaves a
## truncated save.  The bytes go to `<path>.tmp` and are renamed into place, which
## is atomic on every platform this ships on.
##
## **A checksum.**  A save that is corrupt (interrupted copy, bad media) should be
## rejected rather than unpacked into garbage.  The header carries a hash of the
## payload.
##
## The payload itself stays POD (`std.serialize` is POD-only, which is a feature:
## a save file cannot smuggle behaviour in).  A game declares its own
## `@[packed] @[serializable]` struct and hands it over here.
import std.binary as bin
import std.bytes as bytes
import std.fs as fs
import std.serialize as serialize
import std.vec as vec
import std.string as string

## Magic bytes at the start of every save, so a wrong file is rejected before any
## size is trusted.
public const MAGIC: str = "MTSV"
## The current on-disk format version.  Bump it whenever `Header`'s layout or the
## payload contract changes, and add a case to `migrate_*` for the old value.
public const FORMAT_VERSION: uint = 1

public enum LoadError: ubyte
    io = 0
    not_a_save = 1
    version_mismatch = 2
    corrupt = 3
    payload = 4

## The file could not be read.
## The magic bytes do not match: not a save file.
## The file is a save, but from an incompatible format version.
## The payload length does not match the file, or the hash does not match.
## The payload did not unpack into the target struct.
## What precedes the payload.  Fixed layout, so it can be read before the payload
## size is known.
@[packed]
@[serializable]
public struct Header:
    magic: uint
    version: uint
    payload_len: uint
    payload_hash: uint

## Four bytes of `MAGIC`, as an integer, so the header stays POD.
## Payload length in bytes.
## FNV-1a of the payload, so corruption is caught before unpacking.
public const HEADER_SIZE: ptr_uint = 16


## A view of `[offset, offset + count)` within `data`.  `span` has no `slice`
## member — a call to one type-checks and then emits a function that does not
## exist — so a sub-span is constructed explicitly.
function sub_span(data: span[ubyte], offset: ptr_uint, count: ptr_uint) -> span[ubyte]:
    if offset > data.len:
        return span[ubyte](data = zero[ptr[ubyte]], len = 0)
    var avail = data.len - offset
    if count < avail:
        avail = count
    return span[ubyte](data = unsafe: data.data + offset, len = avail)


## FNV-1a over a byte span.  Four lines rather than a dependency: the header
## needs one stable 32-bit checksum, and a save written by one build must hash
## identically in the next.
function checksum(data: span[ubyte]) -> uint:
    var h: uint = 2166136261u
    var i: ptr_uint = 0
    while i < data.len:
        h = h ^ uint<-(unsafe: read(data.data + i))
        h = h * 16777619u
        i += 1
    return h


## Magic as the integer the header stores (little-endian byte order).
function magic_value() -> uint:
    var value: uint = 0u
    var i: ptr_uint = 0
    while i < MAGIC.len:
        value = value | uint<-MAGIC.byte_at(i) << uint<-(i * 8)
        i += 1
    return value


## Write `value` to `path`, atomically.
##
## The payload is packed to POD bytes, prefixed with a `Header`, written to a
## temporary sibling and renamed into place.  A failure at any point leaves any
## existing save untouched.
public function save[T](path: str, value: ref[T]) -> Result[bool, LoadError]:
    var payload = serialize.pack(ref_of(value))
    defer:
        payload.release()
    let payload_span = payload.as_span()
    let header = Header(
        magic = magic_value(),
        version = FORMAT_VERSION,
        payload_len = uint<-payload_span.len,
        payload_hash = checksum(payload_span),
    )
    # `std.binary.Writer` is the appendable byte sink; `Bytes` is immutable.
    var file = bin.Writer.create()
    defer:
        file.release()
    var header_bytes = serialize.pack(header)
    defer:
        header_bytes.release()
    file.write_bytes(header_bytes.as_span())
    file.write_bytes(payload_span)
    # Write-then-rename: a partial write never replaces a good save.
    var temp = string.String.from_str(path)
    defer:
        temp.release()
    temp.append(".tmp")
    match fs.write_bytes(temp.as_str(), file.as_span()):
        Result.failure as failure_payload:
            var err = failure_payload.error
            err.release()
            return Result[bool, LoadError].failure(error = LoadError.io)
        Result.success:
            pass
    match fs.rename(temp.as_str(), path):
        Result.failure as failure_payload:
            var err = failure_payload.error
            err.release()
            let _ = fs.remove(temp.as_str())
            return Result[bool, LoadError].failure(error = LoadError.io)
        Result.success:
            return Result[bool, LoadError].success(value = true)


## Read `path` into a fresh `T`.
##
## The four checks happen in order of what they protect: magic (is this a save at
## all), version (can this build read it), length and hash (is it intact), and
## only then the unpack.  Each failure is a distinct `LoadError`, so a caller can
## tell "wrong file" from "corrupt file" from "old save".
public function load[T](path: str) -> Result[T, LoadError]:
    match fs.read_bytes(path):
        Result.failure as failure_payload:
            var err = failure_payload.error
            err.release()
            return Result[T, LoadError].failure(error = LoadError.io)
        Result.success as payload:
            var raw = payload.value
            defer:
                raw.release()
            let data = raw.as_span()
            if data.len < HEADER_SIZE:
                return Result[T, LoadError].failure(error = LoadError.not_a_save)
            let header_result = serialize.unpack[Header](sub_span(data, 0z, HEADER_SIZE))
            var header = Header(magic = 0u, version = 0u, payload_len = 0u, payload_hash = 0u)
            match header_result:
                Result.failure as failure_payload:
                    var err = failure_payload.error
                    err.release()
                    return Result[T, LoadError].failure(error = LoadError.not_a_save)
                Result.success as ok:
                    header = ok.value
            if header.magic != magic_value():
                return Result[T, LoadError].failure(error = LoadError.not_a_save)
            if header.version != FORMAT_VERSION:
                return Result[T, LoadError].failure(error = LoadError.version_mismatch)
            let body = sub_span(data, HEADER_SIZE, data.len - HEADER_SIZE)
            if body.len != ptr_uint<-header.payload_len:
                return Result[T, LoadError].failure(error = LoadError.corrupt)
            if checksum(body) != header.payload_hash:
                return Result[T, LoadError].failure(error = LoadError.corrupt)
            match serialize.unpack[T](body):
                Result.failure as failure_payload:
                    var err = failure_payload.error
                    err.release()
                    return Result[T, LoadError].failure(error = LoadError.payload)
                Result.success as ok:
                    return Result[T, LoadError].success(value = ok.value)


## True when `path` looks like a save for this build: magic and version match.
## Cheap enough for a settings screen to probe several slots.
public function is_compatible(path: str) -> bool:
    match fs.read_bytes(path):
        Result.failure as failure_payload:
            var err = failure_payload.error
            err.release()
            return false
        Result.success as payload:
            var raw = payload.value
            defer:
                raw.release()
            let data = raw.as_span()
            if data.len < HEADER_SIZE:
                return false
            match serialize.unpack[Header](sub_span(data, 0z, HEADER_SIZE)):
                Result.failure as failure_payload:
                    var err = failure_payload.error
                    err.release()
                    return false
                Result.success as ok:
                    let header = ok.value
                    return header.magic == magic_value() and header.version == FORMAT_VERSION


## A human-readable name for an error, for a status line.
public function error_text(error: LoadError) -> str:
    match error:
        LoadError.io:
            return "could not read the save"
        LoadError.not_a_save:
            return "not a save file"
        LoadError.version_mismatch:
            return "save is from an incompatible version"
        LoadError.corrupt:
            return "save is corrupt"
        LoadError.payload:
            return "save contents did not match the expected layout"

# ── slots ──
#
# A game does not save to one path: it saves to slot 1, 2, 3 and shows the player
# which is which.  Without this, every game re-derives the path format and the
# "which slots exist" walk -- and a file name is a contract that changes once and
# then cannot, so getting it wrong early is what a save system must not do.

## The conventional slot count a load menu offers (overridable per call).
public const SLOT_CAPACITY: int = 8

## What one slot holds, for a load screen.
##
## `version` and `size` come from the file header, so a menu can show "slot 2,
## v1, 312 bytes" without unpacking the payload.  A slot that exists but cannot be
## read reports `exists = true` with `version = 0`, which is what lets a UI offer
## a delete rather than pretending the slot is empty.
public struct SlotInfo:
    index: int
    exists: bool
    version: uint
    size: ptr_uint

## The slot number this describes.
## Whether a file is present at the slot's path.
## The format version in its header, or 0 when the header could not be read.
## Size in bytes, for a "corrupt or truncated" hint.

## `<prefix><n>.save` as an owned string.  A free function so a test can assert
## the naming contract without writing a file.
public function slot_path(prefix: str, index: int) -> string.String:
    var path = string.String.from_str(prefix)
    path.append("slot-")
    var digits = string.String.create()
    defer:
        digits.release()
    var n = index
    if n < 0:
        n = 0
    if n == 0:
        digits.push_byte('0')
    while n > 0:
        digits.push_byte(ubyte<-(48 + n % 10))
        n = n / 10
    # Backwards, because the digits were pushed least-significant first.
    let view = digits.as_str()
    var i = view.len
    while i > 0:
        i -= 1
        path.push_byte(view.byte_at(i))
    path.append(".save")
    return path


## Read only the header, without trusting the payload.
##
## This is what `list_slots` uses: showing a slot's version and size must not
## require the payload to unpack, or a corrupt slot would fail the whole listing.
public function read_header(path: str) -> Option[Header]:
    match fs.read_bytes(path):
        Result.failure as failure_payload:
            var err = failure_payload.error
            err.release()
            return Option[Header].none
        Result.success as payload:
            var raw = payload.value
            defer:
                raw.release()
            let data = raw.as_span()
            if data.len < HEADER_SIZE:
                return Option[Header].none
            match serialize.unpack[Header](sub_span(data, 0z, HEADER_SIZE)):
                Result.failure as failure_payload:
                    var err = failure_payload.error
                    err.release()
                    return Option[Header].none
                Result.success as ok:
                    let header = ok.value
                    if header.magic != magic_value():
                        return Option[Header].none
                    return Option[Header].some(value = header)


## Write `value` to a numbered slot under `prefix`.
public function save_slot[T](prefix: str, index: int, value: ref[T]) -> Result[bool, LoadError]:
    var path = slot_path(prefix, index)
    defer:
        path.release()
    return save(path.as_str(), value)


## Read a numbered slot.  A slot written by a different format version is a
## `version_mismatch`; use `load_slot_migrated` to upgrade it instead.
public function load_slot[T](prefix: str, index: int) -> Result[T, LoadError]:
    var path = slot_path(prefix, index)
    defer:
        path.release()
    return load[T](path.as_str())


## Whether a slot file is present, whatever its contents.
public function slot_exists(prefix: str, index: int) -> bool:
    var path = slot_path(prefix, index)
    defer:
        path.release()
    return fs.exists(path.as_str())


## Delete a slot.  True when the file is gone afterwards, so deleting an absent
## slot is a success rather than a failure a caller has to special-case.
public function delete_slot(prefix: str, index: int) -> bool:
    var path = slot_path(prefix, index)
    defer:
        path.release()
    if not fs.exists(path.as_str()):
        return true
    match fs.remove(path.as_str()):
        Result.success:
            return true
        Result.failure as failure_payload:
            var err = failure_payload.error
            err.release()
            return false


## Enumerate `[0, max)` slots into a caller-owned vector.
##
## Per-slot: a missing file is `exists = false`, and a present file whose header
## cannot be read is `exists = true, version = 0`.  One corrupt slot never fails
## the listing, which is what a load menu needs.
public function list_slots(prefix: str, max: int) -> vec.Vec[SlotInfo]:
    var slots = vec.Vec[SlotInfo].create()
    var i = 0
    while i < max:
        var path = slot_path(prefix, i)
        defer:
            path.release()
        var info = SlotInfo(index = i, exists = false, version = 0u, size = 0)
        if fs.exists(path.as_str()):
            info.exists = true
            match read_header(path.as_str()):
                Option.some as header:
                    info.version = header.value.version
                    info.size = ptr_uint<-header.value.payload_len
                Option.none:
                    pass
        slots.push(info)
        i += 1
    return slots


## The slot with the highest `score`, among those that load and are compatible.
##
## The usual "continue" button: a game keeps several slots and wants the latest
## progress, which it defines itself (a level number, a score, a timestamp stored
## in its own payload).  Returns none when no slot loads.
public function best_slot[T](prefix: str, max: int, score: fn(value: ref[T]) -> int) -> Option[int]:
    var best: Option[int] = Option[int].none
    var best_score: int = 0
    var i = 0
    while i < max:
        var path = slot_path(prefix, i)
        defer:
            path.release()
        match load[T](path.as_str()):
            Result.success as ok:
                let value = ok.value
                let s = score(ref_of(value))
                match best:
                    Option.some:
                        if s > best_score:
                            best_score = s
                            best = Option[int].some(value = i)
                    Option.none:
                        best_score = s
                        best = Option[int].some(value = i)
            Result.failure:
                pass
        i += 1
    return best

# ── migration ──
#
# A version header without an upgrade path is a trap: the first schema change
# makes every existing save unreadable, so players lose progress on a patch.  The
# header already *detects* the mismatch (`LoadError.version_mismatch`); this is
# the other half -- a declared way to read the old layout and produce the new one.
#
# The old format is a `@[packed] @[serializable]` struct like any other, so the
# game writes `from` and `to` types and one conversion function.  The loader does
# the version check and the payload plumbing.

## Read a slot written by `old_version` as `Old`, convert it, and return the
## result.  A slot already at the current `FORMAT_VERSION` is loaded as `New`
## directly, so the same call site works before and after the upgrade.
##
## The migrated value is **not** written back: loading a save must not mutate the
## disk, and a caller that wants to persist the upgrade calls `save_slot` with the
## returned value.
public function load_slot_migrated[Old, New](
    prefix: str,
    index: int,
    old_version: uint,
    convert: fn(old: ref[Old]) -> New,
) -> Result[New, LoadError]:
    var path = slot_path(prefix, index)
    defer:
        path.release()
    match read_header(path.as_str()):
        Option.none:
            return Result[New, LoadError].failure(error = LoadError.not_a_save)
        Option.some as header:
            if header.value.version == FORMAT_VERSION:
                return load[New](path.as_str())
            if header.value.version != old_version:
                # Only the exact old version is migratable; anything else is a
                # format this build genuinely cannot read.
                return Result[New, LoadError].failure(error = LoadError.version_mismatch)
            match load_payload[Old](path.as_str(), old_version):
                Result.failure as failure_payload:
                    return Result[New, LoadError].failure(error = failure_payload.error)
                Result.success as ok:
                    var old_value = ok.value
                    return Result[New, LoadError].success(value = convert(ref_of(old_value)))


## Read a save whose header declares `expected_version`, ignoring the current
## `FORMAT_VERSION`.
##
## The payload checks (length, checksum) still run, so a truncated or corrupt old
## save is rejected rather than unpacked into an `Old` with the wrong layout.  This
## is the primitive `load_slot_migrated` builds on; `load` is the current-version
## case of it.
public function load_payload[T](path: str, expected_version: uint) -> Result[T, LoadError]:
    match fs.read_bytes(path):
        Result.failure as failure_payload:
            var err = failure_payload.error
            err.release()
            return Result[T, LoadError].failure(error = LoadError.io)
        Result.success as payload:
            var raw = payload.value
            defer:
                raw.release()
            let data = raw.as_span()
            if data.len < HEADER_SIZE:
                return Result[T, LoadError].failure(error = LoadError.not_a_save)
            var header = Header(magic = 0u, version = 0u, payload_len = 0u, payload_hash = 0u)
            match serialize.unpack[Header](sub_span(data, 0z, HEADER_SIZE)):
                Result.failure as failure_payload:
                    var err = failure_payload.error
                    err.release()
                    return Result[T, LoadError].failure(error = LoadError.not_a_save)
                Result.success as ok:
                    header = ok.value
            if header.magic != magic_value():
                return Result[T, LoadError].failure(error = LoadError.not_a_save)
            if header.version != expected_version:
                return Result[T, LoadError].failure(error = LoadError.version_mismatch)
            let body = sub_span(data, HEADER_SIZE, data.len - HEADER_SIZE)
            if body.len != ptr_uint<-header.payload_len:
                return Result[T, LoadError].failure(error = LoadError.corrupt)
            if checksum(body) != header.payload_hash:
                return Result[T, LoadError].failure(error = LoadError.corrupt)
            match serialize.unpack[T](body):
                Result.failure as failure_payload:
                    var err = failure_payload.error
                    err.release()
                    return Result[T, LoadError].failure(error = LoadError.payload)
                Result.success as ok:
                    return Result[T, LoadError].success(value = ok.value)
