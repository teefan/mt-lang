import std.fs as fs
import std.fs.durable as durable
import std.path as path_ops
import std.string as string


@[test]
function test_durable_atomic_text_bytes_and_cleanup() -> void:
    var dir = create_temp_dir()
    defer:
        remove_temp_dir(dir.as_str())
        dir.release()
    var target = path_ops.join(dir.as_str(), "nested/dir/target.txt")
    defer: target.release()

    var outcome = durable.write_text_atomic(target.as_str(), "first value") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect(outcome.is_durable())
    expect_eq(outcome.detail.as_str(), "")
    outcome.release()

    var content = fs.read_text(target.as_str()) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: content.release()
    expect_eq(content.as_str(), "first value")

    let byte_source = "second bytes"
    var bytes_outcome = durable.write_bytes_atomic(
        target.as_str(),
        text_ops_as_span(byte_source),
    ) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect(bytes_outcome.is_durable())
    bytes_outcome.release()
    var content_after_bytes = fs.read_text(target.as_str()) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: content_after_bytes.release()
    expect_eq(content_after_bytes.as_str(), "second bytes")

    var parent = path_ops.join(dir.as_str(), "nested/dir")
    defer: parent.release()
    var entries = fs.list_entries(parent.as_str()) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: entries.release()
    expect_eq(entries.len(), 1z)
    expect(entries.contains("target.txt"))

    var empty_path = ""
    var invalid = durable.write_text_atomic(empty_path, "x") else as failure:
        expect_eq(failure.kind, durable.ErrorKind.invalid_argument)
        failure.release()
        return
    invalid.release()
    expect(false, "empty atomic path accepted")

    var blocker = path_ops.join(dir.as_str(), "blocker")
    defer: blocker.release()
    var blocker_write = durable.write_text_atomic(blocker.as_str(), "file") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    blocker_write.release()
    var blocked_target = path_ops.join(blocker.as_str(), "child.txt")
    defer: blocked_target.release()
    var blocked = durable.write_text_atomic(blocked_target.as_str(), "value") else as failure:
        expect_eq(failure.kind, durable.ErrorKind.directory_create_failed)
        failure.release()
        return
    blocked.release()
    expect(false, "atomic write below non-directory accepted")


@[test]
function test_injected_failures_before_after_rename_and_cleanup() -> void:
    var dir = create_temp_dir()
    defer:
        remove_temp_dir(dir.as_str())
        dir.release()
    var target = path_ops.join(dir.as_str(), "target.txt")
    defer: target.release()

    var initial = durable.write_text_atomic(target.as_str(), "old") else as failure:
        failure.release()
        expect(false, "initial write failed")
        return
    initial.release()

    var before = durable.write_text_atomic_with(
        target.as_str(),
        "new-before-rename",
        durable.default_write_options(),
        reject_before_rename,
    ) else as failure:
        expect_eq(failure.kind, durable.ErrorKind.aborted_by_hook)
        failure.release()
        before_check_preserved(target.as_str(), "old")
        before_check_no_temp(dir.as_str(), "target.txt")
        return
    before.release()
    expect(false, "before_rename hook failure published file")

    var after_write = durable.write_text_atomic_with(
        target.as_str(),
        "new-after-write",
        durable.default_write_options(),
        reject_after_write,
    ) else as failure:
        expect_eq(failure.kind, durable.ErrorKind.aborted_by_hook)
        failure.release()
        before_check_preserved(target.as_str(), "old")
        before_check_no_temp(dir.as_str(), "target.txt")
        return
    after_write.release()
    expect(false, "after_write hook failure published file")

    var after_sync = durable.write_text_atomic_with(
        target.as_str(),
        "new-after-sync",
        durable.default_write_options(),
        reject_after_file_sync,
    ) else as failure:
        expect_eq(failure.kind, durable.ErrorKind.aborted_by_hook)
        failure.release()
        before_check_preserved(target.as_str(), "old")
        before_check_no_temp(dir.as_str(), "target.txt")
        return
    after_sync.release()
    expect(false, "after_file_sync hook failure published file")

    var after_rename = durable.write_text_atomic_with(
        target.as_str(),
        "new-after-rename",
        durable.default_write_options(),
        reject_after_rename,
    ) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect(after_rename.is_uncertain())
    expect(after_rename.detail.as_str().len > 0)
    after_rename.release()
    before_check_preserved(target.as_str(), "new-after-rename")
    before_check_no_temp(dir.as_str(), "target.txt")

    var before_parent = durable.write_text_atomic_with(
        target.as_str(),
        "new-before-parent-sync",
        durable.default_write_options(),
        reject_before_parent_sync,
    ) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect(before_parent.is_uncertain())
    expect(before_parent.detail.as_str().len > 0)
    before_parent.release()
    before_check_preserved(target.as_str(), "new-before-parent-sync")
    before_check_no_temp(dir.as_str(), "target.txt")

    var bad_parent = path_ops.join(dir.as_str(), "target.txt/child")
    defer: bad_parent.release()
    var failed = durable.write_text_atomic(bad_parent.as_str(), "never") else as failure:
        expect(
            failure.kind == durable.ErrorKind.directory_create_failed
            or failure.kind == durable.ErrorKind.temp_create_failed,
        )
        failure.release()
        before_check_preserved(target.as_str(), "new-before-parent-sync")
        return
    failed.release()
    expect(false, "write below file target accepted")


