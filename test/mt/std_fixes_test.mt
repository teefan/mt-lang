## Regression coverage for std API fixes: fs append, ring-buffer eviction
## reporting, const-span gzip input, and tar parsing/safe extraction reports.

import std.bytes as bytes
import std.fs as fs
import std.gzip as gzip
import std.path as path
import std.ring_buffer as ring_buf
import std.string as string
import std.tar as tar


@[test]
function test_fs_append_text_and_bytes() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-fs-append-") else:
        fatal(c"std_fixes_test: cannot create temporary directory")
    defer:
        match fs.remove_tree(dir.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass
        dir.release()

    var file_path = path.join(dir.as_str(), "append.txt")
    defer: file_path.release()

    match fs.write_text(file_path.as_str(), "one\n"):
        Result.failure as failure:
            var error = failure.error
            error.release()
            fatal(c"std_fixes_test: write_text failed")
        Result.success:
            pass
    match fs.append_text(file_path.as_str(), "two\n"):
        Result.failure as failure:
            var error = failure.error
            error.release()
            fatal(c"std_fixes_test: append_text failed")
        Result.success:
            pass
    var tail: array[ubyte, 3] = (65ub, 66ub, 10ub)
    match fs.append_bytes(file_path.as_str(), tail.as_span()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            fatal(c"std_fixes_test: append_bytes failed")
        Result.success:
            pass

    match fs.read_text(file_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "read_text failed after append")
        Result.success as payload:
            var content = payload.value
            defer: content.release()
            expect_eq(content.as_str(), "one\ntwo\nAB\n")


@[test]
function test_ring_buffer_reports_evicted_element() -> void:
    var buffer = ring_buf.RingBuffer[string.String].with_capacity(2)
    defer: buffer.release()

    match buffer.push(string.String.from_str("a")):
        Option.some as payload:
            var evicted = payload.value
            evicted.release()
            expect(false, "unexpected eviction on first push")
        Option.none:
            pass
    match buffer.push(string.String.from_str("b")):
        Option.some as payload:
            var evicted = payload.value
            evicted.release()
            expect(false, "unexpected eviction on second push")
        Option.none:
            pass
    match buffer.push(string.String.from_str("c")):
        Option.some as payload:
            var evicted = payload.value
            defer: evicted.release()
            expect_eq(evicted.as_str(), "a")
        Option.none:
            expect(false, "expected an evicted element when full")


@[test]
function test_gzip_accepts_const_span_input() -> void:
    var source: array[ubyte, 5] = (104ub, 101ub, 108ub, 108ub, 111ub)
    let view = unsafe: const_span[ubyte](data = const_ptr[ubyte]<-ptr_of(source[0]), len = 5)
    var compressed = gzip.compress_bytes(view) else:
        fatal(c"std_fixes_test: gzip compress failed")
    defer: compressed.release()
    var restored = gzip.decompress_bytes(compressed.as_span()) else:
        fatal(c"std_fixes_test: gzip decompress failed")
    defer: restored.release()
    expect_eq(restored.len, 5z)
    let restored_text = restored.as_str() else:
        expect(false, "gzip output is not UTF-8")
        return
    expect_eq(restored_text, "hello")


@[test]
function test_tar_parse_and_safe_extract_report() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mt-tar-fix-") else:
        fatal(c"std_fixes_test: cannot create temp root")
    defer:
        match fs.remove_tree(root.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass
        root.release()

    var source_dir = path.join(root.as_str(), "src")
    defer: source_dir.release()
    var nested_dir = path.join(source_dir.as_str(), "sub")
    defer: nested_dir.release()
    match fs.create_directories(nested_dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            fatal(c"std_fixes_test: cannot create source dirs")
        Result.success:
            pass
    var file_path = path.join(source_dir.as_str(), "a.txt")
    defer: file_path.release()
    var nested_path = path.join(nested_dir.as_str(), "b.txt")
    defer: nested_path.release()
    match fs.write_text(file_path.as_str(), "payload"):
        Result.failure as failure:
            var error = failure.error
            error.release()
            fatal(c"std_fixes_test: cannot write fixture")
        Result.success:
            pass
    match fs.write_text(nested_path.as_str(), "nested"):
        Result.failure as failure:
            var error = failure.error
            error.release()
            fatal(c"std_fixes_test: cannot write nested fixture")
        Result.success:
            pass

    var archive = tar.archive_directory(source_dir.as_str(), "pkg", false) else:
        fatal(c"std_fixes_test: archive_directory failed")
    defer: archive.release()

    var listing = tar.parse_archive(archive.as_span()) else:
        fatal(c"std_fixes_test: parse_archive failed")
    defer: listing.release()
    expect(listing.has_end_markers)
    expect_eq(listing.duplicate_count, 0z)
    expect(listing.entries.len() >= 2z)
    var found_file = false
    var index: ptr_uint = 0
    while index < listing.entries.len():
        let entry_ptr = listing.entries.get(index) else:
            break
        let entry = unsafe: read(entry_ptr)
        if entry.normalized_path.as_str() == "pkg/a.txt":
            found_file = true
        index += 1
    expect(found_file, "parse_archive missing pkg/a.txt")

    var tampered = bytes.Bytes.copy(unsafe: const_span[ubyte](
        data = const_ptr[ubyte]<-archive.as_span().data,
        len = archive.len,
    ))
    defer: tampered.release()
    unsafe:
        let raw = tampered.as_span()
        read(raw.data + 0) = read(raw.data + 0) ^ 1ub
    match tar.parse_archive(tampered.as_span()):
        Result.success as bad:
            var bad_listing = bad.value
            bad_listing.release()
            expect(false, "parse_archive accepted a corrupt header checksum")
        Result.failure as failure:
            var error = failure.error
            defer: error.release()
            expect(error.message.as_str().contains_substring("checksum"))

    var dest = path.join(root.as_str(), "dest")
    defer: dest.release()
    match tar.extract_report(archive.as_span(), dest.as_str(), true):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "dry-run extract_report failed")
        Result.success as payload:
            var report = payload.value
            defer: report.release()
            expect(report.ok)
            expect(report.dry_run)
            expect(report.extracted == listing.entries.len())
            expect(not fs.exists(dest.as_str()), "dry-run created the destination")
    match tar.extract_report(archive.as_span(), dest.as_str(), false):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "extract_report failed")
        Result.success as payload:
            var report = payload.value
            defer: report.release()
            expect(report.ok)
            expect(report.failed == 0z)
    var extracted_file = path.join(dest.as_str(), "pkg/a.txt")
    defer: extracted_file.release()
    match fs.read_text(extracted_file.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "extracted file missing")
        Result.success as payload:
            var text = payload.value
            defer: text.release()
            expect_eq(text.as_str(), "payload")
    match tar.extract_report(archive.as_span(), dest.as_str(), true):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "collision extract_report failed")
        Result.success as payload:
            var report = payload.value
            defer: report.release()
            expect(not report.ok)
            expect(report.collision_count == listing.entries.len())
