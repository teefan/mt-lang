#ifndef MT_ENV_WINDOWS_SUPPORT_H
#define MT_ENV_WINDOWS_SUPPORT_H

#include <stddef.h>
#include <stdlib.h>

static inline const char* mt_win_getenv(const char* name) {
  if (name == NULL) {
    return NULL;
  }
  return getenv(name);
}

static inline int mt_win_setenv(const char* name, const char* value, int overwrite) {
  if (name == NULL || value == NULL) {
    return -1;
  }
  if (!overwrite && getenv(name) != NULL) {
    return 0;
  }
  return _putenv_s(name, value) == 0 ? 0 : -1;
}

static inline int mt_win_unsetenv(const char* name) {
  if (name == NULL) {
    return -1;
  }
  return _putenv_s(name, "") == 0 ? 0 : -1;
}

#endif
