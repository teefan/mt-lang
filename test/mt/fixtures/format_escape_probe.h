#ifndef MT_FORMAT_ESCAPE_PROBE_H
#define MT_FORMAT_ESCAPE_PROBE_H

#include <malloc.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static inline uintptr_t mt_format_probe_live_bytes(void) {
    struct mallinfo2 info = mallinfo2();
    return (uintptr_t)info.uordblks + (uintptr_t)info.hblkhd;
}

static inline void mt_format_probe_print(const char* label) {
    fprintf(
        stdout,
        "FORMAT_PROBE %s live_bytes=%zu\n",
        label,
        (size_t)mt_format_probe_live_bytes()
    );
    fflush(stdout);
}

static void mt_format_probe_shutdown(void) {
    mt_format_probe_print("shutdown");
}

static inline void mt_format_probe_register_shutdown(void) {
    static int registered = 0;
    if (!registered) {
        registered = 1;
        atexit(mt_format_probe_shutdown);
    }
}

#endif
