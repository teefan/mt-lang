## Shared safe file replacement primitive for in-place source writers
## (`mtc lint --fix`, `mtc repair --apply` and `mtc format --write`).
##
## Replacement bytes are staged in a sibling temporary file with the original
## mode, the target is revalidated immediately before and after the rename,
## and symbolic links, special files, multiply linked files and read-only
## targets are refused without changing any bytes.  No lint or formatter rules
## live here.

import std.fs as fs
import std.path as path_ops
import std.str as text_ops
import std.string as string

public struct SafeWriteRefusal:
    code: string.String
    message: string.String


extending SafeWriteRefusal:
    public editable function release() -> void:
        this.code.release()
        this.message.release()


function refusal(code: str, message: str) -> Option[SafeWriteRefusal]:
    return Option[SafeWriteRefusal].some(value = SafeWriteRefusal(
        code = string.String.from_str(code),
        message = string.String.from_str(message),
    ))


function refusal_owned(code: str, message: string.String) -> Option[SafeWriteRefusal]:
    return Option[SafeWriteRefusal].some(value = SafeWriteRefusal(
        code = string.String.from_str(code),
        message = message,
    ))


## Refuse targets the automatic writer must not replace: symlinks/special
## files (lstat kind is not a regular file), multiply linked files, read-only
## permissions and platforms that cannot establish a link count.  Returns none
## when safe or an actionable refusal message.
public function check_safe_write_target(path_abs: str) -> Option[SafeWriteRefusal]:
    match fs.metadata(path_abs):
        Result.failure as failure:
            var err = failure.error
            var message = string.String.create()
            message.append("cannot inspect target metadata: ")
            message.append(err.message.as_str())
            err.release()
            return refusal_owned("safe-write/inspect-failed", message)
        Result.success as payload:
            let metadata = payload.value
            if not metadata.is_file():
                return refusal(
                    "safe-write/not-regular-file",
                    "target is not a regular file (symbolic links, directories and special files are refused)",
                )
            if metadata.link_count == 0:
                return refusal(
                    "safe-write/link-count-unavailable",
                    "cannot establish target hard-link count on this platform; refusing unsafe replacement",
                )
            if metadata.link_count > 1:
                return refusal(
                    "safe-write/multiple-links",
                    "target has multiple hard links; refusing to replace a multiply linked file",
                )
            if (metadata.mode & 146) == 0:
                return refusal(
                    "safe-write/read-only",
                    "target is read-only (no write permission bits); refusing to replace it",
                )
            return Option[SafeWriteRefusal].none


## Write replacement bytes through a sibling temporary file, preserving mode
## and refusing symlinks, multiply linked and read-only targets.  Revalidates
## metadata and target bytes immediately before the rename and after it; any
## failure leaves the original bytes untouched when it has not renamed yet.
function noop_before_rename() -> void:
    pass


function noop_precommit() -> Option[SafeWriteRefusal]:
    return Option[SafeWriteRefusal].none


public function rewrite_file_safely(
    path_abs: str,
    original_text: str,
    new_text: str,
) -> Option[SafeWriteRefusal]:
    return rewrite_file_safely_hooked_precommit(
        path_abs, original_text, new_text,
        proc() -> void: noop_before_rename(),
        proc() -> Option[SafeWriteRefusal]: noop_precommit(),
    )


public function rewrite_file_safely_hooked(
    path_abs: str,
    original_text: str,
    new_text: str,
    before_rename: proc() -> void,
) -> Option[SafeWriteRefusal]:
    return rewrite_file_safely_hooked_precommit(
        path_abs,
        original_text,
        new_text,
        before_rename,
        proc() -> Option[SafeWriteRefusal]: noop_precommit(),
    )


