#ifndef MT_CRYPTO_SUPPORT_H
#define MT_CRYPTO_SUPPORT_H

#include <stdint.h>
#if defined(_WIN32) && !defined(_CRT_RAND_S)
#define _CRT_RAND_S
#endif
#include <stdlib.h>
#include <string.h>

#if defined(__ANDROID__) || defined(_WIN32)

/* Android NDK builds ship no public OpenSSL/BoringSSL C ABI.  Provide the
 * small std.crypto surface (SHA-256, HMAC-SHA-256, secure random) directly so
 * apps do not need a cross-built crypto provider. */
#if !defined(_WIN32)
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#endif

#ifndef SHA256_DIGEST_LENGTH
#define SHA256_DIGEST_LENGTH 32
#endif

typedef struct mt_sha256_ctx {
  uint32_t state[8];
  uint64_t bitlen;
  uint8_t block[64];
  size_t used;
} mt_sha256_ctx;

static inline uint32_t mt_sha256_rotr(uint32_t value, unsigned shift) {
  return (value >> shift) | (value << (32 - shift));
}

static inline void mt_sha256_transform(mt_sha256_ctx* ctx, const uint8_t block[64]) {
  static const uint32_t constants[64] = {
      0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
      0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
      0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
      0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
      0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
      0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
      0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
      0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
      0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
      0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
      0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
      0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
      0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
      0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
      0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
      0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u,
  };
  uint32_t schedule[64];
  for (int index = 0; index < 16; index++) {
    schedule[index] = ((uint32_t) block[index * 4] << 24)
                    | ((uint32_t) block[index * 4 + 1] << 16)
                    | ((uint32_t) block[index * 4 + 2] << 8)
                    | ((uint32_t) block[index * 4 + 3]);
  }
  for (int index = 16; index < 64; index++) {
    uint32_t s0 = mt_sha256_rotr(schedule[index - 15], 7)
                ^ mt_sha256_rotr(schedule[index - 15], 18)
                ^ (schedule[index - 15] >> 3);
    uint32_t s1 = mt_sha256_rotr(schedule[index - 2], 17)
                ^ mt_sha256_rotr(schedule[index - 2], 19)
                ^ (schedule[index - 2] >> 10);
    schedule[index] = schedule[index - 16] + s0 + schedule[index - 7] + s1;
  }
  uint32_t a = ctx->state[0];
  uint32_t b = ctx->state[1];
  uint32_t c = ctx->state[2];
  uint32_t d = ctx->state[3];
  uint32_t e = ctx->state[4];
  uint32_t f = ctx->state[5];
  uint32_t g = ctx->state[6];
  uint32_t h = ctx->state[7];
  for (int index = 0; index < 64; index++) {
    uint32_t s1 = mt_sha256_rotr(e, 6) ^ mt_sha256_rotr(e, 11) ^ mt_sha256_rotr(e, 25);
    uint32_t choice = (e & f) ^ ((~e) & g);
    uint32_t temp1 = h + s1 + choice + constants[index] + schedule[index];
    uint32_t s0 = mt_sha256_rotr(a, 2) ^ mt_sha256_rotr(a, 13) ^ mt_sha256_rotr(a, 22);
    uint32_t majority = (a & b) ^ (a & c) ^ (b & c);
    uint32_t temp2 = s0 + majority;
    h = g;
    g = f;
    f = e;
    e = d + temp1;
    d = c;
    c = b;
    b = a;
    a = temp1 + temp2;
  }
  ctx->state[0] += a;
  ctx->state[1] += b;
  ctx->state[2] += c;
  ctx->state[3] += d;
  ctx->state[4] += e;
  ctx->state[5] += f;
  ctx->state[6] += g;
  ctx->state[7] += h;
}

static inline void mt_sha256_init_ctx(mt_sha256_ctx* ctx) {
  ctx->state[0] = 0x6a09e667u;
  ctx->state[1] = 0xbb67ae85u;
  ctx->state[2] = 0x3c6ef372u;
  ctx->state[3] = 0xa54ff53au;
  ctx->state[4] = 0x510e527fu;
  ctx->state[5] = 0x9b05688cu;
  ctx->state[6] = 0x1f83d9abu;
  ctx->state[7] = 0x5be0cd19u;
  ctx->bitlen = 0;
  ctx->used = 0;
}

static inline void mt_sha256_update_ctx(mt_sha256_ctx* ctx, const uint8_t* data, size_t len) {
  if (len == 0) {
    return;
  }
  ctx->bitlen += (uint64_t) len * 8u;
  while (len > 0) {
    size_t available = 64 - ctx->used;
    size_t take = len < available ? len : available;
    memcpy(ctx->block + ctx->used, data, take);
    ctx->used += take;
    data += take;
    len -= take;
    if (ctx->used == 64) {
      mt_sha256_transform(ctx, ctx->block);
      ctx->used = 0;
    }
  }
}

