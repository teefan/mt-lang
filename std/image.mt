## Interleaved U8 images: decode, encode, resize, crop, and channel conversion.
##
## Pixels are top-down rows with interleaved channels and stride
## `width * channels`.  The engine's media tensors use the same layout; the
## generative-image layer wraps this type as its result and input image.
##
## PNG/JPEG/BMP/TGA decoding is backed by stb_image; PNG/JPEG/BMP/TGA encoding
## by stb_image_write; linear resize by stb_image_resize2.

import std.bytes as bytes
import std.c.stb_image_resize2 as raw_resize
import std.mem.arena as arena
import std.mem.heap as heap
import std.stb_image as stb
import std.stb_image_resize2 as resize
import std.stb_image_write as stb_write
import std.str as text
import std.string as string

public struct Error:
    code: int
    message: string.String

public struct Image:
    width: int
    height: int
    channels: int
    pixels: bytes.Bytes

public enum ResizeFilter: ubyte
    linear = 0
    nearest = 1


extending Error:
    public editable function release() -> void:
        this.message.release()


function image_error(code: int, message: str) -> Error:
    return Error(code = code, message = string.String.from_str(message))


function stb_error(fallback: str) -> Error:
    match text.nullable_cstr_as_str(stb.failure_reason()):
        Option.some as payload:
            return Error(code = 1, message = string.String.from_str(payload.value))
        Option.none:
            return image_error(1, fallback)


function valid_image(width: int, height: int, channels: int) -> bool:
    if width <= 0 or height <= 0 or channels < 1 or channels > 4:
        return false
    if width > 16384 or height > 16384:
        return false
    let area = ulong<-width * ulong<-height
    return area <= 268435456


function required_bytes(width: int, height: int, channels: int) -> ptr_uint:
    let width_units = ptr_uint<-width
    let height_units = ptr_uint<-height
    let channel_units = ptr_uint<-channels
    return width_units * height_units * channel_units


function pixel_index(x: int, y: int, width: int, channels: int) -> ptr_uint:
    let x_units = ptr_uint<-x
    let y_units = ptr_uint<-y
    let width_units = ptr_uint<-width
    let channel_units = ptr_uint<-channels
    return (y_units * width_units + x_units) * channel_units


