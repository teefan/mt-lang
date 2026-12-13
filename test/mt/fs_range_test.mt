## Range reads back the safetensors header path: exact ranges, prefix clamping,
## zero-length reads, and short reads past EOF.

import std.fs as fs
import std.path as path
import std.string as string


function make_fixture(prefix: str, content: str) -> Option[string.String]:
    var dir = fs.create_temporary_directory_in_system_temp(prefix) else:
        return Option[string.String].none
    var file = path.join(dir.as_str(), "range.txt")
    match fs.write_text(file.as_str(), content):
        Result.failure as failure:
            var error = failure.error
            error.release()
            file.release()
            let _ = fs.remove_tree(dir.as_str())
            dir.release()
            return Option[string.String].none
        Result.success:
            dir.release()
            return Option[string.String].some(value = file)


function cleanup(file: str) -> void:
    let dir = path.dirname(file)
    match fs.remove_tree(dir):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


@[test]
function test_read_range_and_prefix() -> void:
    var file = make_fixture("mt-fs-range-", "0123456789") else:
        fatal(c"fs_range_test: cannot create the fixture")

    match fs.read_range(file.as_str(), 2, 4):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "read_range(2, 4) failed")
        Result.success as payload:
            var data = payload.value
            defer: data.release()
            let text = data.as_str() else:
                expect(false, "read_range bytes are not UTF-8")
                return
            expect_eq(text, "2345")

    match fs.read_prefix(file.as_str(), 3):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "read_prefix(3) failed")
        Result.success as payload:
            var data = payload.value
            defer: data.release()
            let text = data.as_str() else:
                expect(false, "read_prefix bytes are not UTF-8")
                return
            expect_eq(text, "012")

    match fs.read_prefix(file.as_str(), 99):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "read_prefix(99) failed")
        Result.success as payload:
            var data = payload.value
            defer: data.release()
            let text = data.as_str() else:
                expect(false, "read_prefix bytes are not UTF-8")
                return
            expect_eq(text, "0123456789")

    match fs.read_range(file.as_str(), 10, 0):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "zero-length read at EOF failed")
        Result.success as payload:
            var data = payload.value
            defer: data.release()
            expect_eq(data.len, 0z)

    cleanup(file.as_str())
    file.release()


@[test]
function test_read_range_past_eof_fails() -> void:
    var file = make_fixture("mt-fs-range-", "0123456789") else:
        fatal(c"fs_range_test: cannot create the fixture")

    match fs.read_range(file.as_str(), 8, 5):
        Result.success as payload:
            var data = payload.value
            data.release()
            expect(false, "read_range past EOF unexpectedly succeeded")
        Result.failure as failure:
            var error = failure.error
            error.release()

    match fs.read_range("/definitely/missing/mt-fs-range", 0, 1):
        Result.success as payload:
            var data = payload.value
            data.release()
            expect(false, "read_range on a missing file unexpectedly succeeded")
        Result.failure as failure:
            var error = failure.error
            error.release()

    cleanup(file.as_str())
    file.release()


@[test]
function test_read_range_on_empty_file() -> void:
    var file = make_fixture("mt-fs-range-", "") else:
        fatal(c"fs_range_test: cannot create the fixture")

    match fs.read_range(file.as_str(), 0, 0):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "zero-length read on an empty file failed")
        Result.success as payload:
            var data = payload.value
            defer: data.release()
            expect_eq(data.len, 0z)

    match fs.read_range(file.as_str(), 0, 1):
        Result.success as payload:
            var data = payload.value
            data.release()
            expect(false, "read_range on an empty file unexpectedly succeeded")
        Result.failure as failure:
            var error = failure.error
            error.release()

    cleanup(file.as_str())
    file.release()
