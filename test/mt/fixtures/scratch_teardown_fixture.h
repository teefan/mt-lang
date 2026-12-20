#ifndef MT_SCRATCH_TEARDOWN_FIXTURE_H
#define MT_SCRATCH_TEARDOWN_FIXTURE_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include "scratch_support.h"

MT_SCRATCH_LINKAGE uintptr_t mt_scratch_used_bytes(void);
MT_SCRATCH_LINKAGE uintptr_t mt_scratch_reserved_bytes(void);
MT_SCRATCH_LINKAGE void mt_scratch_release_all(void);
MT_SCRATCH_LINKAGE uintptr_t mt_compiler_temp_used_bytes(void);
MT_SCRATCH_LINKAGE uintptr_t mt_compiler_temp_reserved_bytes(void);
MT_SCRATCH_LINKAGE void mt_compiler_temp_release_all(void);
MT_SCRATCH_LINKAGE uintptr_t mt_scratch_test_block_allocs(void);

static inline uintptr_t mt_scratch_probe_heap_blocks(void) {
    return mt_scratch_test_block_allocs();
}

static inline uintptr_t mt_scratch_probe_public_used(void) {
    return mt_scratch_used_bytes();
}

static inline uintptr_t mt_scratch_probe_public_reserved(void) {
    return mt_scratch_reserved_bytes();
}

static inline uintptr_t mt_scratch_probe_compiler_used(void) {
    return mt_compiler_temp_used_bytes();
}

static inline uintptr_t mt_scratch_probe_compiler_reserved(void) {
    return mt_compiler_temp_reserved_bytes();
}


static struct timespec mt_scratch_probe_start_time;

__attribute__((constructor)) static void mt_scratch_probe_start_clock(void) {
    clock_gettime(CLOCK_MONOTONIC, &mt_scratch_probe_start_time);
}

static inline double mt_scratch_probe_elapsed_ms(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (double)(now.tv_sec - mt_scratch_probe_start_time.tv_sec) * 1000.0
        + (double)(now.tv_nsec - mt_scratch_probe_start_time.tv_nsec) / 1000000.0;
}

static inline void mt_scratch_probe_print(const char* label, uintptr_t checksum) {
    fprintf(
        stdout,
        "HUD %s public_used=%zu public_reserved=%zu compiler_used=%zu compiler_reserved=%zu heap_blocks=%zu checksum=%zu time_ms=%.3f\n",
        label,
        (size_t)mt_scratch_used_bytes(),
        (size_t)mt_scratch_reserved_bytes(),
        (size_t)mt_compiler_temp_used_bytes(),
        (size_t)mt_compiler_temp_reserved_bytes(),
        (size_t)mt_scratch_test_block_allocs(),
        (size_t)checksum,
        mt_scratch_probe_elapsed_ms()
    );
    fflush(stdout);
}

static inline void mt_scratch_probe_release_all(void) {
    mt_scratch_release_all();
    mt_compiler_temp_release_all();
}

static void mt_scratch_teardown_probe(void) {
    fprintf(
        stdout,
        "SCRATCH_TEARDOWN used=%zu reserved=%zu compiler_used=%zu compiler_reserved=%zu time_ms=%.3f\n",
        (size_t)mt_scratch_used_bytes(),
        (size_t)mt_scratch_reserved_bytes(),
        (size_t)mt_compiler_temp_used_bytes(),
        (size_t)mt_compiler_temp_reserved_bytes(),
        mt_scratch_probe_elapsed_ms()
    );
    fflush(stdout);
}

static inline void mt_scratch_register_teardown_probe(void) {
    atexit(mt_scratch_teardown_probe);
}

#endif