extending Image:
    public function as_span() -> span[ubyte]:
        return this.pixels.as_span()

    public editable function release() -> void:
        this.pixels.release()
        this.width = 0
        this.height = 0
        this.channels = 0

    public function is_valid() -> bool:
        return valid_image(this.width, this.height, this.channels) and this.pixels.len == required_bytes(
            this.width, this.height, this.channels
        )

    public function save_png(path: str) -> Result[bool, Error]:
        if not this.is_valid():
            return Result[bool, Error].failure(error = image_error(2, "invalid image"))
        let stride = ptr_int<-(this.width * this.channels)
        let written = stb_write.write_png(
            path,
            this.width,
            this.height,
            this.channels,
            unsafe: const_ptr[void]<-this.pixels.as_span().data,
            stride,
        )
        if written == 0:
            return Result[bool, Error].failure(error = image_error(1, "cannot write PNG"))
        return Result[bool, Error].success(value = true)

    public function save_jpg(path: str, quality: int) -> Result[bool, Error]:
        if not this.is_valid():
            return Result[bool, Error].failure(error = image_error(2, "invalid image"))
        let clamped = if quality < 1: 1 else: if quality > 100: 100 else: quality
        let written = stb_write.write_jpg(
            path,
            this.width,
            this.height,
            this.channels,
            unsafe: const_ptr[void]<-this.pixels.as_span().data,
            clamped,
        )
        if written == 0:
            return Result[bool, Error].failure(error = image_error(1, "cannot write JPEG"))
        return Result[bool, Error].success(value = true)

    public function resize(width: int, height: int, filter: ResizeFilter) -> Result[Image, Error]:
        if not this.is_valid():
            return Result[Image, Error].failure(error = image_error(2, "invalid source image"))
        if not valid_image(width, height, this.channels):
            return Result[Image, Error].failure(error = image_error(2, "invalid target dimensions"))

        match filter:
            ResizeFilter.nearest:
                return Result[Image, Error].success(value = Image(
                    width = width,
                    height = height,
                    channels = this.channels,
                    pixels = resize_nearest(this, width, height),
                ))
            ResizeFilter.linear:
                pass

        let size = required_bytes(width, height, this.channels)
        var output = bytes.Bytes.take_owned(heap.must_alloc[ubyte](size), size)
        let layout = resize_layout(this.channels)
        let in_stride = this.width * this.channels
        let out_stride = width * this.channels
        let resized = resize.resize_uint8_linear(
            unsafe: const_ptr[ubyte]<-this.pixels.as_span().data,
            this.width,
            this.height,
            in_stride,
            output.as_span().data,
            width,
            height,
            out_stride,
            layout,
        )
        if resized == zero[ptr[ubyte]]:
            output.release()
            return Result[Image, Error].failure(error = image_error(1, "cannot resize image"))
        return Result[Image, Error].success(value = Image(
            width = width,
            height = height,
            channels = this.channels,
            pixels = output,
        ))

    public function crop(x: int, y: int, width: int, height: int) -> Result[Image, Error]:
        if not this.is_valid():
            return Result[Image, Error].failure(error = image_error(2, "invalid source image"))
        if x < 0 or y < 0 or width <= 0 or height <= 0:
            return Result[Image, Error].failure(error = image_error(2, "invalid crop rectangle"))
        if x + width > this.width or y + height > this.height:
            return Result[Image, Error].failure(error = image_error(2, "crop rectangle exceeds the image"))

        let size = required_bytes(width, height, this.channels)
        var output = bytes.Bytes.take_owned(heap.must_alloc[ubyte](size), size)
        let destination = output.as_span().data
        var row: int = 0
        while row < height:
            let source = pixel_index(x, y + row, this.width, this.channels)
            let target = ptr_uint<-row * ptr_uint<-width * ptr_uint<-this.channels
            unsafe:
                heap.copy_bytes(
                    destination + target, this.pixels.as_span().data + source, ptr_uint<-width * ptr_uint<-this.channels
                )
            row += 1
        return Result[Image, Error].success(value = Image(
            width = width,
            height = height,
            channels = this.channels,
            pixels = output,
        ))

    public function flip_vertical() -> Result[Image, Error]:
        if not this.is_valid():
            return Result[Image, Error].failure(error = image_error(2, "invalid source image"))
        let size = required_bytes(this.width, this.height, this.channels)
        var output = bytes.Bytes.take_owned(heap.must_alloc[ubyte](size), size)
        let destination = output.as_span().data
        let row_bytes = ptr_uint<-this.width * ptr_uint<-this.channels
        var row: int = 0
        while row < this.height:
            let source_row = this.height - 1 - row
            let source = ptr_uint<-source_row * row_bytes
            let target = ptr_uint<-row * row_bytes
            unsafe:
                heap.copy_bytes(destination + target, this.pixels.as_span().data + source, row_bytes)
            row += 1
        return Result[Image, Error].success(value = Image(
            width = this.width,
            height = this.height,
            channels = this.channels,
            pixels = output,
        ))

    public function to_channels(target_channels: int) -> Result[Image, Error]:
        if not this.is_valid():
            return Result[Image, Error].failure(error = image_error(2, "invalid source image"))
        if target_channels < 1 or target_channels > 4:
            return Result[Image, Error].failure(error = image_error(2, "channels must be 1..4"))
        if this.channels == target_channels:
            return Result[Image, Error].success(value = copy_image(this))

        let size = required_bytes(this.width, this.height, target_channels)
        var output = bytes.Bytes.take_owned(heap.must_alloc[ubyte](size), size)
        let destination = output.as_span().data
        var count: ptr_uint = ptr_uint<-this.width * ptr_uint<-this.height
        var index: ptr_uint = 0
        while index < count:
            let source = index * ptr_uint<-this.channels
            let target = index * ptr_uint<-target_channels
            var r: ubyte = 0
            var g: ubyte = 0
            var b: ubyte = 0
            var a: ubyte = 255
            unsafe:
                let data = this.pixels.as_span().data
                if this.channels == 1:
                    r = read(data + source)
                    g = r
                    b = r
                else if this.channels == 2:
                    r = read(data + source)
                    g = r
                    b = r
                    a = read(data + source + 1)
                else:
                    r = read(data + source)
                    g = read(data + source + 1)
                    b = read(data + source + 2)
                    if this.channels == 4:
                        a = read(data + source + 3)
                if target_channels == 1:
                    read(destination + target) = ubyte<-(
                        (uint<-r * 299 + uint<-g * 587 + uint<-b * 114) / 1000
                    )
                else if target_channels == 2:
                    read(destination + target) = ubyte<-(
                        (uint<-r * 299 + uint<-g * 587 + uint<-b * 114) / 1000
                    )
                    read(destination + target + 1) = a
                else:
                    read(destination + target) = r
                    read(destination + target + 1) = g
                    read(destination + target + 2) = b
                    if target_channels == 4:
                        read(destination + target + 3) = a
            index += 1
        return Result[Image, Error].success(value = Image(
            width = this.width,
            height = this.height,
            channels = target_channels,
            pixels = output,
        ))

    public function threshold(cutoff: ubyte) -> Result[Image, Error]:
        let gray = (try this.to_channels(1))
        var value = gray
        let size = required_bytes(value.width, value.height, 1)
        var index: ptr_uint = 0
        while index < size:
            unsafe:
                let pixel = value.pixels.as_span().data + index
                if read(pixel) >= cutoff:
                    read(pixel) = 255
                else:
                    read(pixel) = 0
            index += 1
        return Result[Image, Error].success(value = value)


