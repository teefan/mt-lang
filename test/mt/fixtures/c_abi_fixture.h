#ifndef MT_C_ABI_FIXTURE_H
#define MT_C_ABI_FIXTURE_H

#include <stddef.h>
#include <stdint.h>

typedef struct mt_abi_plain {
    uint8_t tag;
    int32_t value;
    double weight;
} mt_abi_plain;

typedef struct __attribute__((packed)) mt_abi_packed {
    uint8_t tag;
    int32_t value;
    uint16_t flags;
} mt_abi_packed;

typedef struct __attribute__((aligned(16))) mt_abi_aligned16 {
    float x;
    float y;
} mt_abi_aligned16;

static inline size_t mt_abi_plain_size(void) { return sizeof(mt_abi_plain); }
static inline size_t mt_abi_plain_align(void) { return _Alignof(mt_abi_plain); }
static inline size_t mt_abi_plain_offset_value(void) { return offsetof(mt_abi_plain, value); }
static inline size_t mt_abi_plain_offset_weight(void) { return offsetof(mt_abi_plain, weight); }

static inline size_t mt_abi_packed_size(void) { return sizeof(mt_abi_packed); }
static inline size_t mt_abi_packed_offset_value(void) { return offsetof(mt_abi_packed, value); }
static inline size_t mt_abi_packed_offset_flags(void) { return offsetof(mt_abi_packed, flags); }

static inline size_t mt_abi_aligned16_size(void) { return sizeof(mt_abi_aligned16); }
static inline size_t mt_abi_aligned16_align(void) { return _Alignof(mt_abi_aligned16); }


typedef int32_t (*mt_abi_fn_cb)(int32_t);

typedef struct mt_abi_proc_cb {
    void* env;
    int32_t (*invoke)(void* env, int32_t x);
    void (*release)(void* env);
    void (*retain)(void* env);
} mt_abi_proc_cb;

static inline size_t mt_abi_fn_size(void) { return sizeof(mt_abi_fn_cb); }
static inline size_t mt_abi_fn_align(void) { return _Alignof(mt_abi_fn_cb); }
static inline size_t mt_abi_proc_size(void) { return sizeof(mt_abi_proc_cb); }
static inline size_t mt_abi_proc_align(void) { return _Alignof(mt_abi_proc_cb); }
static inline size_t mt_abi_proc_offset_env(void) { return offsetof(mt_abi_proc_cb, env); }
static inline size_t mt_abi_proc_offset_invoke(void) { return offsetof(mt_abi_proc_cb, invoke); }
static inline size_t mt_abi_proc_offset_release(void) { return offsetof(mt_abi_proc_cb, release); }
static inline size_t mt_abi_proc_offset_retain(void) { return offsetof(mt_abi_proc_cb, retain); }

static inline int32_t mt_abi_call_cb(int32_t (*cb)(int32_t), int32_t x) {
    return cb(x);
}

static inline size_t mt_abi_cstr_len(const char* s) {
    size_t n = 0;
    while (s && s[n] != '\0') n++;
    return n;
}

#endif
