## Small transaction helpers for semantic-rename apply.
##
## These helpers own only disk readback/rollback primitives and do not depend on
## RenamePlan types (avoids dependency cycles). Callers map outcomes to rename
## diagnostics.
import std.fs as fs
import std.string as string

import mtc.safe_write as safe_write_mod


## Read the current on-disk bytes into `dest`. Returns Some(error message) on
## failure, None on success. Uses read_bytes so equality is byte-exact.
public function read_disk_into(path_abs: str, dest: ref[string.String]) -> Option[string.String]:
    match fs.read_bytes(path_abs):
        Result.failure as failure:
            var err = failure.error
            var msg = string.String.from_str(err.message.as_str())
            err.release()
            return Option[string.String].some(value = msg)
        Result.success as payload:
            var bytes_val = payload.value
            let text = bytes_val.as_str() else:
                bytes_val.release()
                return Option[string.String].some(value = string.String.from_str("file is not valid UTF-8"))
            var next = string.String.from_str(text)
            bytes_val.release()
            unsafe:
                read(dest).release()
                read(dest) = next
            return Option[string.String].none


## True when the current on-disk bytes exactly match the expected candidate.
public function disk_matches_candidate(disk: str, candidate: str) -> bool:
    return disk.equal(candidate)


## Restore original bytes only when disk still equals the candidate bytes this
## transaction wrote. Never overwrites a newer external writer.
public function rollback_original_if_candidate(
    path_abs: str,
    current_candidate: str,
    original: str,
) -> Option[safe_write_mod.SafeWriteRefusal]:
    return safe_write_mod.rewrite_file_safely(path_abs, current_candidate, original)
