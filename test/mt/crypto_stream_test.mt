## Incremental SHA-256 hashing: chunked updates must match the one-shot
## digest, including empty chunks and data spanning several blocks.

import std.crypto as crypto
import std.string as string
import std.str as text


@[test]
function test_sha256_stream_chunks_match_one_shot() -> void:
    var hasher = crypto.Sha256.create()
    expect(hasher.is_valid(), "stream hasher must initialize")
    expect(hasher.update(text.as_byte_span("a")), "first chunk update failed")
    expect(hasher.update(text.as_byte_span("")), "empty chunk update failed")
    expect(hasher.update(text.as_byte_span("bc")), "last chunk update failed")
    var hex = hasher.finalize_str()
    defer: hex.release()
    expect_eq(hex.as_str(), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")


@[test]
function test_sha256_stream_empty_matches_one_shot() -> void:
    var hasher = crypto.Sha256.create()
    defer: hasher.release()
    var hex = hasher.finalize_str()
    defer: hex.release()
    expect_eq(hex.as_str(), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")

    var raw = crypto.Sha256.create()
    defer: raw.release()
    var digest = raw.finalize()
    defer: digest.release()
    expect_eq(digest.len, 32z)


@[test]
function test_sha256_stream_large_chunk_split() -> void:
    var payload = string.String.with_capacity(1000)
    defer: payload.release()
    var index: ptr_uint = 0
    while index < 1000:
        payload.push_byte(ubyte<-(33 + (index * 37 + 11) % 90))
        index += 1
    let bytes = payload.as_str()

    var expected = crypto.sha256_to_str(text.as_byte_span(bytes))
    defer: expected.release()

    var hasher = crypto.Sha256.create()
    defer: hasher.release()
    expect(hasher.update(text.as_byte_span(bytes.slice(0, 1))))
    expect(hasher.update(text.as_byte_span(bytes.slice(1, 126))))
    expect(hasher.update(text.as_byte_span("")))
    expect(hasher.update(text.as_byte_span(bytes.slice(127, 400))))
    expect(hasher.update(text.as_byte_span(bytes.slice(527, 473))))
    var actual = hasher.finalize_str()
    defer: actual.release()
    expect_eq(actual.as_str(), expected.as_str())


@[test]
function test_sha256_stream_release_is_idempotent() -> void:
    var hasher = crypto.Sha256.create()
    hasher.release()
    hasher.release()
    expect(not hasher.update(text.as_byte_span("abc")))
    var empty = hasher.finalize()
    defer: empty.release()
    expect_eq(empty.len, 0z)
