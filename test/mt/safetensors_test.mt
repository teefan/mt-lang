## Safetensors header parsing: dtype/shape/offset validation, metadata, and the
## SDXL architecture heuristic.

import std.binary as binary
import std.fs as fs
import std.ml.safetensors as st
import std.path as path
import std.str as text


function write_fixture(
    target: str,
    header_len: ulong,
    header: str,
    data: const_span[ubyte],
) -> bool:
    var writer = binary.Writer.create()
    defer: writer.release()
    writer.write_ulong(header_len)
    writer.write_bytes(text.as_byte_span(header))
    writer.write_bytes(data)
    var payload = writer.finish()
    defer: payload.release()
    match fs.write_bytes(target, payload.as_span()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success:
            return true


function expect_open_failure(target: str, label: str) -> void:
    match st.open(target):
        Result.success as payload:
            var header = payload.value
            header.release()
            expect(false, label)
        Result.failure as failure:
            var error = failure.error
            error.release()


function expect_bad(
    dir: str,
    name: str,
    header_len: ulong,
    header: str,
    data: const_span[ubyte],
    label: str,
) -> void:
    var target = path.join(dir, name)
    defer: target.release()
    if not write_fixture(target.as_str(), header_len, header, data):
        expect(false, "cannot write the fixture")
        return
    expect_open_failure(target.as_str(), label)


@[test]
function test_reads_header_tensors_and_metadata() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-st-") else:
        fatal(c"safetensors_test: cannot create a temporary directory")
    var target = path.join(dir.as_str(), "valid.safetensors")

    let header = <<-JSON
        {"__metadata__":{"format":"pt"},"a":{"dtype":"F16","shape":[2],"data_offsets":[0,4]},"b":{"dtype":"F32","shape":[1],"data_offsets":[4,8]}}
    JSON
    var data = array[ubyte, 8](0, 0, 0, 0, 0, 0, 0, 0)
    if not write_fixture(target.as_str(), ulong<-header.len, header, data.as_span()):
        fatal(c"safetensors_test: cannot write the valid fixture")

    match st.open(target.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "valid safetensors header was rejected")
        Result.success as payload:
            var info = payload.value
            defer: info.release()

            expect_eq(int<-info.tensor_count(), 2)
            expect_eq(int<-info.header_len, int<-header.len)
            expect_eq(int<-info.data_start, 8 + int<-header.len)
            expect(info.architecture() == st.Architecture.unknown)

            let a_ptr = info.find_tensor("a") else:
                expect(false, "tensor a missing")
                return
            let a = unsafe: read(a_ptr)
            expect_eq(a.name.as_str(), "a")
            expect(a.dtype == st.DType.f16)
            expect_eq(int<-a.shape.len(), 1)
            let dim = a.shape.get(0) else:
                expect(false, "tensor a shape missing")
                return
            expect_eq(int<-unsafe: read(dim), 2)
            expect_eq(int<-a.data_offset, 0)
            expect_eq(int<-a.byte_len, 4)

            let b_ptr = info.find_tensor("b") else:
                expect(false, "tensor b missing")
                return
            let b = unsafe: read(b_ptr)
            expect(b.dtype == st.DType.f32)
            expect_eq(int<-b.data_offset, 4)
            expect_eq(int<-b.byte_len, 4)

            let format = info.metadata_value("format") else:
                expect(false, "metadata format missing")
                return
            expect_eq(format, "pt")

    let _ = fs.remove_tree(dir.as_str())
    target.release()
    dir.release()


@[test]
function test_rejects_invalid_headers() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-st-bad-") else:
        fatal(c"safetensors_test: cannot create a temporary directory")
    var data4 = array[ubyte, 4](1, 2, 3, 4)
    var data8 = array[ubyte, 8](1, 2, 3, 4, 5, 6, 7, 8)

    let zero_len_header = <<-JSON
        {"a":{"dtype":"F32","shape":[1],"data_offsets":[0,4]}}
    JSON
    expect_bad(dir.as_str(), "zero.safetensors", 0, zero_len_header, data4.as_span(), "zero header length accepted")

    let non_object = <<-JSON
        []
    JSON
    expect_bad(
        dir.as_str(),
        "array.safetensors",
        ulong<-non_object.len,
        non_object,
        data4.as_span(),
        "non-object header accepted",
    )

    let bad_dtype = <<-JSON
        {"a":{"dtype":"Q8","shape":[1],"data_offsets":[0,1]}}
    JSON
    expect_bad(
        dir.as_str(),
        "dtype.safetensors",
        ulong<-bad_dtype.len,
        bad_dtype,
        data4.as_span(),
        "unknown dtype accepted",
    )

    let size_mismatch = <<-JSON
        {"a":{"dtype":"F32","shape":[2],"data_offsets":[0,4]}}
    JSON
    expect_bad(
        dir.as_str(),
        "size.safetensors",
        ulong<-size_mismatch.len,
        size_mismatch,
        data4.as_span(),
        "shape/dtype size mismatch accepted",
    )

    let past_end = <<-JSON
        {"a":{"dtype":"F32","shape":[1],"data_offsets":[0,8]}}
    JSON
    expect_bad(
        dir.as_str(),
        "past.safetensors",
        ulong<-past_end.len,
        past_end,
        data4.as_span(),
        "data offset past the data section accepted",
    )

    let overlap = <<-JSON
        {"a":{"dtype":"F32","shape":[1],"data_offsets":[0,4]},"b":{"dtype":"F32","shape":[1],"data_offsets":[0,4]}}
    JSON
    expect_bad(
        dir.as_str(),
        "overlap.safetensors",
        ulong<-overlap.len,
        overlap,
        data8.as_span(),
        "overlapping tensor ranges accepted",
    )

    let _ = fs.remove_tree(dir.as_str())
    dir.release()


@[test]
function test_detects_sdxl_architecture() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-st-xl-") else:
        fatal(c"safetensors_test: cannot create a temporary directory")
    var target = path.join(dir.as_str(), "sdxl.safetensors")

    let header = <<-JSON
        {"model.diffusion_model.label_emb.0.0.weight":{"dtype":"F16","shape":[1],"data_offsets":[0,2]},"conditioner.embedders.1.model.ln_final.weight":{"dtype":"F16","shape":[1],"data_offsets":[2,4]}}
    JSON
    var data = array[ubyte, 4](0, 0, 0, 0)
    if not write_fixture(target.as_str(), ulong<-header.len, header, data.as_span()):
        fatal(c"safetensors_test: cannot write the SDXL fixture")

    match st.open(target.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "SDXL header was rejected")
        Result.success as payload:
            var info = payload.value
            defer: info.release()
            expect(info.architecture() == st.Architecture.sdxl)

    let _ = fs.remove_tree(dir.as_str())
    target.release()
    dir.release()


function expect_architecture(
    dir: str,
    name: str,
    header: str,
    data: const_span[ubyte],
    expected: st.Architecture,
) -> void:
    var target = path.join(dir, name)
    defer: target.release()
    if not write_fixture(target.as_str(), ulong<-header.len, header, data):
        fatal(c"safetensors_test: cannot write the architecture fixture")

    match st.open(target.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "architecture fixture was rejected")
        Result.success as payload:
            var info = payload.value
            defer: info.release()
            expect(info.architecture() == expected, "architecture heuristic mismatch")


@[test]
function test_detects_qwen_and_z_image_architectures() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-st-gi-") else:
        fatal(c"safetensors_test: cannot create a temporary directory")

    var data8 = array[ubyte, 8](0, 0, 0, 0, 0, 0, 0, 0)

    let qwen_2_1 = <<-JSON
        {"model.diffusion_model.txt_in.text_norm.weight":{"dtype":"F32","shape":[1],"data_offsets":[0,4]}}
    JSON
    expect_architecture(
        dir.as_str(),
        "qwen2.1.safetensors",
        qwen_2_1,
        data8.as_span(),
        st.Architecture.qwen_image_2_1,
    )

    let qwen_image = <<-JSON
        {"model.diffusion_model.transformer_blocks.0.img_mod.1.weight":{"dtype":"F32","shape":[1],"data_offsets":[0,4]},"model.diffusion_model.img_in.weight":{"dtype":"F32","shape":[1],"data_offsets":[4,8]}}
    JSON
    expect_architecture(
        dir.as_str(),
        "qwen-image.safetensors",
        qwen_image,
        data8.as_span(),
        st.Architecture.qwen_image,
    )

    let z_image = <<-JSON
        {"model.diffusion_model.cap_embedder.0.weight":{"dtype":"F32","shape":[1],"data_offsets":[0,4]},"model.diffusion_model.x_pad_token":{"dtype":"F32","shape":[1],"data_offsets":[4,8]}}
    JSON
    expect_architecture(
        dir.as_str(),
        "z-image.safetensors",
        z_image,
        data8.as_span(),
        st.Architecture.z_image,
    )

    let _ = fs.remove_tree(dir.as_str())
    dir.release()
