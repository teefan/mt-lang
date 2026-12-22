#ifndef MT_THREAD_SUPPORT_H
#define MT_THREAD_SUPPORT_H

#include <stdint.h>
#include <stdlib.h>
#include <uv.h>

typedef struct mt_thread_handle {
  uv_thread_t native;
} mt_thread_handle;

typedef struct mt_thread_start {
  void (*entry)(void*);
  void* arg;
} mt_thread_start;

static inline uintptr_t mt_thread_handle_size(void) {
  return (uintptr_t) sizeof(mt_thread_handle);
}

static inline void mt_thread_trampoline(void* raw) {
  mt_thread_start* start = (mt_thread_start*) raw;
  void (*entry)(void*) = start->entry;
  void* arg = start->arg;
  free(start);
  entry(arg);
}

static inline int mt_thread_create(
    mt_thread_handle* handle,
    void (*entry)(void*),
    void* arg) {
  if (handle == NULL || entry == NULL) {
    return UV_EINVAL;
  }
  mt_thread_start* start = (mt_thread_start*) malloc(sizeof(mt_thread_start));
  if (start == NULL) {
    return UV_ENOMEM;
  }
  start->entry = entry;
  start->arg = arg;
  int status = uv_thread_create(&handle->native, mt_thread_trampoline, start);
  if (status != 0) {
    free(start);
  }
  return status;
}

static inline int mt_thread_join(mt_thread_handle* handle) {
  return handle == NULL ? UV_EINVAL : uv_thread_join(&handle->native);
}

static inline int mt_thread_detach(mt_thread_handle* handle) {
  return handle == NULL ? UV_EINVAL : uv_thread_detach(&handle->native);
}

static inline void mt_thread_sleep_ms(uint32_t milliseconds) {
  uv_sleep(milliseconds);
}

static inline const char* mt_thread_error_text(int code) {
  return uv_strerror(code);
}

#endif
