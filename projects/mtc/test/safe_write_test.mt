## Guarded safe-write primitive regressions used by rename apply.
## Run with: mtc test projects/mtc

import std.fs as fs
import std.path as path_ops
import std.string as string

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


@[test]
function test_safe_write_rejects_concurrent_change_and_preserves_newer_writer() -> void:
    var root = make_temp("mt-safe-write-")
    defer: remove_temp(ref_of(root))
    var path = path_ops.join(root.as_str(), "score.mt")
    defer: path.release()
    fs.write_text(path.as_str(), "old\n").expect("seed")
    let hook_path = path.as_str()
    let newer = "newer writer\n"
    let hook = proc() -> void:
        match fs.write_text(hook_path, newer):
            Result.success:
                pass
            Result.failure as failure:
                var err = failure.error
                err.release()
    let refused = safe_write_mod.rewrite_file_safely_hooked(path.as_str(), "old\n", "candidate\n", hook)
    match refused:
        Option.some as message:
            var text = message.value
            expect(text.as_str().contains_substring("concurrently"), "concurrent change is reported")
            text.release()
        Option.none:
            expect(false, "concurrent change must be refused")
    var disk = fs.read_text(path.as_str()).expect("read")
    defer: disk.release()
    expect(disk.as_str().equal(newer), "newer writer bytes are preserved")


@[test]
function test_safe_write_precommit_refusal_preserves_original() -> void:
    var root = make_temp("mt-safe-write-precommit-")
    defer: remove_temp(ref_of(root))
    var path = path_ops.join(root.as_str(), "score.mt")
    defer: path.release()
    fs.write_text(path.as_str(), "old\n").expect("seed")
    let hook = proc() -> void:
        pass
    let precommit = proc() -> Option[string.String]:
        return Option[string.String].some(value = string.String.from_str("dependency drift"))
    let refused = safe_write_mod.rewrite_file_safely_hooked_precommit(
        path.as_str(), "old\n", "candidate\n", hook, precommit,
    )
    match refused:
        Option.some as message:
            var text = message.value
            expect(text.as_str().equal("dependency drift"), "precommit refusal is surfaced")
            text.release()
        Option.none:
            expect(false, "precommit refusal must stop replacement")
    var disk = fs.read_text(path.as_str()).expect("read")
    defer: disk.release()
    expect(disk.as_str().equal("old\n"), "original bytes preserved on precommit refusal")


@[test]
function test_safe_write_rollback_does_not_overwrite_newer_writer() -> void:
    var root = make_temp("mt-safe-write-rollback-")
    defer: remove_temp(ref_of(root))
    var path = path_ops.join(root.as_str(), "score.mt")
    defer: path.release()
    ## Simulate: candidate was written, but a newer writer replaced it before rollback.
    fs.write_text(path.as_str(), "newer writer\n").expect("newer writer")
    let hook = proc() -> void:
        pass
    ## Rollback attempt: expect candidate bytes, want to restore original.
    let refused = safe_write_mod.rewrite_file_safely_hooked(path.as_str(), "candidate\n", "original\n", hook)
    match refused:
        Option.some as message:
            var text = message.value
            expect(text.as_str().contains_substring("concurrently"), "rollback refuses when bytes changed")
            text.release()
        Option.none:
            expect(false, "rollback must not overwrite newer writer")
    var disk = fs.read_text(path.as_str()).expect("read")
    defer: disk.release()
    expect(disk.as_str().equal("newer writer\n"), "newer writer bytes preserved")
