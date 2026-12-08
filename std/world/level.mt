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
    let header = Header(magic = magic_value(), version = FORMAT_VERSION, payload_len = uint<-payload_span.len, payload_hash = checksum(payload_span))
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
