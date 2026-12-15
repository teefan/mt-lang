external

link "ssl"
link "crypto"
include "crypto_support.h"

const SHA256_DIGEST_LENGTH: ptr_uint = 32


external function mt_sha256(data: const_ptr[ubyte]?, data_len: ptr_uint, out_digest: ptr[ubyte]) -> int
external function mt_sha256_new() -> ptr[void]?
external function mt_sha256_update(state: ptr[void]?, data: const_ptr[ubyte]?, data_len: ptr_uint) -> int
external function mt_sha256_final(state: ptr[void]?, out_digest: ptr[ubyte]) -> int
external function mt_sha256_free(state: ptr[void]?) -> void
external function mt_hmac_sha256(key: const_ptr[ubyte]?, key_len: ptr_uint, data: const_ptr[ubyte]?, data_len: ptr_uint, out_digest: ptr[ubyte]) -> int
external function mt_random_bytes(buffer: ptr[ubyte], count: ptr_uint) -> int
