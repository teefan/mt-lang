#ifndef MT_HEAP_SUPPORT_H
#define MT_HEAP_SUPPORT_H

#include <stddef.h>
#include <stdint.h>

#if defined(_MSC_VER)
#define MT_HEAP_THREAD_LOCAL __declspec(thread)
#else
#define MT_HEAP_THREAD_LOCAL _Thread_local
#endif

/* Per-thread heap state.  The generated program is currently one translation
 * unit, so these definitions are shared by every heap call in the program.
 * A future split-TU build must move them into one runtime unit. */
static MT_HEAP_THREAD_LOCAL void* mt_heap_active_region = NULL;
static MT_HEAP_THREAD_LOCAL void* mt_heap_live_regions = NULL;

static inline void* mt_heap_get_active_region(void) {
  return mt_heap_active_region;
}

static inline void mt_heap_set_active_region(void* region) {
  mt_heap_active_region = region;
}

static inline void* mt_heap_get_live_regions(void) {
  return mt_heap_live_regions;
}

static inline void mt_heap_set_live_regions(void* region) {
  mt_heap_live_regions = region;
}


#if defined(_WIN32)
#include <malloc.h>
#include <string.h>

static inline void* mt_heap_alloc(uintptr_t size_bytes) {
  return _aligned_malloc((size_t) size_bytes, 16);
}

static inline void* mt_heap_calloc(uintptr_t count, uintptr_t element_size_bytes) {
  if (count != 0 && element_size_bytes > UINTPTR_MAX / count) {
    return NULL;
  }
  size_t total = (size_t) (count * element_size_bytes);
  void* memory = _aligned_malloc(total == 0 ? 1 : total, 16);
  if (memory != NULL) {
    memset(memory, 0, total);
  }
  return memory;
}

static inline void* mt_heap_realloc(void* memory, uintptr_t size_bytes) {
  return _aligned_realloc(memory, (size_t) size_bytes, 16);
}

static inline void mt_heap_free(void* memory) {
  _aligned_free(memory);
}

static inline void* mt_heap_alloc_aligned(uintptr_t size_bytes, uintptr_t alignment) {
  return _aligned_malloc((size_t) size_bytes, (size_t) alignment);
}
#else
#include <stdlib.h>

static inline void* mt_heap_alloc(uintptr_t size_bytes) {
  return malloc((size_t) size_bytes);
}

static inline void* mt_heap_calloc(uintptr_t count, uintptr_t element_size_bytes) {
  return calloc((size_t) count, (size_t) element_size_bytes);
}

static inline void* mt_heap_realloc(void* memory, uintptr_t size_bytes) {
  return realloc(memory, (size_t) size_bytes);
}

static inline void mt_heap_free(void* memory) {
  free(memory);
}

static inline void* mt_heap_alloc_aligned(uintptr_t size_bytes, uintptr_t alignment) {
  size_t mask = (size_t) alignment - 1;
  if ((size_t) size_bytes > (size_t) -1 - mask) {
    return NULL;
  }
  size_t rounded_size = ((size_t) size_bytes + mask) & ~mask;
  return aligned_alloc((size_t) alignment, rounded_size);
}
#endif

#if defined(__EMSCRIPTEN__)
static inline uintptr_t mt_thread_id(void) {
  return 0;
}
#elif defined(_WIN32)
#include <windows.h>
static inline uintptr_t mt_thread_id(void) {
  return (uintptr_t)GetCurrentThreadId();
}
#else
#include <pthread.h>
static inline uintptr_t mt_thread_id(void) {
  return (uintptr_t)pthread_self();
}
#endif

#endif
