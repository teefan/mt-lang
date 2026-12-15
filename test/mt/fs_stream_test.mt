## Sequential chunked file reads through fs.open / File.read_into.

import std.fs as fs
import std.path as path
import std.string as string


function make_temp_dir() -> string.String:
    var dir = fs.create_temporary_directory_in_system_temp("mt-fs-stream-") else:
        fatal(c"fs_stream_test: cannot create a temporary directory")
    return dir


function cleanup(dir: string.String) -> void:
    var owned = dir
    match fs.remove_tree(owned.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    owned.release()


@[test]
function test_file_stream_reads_chunks_and_eof() -> void:
    var dir = make_temp_dir()
    defer: cleanup(dir)
    var file_path = path.join(dir.as_str(), "stream.txt")
    defer: file_path.release()
    match fs.write_text(file_path.as_str(), "0123456789"):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "cannot write the stream fixture")
            return
        Result.success:
            pass

    var file = fs.open(file_path.as_str()) else:
        expect(false, "fs.open failed")
        return
    defer: file.release()

    var buffer = array[ubyte, 4](0, 0, 0, 0)
    var collected = string.String.with_capacity(16)
    defer: collected.release()
    while true:
        var view = unsafe: span[ubyte](data = ptr_of(buffer[0]), len = 4)
        match file.read_into(view):
            Result.failure as failure:
                var error = failure.error
                error.release()
                expect(false, "file read failed")
                return
            Result.success as payload:
                let count = payload.value
                if count == 0:
                    break
                expect(count <= 4z, "read returned more than the buffer length")
                var index: ptr_uint = 0
                while index < count:
                    collected.push_byte(buffer[index])
                    index += 1
    expect_eq(collected.as_str(), "0123456789")

    match file.read_into(zero[span[ubyte]]):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "empty-buffer read failed")
        Result.success as payload:
            expect_eq(payload.value, 0z)

    var first_close = file.close()
    match first_close:
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "file close failed")
        Result.success:
            pass
    var second_close = file.close()
    match second_close:
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "second close should be a no-op")
        Result.success:
            pass

    match file.read_into(zero[span[ubyte]]):
        Result.success:
            expect(false, "reading a closed file should fail")
        Result.failure as failure:
            var error = failure.error
            error.release()


@[test]
function test_file_stream_empty_and_missing() -> void:
    var dir = make_temp_dir()
    defer: cleanup(dir)
    var empty_path = path.join(dir.as_str(), "empty.bin")
    defer: empty_path.release()
    match fs.write_text(empty_path.as_str(), ""):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "cannot write the empty fixture")
            return
        Result.success:
            pass

    var empty_file = fs.open(empty_path.as_str()) else:
        expect(false, "fs.open failed for the empty file")
        return
    defer: empty_file.release()
    var buffer = array[ubyte, 1](0)
    var view = unsafe: span[ubyte](data = ptr_of(buffer[0]), len = 1)
    match empty_file.read_into(view):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "empty file read failed")
        Result.success as payload:
            expect_eq(payload.value, 0z)

    match fs.open("/definitely/missing/mt-fs-stream"):
        Result.success as payload:
            var file = payload.value
            file.release()
            expect(false, "opening a missing file unexpectedly succeeded")
        Result.failure as failure:
            var error = failure.error
            error.release()
