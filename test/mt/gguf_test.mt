## GGUF header parsing: metadata, tensor descriptors, alignment, and rejection.

import std.binary as binary
import std.fs as fs
import std.ml.gguf as gguf
import std.path as path
import std.str as text


function write_string(writer: ref[binary.Writer], value: str) -> void:
    writer.write_ulong(ulong<-value.len)
    writer.write_bytes(text.as_byte_span(value))


function write_header(writer: ref[binary.Writer], version: uint, tensor_count: ulong, metadata_count: ulong) -> void:
    writer.write_uint(0x46554747)
    writer.write_uint(version)
    writer.write_ulong(tensor_count)
    writer.write_ulong(metadata_count)


function write_meta_string(writer: ref[binary.Writer], key: str, value: str) -> void:
    write_string(writer, key)
    writer.write_uint(8)
    write_string(writer, value)


function write_meta_uint32(writer: ref[binary.Writer], key: str, value: uint) -> void:
    write_string(writer, key)
    writer.write_uint(4)
    writer.write_uint(value)


function write_meta_bool(writer: ref[binary.Writer], key: str, value: bool) -> void:
    write_string(writer, key)
    writer.write_uint(7)
    if value:
        writer.write_ubyte(1)
    else:
        writer.write_ubyte(0)


function write_meta_string_array(writer: ref[binary.Writer], key: str, values: span[str]) -> void:
    write_string(writer, key)
    writer.write_uint(9)
    writer.write_uint(8)
    writer.write_ulong(ulong<-values.len)
    var index: ptr_uint = 0
    while index < values.len:
        write_string(writer, values[index])
        index += 1


function write_tensor(
    writer: ref[binary.Writer],
    name: str,
    dimensions: span[ulong],
    tensor_type: uint,
    offset: ulong,
) -> void:
    write_string(writer, name)
    writer.write_uint(uint<-dimensions.len)
    var index: ptr_uint = 0
    while index < dimensions.len:
        writer.write_ulong(dimensions[index])
        index += 1
    writer.write_uint(tensor_type)
    writer.write_ulong(offset)


function finish_fixture(target: str, writer: ref[binary.Writer]) -> bool:
    var padding = 32 - (writer.buffer.len() % 32)
    if padding == 32:
        padding = 0
    var index: ptr_uint = 0
    while index < padding:
        writer.write_ubyte(0)
        index += 1
    var payload = writer.finish()
    defer: payload.release()
    match fs.write_bytes(target, payload.as_span()):
        Result.success:
            return true
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false


function expect_open_failure(target: str, label: str) -> void:
    match gguf.open(target):
        Result.success as payload:
            var header = payload.value
            header.release()
            expect(false, label)
        Result.failure as failure:
            var error = failure.error
            error.release()


@[test]
function test_reads_metadata_and_tensors() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-gguf-") else:
        fatal(c"gguf_test: cannot create a temporary directory")
    var target = path.join(dir.as_str(), "valid.gguf")

    var writer = binary.Writer.create()
    defer: writer.release()
    write_header(ref_of(writer), 3, 2, 5)
    write_meta_string(ref_of(writer), "general.architecture", "flux")
    write_meta_string(ref_of(writer), "general.name", "Flux test")
    write_meta_uint32(ref_of(writer), "general.alignment", 32)
    write_meta_bool(ref_of(writer), "test.flag", true)
    var tags = array[str, 2]("a", "b")
    write_meta_string_array(ref_of(writer), "test.tags", tags.as_span())

    var qkv_dims = array[ulong, 2](64, 3072)
    write_tensor(ref_of(writer), "double_blocks.0.img_attn.qkv.weight", qkv_dims.as_span(), 12, 0)
    var pad_dims = array[ulong, 1](1)
    write_tensor(ref_of(writer), "x_pad_token", pad_dims.as_span(), 0, 1048576)

    if not finish_fixture(target.as_str(), ref_of(writer)):
        fatal(c"gguf_test: cannot write the valid fixture")

    match gguf.open(target.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "valid GGUF header was rejected")
        Result.success as payload:
            var header = payload.value
            defer: header.release()
            expect_eq(int<-header.version, 3)
            expect_eq(int<-header.tensor_count(), 2)
            expect_eq(int<-header.metadata.len(), 5)
            expect_eq(int<-header.alignment, 32)
            expect_eq(header.data_start % 32, 0)

            let architecture = header.architecture() else:
                expect(false, "architecture missing")
                return
            expect_eq(architecture, "flux")
            let name = header.metadata_string("general.name") else:
                expect(false, "general.name missing")
                return
            expect_eq(name, "Flux test")
            let alignment = header.metadata_uint("general.alignment") else:
                expect(false, "alignment missing")
                return
            expect_eq(int<-alignment, 32)
            let flag = header.metadata_bool("test.flag") else:
                expect(false, "test.flag missing")
                return
            expect(flag)

            let tags_ptr = header.find_metadata("test.tags") else:
                expect(false, "test.tags missing")
                return
            let tags_value = unsafe: read(tags_ptr).value
            expect(tags_value.kind == gguf.ValueKind.array)
            expect_eq(int<-tags_value.array_len, 2)
            expect_eq(int<-tags_value.array_kind, 8)

            let qkv_ptr = header.find_tensor("double_blocks.0.img_attn.qkv.weight") else:
                expect(false, "qkv tensor missing")
                return
            let qkv = unsafe: read(qkv_ptr)
            expect_eq(int<-qkv.tensor_type, 12)
            expect_eq(int<-qkv.dimensions.len(), 2)
            expect_eq(gguf.tensor_type_name(qkv.tensor_type), "Q4_K")

            let pad_ptr = header.find_tensor("x_pad_token") else:
                expect(false, "x_pad_token missing")
                return
            let pad = unsafe: read(pad_ptr)
            expect_eq(int<-pad.tensor_type, 0)
            expect_eq(int<-pad.data_offset, 1048576)

    let _ = fs.remove_tree(dir.as_str())
    target.release()
    dir.release()


