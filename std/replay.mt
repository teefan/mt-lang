## Deterministic input replay: record the snapshots a game steps on, play them
## back, and compare a per-frame state digest.
##
## The primitive this composes already exists: `InputSnapshot` is a fixed-size
## value because the tick sees only latched input, so a recorder is a list of
## snapshots.  The missing pieces were playback, a file format, and a digest the
## game can build from its own state.
##
## **The digest belongs to the game.**  Only a game knows which fields are state;
## this module provides the mixing functions and the recorder stores one digest
## per frame.  A replay is correct when every replayed digest matches the
## recording, so the first divergence names the frame, not the symptom.
##
## **A replay is not a save.**  It is a test artifact: no migration story, no
## atomic-rename requirement, and a stale file is a broken fixture rather than a
## player's lost progress.  The header still carries a magic and a version so a
## mismatched file fails loudly instead of desynchronising.
import std.binary as bin
import std.fs as fs
import std.input as inp
import std.serialize as serialize
import std.vec as vec

## Magic bytes at the start of a replay file.
public const MAGIC: str = "MTRP"
## The file layout version.  Bump it when the header or the snapshot layout
## changes; a replay is regenerated, not migrated.
public const FORMAT_VERSION: uint = 1
## The default recorder capacity.  A capacity of zero means unbounded.
public const DEFAULT_CAPACITY: int = 4096

## A corrupt header cannot be allowed to request an unbounded allocation.
const MAX_FRAMES: uint = 1000000

## The starting value of a game's state digest.  The prime and the rolling mix
## stay internal; a game composes `digest_*` calls from this seed.
public const DIGEST_OFFSET: uint = 2166136261u
const DIGEST_PRIME: uint = 16777619u

public enum ReplayError: ubyte
    io = 0
    not_a_replay = 1
    version_mismatch = 2
    corrupt = 3


## One recorded frame: the input the tick saw and the state digest it produced.
struct Frame:
    input: inp.InputSnapshot
    digest: uint

## An in-memory recording.  `frames` grows up to `capacity` and then refuses
## further records rather than silently dropping the tail.
public struct Recorder:
    frames: vec.Vec[Frame]
    capacity: int


## A recorder with room for `capacity` frames.  Zero (or negative) means
## `DEFAULT_CAPACITY`; a caller that knows its run length sizes it exactly.
public function create(capacity: int) -> Recorder:
    var result = Recorder(frames = vec.Vec[Frame].create(), capacity = capacity)
    if result.capacity <= 0:
        result.capacity = DEFAULT_CAPACITY
    return result


extending Recorder:
    ## Append one frame.  False when the recorder is full, which a caller must
    ## check: a replay missing its tail would compare fewer frames than it ran.
    public editable function record(snapshot: ref[inp.InputSnapshot], digest: uint) -> bool:
        if this.frames.len() >= ptr_uint<-this.capacity:
            return false
        this.frames.push(Frame(input = unsafe: read(snapshot), digest = digest))
        return true

    public function len() -> int:
        return int<-this.frames.len()

    ## The input for `index`, or none when the recording is shorter.
    public function at(index: int) -> Option[inp.InputSnapshot]:
        if index < 0:
            return Option[inp.InputSnapshot].none
        match this.frames.at(ptr_uint<-index):
            Option.some as frame:
                return Option[inp.InputSnapshot].some(value = frame.value.input)
            Option.none:
                return Option[inp.InputSnapshot].none

    ## The digest recorded after `index`, or none when the recording is shorter.
    public function digest_at(index: int) -> Option[uint]:
        if index < 0:
            return Option[uint].none
        match this.frames.at(ptr_uint<-index):
            Option.some as frame:
                return Option[uint].some(value = frame.value.digest)
            Option.none:
                return Option[uint].none

    public editable function release() -> void:
        this.frames.release()


## Four bytes of `MAGIC` as the little-endian integer the header stores.
function magic_value() -> uint:
    var value: uint = 0u
    var i: ptr_uint = 0
    while i < MAGIC.len:
        value = value | uint<-MAGIC.byte_at(i) << uint<-(i * 8)
        i += 1
    return value


## Read one uint, releasing the reader's error on failure.
function read_u32(reader: ref[bin.Reader]) -> Option[uint]:
    match reader.read_uint():
        Result.success as ok:
            return Option[uint].some(value = ok.value)
        Result.failure as failure_payload:
            var error = failure_payload.error
            error.release()
            return Option[uint].none