function resize_layout(channels: int) -> resize.pixel_layout:
    match channels:
        1:
            return raw_resize.stbir_pixel_layout.STBIR_1CHANNEL
        2:
            return raw_resize.stbir_pixel_layout.STBIR_2CHANNEL
        3:
            return raw_resize.stbir_pixel_layout.STBIR_RGB
        4:
            return raw_resize.stbir_pixel_layout.STBIR_RGBA
        _:
            fatal(c"image.resize layout: unsupported channel count")


function copy_image(source: Image) -> Image:
    return Image(
        width = source.width,
        height = source.height,
        channels = source.channels,
        pixels = bytes.Bytes.copy(source.pixels.as_span()),
    )


function resize_nearest(source: Image, width: int, height: int) -> bytes.Bytes:
    let size = required_bytes(width, height, source.channels)
    var output = bytes.Bytes.take_owned(heap.must_alloc[ubyte](size), size)
    let destination = output.as_span().data
    var y: int = 0
    while y < height:
        let source_y = (y * source.height) / height
        var x: int = 0
        while x < width:
            let source_x = (x * source.width) / width
            let source_offset = pixel_index(source_x, source_y, source.width, source.channels)
            let target_offset = pixel_index(x, y, width, source.channels)
            unsafe:
                heap.copy_bytes(
                    destination + target_offset,
                    source.pixels.as_span().data + source_offset,
                    ptr_uint<-source.channels,
                )
            x += 1
        y += 1
    return output


public function load(path: str) -> Result[Image, Error]:
    return load_as(path, 0)


public function load_as(path: str, channels: int) -> Result[Image, Error]:
    if channels < 0 or channels > 4:
        return Result[Image, Error].failure(error = image_error(2, "channels must be 0..4"))
    var path_storage = arena.create(path.len + 1)
    defer: path_storage.release()
    let cpath = path_storage.to_cstr(path)
    var width: int = 0
    var height: int = 0
    var source_channels: int = 0
    let raw = stb.load(cpath, ptr_of(width), ptr_of(height), ptr_of(source_channels), channels)
    let source = raw else:
        return Result[Image, Error].failure(error = stb_error("cannot decode image"))
    let actual_channels = if channels > 0: channels else: source_channels
    if not valid_image(width, height, actual_channels):
        unsafe:
            stb.image_free(ptr[void]<-source)
        return Result[Image, Error].failure(error = image_error(2, "decoded image has invalid dimensions"))
    let size = required_bytes(width, height, actual_channels)
    let pixels = bytes.Bytes.copy(unsafe: const_span[ubyte](
        data = const_ptr[ubyte]<-source,
        len = size,
    ))
    unsafe:
        stb.image_free(ptr[void]<-source)
    return Result[Image, Error].success(value = Image(
        width = width,
        height = height,
        channels = actual_channels,
        pixels = pixels,
    ))


public function load_from_memory(data: const_span[ubyte], channels: int) -> Result[Image, Error]:
    if channels < 0 or channels > 4:
        return Result[Image, Error].failure(error = image_error(2, "channels must be 0..4"))
    var width: int = 0
    var height: int = 0
    var source_channels: int = 0
    let raw = stb.load_from_memory(
        unsafe: const_ptr[stb.uc]<-data.data,
        int<-data.len,
        ptr_of(width),
        ptr_of(height),
        ptr_of(source_channels),
        channels,
    )
    let source = raw else:
        return Result[Image, Error].failure(error = stb_error("cannot decode image from memory"))
    let actual_channels = if channels > 0: channels else: source_channels
    if not valid_image(width, height, actual_channels):
        unsafe:
            stb.image_free(ptr[void]<-source)
        return Result[Image, Error].failure(error = image_error(2, "decoded image has invalid dimensions"))
    let size = required_bytes(width, height, actual_channels)
    let pixels = bytes.Bytes.copy(unsafe: const_span[ubyte](
        data = const_ptr[ubyte]<-source,
        len = size,
    ))
    unsafe:
        stb.image_free(ptr[void]<-source)
    return Result[Image, Error].success(value = Image(
        width = width,
        height = height,
        channels = actual_channels,
        pixels = pixels,
    ))