@[test]
function test_accepts_version_2_with_no_entries() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-gguf-v2-") else:
        fatal(c"gguf_test: cannot create a temporary directory")
    var target = path.join(dir.as_str(), "empty.gguf")

    var writer = binary.Writer.create()
    defer: writer.release()
    write_header(ref_of(writer), 2, 0, 0)
    if not finish_fixture(target.as_str(), ref_of(writer)):
        fatal(c"gguf_test: cannot write the empty fixture")

    match gguf.open(target.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "version 2 header was rejected")
        Result.success as payload:
            var header = payload.value
            defer: header.release()
            expect_eq(int<-header.version, 2)
            expect_eq(int<-header.tensor_count(), 0)
            expect_eq(int<-header.metadata.len(), 0)

    let _ = fs.remove_tree(dir.as_str())
    target.release()
    dir.release()


@[test]
function test_rejects_invalid_files() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-gguf-bad-") else:
        fatal(c"gguf_test: cannot create a temporary directory")

    var bad_magic = path.join(dir.as_str(), "magic.gguf")
    var magic_writer = binary.Writer.create()
    defer: magic_writer.release()
    magic_writer.write_uint(0x12345678)
    magic_writer.write_uint(3)
    magic_writer.write_ulong(0)
    magic_writer.write_ulong(0)
    if not finish_fixture(bad_magic.as_str(), ref_of(magic_writer)):
        fatal(c"gguf_test: cannot write the bad-magic fixture")
    expect_open_failure(bad_magic.as_str(), "bad magic accepted")

    var old_version = path.join(dir.as_str(), "old.gguf")
    var old_writer = binary.Writer.create()
    defer: old_writer.release()
    write_header(ref_of(old_writer), 1, 0, 0)
    if not finish_fixture(old_version.as_str(), ref_of(old_writer)):
        fatal(c"gguf_test: cannot write the old-version fixture")
    expect_open_failure(old_version.as_str(), "version 1 accepted")

    var bad_alignment = path.join(dir.as_str(), "alignment.gguf")
    var alignment_writer = binary.Writer.create()
    defer: alignment_writer.release()
    write_header(ref_of(alignment_writer), 3, 1, 1)
    write_meta_uint32(ref_of(alignment_writer), "general.alignment", 12)
    var dims = array[ulong, 1](1)
    write_tensor(ref_of(alignment_writer), "a", dims.as_span(), 0, 0)
    if not finish_fixture(bad_alignment.as_str(), ref_of(alignment_writer)):
        fatal(c"gguf_test: cannot write the alignment fixture")
    expect_open_failure(bad_alignment.as_str(), "non-multiple-of-8 alignment accepted")

    var huge_counts = path.join(dir.as_str(), "counts.gguf")
    var counts_writer = binary.Writer.create()
    defer: counts_writer.release()
    write_header(ref_of(counts_writer), 3, 2000000, 0)
    if not finish_fixture(huge_counts.as_str(), ref_of(counts_writer)):
        fatal(c"gguf_test: cannot write the counts fixture")
    expect_open_failure(huge_counts.as_str(), "huge tensor count accepted")

    var truncated = path.join(dir.as_str(), "truncated.gguf")
    var truncated_writer = binary.Writer.create()
    defer: truncated_writer.release()
    write_header(ref_of(truncated_writer), 3, 1, 1)
    write_meta_string(ref_of(truncated_writer), "general.name", "truncated")
    var payload = truncated_writer.finish()
    defer: payload.release()
    let full = payload.as_span()
    let prefix = unsafe: span[ubyte](data = full.data, len = 20)
    match fs.write_bytes(truncated.as_str(), prefix):
        Result.success:
            expect_open_failure(truncated.as_str(), "truncated header accepted")
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "cannot write the truncated fixture")

    let _ = fs.remove_tree(dir.as_str())
    bad_magic.release()
    old_version.release()
    bad_alignment.release()
    huge_counts.release()
    truncated.release()
    dir.release()


@[test]
function test_tensor_type_names() -> void:
    expect_eq(gguf.tensor_type_name(0), "F32")
    expect_eq(gguf.tensor_type_name(1), "F16")
    expect_eq(gguf.tensor_type_name(12), "Q4_K")
    expect_eq(gguf.tensor_type_name(30), "BF16")
    expect_eq(gguf.tensor_type_name(999), "unknown")
