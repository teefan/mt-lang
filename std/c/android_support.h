#ifndef MT_ANDROID_SUPPORT_H
#define MT_ANDROID_SUPPORT_H

#include <stdbool.h>
#include <stdio.h>

#if defined(__ANDROID__)

void mt_android_log(int priority, const char* tag, const char* message);
int mt_android_sdk_int(void);
const char* mt_android_device_model(void);
bool mt_android_has_permission(const char* permission);
bool mt_android_request_permission(const char* permission);
bool mt_android_toast(const char* message);

#else

static inline void mt_android_log(int priority, const char* tag, const char* message) {
  (void)priority;
  fprintf(stderr, "%s: %s\n", tag != NULL ? tag : "android", message != NULL ? message : "");
}

static inline int mt_android_sdk_int(void) {
  return 0;
}

static inline const char* mt_android_device_model(void) {
  return "unknown";
}

static inline bool mt_android_has_permission(const char* permission) {
  (void)permission;
  return false;
}

static inline bool mt_android_request_permission(const char* permission) {
  (void)permission;
  return false;
}

static inline bool mt_android_toast(const char* message) {
  (void)message;
  return false;
}

#endif

#endif
