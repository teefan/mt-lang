#ifndef MT_STD_JSON_SUPPORT_H
#define MT_STD_JSON_SUPPORT_H

#include <locale.h>

/* Locale numeric formatting/parsing must not change JSON's wire grammar.
 * Expose the active decimal separator so the strict JSON module can translate
 * between JSON's '.' and the process locale around libc calls. */
static inline const char* mt_json_decimal_point(void) {
  const char* point = localeconv()->decimal_point;
  if (point == NULL || point[0] == '\0') {
    return ".";
  }
  return point;
}

#endif