public function rewrite_file_safely_hooked_precommit(
    path_abs: str,
    original_text: str,
    new_text: str,
    before_rename: proc() -> void,
    precommit: proc() -> Option[SafeWriteRefusal],
) -> Option[SafeWriteRefusal]:
    match check_safe_write_target(path_abs):
        Option.some as problem:
            return Option[SafeWriteRefusal].some(value = problem.value)
        Option.none:
            pass
    var initial_mode: int = 0
    var initial_links: ptr_uint = 0
    match fs.metadata(path_abs):
        Result.failure as failure:
            var err = failure.error
            var message = string.String.from_str(err.message.as_str())
            err.release()
            return refusal_owned("safe-write/io-failed", message)
        Result.success as payload:
            initial_mode = payload.value.mode
            initial_links = payload.value.link_count
    let directory = path_ops.dirname(path_abs)
    match fs.create_temporary_file(directory, "mtc-write-", ".tmp"):
        Result.failure as failure:
            var err = failure.error
            var message = string.String.from_str(err.message.as_str())
            err.release()
            return refusal_owned("safe-write/io-failed", message)
        Result.success as staged_payload:
            var staged = staged_payload.value
            defer: staged.release()
            match fs.write_bytes(
                staged.as_str(), text_ops.as_byte_span(new_text),
            ):
                Result.failure as failure:
                    var err = failure.error
                    var message = string.String.from_str(err.message.as_str())
                    err.release()
                    remove_quietly(staged.as_str())
                    return refusal_owned("safe-write/io-failed", message)
                Result.success:
                    pass
            match fs.set_permissions(staged.as_str(), initial_mode):
                Result.failure as failure:
                    var err = failure.error
                    var message = string.String.from_str(err.message.as_str())
                    err.release()
                    remove_quietly(staged.as_str())
                    return refusal_owned("safe-write/io-failed", message)
                Result.success:
                    pass
            # Verify the target is still exactly the inspected original before
            # invoking a synchronized hook and again after it.
            match fs.read_text(path_abs):
                Result.failure as failure:
                    var err = failure.error
                    var message = string.String.from_str(err.message.as_str())
                    err.release()
                    remove_quietly(staged.as_str())
                    return refusal_owned("safe-write/io-failed", message)
                Result.success as current_payload:
                    var current = current_payload.value
                    if not current.as_str().equal(original_text):
                        current.release()
                        remove_quietly(staged.as_str())
                        return refusal(
                            "safe-write/concurrent-edit",
                            "source changed concurrently before replacement; refusing to overwrite",
                        )
                    current.release()
            before_rename()
            match precommit():
                Option.some as problem:
                    remove_quietly(staged.as_str())
                    return Option[SafeWriteRefusal].some(value = problem.value)
                Option.none:
                    pass
            match fs.metadata(path_abs):
                Result.failure as failure:
                    var err = failure.error
                    var message = string.String.from_str(err.message.as_str())
                    err.release()
                    remove_quietly(staged.as_str())
                    return refusal_owned("safe-write/io-failed", message)
                Result.success as payload:
                    let now_metadata = payload.value
                    if (
                        not now_metadata.is_file()
                        or now_metadata.link_count != initial_links
                        or now_metadata.mode != initial_mode
                    ):
                        remove_quietly(staged.as_str())
                        return refusal(
                            "safe-write/metadata-changed",
                            "target metadata changed concurrently before replacement; refusing to overwrite",
                        )
            match fs.read_text(path_abs):
                Result.failure as failure:
                    var err = failure.error
                    var message = string.String.from_str(err.message.as_str())
                    err.release()
                    remove_quietly(staged.as_str())
                    return refusal_owned("safe-write/io-failed", message)
                Result.success as current_payload:
                    var current = current_payload.value
                    if not current.as_str().equal(original_text):
                        current.release()
                        remove_quietly(staged.as_str())
                        return refusal(
                            "safe-write/concurrent-edit",
                            "source changed concurrently before replacement; refusing to overwrite",
                        )
                    current.release()
            match fs.rename(staged.as_str(), path_abs):
                Result.failure as failure:
                    var err = failure.error
                    var message = string.String.from_str(err.message.as_str())
                    err.release()
                    remove_quietly(staged.as_str())
                    return refusal_owned("safe-write/io-failed", message)
                Result.success:
                    pass
            # Success must match bytes on disk; if an independent writer
            # replaced the target after our rename, report failure without
            # restoring over their edit.
            match fs.read_text(path_abs):
                Result.failure as failure:
                    var err = failure.error
                    var message = string.String.from_str(err.message.as_str())
                    err.release()
                    return refusal_owned("safe-write/io-failed", message)
                Result.success as disk_payload:
                    var disk = disk_payload.value
                    defer: disk.release()
                    if not disk.as_str().equal(new_text):
                        return refusal(
                            "safe-write/concurrent-edit",
                            "target changed concurrently after replacement; not reporting success",
                        )
            return Option[SafeWriteRefusal].none
    return refusal("safe-write/inspect-failed", "cannot inspect target")


function remove_quietly(path: str) -> void:
    match fs.remove(path):
        Result.success:
            pass
        Result.failure as failure:
            var err = failure.error
            err.release()
