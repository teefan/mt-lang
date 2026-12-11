## Directory listings must not fail because one name is not valid UTF-8.

import std.c.stdio as c_stdio
import std.fs as fs
import std.path as path


## Build a raw path in `buffer`: `<dir>/bad_<0xFF>.png`.  Returns the number of
## bytes written, excluding the trailing NUL.
function build_raw_path(buffer: ref[array[char, 512]], dir: str) -> ptr_uint:
    var index: ptr_uint = 0
    var source: ptr_uint = 0
    while source < dir.len:
        read(buffer)[index] = char<-dir.byte_at(source)
        index += 1
        source += 1
    let suffix = "/bad_"
    source = 0
    while source < suffix.len:
        read(buffer)[index] = char<-suffix.byte_at(source)
        index += 1
        source += 1
    read(buffer)[index] = char<-255
    index += 1
    let extension = ".png"
    source = 0
    while source < extension.len:
        read(buffer)[index] = char<-extension.byte_at(source)
        index += 1
        source += 1
    read(buffer)[index] = char<-0
    return index


## Remove the non-UTF-8 file first: `remove_tree` cannot represent its name.
function remove_raw_and_tree(dir: str, buffer: ref[array[char, 512]]) -> void:
    let _ = c_stdio.remove(unsafe: cstr<-ptr_of(read(buffer)[0]))
    match fs.remove_tree(dir):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


@[test]
function test_list_entries_lossy_skips_non_utf8() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-fs-utf8-") else:
        fatal(c"fs_test: cannot create a temporary directory")

    var good_path = path.join(dir.as_str(), "good.txt")
    defer: good_path.release()
    match fs.write_text(good_path.as_str(), "ok"):
        Result.failure as failure:
            var error = failure.error
            error.release()
            dir.release()
            fatal(c"fs_test: cannot write the good file")
        Result.success:
            pass

    var raw_path: array[char, 512]
    let _ = build_raw_path(ref_of(raw_path), dir.as_str())
    let file = c_stdio.fopen(unsafe: cstr<-ptr_of(raw_path[0]), c"wb")
    if file == null:
        dir.release()
        fatal(c"fs_test: cannot create a non-UTF-8 file")
    let _ = c_stdio.fclose(file)

    match fs.list_entries_lossy(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            remove_raw_and_tree(dir.as_str(), ref_of(raw_path))
            dir.release()
            fatal(c"fs_test: lossy listing failed on a non-UTF-8 name")
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()
            expect_eq(int<-entries.skipped_non_utf8, 1)
            expect(entries.contains("good.txt"))

    match fs.list_entries(dir.as_str()):
        Result.success:
            remove_raw_and_tree(dir.as_str(), ref_of(raw_path))
            dir.release()
            fatal(c"fs_test: strict listing accepted a non-UTF-8 name")
        Result.failure as failure:
            var error = failure.error
            expect(error.message.contains_substring("UTF-8"))
            error.release()

    remove_raw_and_tree(dir.as_str(), ref_of(raw_path))
    dir.release()
