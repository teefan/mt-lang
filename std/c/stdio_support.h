#ifndef MT_STDIO_SUPPORT_H
#define MT_STDIO_SUPPORT_H

#include <stdio.h>
#include <stdint.h>

static inline int mt_stdio_write_stdout(const unsigned char* data, uintptr_t len) {
  if (len == 0) {
    return 0;
  }
  if (data == NULL) {
    return -1;
  }
  return fwrite(data, 1, (size_t) len, stdout) == (size_t) len ? 0 : -1;
}

static inline int mt_stdio_write_stderr(const unsigned char* data, uintptr_t len) {
  if (len == 0) {
    return 0;
  }
  if (data == NULL) {
    return -1;
  }
  return fwrite(data, 1, (size_t) len, stderr) == (size_t) len ? 0 : -1;
}

#endif
