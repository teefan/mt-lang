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

#endif