static inline void mt_sha256_final_ctx(mt_sha256_ctx* ctx, uint8_t out_digest[32]) {
  uint64_t bitlen = ctx->bitlen;
  ctx->block[ctx->used++] = 0x80;
  if (ctx->used > 56) {
    while (ctx->used < 64) {
      ctx->block[ctx->used++] = 0;
    }
    mt_sha256_transform(ctx, ctx->block);
    ctx->used = 0;
  }
  while (ctx->used < 56) {
    ctx->block[ctx->used++] = 0;
  }
  for (int index = 0; index < 8; index++) {
    ctx->block[56 + index] = (uint8_t) (bitlen >> (56 - index * 8));
  }
  mt_sha256_transform(ctx, ctx->block);
  for (int index = 0; index < 8; index++) {
    out_digest[index * 4] = (uint8_t) (ctx->state[index] >> 24);
    out_digest[index * 4 + 1] = (uint8_t) (ctx->state[index] >> 16);
    out_digest[index * 4 + 2] = (uint8_t) (ctx->state[index] >> 8);
    out_digest[index * 4 + 3] = (uint8_t) ctx->state[index];
  }
  memset(ctx, 0, sizeof(*ctx));
}

static inline int mt_sha256(const uint8_t* data, uintptr_t data_len, uint8_t* out_digest) {
  if (out_digest == NULL || (data == NULL && data_len != 0)) {
    return 0;
  }
  mt_sha256_ctx ctx;
  mt_sha256_init_ctx(&ctx);
  if (data_len > 0) {
    mt_sha256_update_ctx(&ctx, data, (size_t) data_len);
  }
  mt_sha256_final_ctx(&ctx, out_digest);
  return 1;
}

static inline void* mt_sha256_new(void) {
  mt_sha256_ctx* ctx = (mt_sha256_ctx*) malloc(sizeof(mt_sha256_ctx));
  if (ctx == NULL) {
    return NULL;
  }
  mt_sha256_init_ctx(ctx);
  return (void*) ctx;
}

static inline int mt_sha256_update(void* state, const uint8_t* data, uintptr_t data_len) {
  if (state == NULL) {
    return 0;
  }
  if (data_len == 0) {
    return 1;
  }
  if (data == NULL) {
    return 0;
  }
  mt_sha256_update_ctx((mt_sha256_ctx*) state, data, (size_t) data_len);
  return 1;
}

static inline int mt_sha256_final(void* state, uint8_t* out_digest) {
  if (state == NULL) {
    return 0;
  }
  if (out_digest == NULL) {
    mt_sha256_ctx* ctx = (mt_sha256_ctx*) state;
    memset(ctx, 0, sizeof(*ctx));
    free(state);
    return 0;
  }
  mt_sha256_final_ctx((mt_sha256_ctx*) state, out_digest);
  free(state);
  return 1;
}

static inline void mt_sha256_free(void* state) {
  if (state != NULL) {
    memset(state, 0, sizeof(mt_sha256_ctx));
    free(state);
  }
}

static inline int mt_hmac_sha256(const uint8_t* key, uintptr_t key_len, const uint8_t* data, uintptr_t data_len, uint8_t* out_digest) {
  if (out_digest == NULL) {
    return 0;
  }
  if ((key == NULL && key_len != 0) || (data == NULL && data_len != 0)) {
    return 0;
  }
  uint8_t key_block[64];
  memset(key_block, 0, sizeof(key_block));
  if (key_len > 64) {
    if (mt_sha256(key, key_len, key_block) == 0) {
      return 0;
    }
  } else if (key_len > 0) {
    memcpy(key_block, key, (size_t) key_len);
  }
  uint8_t inner_pad[64];
  uint8_t outer_pad[64];
  for (int index = 0; index < 64; index++) {
    inner_pad[index] = (uint8_t) (key_block[index] ^ 0x36u);
    outer_pad[index] = (uint8_t) (key_block[index] ^ 0x5cu);
  }
  mt_sha256_ctx ctx;
  mt_sha256_init_ctx(&ctx);
  mt_sha256_update_ctx(&ctx, inner_pad, 64);
  if (data_len > 0) {
    mt_sha256_update_ctx(&ctx, data, (size_t) data_len);
  }
  uint8_t inner_digest[32];
  mt_sha256_final_ctx(&ctx, inner_digest);
  mt_sha256_init_ctx(&ctx);
  mt_sha256_update_ctx(&ctx, outer_pad, 64);
  mt_sha256_update_ctx(&ctx, inner_digest, 32);
  mt_sha256_final_ctx(&ctx, out_digest);
  memset(key_block, 0, sizeof(key_block));
  memset(inner_pad, 0, sizeof(inner_pad));
  memset(outer_pad, 0, sizeof(outer_pad));
  memset(inner_digest, 0, sizeof(inner_digest));
  return 1;
}

