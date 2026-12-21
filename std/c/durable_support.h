#ifndef MT_DURABLE_SUPPORT_H
#define MT_DURABLE_SUPPORT_H

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

typedef struct mt_durable_string {
  char* data;
  uintptr_t len;
} mt_durable_string;

typedef struct mt_durable_error {
  int code;
  char* message_data;
  uintptr_t message_len;
} mt_durable_error;

static inline void mt_durable_reset_string(mt_durable_string* value) {
  if (value != NULL) {
    value->data = NULL;
    value->len = 0;
  }
}

static inline void mt_durable_reset_error(mt_durable_error* error) {
  if (error != NULL) {
    error->code = 0;
    error->message_data = NULL;
    error->message_len = 0;
  }
}

static inline int mt_durable_set_message(
    mt_durable_error* error,
    int code,
    const char* prefix,
    const char* detail) {
  if (error == NULL) {
    return code == 0 ? -1 : code;
  }
  size_t prefix_len = prefix == NULL ? 0 : strlen(prefix);
  size_t detail_len = detail == NULL ? 0 : strlen(detail);
  size_t separator_len = prefix_len != 0 && detail_len != 0 ? 2 : 0;
  size_t total_len = prefix_len + separator_len + detail_len;
  char* message = NULL;
  if (total_len != 0) {
    message = (char*) malloc(total_len);
    if (message != NULL) {
      size_t offset = 0;
      if (prefix_len != 0) {
        memcpy(message + offset, prefix, prefix_len);
        offset += prefix_len;
      }
      if (separator_len != 0) {
        memcpy(message + offset, ": ", separator_len);
        offset += separator_len;
      }
      if (detail_len != 0) {
        memcpy(message + offset, detail, detail_len);
      }
    }
  }
  error->code = code;
  error->message_data = message;
  error->message_len = (uintptr_t) total_len;
  return code == 0 ? -1 : code;
}

static inline int mt_durable_set_errno_error(
    mt_durable_error* error,
    int code,
    const char* prefix) {
  return mt_durable_set_message(error, code, prefix, strerror(code));
}

/* Create an exclusive temporary file in `directory` with a unique sibling
   name derived from `stem`.  The descriptor is opened O_EXCL with `mode`
   (subject to the process umask); the caller owns both the descriptor and the
   returned malloc-backed path. */
static inline int mt_durable_open_temp(
    const char* directory,
    const char* stem,
    int mode,
    int* out_fd,
    mt_durable_string* out_path,
    mt_durable_error* out_error) {
  if (out_fd != NULL) {
    *out_fd = -1;
  }
  mt_durable_reset_string(out_path);
  mt_durable_reset_error(out_error);

  if (out_fd == NULL || out_path == NULL || out_error == NULL) {
    return mt_durable_set_message(out_error, EINVAL, "durable temp create failed", "missing output parameter");
  }
  if (directory == NULL || directory[0] == '\0') {
    return mt_durable_set_message(out_error, EINVAL, "durable temp create failed", "directory cannot be empty");
  }
  if (stem == NULL || stem[0] == '\0') {
    return mt_durable_set_message(out_error, EINVAL, "durable temp create failed", "stem cannot be empty");
  }

  size_t dir_len = strlen(directory);
  size_t stem_len = strlen(stem);
  int needs_separator = dir_len > 0 && directory[dir_len - 1] != '/';
  size_t capacity = dir_len + (needs_separator ? 1 : 0) + stem_len + 96;
  char* candidate = (char*) malloc(capacity);
  if (candidate == NULL) {
    return mt_durable_set_errno_error(out_error, ENOMEM, "durable temp create failed");
  }

  static unsigned long sequence = 0;
  unsigned long pid = (unsigned long) getpid();
  int last_code = EEXIST;
  for (unsigned long attempt = 0; attempt < 256; attempt += 1) {
    unsigned long value = __atomic_fetch_add(&sequence, 1, __ATOMIC_RELAXED);
    int written = snprintf(
        candidate,
        capacity,
        "%s%s%s.tmp.%lu.%lu.%lu",
        directory,
        needs_separator ? "/" : "",
        stem,
        pid,
        value,
        attempt);
    if (written <= 0 || (size_t) written >= capacity) {
      free(candidate);
      return mt_durable_set_message(out_error, EOVERFLOW, "durable temp create failed", "temp path is too long");
    }
    int descriptor = open(
        candidate,
        O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC,
        (mode_t) mode);
    if (descriptor >= 0) {
      size_t path_len = (size_t) written;
      char* owned_path = (char*) malloc(path_len + 1);
      if (owned_path == NULL) {
        close(descriptor);
        unlink(candidate);
        free(candidate);
        return mt_durable_set_errno_error(out_error, ENOMEM, "durable temp create failed");
      }
      memcpy(owned_path, candidate, path_len + 1);
      free(candidate);
      *out_fd = descriptor;
      out_path->data = owned_path;
      out_path->len = (uintptr_t) path_len;
      return 0;
    }
    last_code = errno;
    if (last_code != EEXIST) {
      break;
    }
  }

  free(candidate);
  return mt_durable_set_errno_error(out_error, last_code, "durable temp create failed");
}

