import std.bytes as bytes
import std.c.crypto as raw
import std.mem.heap as heap
import std.string as string

public struct Error:
    message: string.String

## Incremental SHA-256 hasher for data that arrives in chunks.
public struct Sha256:
    state: ptr[void]?


function status_error(message: str) -> Error:
    return Error(message = string.String.from_str(message))


function digest_to_hex(digest: const_span[ubyte]) -> string.String:
    var result = string.String.with_capacity(digest.len * 2)
    if digest.len == 0:
        return result
    var index: ptr_uint = 0
    while index < digest.len:
        let value = unsafe: read(digest.data + index)
        let high = value >> 4
        let low = value & 0x0F
        result.push_byte(hex_digit(high))
        result.push_byte(hex_digit(low))
        index += 1

    return result


extending Sha256:
    public static function create() -> Sha256:
        return Sha256(state = raw.mt_sha256_new())

    public function is_valid() -> bool:
        return this.state != null

    ## Feed another chunk.  Returns false when the hasher is invalid or
    ## OpenSSL rejected the data; the hasher is released on failure.
    public editable function update(data: const_span[ubyte]) -> bool:
        if this.state == null:
            return false
        if data.len == 0:
            return true
        let ok = raw.mt_sha256_update(this.state, data.data, data.len)
        if ok == 0:
            this.release()
            return false
        return true

    ## Finish the digest.  The hasher is consumed whether or not it succeeds;
    ## an empty Bytes result means the digest could not be produced.
    public editable function finalize() -> bytes.Bytes:
        let state = this.state else:
            return bytes.Bytes.empty()
        this.state = null
        let digest = heap.must_alloc[ubyte](raw.SHA256_DIGEST_LENGTH)
        let ok = raw.mt_sha256_final(state, digest)
        if ok == 0:
            heap.release(digest)
            return bytes.Bytes.empty()
        return bytes.Bytes(data = digest, len = raw.SHA256_DIGEST_LENGTH)

    ## Finish the digest as lowercase hex.  The hasher is consumed.
    public editable function finalize_str() -> string.String:
        var digest = this.finalize()
        defer: digest.release()
        return digest_to_hex(digest.as_span())

    public editable function release() -> void:
        let state = this.state else:
            return
        this.state = null
        raw.mt_sha256_free(state)


public function sha256(data: const_span[ubyte]) -> bytes.Bytes:
    let digest = heap.must_alloc[ubyte](raw.SHA256_DIGEST_LENGTH)
    let ok = raw.mt_sha256(data.data, data.len, digest)
    if ok == 0:
        heap.release(digest)
        return bytes.Bytes.empty()

    return bytes.Bytes(data = digest, len = raw.SHA256_DIGEST_LENGTH)


public function sha256_to_str(data: const_span[ubyte]) -> string.String:
    var digest = sha256(data)
    defer: digest.release()
    return digest_to_hex(digest.as_span())


public function hmac_sha256(key: const_span[ubyte], data: const_span[ubyte]) -> bytes.Bytes:
    let digest = heap.must_alloc[ubyte](raw.SHA256_DIGEST_LENGTH)
    let ok = raw.mt_hmac_sha256(key.data, key.len, data.data, data.len, digest)
    if ok == 0:
        heap.release(digest)
        return bytes.Bytes.empty()

    return bytes.Bytes(data = digest, len = raw.SHA256_DIGEST_LENGTH)


public function random_bytes(count: ptr_uint) -> Result[bytes.Bytes, Error]:
    if count == 0:
        return Result[bytes.Bytes, Error].failure(error = status_error("random_bytes: count must be greater than zero"))

    let buffer = heap.must_alloc[ubyte](count)
    let ok = raw.mt_random_bytes(buffer, count)
    if ok == 0:
        heap.release(buffer)
        return Result[bytes.Bytes, Error].failure(error = status_error("random_bytes: failed to generate random data"))

    return Result[bytes.Bytes, Error].success(value = bytes.Bytes(data = buffer, len = count))


function hex_digit(value: ubyte) -> ubyte:
    if value < 10:
        return 48 + value

    return 97 + (value - 10)


extending Error:
    public editable function release() -> void:
        this.message.release()