#if defined(_WIN32)
extern int rand_s(unsigned int* random_value);

static inline int mt_random_bytes(uint8_t* buffer, uintptr_t count) {
  if (buffer == NULL || count == 0) {
    return 0;
  }
  uint8_t* destination = buffer;
  uintptr_t offset = 0;
  while (offset < count) {
    unsigned int random_value = 0;
    if (rand_s(&random_value) != 0) {
      return 0;
    }
    size_t chunk = (size_t) (count - offset);
    if (chunk > sizeof(random_value)) {
      chunk = sizeof(random_value);
    }
    memcpy(destination + offset, &random_value, chunk);
    offset += (uintptr_t) chunk;
  }
  return 1;
}
#else
static inline int mt_random_bytes(uint8_t* buffer, uintptr_t count) {
  if (buffer == NULL || count == 0) {
    return 0;
  }
  int descriptor = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
  if (descriptor < 0) {
    return 0;
  }
  uintptr_t offset = 0;
  while (offset < count) {
    size_t chunk = (size_t) (count - offset);
    if (chunk > (size_t) (1 << 20)) {
      chunk = (size_t) (1 << 20);
    }
    ssize_t received = read(descriptor, buffer + offset, chunk);
    if (received < 0) {
      if (errno == EINTR) {
        continue;
      }
      close(descriptor);
      return 0;
    }
    if (received == 0) {
      close(descriptor);
      return 0;
    }
    offset += (uintptr_t) received;
  }
  if (close(descriptor) != 0) {
    return 0;
  }
  return 1;
}
#endif

#else

#include <openssl/evp.h>
#include <openssl/hmac.h>
#include <openssl/rand.h>
#include <openssl/sha.h>

static inline int mt_sha256(const uint8_t* data, uintptr_t data_len, uint8_t* out_digest) {
    if (out_digest == NULL) {
        return 0;
    }

    unsigned int digest_len = 0;
    EVP_MD_CTX* ctx = EVP_MD_CTX_new();
    if (ctx == NULL) {
        return 0;
    }

    int ok = EVP_DigestInit_ex(ctx, EVP_sha256(), NULL) == 1
          && EVP_DigestUpdate(ctx, data, (size_t) data_len) == 1
          && EVP_DigestFinal_ex(ctx, out_digest, &digest_len) == 1;

    EVP_MD_CTX_free(ctx);
    return ok ? 1 : 0;
}

static inline void* mt_sha256_new(void) {
    EVP_MD_CTX* ctx = EVP_MD_CTX_new();
    if (ctx == NULL) {
        return NULL;
    }

    if (EVP_DigestInit_ex(ctx, EVP_sha256(), NULL) != 1) {
        EVP_MD_CTX_free(ctx);
        return NULL;
    }

    return (void*) ctx;
}

static inline int mt_sha256_update(void* state, const uint8_t* data, uintptr_t data_len) {
    if (state == NULL) {
        return 0;
    }
    if (data_len == 0) {
        return 1;
    }
    if (data == NULL) {
        return 0;
    }

    return EVP_DigestUpdate((EVP_MD_CTX*) state, data, (size_t) data_len) == 1 ? 1 : 0;
}

static inline int mt_sha256_final(void* state, uint8_t* out_digest) {
    if (state == NULL) {
        return 0;
    }
    if (out_digest == NULL) {
        EVP_MD_CTX_free((EVP_MD_CTX*) state);
        return 0;
    }

    unsigned int digest_len = 0;
    int ok = EVP_DigestFinal_ex((EVP_MD_CTX*) state, out_digest, &digest_len) == 1
          && digest_len == SHA256_DIGEST_LENGTH;

    EVP_MD_CTX_free((EVP_MD_CTX*) state);
    return ok ? 1 : 0;
}

static inline void mt_sha256_free(void* state) {
    if (state != NULL) {
        EVP_MD_CTX_free((EVP_MD_CTX*) state);
    }
}

static inline int mt_hmac_sha256(const uint8_t* key, uintptr_t key_len, const uint8_t* data, uintptr_t data_len, uint8_t* out_digest) {
    if (out_digest == NULL) {
        return 0;
    }

    unsigned int digest_len = 0;
    unsigned char* result = HMAC(EVP_sha256(),
                                 key, (int) key_len,
                                 data, (size_t) data_len,
                                 out_digest, &digest_len);
    return result != NULL ? 1 : 0;
}

static inline int mt_random_bytes(uint8_t* buffer, uintptr_t count) {
    if (buffer == NULL || count == 0) {
        return 0;
    }

    return RAND_bytes(buffer, (int) count) == 1 ? 1 : 0;
}

#endif

#endif