static inline int mt_durable_write_all(
    int descriptor,
    const uint8_t* data,
    uintptr_t len,
    mt_durable_error* out_error) {
  mt_durable_reset_error(out_error);
  if (descriptor < 0) {
    return mt_durable_set_message(out_error, EBADF, "durable write failed", "invalid descriptor");
  }
  if (len != 0 && data == NULL) {
    return mt_durable_set_message(out_error, EINVAL, "durable write failed", "missing input data");
  }
  uintptr_t offset = 0;
  while (offset < len) {
    size_t remaining = (size_t) (len - offset);
    ssize_t written = write(descriptor, data + offset, remaining);
    if (written < 0) {
      if (errno == EINTR) {
        continue;
      }
      return mt_durable_set_errno_error(out_error, errno, "durable write failed");
    }
    if (written == 0) {
      return mt_durable_set_message(out_error, EIO, "durable write failed", "short write");
    }
    offset += (uintptr_t) written;
  }
  return 0;
}

static inline int mt_durable_fsync_fd(int descriptor, mt_durable_error* out_error) {
  mt_durable_reset_error(out_error);
  if (descriptor < 0) {
    return mt_durable_set_message(out_error, EBADF, "durable fsync failed", "invalid descriptor");
  }
  while (true) {
    if (fsync(descriptor) == 0) {
      return 0;
    }
    if (errno == EINTR) {
      continue;
    }
    return mt_durable_set_errno_error(out_error, errno, "durable fsync failed");
  }
}

static inline int mt_durable_close_fd(int descriptor, mt_durable_error* out_error) {
  mt_durable_reset_error(out_error);
  if (descriptor < 0) {
    return 0;
  }
  if (close(descriptor) != 0) {
    return mt_durable_set_errno_error(out_error, errno, "durable close failed");
  }
  return 0;
}

static inline int mt_durable_sync_directory(const char* path, mt_durable_error* out_error) {
  mt_durable_reset_error(out_error);
  if (path == NULL || path[0] == '\0') {
    return mt_durable_set_message(out_error, EINVAL, "directory sync failed", "path cannot be empty");
  }
  int descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (descriptor < 0) {
    return mt_durable_set_errno_error(out_error, errno, "directory sync open failed");
  }
  mt_durable_error sync_error;
  mt_durable_reset_error(&sync_error);
  int sync_status = mt_durable_fsync_fd(descriptor, &sync_error);
  if (sync_status != 0) {
    close(descriptor);
    if (out_error != NULL) {
      out_error->code = sync_error.code;
      out_error->message_data = sync_error.message_data;
      out_error->message_len = sync_error.message_len;
    } else {
      free(sync_error.message_data);
    }
    return sync_status;
  }
  mt_durable_error close_error;
  mt_durable_reset_error(&close_error);
  if (mt_durable_close_fd(descriptor, &close_error) != 0) {
    if (out_error != NULL) {
      out_error->code = close_error.code;
      out_error->message_data = close_error.message_data;
      out_error->message_len = close_error.message_len;
    } else {
      free(close_error.message_data);
    }
    return -1;
  }
  return 0;
}

static inline int mt_durable_open_target(
    const char* path,
    int mode,
    int* out_fd,
    mt_durable_error* out_error) {
  if (out_fd != NULL) {
    *out_fd = -1;
  }
  mt_durable_reset_error(out_error);
  if (path == NULL || path[0] == '\0') {
    return mt_durable_set_message(out_error, EINVAL, "durable open failed", "path cannot be empty");
  }
  int descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, (mode_t) mode);
  if (descriptor < 0) {
    return mt_durable_set_errno_error(out_error, errno, "durable open failed");
  }
  if (out_fd != NULL) {
    *out_fd = descriptor;
  } else {
    close(descriptor);
    return mt_durable_set_message(out_error, EINVAL, "durable open failed", "missing output descriptor");
  }
  return 0;
}

static inline int mt_durable_open_lock(
    const char* path,
    int mode,
    int* out_fd,
    mt_durable_error* out_error) {
  if (out_fd != NULL) {
    *out_fd = -1;
  }
  mt_durable_reset_error(out_error);
  if (path == NULL || path[0] == '\0') {
    return mt_durable_set_message(out_error, EINVAL, "lock open failed", "path cannot be empty");
  }
  int descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, (mode_t) mode);
  if (descriptor < 0) {
    return mt_durable_set_errno_error(out_error, errno, "lock open failed");
  }
  if (out_fd != NULL) {
    *out_fd = descriptor;
  } else {
    close(descriptor);
    return mt_durable_set_message(out_error, EINVAL, "lock open failed", "missing output descriptor");
  }
  return 0;
}

/* Returns 0 when acquired, 1 when nonblocking acquisition would block, and
   -1 on a real error. */
static inline int mt_durable_lock_fd(
    int descriptor,
    int exclusive,
    int nonblocking,
    mt_durable_error* out_error) {
  mt_durable_reset_error(out_error);
  if (descriptor < 0) {
    return mt_durable_set_message(out_error, EBADF, "lock acquisition failed", "invalid descriptor");
  }
  int operation = exclusive ? LOCK_EX : LOCK_SH;
  if (nonblocking) {
    operation |= LOCK_NB;
  }
  while (true) {
    if (flock(descriptor, operation) == 0) {
      return 0;
    }
    int code = errno;
    if (code == EINTR) {
      continue;
    }
    if (nonblocking && (code == EWOULDBLOCK || code == EAGAIN)) {
      return 1;
    }
    mt_durable_set_errno_error(out_error, code, "lock acquisition failed");
    return -1;
  }
}

static inline int mt_durable_unlock_fd(int descriptor, mt_durable_error* out_error) {
  mt_durable_reset_error(out_error);
  if (descriptor < 0) {
    return mt_durable_set_message(out_error, EBADF, "lock release failed", "invalid descriptor");
  }
  while (true) {
    if (flock(descriptor, LOCK_UN) == 0) {
      return 0;
    }
    if (errno == EINTR) {
      continue;
    }
    return mt_durable_set_errno_error(out_error, errno, "lock release failed");
  }
}

#endif