@[test]
function test_durable_writes_directory_sync_and_creation() -> void:
    var dir = create_temp_dir()
    defer:
        remove_temp_dir(dir.as_str())
        dir.release()
    var created = path_ops.join(dir.as_str(), "a/b/c")
    defer: created.release()
    var created_result = durable.create_directories_durable(created.as_str()) else as failure:
        failure.release()
        expect(false, "durable directory creation failed")
        return
    expect(created_result)
    expect(fs.is_directory(created.as_str()))
    var again = durable.create_directories_durable(created.as_str()) else as failure:
        failure.release()
        expect(false, "existing durable directory failed")
        return
    expect(again)
    var sync_ok = durable.sync_directory(created.as_str()) else as failure:
        failure.release()
        expect(false, "directory sync failed")
        return
    expect(sync_ok)
    var missing_path = path_ops.join(dir.as_str(), "missing")
    defer: missing_path.release()
    var sync_missing = durable.sync_directory(missing_path.as_str()) else as failure:
        expect_eq(failure.kind, durable.ErrorKind.directory_sync_failed)
        failure.release()
        var file_path = path_ops.join(created.as_str(), "data.txt")
        defer: file_path.release()
        var direct = durable.write_text_durable(file_path.as_str(), "direct-durable") else as inner:
            expect(false, inner.message.as_str())
            inner.release()
            return
        expect(direct)
        var direct_text = fs.read_text(file_path.as_str()) else as read_failure:
            expect(false, read_failure.message.as_str())
            read_failure.release()
            return
        expect_eq(direct_text.as_str(), "direct-durable")
        direct_text.release()
        var shorter = durable.write_text_durable(file_path.as_str(), "short") else as truncate_failure:
            expect(false, truncate_failure.message.as_str())
            truncate_failure.release()
            return
        expect(shorter)
        var truncated = fs.read_text(file_path.as_str()) else as read_failure2:
            expect(false, read_failure2.message.as_str())
            read_failure2.release()
            return
        expect_eq(truncated.as_str(), "short")
        truncated.release()
        return
    let _ = sync_missing
    expect(false, "missing directory sync succeeded")


