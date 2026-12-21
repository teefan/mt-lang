#!/usr/bin/env bash
# Process-level smoke test for std.fs.durable: nonblocking/blocking lock
# contention, lock release on process exit, and concurrent readers/writers
# observing only complete old-or-new atomic file contents.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
MTC="${1:-$ROOT/build/stage2/mtc}"
if [ ! -x "$MTC" ]; then
    echo "fs_durable_smoke: compiler not executable: $MTC" >&2
    exit 1
fi
MTC="$(cd "$(dirname "$MTC")" && pwd)/$(basename "$MTC")"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mtc-durable-smoke.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT
WORK="$TMP_DIR/work"
mkdir -p "$WORK"

cat >"$TMP_DIR/probe.mt" <<'MT'
import std.env as env_mod
import std.fmt as fmt
import std.fs as fs
import std.fs.durable as durable
import std.string as string
import std.time as time_mod

function arg_at(args: span[str], index: ptr_uint) -> str:
    if index >= args.len:
        return ""
    return unsafe: read(args.data + index)


function parse_uint(text: str) -> ptr_uint:
    var result: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text.len:
        let b = text.byte_at(index)
        if b < 48 or b > 57:
            fatal(c"durable smoke probe: invalid number")
        result = result * 10 + ptr_uint<-(b - 48)
        index += 1
    return result


function make_pattern(byte_value: ubyte, count: ptr_uint) -> string.String:
    var result = string.String.with_capacity(count)
    var index: ptr_uint = 0
    while index < count:
        result.push_byte(byte_value)
        index += 1
    return result


function write_marker(path: str, text: str) -> void:
    match fs.write_text(path, text):
        Result.failure as failure:
            var err = failure.error
            err.release()
            fatal(c"durable smoke probe: marker write failed")
        Result.success:
            pass


function mode_write_pattern(args: span[str]) -> int:
    let target = arg_at(args, 2)
    let letter = arg_at(args, 3)
    let count = parse_uint(arg_at(args, 4))
    let iterations = parse_uint(arg_at(args, 5))
    if letter.len != 1:
        return 2
    var pattern = make_pattern(letter.byte_at(0), count)
    defer: pattern.release()
    var iteration: ptr_uint = 0
    while iteration < iterations:
        match durable.write_text_atomic(target, pattern.as_str()):
            Result.failure as failure:
                var err = failure.error
                err.release()
                return 3
            Result.success as payload:
                var outcome = payload.value
                if not outcome.is_durable():
                    outcome.release()
                    return 4
                outcome.release()
        iteration += 1
    return 0


function mode_read_check(args: span[str]) -> int:
    let target = arg_at(args, 2)
    let stop_path = arg_at(args, 3)
    let report_path = arg_at(args, 4)
    let count = parse_uint(arg_at(args, 5))
    var pattern_a = make_pattern(65, count)
    defer: pattern_a.release()
    var pattern_b = make_pattern(66, count)
    defer: pattern_b.release()
    var reads: ptr_uint = 0
    while not fs.exists(stop_path):
        match fs.read_text(target):
            Result.failure as failure:
                var err = failure.error
                err.release()
                return 3
            Result.success as payload:
                var content = payload.value
                let text = content.as_str()
                let valid = text.equal(pattern_a.as_str()) or text.equal(pattern_b.as_str())
                content.release()
                if not valid:
                    return 4
                reads += 1
    var report = string.String.with_capacity(32)
    defer: report.release()
    fmt.append_ptr_uint(ref_of(report), reads)
    write_marker(report_path, report.as_str())
    return 0


function mode_lock_hold(args: span[str]) -> int:
    let lock_path = arg_at(args, 2)
    let ready_path = arg_at(args, 3)
    let release_path = arg_at(args, 4)
    var lock = durable.acquire_exclusive(lock_path) else as failure:
        failure.release()
        return 2
    write_marker(ready_path, "ready\n")
    while not fs.exists(release_path):
        let _ = time_mod.sleep_milliseconds(2)
    match lock.release():
        Result.failure as failure:
            failure.error.release()
            return 3
        Result.success:
            pass
    return 0


function mode_lock_exit(args: span[str]) -> int:
    let lock_path = arg_at(args, 2)
    let ready_path = arg_at(args, 3)
    var lock = durable.acquire_exclusive(lock_path) else as failure:
        failure.release()
        return 2
    let _ = lock
    write_marker(ready_path, "ready\n")
    # Return without releasing: process exit must drop the advisory lock.
    return 0


function mode_lock_wait(args: span[str]) -> int:
    let lock_path = arg_at(args, 2)
    let acquired_path = arg_at(args, 3)
    var lock = durable.acquire_exclusive(lock_path) else as failure:
        failure.release()
        return 2
    write_marker(acquired_path, "acquired\n")
    match lock.release():
        Result.failure as failure:
            failure.error.release()
            return 3
        Result.success:
            pass
    return 0


