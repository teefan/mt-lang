## Image decode/encode/resize/crop/channel conversion.

import std.bytes as bytes
import std.fs as fs
import std.image as img
import std.path as path


function make_rgba() -> img.Image:
    var pixels = array[ubyte, 16](
        255, 0, 0, 255,
        0, 255, 0, 255,
        0, 0, 255, 255,
        255, 255, 255, 128,
    )
    return img.Image(
        width = 2,
        height = 2,
        channels = 4,
        pixels = bytes.Bytes.copy(unsafe: const_span[ubyte](
            data = const_ptr[ubyte]<-ptr_of(pixels[0]),
            len = 16,
        )),
    )


function expect_same_bytes(left: span[ubyte], right: span[ubyte], label: str) -> void:
    expect_eq(int<-left.len, int<-right.len)
    var index: ptr_uint = 0
    while index < left.len:
        expect_eq(int<-left[index], int<-right[index])
        index += 1


@[test]
function test_png_round_trip_and_operations() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-image-") else:
        fatal(c"image_test: cannot create a temporary directory")
    var png_path = path.join(dir.as_str(), "roundtrip.png")
    var jpg_path = path.join(dir.as_str(), "roundtrip.jpg")

    var source = make_rgba()
    expect(source.is_valid())
    match source.save_png(png_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "PNG save failed")
            source.release()
            let _ = fs.remove_tree(dir.as_str())
            dir.release()
            png_path.release()
            jpg_path.release()
            return
        Result.success:
            pass

    match img.load(png_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "PNG load failed")
        Result.success as payload:
            var loaded = payload.value
            defer: loaded.release()
            expect_eq(loaded.width, 2)
            expect_eq(loaded.height, 2)
            expect_eq(loaded.channels, 4)
            expect_same_bytes(loaded.as_span(), source.as_span(), "PNG pixels")

    match img.load_as(png_path.as_str(), 3):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "PNG RGB load failed")
        Result.success as payload:
            var rgb = payload.value
            defer: rgb.release()
            expect_eq(rgb.channels, 3)
            expect_eq(int<-rgb.as_span().len, 12)

    match source.to_channels(3):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "channel conversion failed")
        Result.success as payload:
            var rgb = payload.value
            defer: rgb.release()
            expect_eq(rgb.channels, 3)
            expect_eq(int<-rgb.as_span().len, 12)
            expect_eq(int<-rgb.as_span()[0], int<-source.as_span()[0])
            expect_eq(int<-rgb.as_span()[1], int<-source.as_span()[1])
            expect_eq(int<-rgb.as_span()[2], int<-source.as_span()[2])

    match source.resize(4, 4, img.ResizeFilter.nearest):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "nearest resize failed")
        Result.success as payload:
            var resized = payload.value
            defer: resized.release()
            expect_eq(resized.width, 4)
            expect_eq(resized.height, 4)
            expect_eq(int<-resized.as_span().len, 64)
            expect_eq(int<-resized.as_span()[0], 255)
            expect_eq(int<-resized.as_span()[15], 255)
            expect_eq(int<-resized.as_span()[63], 128)

    match source.resize(1, 1, img.ResizeFilter.linear):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "linear resize failed")
        Result.success as payload:
            var resized = payload.value
            defer: resized.release()
            expect_eq(resized.width, 1)
            expect_eq(resized.height, 1)
            expect_eq(int<-resized.as_span().len, 4)

    match source.crop(1, 0, 1, 2):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "crop failed")
        Result.success as payload:
            var cropped = payload.value
            defer: cropped.release()
            expect_eq(cropped.width, 1)
            expect_eq(cropped.height, 2)
            expect_eq(int<-cropped.as_span()[0], 0)
            expect_eq(int<-cropped.as_span()[1], 255)

    match source.flip_vertical():
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "vertical flip failed")
        Result.success as payload:
            var flipped = payload.value
            defer: flipped.release()
            expect_eq(int<-flipped.as_span()[0], 0)
            expect_eq(int<-flipped.as_span()[1], 0)
            expect_eq(int<-flipped.as_span()[2], 255)

    match source.to_channels(1):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "grayscale conversion failed")
        Result.success as payload:
            var gray = payload.value
            defer: gray.release()
            expect_eq(gray.channels, 1)
            match gray.threshold(64):
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    expect(false, "threshold failed")
                Result.success as masked:
                    var mask = masked.value
                    defer: mask.release()
                    expect_eq(mask.channels, 1)
                    expect_eq(int<-mask.as_span()[0], 255)

    match source.save_jpg(jpg_path.as_str(), 90):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "JPEG save failed")
        Result.success:
            pass
    match img.load_as(jpg_path.as_str(), 3):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "JPEG load failed")
        Result.success as payload:
            var jpeg = payload.value
            defer: jpeg.release()
            expect_eq(jpeg.width, 2)
            expect_eq(jpeg.height, 2)
            expect_eq(jpeg.channels, 3)

    source.release()
    let _ = fs.remove_tree(dir.as_str())
    dir.release()
    png_path.release()
    jpg_path.release()


@[test]
function test_load_from_memory_and_missing_file() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-image-mem-") else:
        fatal(c"image_test: cannot create a temporary directory")
    var png_path = path.join(dir.as_str(), "memory.png")

    var source = make_rgba()
    match source.save_png(png_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "PNG save failed")
        Result.success:
            pass
    source.release()

    match fs.read_bytes(png_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "read fixture failed")
        Result.success as payload:
            var encoded = payload.value
            defer: encoded.release()
            match img.load_from_memory(encoded.as_span(), 0):
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    expect(false, "in-memory decode failed")
                Result.success as decoded:
                    var image = decoded.value
                    defer: image.release()
                    expect_eq(image.width, 2)
                    expect_eq(image.height, 2)
                    expect_eq(image.channels, 4)

    var missing = path.join(dir.as_str(), "missing.png")
    match img.load(missing.as_str()):
        Result.success as payload:
            var image = payload.value
            image.release()
            expect(false, "missing file loaded")
        Result.failure as failure:
            var error = failure.error
            error.release()

    missing.release()
    let _ = fs.remove_tree(dir.as_str())
    dir.release()
    png_path.release()