## Write `recorder` to `path`.
##
## Layout: a 16-byte header (`magic`, `version`, `count`, `input_size`) followed
## by `count` entries of one digest plus the packed snapshot.  The input size is
## in the header so a reader rejects a fixture recorded before a snapshot layout
## change instead of unpacking across frame boundaries.
public function save(path: str, recorder: ref[Recorder]) -> Result[bool, ReplayError]:
    var writer = bin.Writer.create()
    defer:
        writer.release()
    let input_size = size_of (inp.InputSnapshot)
    writer.write_uint(magic_value())
    writer.write_uint(FORMAT_VERSION)
    writer.write_uint(uint<-recorder.len())
    writer.write_uint(uint<-input_size)
    var i: ptr_uint = 0
    while i < recorder.frames.len():
        match recorder.frames.at(i):
            Option.none:
                return Result[bool, ReplayError].failure(error = ReplayError.corrupt)
            Option.some as frame:
                writer.write_uint(frame.value.digest)
                var payload = serialize.pack(ref_of(frame.value.input))
                writer.write_bytes(payload.as_span())
                payload.release()
        i += 1
    match fs.write_bytes(path, writer.as_span()):
        Result.success:
            return Result[bool, ReplayError].success(value = true)
        Result.failure as failure_payload:
            var error = failure_payload.error
            error.release()
            return Result[bool, ReplayError].failure(error = ReplayError.io)


## Read `path` into a fresh recorder.
##
## The header is validated before any allocation: magic, version, snapshot size,
## a frame-count cap, and that the remaining bytes cover every entry.  A
## truncated or stale recording is a typed error, never a partial playback.
public function load(path: str) -> Result[Recorder, ReplayError]:
    match fs.read_bytes(path):
        Result.failure as failure_payload:
            var error = failure_payload.error
            error.release()
            return Result[Recorder, ReplayError].failure(error = ReplayError.io)
        Result.success as payload:
            var raw = payload.value
            defer:
                raw.release()
            let data = raw.as_span()
            var reader = bin.reader(data)
            let magic = read_u32(ref_of(reader)) else:
                return Result[Recorder, ReplayError].failure(error = ReplayError.not_a_replay)
            let version = read_u32(ref_of(reader)) else:
                return Result[Recorder, ReplayError].failure(error = ReplayError.not_a_replay)
            let count = read_u32(ref_of(reader)) else:
                return Result[Recorder, ReplayError].failure(error = ReplayError.not_a_replay)
            let input_size = read_u32(ref_of(reader)) else:
                return Result[Recorder, ReplayError].failure(error = ReplayError.not_a_replay)
            if magic != magic_value():
                return Result[Recorder, ReplayError].failure(error = ReplayError.not_a_replay)
            if version != FORMAT_VERSION:
                return Result[Recorder, ReplayError].failure(error = ReplayError.version_mismatch)
            if ptr_uint<-input_size != size_of (inp.InputSnapshot):
                return Result[Recorder, ReplayError].failure(error = ReplayError.version_mismatch)
            if count > MAX_FRAMES:
                return Result[Recorder, ReplayError].failure(error = ReplayError.corrupt)
            let needed = ptr_uint<-count * (4 + ptr_uint<-input_size)
            if reader.remaining() < needed:
                return Result[Recorder, ReplayError].failure(error = ReplayError.corrupt)
            var result = create(int<-count)
            var i: ptr_uint = 0
            while i < ptr_uint<-count:
                let digest = read_u32(ref_of(reader)) else:
                    result.release()
                    return Result[Recorder, ReplayError].failure(error = ReplayError.corrupt)
                let frame_span = reader.read_span(ptr_uint<-input_size) else:
                    result.release()
                    return Result[Recorder, ReplayError].failure(error = ReplayError.corrupt)
                match serialize.unpack[inp.InputSnapshot](frame_span):
                    Result.failure as failure_payload:
                        var error = failure_payload.error
                        error.release()
                        result.release()
                        return Result[Recorder, ReplayError].failure(error = ReplayError.corrupt)
                    Result.success as ok:
                        result.frames.push(Frame(input = ok.value, digest = digest))
                i += 1
            return Result[Recorder, ReplayError].success(value = result)


## Rolling FNV-1a mix of one byte.  The game starts at `DIGEST_OFFSET` and calls
## the typed helpers below over the state it considers gameplay.
function mix_byte(hash: uint, value: ubyte) -> uint:
    return (hash ^ uint<-value) * DIGEST_PRIME


public function digest_uint(hash: uint, value: uint) -> uint:
    var h = hash
    var i: ptr_uint = 0
    while i < 4:
        h = mix_byte(h, ubyte<-((value >> uint<-(i * 8)) & uint<-0xFF))
        i += 1
    return h


public function digest_int(hash: uint, value: int) -> uint:
    return digest_uint(hash, uint<-value)


public function digest_ulong(hash: uint, value: ulong) -> uint:
    var h = digest_uint(hash, uint<-value)
    h = digest_uint(h, uint<-(value >> 32ul))
    return h


public function digest_float(hash: uint, value: float) -> uint:
    return digest_uint(hash, unsafe: reinterpret[uint](value))


public function digest_bool(hash: uint, value: bool) -> uint:
    return digest_uint(hash, if value: 1u else: 0u)


public function digest_str(hash: uint, value: str) -> uint:
    var h = digest_uint(hash, uint<-value.len)
    var i: ptr_uint = 0
    while i < value.len:
        h = mix_byte(h, value.byte_at(i))
        i += 1
    return h