function mode_try_lock(args: span[str], expect_contention: bool) -> int:
    let lock_path = arg_at(args, 2)
    var attempt = durable.try_acquire_exclusive(lock_path) else as failure:
        failure.release()
        return 2
    match attempt:
        Option.none:
            if expect_contention:
                return 0
            return 1
        Option.some as payload:
            var lock = payload.value
            match lock.release():
                Result.failure as failure:
                    failure.error.release()
                    return 3
                Result.success:
                    pass
            if expect_contention:
                return 1
            return 0


public function main(args: span[str]) -> int:
    let _ = env_mod.get("PATH")
    let mode = arg_at(args, 1)
    if mode.equal("write-pattern"):
        return mode_write_pattern(args)
    if mode.equal("read-check"):
        return mode_read_check(args)
    if mode.equal("lock-hold"):
        return mode_lock_hold(args)
    if mode.equal("lock-exit"):
        return mode_lock_exit(args)
    if mode.equal("lock-wait"):
        return mode_lock_wait(args)
    if mode.equal("lock-try-contended"):
        return mode_try_lock(args, true)
    if mode.equal("lock-try-free"):
        return mode_try_lock(args, false)
    return 2
MT

"$MTC" build "$TMP_DIR/probe.mt" -I "$ROOT" --no-cache -o "$TMP_DIR/probe" >/dev/null
PROBE="$TMP_DIR/probe"

wait_for_file() {
    local path="$1"
    local tries=0
    while [ ! -f "$path" ]; do
        tries=$((tries + 1))
        if [ "$tries" -gt 400 ]; then
            echo "fs_durable_smoke: timed out waiting for $path" >&2
            exit 1
        fi
        sleep 0.01
    done
}

# Nonblocking contention, blocking acquisition ordering, and explicit release.
LOCK="$WORK/lockdir/project.lock"
READY="$WORK/holder.ready"
RELEASE="$WORK/holder.release"
"$PROBE" lock-hold "$LOCK" "$READY" "$RELEASE" &
HOLDER=$!
wait_for_file "$READY"
"$PROBE" lock-try-contended "$LOCK"
WAITER_ACQUIRED="$WORK/waiter.acquired"
"$PROBE" lock-wait "$LOCK" "$WAITER_ACQUIRED" &
WAITER=$!
sleep 0.05
if [ -f "$WAITER_ACQUIRED" ]; then
    echo "fs_durable_smoke: blocking lock acquisition did not block" >&2
    kill "$HOLDER" "$WAITER" 2>/dev/null || true
    exit 1
fi
touch "$RELEASE"
wait "$HOLDER"
wait "$WAITER"
if [ ! -f "$WAITER_ACQUIRED" ]; then
    echo "fs_durable_smoke: waiter did not acquire lock after release" >&2
    exit 1
fi
"$PROBE" lock-try-free "$LOCK"
echo "ok   - nonblocking contention, blocking acquisition and explicit release"

# Process exit releases an advisory lock without explicit release.
EXIT_READY="$WORK/exit.ready"
"$PROBE" lock-exit "$LOCK" "$EXIT_READY"
wait_for_file "$EXIT_READY"
"$PROBE" lock-try-free "$LOCK"
echo "ok   - process exit released advisory lock"

# Concurrent readers observe complete old-or-new contents across atomic writes.
TARGET="$WORK/content.bin"
STOP="$WORK/stop"
REPORT="$WORK/reads"
COUNT=16384
ITERATIONS=80
"$PROBE" write-pattern "$TARGET" A "$COUNT" 1
"$PROBE" read-check "$TARGET" "$STOP" "$REPORT" "$COUNT" &
READER=$!
sleep 0.02
"$PROBE" write-pattern "$TARGET" A "$COUNT" "$ITERATIONS" &
WRITER_A=$!
"$PROBE" write-pattern "$TARGET" B "$COUNT" "$ITERATIONS" &
WRITER_B=$!
wait "$WRITER_A"
wait "$WRITER_B"
touch "$STOP"
wait "$READER"
if [ ! -f "$REPORT" ]; then
    echo "fs_durable_smoke: reader produced no report" >&2
    exit 1
fi
READS="$(cat "$REPORT")"
if [ "$READS" -le 0 ]; then
    echo "fs_durable_smoke: reader observed no valid reads" >&2
    exit 1
fi
python3 - "$TARGET" "$COUNT" <<'PY'
import pathlib, sys
data = pathlib.Path(sys.argv[1]).read_text()
count = int(sys.argv[2])
if len(data) != count or data not in ("A" * count, "B" * count):
    raise SystemExit("final target is not one complete pattern")
PY
echo "ok   - concurrent readers/writers observed only complete old-or-new files ($READS reads)"
echo "fs_durable_smoke: OK"