@[test]
function test_advisory_locks_contention_and_explicit_release() -> void:
    var dir = create_temp_dir()
    defer:
        remove_temp_dir(dir.as_str())
        dir.release()
    var lock_path = path_ops.join(dir.as_str(), "locks/project.lock")
    defer: lock_path.release()

    var exclusive = durable.try_acquire_exclusive(lock_path.as_str()) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    match exclusive:
        Option.none:
            expect(false, "first exclusive lock was not acquired")
            return
        Option.some as payload:
            var first_lock = payload.value
            expect(first_lock.is_held())
            var contended_exclusive = durable.try_acquire_exclusive(lock_path.as_str()) else as failure:
                expect(false, failure.message.as_str())
                failure.release()
                release_lock(ref_of(first_lock))
                return
            match contended_exclusive:
                Option.some as other:
                    var other_lock = other.value
                    release_lock(ref_of(other_lock))
                    release_lock(ref_of(first_lock))
                    expect(false, "exclusive lock allowed second exclusive holder")
                    return
                Option.none:
                    pass
            var contended_shared = durable.try_acquire_shared(lock_path.as_str()) else as failure:
                expect(false, failure.message.as_str())
                failure.release()
                release_lock(ref_of(first_lock))
                return
            match contended_shared:
                Option.some as other:
                    var other_lock = other.value
                    release_lock(ref_of(other_lock))
                    release_lock(ref_of(first_lock))
                    expect(false, "exclusive lock allowed shared holder")
                    return
                Option.none:
                    pass
            var release_result = first_lock.release() else as release_failure:
                expect(false, release_failure.message.as_str())
                release_failure.release()
                return
            expect(release_result)
            var repeated_result = first_lock.release() else as release_failure:
                expect(false, release_failure.message.as_str())
                release_failure.release()
                return
            expect(repeated_result)

    var shared_one = durable.try_acquire_shared(lock_path.as_str()) else as failure:
        failure.release()
        expect(false, "shared lock one failed")
        return
    match shared_one:
        Option.none:
            expect(false, "shared lock one not acquired")
            return
        Option.some as payload:
            var lock_one = payload.value
            var shared_two = durable.try_acquire_shared(lock_path.as_str()) else as failure2:
                failure2.release()
                release_lock(ref_of(lock_one))
                expect(false, "shared lock two failed")
                return
            match shared_two:
                Option.none:
                    expect(false, "second shared lock blocked")
                    release_lock(ref_of(lock_one))
                Option.some as second_payload:
                    var lock_two = second_payload.value
                    var exclusive_blocked = durable.try_acquire_exclusive(lock_path.as_str()) else as failure3:
                        failure3.release()
                        release_lock(ref_of(lock_two))
                        release_lock(ref_of(lock_one))
                        expect(false, "exclusive contention probe failed")
                        return
                    match exclusive_blocked:
                        Option.some as third:
                            var lock_three = third.value
                            release_lock(ref_of(lock_three))
                            release_lock(ref_of(lock_two))
                            release_lock(ref_of(lock_one))
                            expect(false, "exclusive lock acquired while shared locks held")
                            return
                        Option.none:
                            pass
                    release_lock(ref_of(lock_two))
                    release_lock(ref_of(lock_one))

    var final_exclusive = durable.try_acquire_exclusive(lock_path.as_str()) else as failure:
        failure.release()
        expect(false, "exclusive lock after shared release failed")
        return
    match final_exclusive:
        Option.none:
            expect(false, "exclusive lock not acquired after shared release")
        Option.some as payload:
            var lock = payload.value
            release_lock(ref_of(lock))


function reject_before_rename(stage: durable.Stage, path: str, context: str) -> bool:
    let _ = path
    let _ = context
    return stage != durable.Stage.before_rename


function reject_after_write(stage: durable.Stage, path: str, context: str) -> bool:
    let _ = path
    let _ = context
    return stage != durable.Stage.after_write


function reject_after_file_sync(stage: durable.Stage, path: str, context: str) -> bool:
    let _ = path
    let _ = context
    return stage != durable.Stage.after_file_sync


function reject_after_rename(stage: durable.Stage, path: str, context: str) -> bool:
    let _ = path
    let _ = context
    return stage != durable.Stage.after_rename


function reject_before_parent_sync(stage: durable.Stage, path: str, context: str) -> bool:
    let _ = path
    let _ = context
    return stage != durable.Stage.before_parent_sync


function text_ops_as_span(value: str) -> const_span[ubyte]:
    return unsafe: const_span[ubyte](data = const_ptr[ubyte]<-value.data, len = value.len)


function create_temp_dir() -> string.String:
    match fs.create_temporary_directory_in_system_temp("mt-durable-"):
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            failure.error.release()
            fatal(c"fs_durable_test: cannot create temp directory")
            return string.String.create()


function release_lock(lock: ref[durable.FileLock]) -> void:
    match lock.release():
        Result.success:
            pass
        Result.failure as failure:
            expect(false, failure.error.message.as_str())
            failure.error.release()


function remove_temp_dir(path: str) -> void:
    match fs.remove_tree(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


function before_check_preserved(path: str, expected: str) -> void:
    var content = fs.read_text(path) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: content.release()
    expect_eq(content.as_str(), expected)


function before_check_no_temp(directory: str, expected_name: str) -> void:
    var entries = fs.list_entries(directory) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: entries.release()
    expect_eq(entries.len(), 1z)
    expect(entries.contains(expected_name))
