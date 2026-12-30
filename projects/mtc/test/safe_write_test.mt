## Native regression tests for the shared safe file replacement primitive
## used by `mtc format --write`, `mtc lint --fix` and `mtc repair --apply`:
## regular writes preserve mode and clean temporary files; symlinks, hard
## links and read-only targets are refused; write failures leave bytes
## untouched; concurrent edits and metadata changes are revalidated.
## Run with: mtc test projects/mtc

import std.fs as fs
import std.path as path_ops
import std.process as process_mod
import std.string as string
import std.vec as vec

import mtc.safe_write as safe_write_mod


function make_temp(prefix: str) -> string.String:
    var created = fs.create_temporary_directory_in_system_temp(prefix).expect("temp directory")
    let resolved = fs.canonicalize(created.as_str()) else:
        return created
    created.release()
    return resolved


function remove_temp(root: ref[string.String]) -> void:
    match fs.remove_tree(root.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    root.release()


function make_symlink(target: str, link_path: str) -> bool:
    var command = vec.Vec[str].create()
    defer: command.release()
    command.push("ln")
    command.push("-s")
    command.push(target)
    command.push(link_path)
    var linked = false
    match process_mod.capture(command.as_span()):
        Result.failure as failure:
            var reason = failure.error
            reason.release()
        Result.success as captured:
            var done = captured.value
            done.release()
            linked = true
    return linked


function count_entries(path: str) -> ptr_uint:
    match fs.list_entries(path):
        Result.success as payload:
            var entries = payload.value
            let count = entries.len()
            entries.release()
            return count
        Result.failure as failure:
            var error = failure.error
            error.release()
            return 0


function require_file_text(path: str, expected: str) -> void:
    match fs.read_text(path):
        Result.success as payload:
            var content = payload.value
            defer: content.release()
            if not content.as_str().equal(expected):
                fatal(c"safe_write test: file bytes changed unexpectedly")
        Result.failure as failure:
            var error = failure.error
            error.release()
            fatal(c"safe_write test: file unreadable")


function require_refusal(target: str, original_text: str, updated_text: str, needle: str) -> void:
    match safe_write_mod.rewrite_file_safely(target, original_text, updated_text):
        Option.some as refusal:
            var reason = refusal.value
            defer: reason.release()
            if not reason.message.as_str().contains_substring(needle):
                fatal(c"safe_write test: refusal reason missing expected detail")
        Option.none:
            fatal(c"safe_write test: expected refusal")


@[test]
function test_safe_write_regular_preserves_mode_cleanup_and_revalidation() -> void:
    var root = make_temp("mt-safe-write-regular-")
    defer: remove_temp(ref_of(root))
    var target = path_ops.join(root.as_str(), "target.mt")
    defer: target.release()
    let original = "public function value() -> int:\n    return 1\n"
    let updated = "public function value() -> int:\n    return 2\n"
    fs.write_text(target.as_str(), original).expect("write target")
    fs.set_permissions(target.as_str(), 416).expect("chmod 0640")
    let before_entries = count_entries(root.as_str())

    match safe_write_mod.rewrite_file_safely(target.as_str(), original, updated):
        Option.some as refusal:
            var reason = refusal.value
            reason.release()
            fatal(c"safe_write test: regular file unexpectedly refused")
        Option.none:
            pass
    require_file_text(target.as_str(), updated)
    let metadata = fs.metadata(target.as_str()).expect("target metadata")
    if int<-metadata.mode != 416:
        fatal(c"safe_write test: regular mode not preserved")
    if count_entries(root.as_str()) != before_entries:
        fatal(c"safe_write test: temporary file left after success")

    # A stale original snapshot must not overwrite the replaced bytes.
    require_refusal(target.as_str(), original, "stale\n", "changed concurrently")
    require_file_text(target.as_str(), updated)
    if count_entries(root.as_str()) != before_entries:
        fatal(c"safe_write test: temporary file left after stale refusal")


@[test]
function test_safe_write_refuses_symlink_hardlink_and_readonly_targets() -> void:
    var root = make_temp("mt-safe-write-policy-")
    defer: remove_temp(ref_of(root))
    var target = path_ops.join(root.as_str(), "target.mt")
    defer: target.release()
    var peer = path_ops.join(root.as_str(), "peer.mt")
    defer: peer.release()
    let original = "public function value() -> int:\n    return 1\n"
    let updated = "public function value() -> int:\n    return 2\n"
    fs.write_text(peer.as_str(), original).expect("write peer")

    if not make_symlink("peer.mt", target.as_str()):
        fatal(c"safe_write test: ln -s fixture")
    let symlink_entries = count_entries(root.as_str())
    require_refusal(target.as_str(), original, updated, "not a regular file")
    require_file_text(peer.as_str(), original)
    match fs.metadata(target.as_str()):
        Result.success as payload:
            if payload.value.is_file():
                fatal(c"safe_write test: symlink was replaced with a regular file")
        Result.failure as failure:
            var error = failure.error
            error.release()
            fatal(c"safe_write test: refused symlink disappeared")
    if count_entries(root.as_str()) != symlink_entries:
        fatal(c"safe_write test: temporary file left after symlink refusal")
    fs.remove(target.as_str()).expect("remove symlink")

    fs.hardlink(peer.as_str(), target.as_str()).expect("hardlink target")
    let hardlink_entries = count_entries(root.as_str())
    require_refusal(target.as_str(), original, updated, "hard links")
    require_file_text(peer.as_str(), original)
    require_file_text(target.as_str(), original)
    if fs.metadata(target.as_str()).expect("hardlink metadata").link_count != 2:
        fatal(c"safe_write test: hard link count changed")
    if count_entries(root.as_str()) != hardlink_entries:
        fatal(c"safe_write test: temporary file left after hardlink refusal")
    fs.remove(target.as_str()).expect("remove hard link")

    fs.write_text(target.as_str(), original).expect("restore target")
    fs.set_permissions(target.as_str(), 292).expect("chmod read-only")
    let readonly_entries = count_entries(root.as_str())
    require_refusal(target.as_str(), original, updated, "read-only")
    require_file_text(target.as_str(), original)
    if int<-fs.metadata(target.as_str()).expect("readonly metadata").mode != 292:
        fatal(c"safe_write test: read-only mode changed")
    if count_entries(root.as_str()) != readonly_entries:
        fatal(c"safe_write test: temporary file left after read-only refusal")
    fs.set_permissions(target.as_str(), 416).expect("restore mode")


@[test]
function test_safe_write_hook_revalidates_edits_and_metadata_with_cleanup() -> void:
    var root = make_temp("mt-safe-write-hook-")
    defer: remove_temp(ref_of(root))
    var target = path_ops.join(root.as_str(), "target.mt")
    defer: target.release()
    let original = "public function value() -> int:\n    return 1\n"
    let updated = "public function value() -> int:\n    return 2\n"
    let concurrent = "public function value() -> int:\n    return 3\n"
    fs.write_text(target.as_str(), original).expect("write target")
    fs.set_permissions(target.as_str(), 420).expect("chmod 0644")

    # A concurrent writer runs inside the replacement hook; the stale staged
    # bytes are discarded, the other edit is preserved and no temp remains.
    let hook_path = target.as_str()
    let hook_text = concurrent
    let edit_hook = proc() -> void:
        match fs.write_text(hook_path, hook_text):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
    match safe_write_mod.rewrite_file_safely_hooked(
        target.as_str(), original, updated, edit_hook,
    ):
        Option.some as refusal:
            var reason = refusal.value
            defer: reason.release()
            if not reason.message.as_str().contains_substring("changed concurrently"):
                fatal(c"safe_write test: hook edit refusal reason mismatch")
        Option.none:
            fatal(c"safe_write test: hook edit was not refused")
    require_file_text(target.as_str(), concurrent)
    if count_entries(root.as_str()) != 1:
        fatal(c"safe_write test: temporary file left after hook edit refusal")

    # A metadata-only concurrent change (mode) is refused before rename and
    # leaves the original bytes in place with no temporary sibling.
    fs.write_text(target.as_str(), original).expect("restore target")
    fs.set_permissions(target.as_str(), 420).expect("restore target mode")
    let mode_hook = proc() -> void:
        match fs.set_permissions(target.as_str(), 384):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
    match safe_write_mod.rewrite_file_safely_hooked(
        target.as_str(), original, updated, mode_hook,
    ):
        Option.some as refusal:
            var reason = refusal.value
            defer: reason.release()
            if not reason.message.as_str().contains_substring("metadata changed concurrently"):
                fatal(c"safe_write test: metadata refusal reason mismatch")
        Option.none:
            fatal(c"safe_write test: metadata change was not refused")
    require_file_text(target.as_str(), original)
    if int<-fs.metadata(target.as_str()).expect("metadata after hook").mode != 384:
        fatal(c"safe_write test: hook mode change lost")
    if count_entries(root.as_str()) != 1:
        fatal(c"safe_write test: temporary file left after metadata refusal")


@[test]
function test_safe_write_parent_directory_failure_preserves_bytes_and_cleans_temp() -> void:
    var root = make_temp("mt-safe-write-parent-")
    defer: remove_temp(ref_of(root))
    var locked_dir = path_ops.join(root.as_str(), "locked")
    defer: locked_dir.release()
    fs.create_directories(locked_dir.as_str()).expect("create locked dir")
    var target = path_ops.join(locked_dir.as_str(), "target.mt")
    defer: target.release()
    let original = "public function value() -> int:\n    return 1\n"
    fs.write_text(target.as_str(), original).expect("write target")
    fs.set_permissions(locked_dir.as_str(), 365).expect("chmod read-only dir")
    var refused = false
    match safe_write_mod.rewrite_file_safely(target.as_str(), original, "updated\n"):
        Option.some as refusal:
            var reason = refusal.value
            refused = reason.message.as_str().len > 0
            reason.release()
        Option.none:
            pass
    fs.set_permissions(locked_dir.as_str(), 493).expect("restore dir mode")
    if not refused:
        fatal(c"safe_write test: read-only parent write was not refused")
    require_file_text(target.as_str(), original)
    if count_entries(locked_dir.as_str()) != 1:
        fatal(c"safe_write test: temporary file left after parent write failure")


@[test]
function test_safe_write_precommit_refusal_preserves_original() -> void:
    var root = make_temp("mt-safe-write-precommit-")
    defer: remove_temp(ref_of(root))
    var path = path_ops.join(root.as_str(), "score.mt")
    defer: path.release()
    fs.write_text(path.as_str(), "old\n").expect("seed")
    let hook = proc() -> void:
        pass
    let precommit = proc() -> Option[safe_write_mod.SafeWriteRefusal]:
        return Option[safe_write_mod.SafeWriteRefusal].some(value = safe_write_mod.SafeWriteRefusal(
            code = string.String.from_str("test/drift"),
            message = string.String.from_str("dependency drift"),
        ))
    let refused = safe_write_mod.rewrite_file_safely_hooked_precommit(
        path.as_str(), "old\n", "candidate\n", hook, precommit,
    )
    match refused:
        Option.some as problem:
            var refusal = problem.value
            if not refusal.message.as_str().equal("dependency drift"):
                fatal(c"safe_write test: precommit refusal not surfaced")
            refusal.release()
        Option.none:
            fatal(c"safe_write test: precommit refusal must stop replacement")
    require_file_text(path.as_str(), "old\n")


@[test]
function test_safe_write_rollback_does_not_overwrite_newer_writer() -> void:
    var root = make_temp("mt-safe-write-rollback-")
    defer: remove_temp(ref_of(root))
    var path = path_ops.join(root.as_str(), "score.mt")
    defer: path.release()
    fs.write_text(path.as_str(), "newer writer\n").expect("newer writer")
    let hook = proc() -> void:
        pass
    let refused = safe_write_mod.rewrite_file_safely_hooked(path.as_str(), "candidate\n", "original\n", hook)
    match refused:
        Option.some as problem:
            var refusal = problem.value
            if not refusal.message.as_str().contains_substring("concurrently"):
                fatal(c"safe_write test: rollback should refuse concurrent change")
            refusal.release()
        Option.none:
            fatal(c"safe_write test: rollback must not overwrite newer writer")
    require_file_text(path.as_str(), "newer writer\n")
