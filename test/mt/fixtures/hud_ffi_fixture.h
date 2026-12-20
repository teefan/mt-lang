#ifndef MT_HUD_FFI_FIXTURE_H
#define MT_HUD_FFI_FIXTURE_H

#include <stdint.h>

static inline int32_t mt_hud_ffi_draw_text(
    const char* text,
    int32_t pos_x,
    int32_t pos_y,
    int32_t font_size,
    int32_t color
) {
    uint32_t hash = 2166136261u;
    if (text != 0) {
        for (size_t i = 0; text[i] != '\0'; i += 1) {
            hash = (hash ^ (uint8_t)text[i]) * 16777619u;
        }
    }
    uint32_t mix = (uint32_t)pos_x * 3u + (uint32_t)pos_y * 5u
        + (uint32_t)font_size * 7u + (uint32_t)color * 11u;
    return (int32_t)((hash ^ mix) & 0x7fffffffu);
}

static inline uint32_t mt_hud_ffi_cstr_hash_value(const char* text) {
    uint32_t hash = 2166136261u;
    if (text != 0) {
        for (size_t i = 0; text[i] != '\0'; i += 1) {
            hash = (hash ^ (uint8_t)text[i]) * 16777619u;
        }
    }
    return hash;
}

static inline int32_t mt_hud_ffi_cstr_hash(const char* text) {
    return (int32_t)(mt_hud_ffi_cstr_hash_value(text) & 0x7fffffffu);
}

static inline int32_t mt_hud_ffi_pair_hash(const char* first, const char* second) {
    uint32_t hash = mt_hud_ffi_cstr_hash_value(first);
    uint32_t second_hash = mt_hud_ffi_cstr_hash_value(second);
    hash = (hash ^ 0xffu) * 16777619u;
    hash = (hash ^ second_hash) * 16777619u;
    return (int32_t)(hash & 0x7fffffffu);
}

static inline const char* mt_hud_ffi_echo(const char* text) {
    return text;
}

static const char* mt_hud_ffi_retained_text = 0;

static inline int32_t mt_hud_ffi_remember_text(const char* text) {
    mt_hud_ffi_retained_text = text;
    return mt_hud_ffi_cstr_hash(text);
}

static inline int32_t mt_hud_ffi_remember_check(void) {
    return mt_hud_ffi_cstr_hash(mt_hud_ffi_retained_text);
}

#endif
