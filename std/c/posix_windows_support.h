#ifndef MT_POSIX_WINDOWS_SUPPORT_H
#define MT_POSIX_WINDOWS_SUPPORT_H

#include <errno.h>

static inline int fork(void) {
  errno = ENOSYS;
  return -1;
}

static inline int waitpid(int pid, int* status, int options) {
  (void) pid;
  (void) status;
  (void) options;
  errno = ENOSYS;
  return -1;
}

#endif
