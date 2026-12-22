#ifndef MT_ANDROID_COMPAT_H
#define MT_ANDROID_COMPAT_H

#include <stdlib.h>

/* bionic only declares aligned_alloc() from API 28; Milk Tea's heap uses it
 * with a size already rounded to the alignment, so posix_memalign() is an
 * exact compatibility shim for older Android API levels. */
#if defined(__ANDROID__) && defined(__ANDROID_API__) && __ANDROID_API__ < 28
static inline void* mt_android_aligned_alloc(size_t alignment, size_t size) {
  void* pointer = NULL;
  if (posix_memalign(&pointer, alignment, size) != 0) {
    return NULL;
  }
  return pointer;
}
#define aligned_alloc(alignment, size) mt_android_aligned_alloc((alignment), (size))
#endif

#endif
