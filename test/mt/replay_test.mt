## Replay recording, playback, the file round trip, and digest mixing.
## Run via `mtc test test/mt/`.
import std.fs as fs
import std.input as inp
import std.replay as replay

const PATH: str = "tmp/replay_test.bin"
const GARBAGE_PATH: str = "tmp/replay_test_garbage.bin"


function ensure_tmp() -> void:
    if fs.is_directory("tmp"):
        return
    match fs.create_directories("tmp"):
        Result.failure as failure_payload:
            var error = failure_payload.error
            error.release()
            expect(false, "could not create tmp/")
        Result.success:
            pass


@[test]
function test_record_copies_the_snapshot() -> void:
    var recorder = replay.create(4)
    defer:
        recorder.release()
    var snapshot = inp.InputSnapshot.create()
    snapshot.set_key(65, true)
    snapshot.push_text('M')
    expect(recorder.record(ref_of(snapshot), 7u), "recorded")
    # Mutating the live snapshot must not rewrite the recording.
    snapshot.set_key(65, false)
    snapshot.push_text('X')
    expect_eq(recorder.len(), 1)
    match recorder.at(0):
        Option.none:
            expect(false, "frame 0 is missing")
        Option.some as recorded:
            expect(recorded.value.key_down(65), "key copied")
            expect_eq(int<-recorded.value.text_bytes().len, 1)
    match recorder.digest_at(0):
        Option.some as digest:
            expect_eq(digest.value, 7u)
        Option.none:
            expect(false, "digest 0 is missing")


@[test]
function test_capacity_refuses_the_tail() -> void:
    var recorder = replay.create(2)
    defer:
        recorder.release()
    var snapshot = inp.InputSnapshot.create()
    expect(recorder.record(ref_of(snapshot), 1u), "first")
    expect(recorder.record(ref_of(snapshot), 2u), "second")
    expect(not recorder.record(ref_of(snapshot), 3u), "third refused")
    expect_eq(recorder.len(), 2)
    # Do not compare the Option directly: `InputSnapshot` contains a `vec2`, and
    # struct equality over a nested struct is a separate compiler question.
    match recorder.at(2):
        Option.none:
            pass
        Option.some:
            expect(false, "frame 2 exists")


@[test]
function test_replay_file_round_trip() -> void:
    ensure_tmp()
    let _ = fs.remove(PATH)
    var recorder = replay.create(4)
    defer:
        recorder.release()
    var i = 0
    while i < 3:
        var snapshot = inp.InputSnapshot.create()
        snapshot.set_key(65 + i, true)
        snapshot.push_text(ubyte<-(65 + i))
        snapshot.set_wheel(float<-i * 0.5, float<-i * -1.25)
        expect(recorder.record(ref_of(snapshot), (uint<-i) * 11u + 1u), "recorded")
        i += 1
    match replay.save(PATH, ref_of(recorder)):
        Result.failure:
            expect(false, "save failed")
        Result.success:
            pass
    var loaded = replay.create(0)
    match replay.load(PATH):
        Result.failure:
            expect(false, "load failed")
        Result.success as ok:
            loaded.release()
            loaded = ok.value
    defer:
        loaded.release()
    expect_eq(loaded.len(), 3)
    i = 0
    while i < 3:
        match loaded.at(i):
            Option.none:
                expect(false, "frame missing")
            Option.some as frame:
                expect(frame.value.key_down(65 + i), "key restored")
                expect_eq(int<-frame.value.text_bytes().len, 1)
                let w = frame.value.wheel_delta()
                expect_eq(w.x, float<-i * 0.5)
                expect_eq(w.y, float<-i * -1.25)
        match loaded.digest_at(i):
            Option.some as digest:
                expect_eq(digest.value, (uint<-i) * 11u + 1u)
            Option.none:
                expect(false, "digest missing")
        i += 1
    let _ = fs.remove(PATH)


@[test]
function test_replay_rejects_garbage() -> void:
    ensure_tmp()
    let _ = fs.remove(GARBAGE_PATH)
    match fs.write_text(GARBAGE_PATH, "not a replay"):
        Result.failure as failure_payload:
            var error = failure_payload.error
            error.release()
            expect(false, "could not write the garbage fixture")
        Result.success:
            pass
    match replay.load(GARBAGE_PATH):
        Result.failure as failure_payload:
            expect(failure_payload.error == replay.ReplayError.not_a_replay, "typed failure")
        Result.success:
            expect(false, "garbage loaded as a replay")
    let _ = fs.remove(GARBAGE_PATH)


@[test]
function test_digest_is_stable_and_sensitive() -> void:
    let base = replay.DIGEST_OFFSET
    expect_eq(replay.digest_uint(base, 42u), replay.digest_uint(base, 42u))
    expect(replay.digest_uint(base, 42u) != replay.digest_uint(base, 43u), "uint differs")
    expect(replay.digest_int(base, -1) != replay.digest_int(base, 1), "int differs")
    expect(replay.digest_float(base, 1.0) != replay.digest_float(base, 1.5), "float differs")
    expect(replay.digest_bool(base, true) != replay.digest_bool(base, false), "bool differs")
    expect(replay.digest_ulong(base, 1ul) != replay.digest_ulong(base, 0x100000001ul), "ulong high word")
    expect(replay.digest_str(base, "a") != replay.digest_str(base, "ab"), "length differs")
    expect(replay.digest_str(base, "milk") != replay.digest_str(base, "Milk"), "bytes differ")
