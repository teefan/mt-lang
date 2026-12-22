## Android target support: NDK toolchain discovery, the headless console APK
## shell, raylib NativeActivity APK support, SDK-only packaging, and adb
## deployment.
##
## The compiler lowers Milk Tea to C; this module supplies the Android-native
## pieces around that C: a JNI shim that runs the generated `main` for console
## programs, a minimal Java Activity that displays captured stdout/stderr, an
## AndroidManifest generated from `[android]` package settings (console or
## raylib NativeActivity), and the aapt2/d8/zipalign/apksigner pipeline.

import std.crypto as crypto
import std.env as env
import std.fmt as fmt
import std.fs as fs
import std.path as path_ops
import std.process as process
import std.str as str_ops
import std.string as string
import std.vec as vec

public const ANDROID_ABI: str = "arm64-v8a"
public const ANDROID_MIN_BUILD_TOOLS_VERSION: str = "35.0.0"
public const ANDROID_LIBRARY_NAME: str = "libmtapp.so"
public const ANDROID_ACTIVITY_CLASS: str = "org.mtlang.runtime.ConsoleActivity"
public const ANDROID_NATIVE_ACTIVITY_CLASS: str = "org.mtlang.runtime.NativeShellActivity"
public const ANDROID_CONSOLE_TAG: str = "MilkTea"

const ANDROID_LIB_BASE: str = "mtapp"

public const ANDROID_RUNTIME_C_SOURCE: str = <<-CRUNTIME
#include <android/log.h>
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/system_properties.h>
#include <sys/types.h>
#include <unistd.h>

#define MT_RUNTIME_TAG "MilkTea"

static JavaVM* mt_java_vm = NULL;
static jobject mt_activity = NULL;

void mt_android_log(int priority, const char* tag, const char* message) {
  if (message == NULL) return;
  int level = priority;
  if (level < ANDROID_LOG_VERBOSE || level > ANDROID_LOG_FATAL) level = ANDROID_LOG_INFO;
  const char* use_tag = (tag != NULL && tag[0] != '\0') ? tag : MT_RUNTIME_TAG;
  __android_log_write(level, use_tag, message);
}

int mt_android_sdk_int(void) {
  char value[PROP_VALUE_MAX];
  value[0] = '\0';
  if (__system_property_get("ro.build.version.sdk", value) <= 0) return 0;
  int result = 0;
  for (size_t index = 0; value[index] != '\0'; index++) {
    if (value[index] < '0' || value[index] > '9') break;
    result = result * 10 + (int)(value[index] - '0');
  }
  return result;
}

char const* mt_android_device_model(void) {
  static char model[PROP_VALUE_MAX];
  if (model[0] == '\0') {
    if (__system_property_get("ro.product.model", model) <= 0) {
      model[0] = '?';
      model[1] = '\0';
    }
  }
  return model;
}

static void mt_set_java_activity(JNIEnv* env, jobject activity) {
  if (env == NULL || activity == NULL) return;
  if (mt_java_vm == NULL) {
    if ((*env)->GetJavaVM(env, &mt_java_vm) != JNI_OK) {
      mt_java_vm = NULL;
      return;
    }
  }
  if (mt_activity != NULL) (*env)->DeleteGlobalRef(env, mt_activity);
  mt_activity = (*env)->NewGlobalRef(env, activity);
}

static void mt_clear_java_activity(JNIEnv* env) {
  if (mt_activity != NULL && env != NULL) {
    (*env)->DeleteGlobalRef(env, mt_activity);
  }
  mt_activity = NULL;
}

static JNIEnv* mt_attach_current_thread(int* attached_out) {
  *attached_out = 0;
  if (mt_java_vm == NULL) return NULL;
  JNIEnv* env = NULL;
  jint status = (*mt_java_vm)->GetEnv(mt_java_vm, (void**)&env, JNI_VERSION_1_6);
  if (status == JNI_OK) return env;
  if (status != JNI_EDETACHED) return NULL;
  if ((*mt_java_vm)->AttachCurrentThread(mt_java_vm, &env, NULL) != JNI_OK) return NULL;
  *attached_out = 1;
  return env;
}

static bool mt_call_activity_string_bool(const char* method_name, const char* value) {
  if (mt_java_vm == NULL || mt_activity == NULL || value == NULL) return false;
  int attached = 0;
  JNIEnv* env = mt_attach_current_thread(&attached);
  if (env == NULL) return false;
  bool result = false;
  jclass cls = (*env)->GetObjectClass(env, mt_activity);
  if (cls != NULL) {
    jmethodID method = (*env)->GetMethodID(env, cls, method_name, "(Ljava/lang/String;)Z");
    if ((*env)->ExceptionCheck(env)) {
      (*env)->ExceptionClear(env);
      method = NULL;
    }
    if (method != NULL) {
      jstring jvalue = (*env)->NewStringUTF(env, value);
      if (jvalue != NULL) {
        jboolean called = (*env)->CallBooleanMethod(env, mt_activity, method, jvalue);
        if ((*env)->ExceptionCheck(env)) {
          (*env)->ExceptionClear(env);
        } else {
          result = called == JNI_TRUE;
        }
        (*env)->DeleteLocalRef(env, jvalue);
      }
    }
    (*env)->DeleteLocalRef(env, cls);
  }
  if (attached) (*mt_java_vm)->DetachCurrentThread(mt_java_vm);
  return result;
}

bool mt_android_has_permission(const char* permission) {
  return mt_call_activity_string_bool("hasPermissionBlocking", permission);
}

bool mt_android_request_permission(const char* permission) {
  return mt_call_activity_string_bool("requestPermissionBlocking", permission);
}

bool mt_android_toast(const char* message) {
  return mt_call_activity_string_bool("toastBlocking", message);
}

typedef void (*mt_output_sink_fn)(void* context, const char* line);
typedef void (*mt_output_done_fn)(void* context);

typedef struct mt_output_capture {
  int read_fd;
  int saved_stdout;
  int saved_stderr;
  int active;
  pthread_t thread;
  mt_output_sink_fn sink;
  mt_output_done_fn done;
  void* context;
} mt_output_capture;

static void* mt_output_reader_main(void* arg) {
  mt_output_capture* capture = (mt_output_capture*)arg;
  size_t capacity = 1024;
  size_t length = 0;
  char* line = (char*)malloc(capacity);
  if (line == NULL) {
    if (capture->done != NULL) capture->done(capture->context);
    return NULL;
  }
  char chunk[4096];
  ssize_t count = 0;
  while ((count = read(capture->read_fd, chunk, sizeof(chunk))) > 0) {
    for (ssize_t index = 0; index < count; index++) {
      char value = chunk[index];
      if (value == '\r') continue;
      if (value == '\n') {
        line[length] = '\0';
        if (capture->sink != NULL) capture->sink(capture->context, line);
        length = 0;
        continue;
      }
      if (length + 2 > capacity) {
        size_t next = capacity * 2;
        char* grown = (char*)realloc(line, next);
        if (grown == NULL) {
          line[length] = '\0';
          if (capture->sink != NULL) capture->sink(capture->context, line);
          length = 0;
        } else {
          line = grown;
          capacity = next;
        }
      }
      line[length++] = value;
    }
  }
  if (length > 0) {
    line[length] = '\0';
    if (capture->sink != NULL) capture->sink(capture->context, line);
  }
  free(line);
  if (capture->done != NULL) capture->done(capture->context);
  return NULL;
}

static int mt_output_start(
    mt_output_capture* capture,
    mt_output_sink_fn sink,
    mt_output_done_fn done,
    void* context) {
  memset(capture, 0, sizeof(*capture));
  capture->read_fd = -1;
  capture->saved_stdout = -1;
  capture->saved_stderr = -1;
  capture->sink = sink;
  capture->done = done;
  capture->context = context;
  int pipe_fds[2];
  if (pipe(pipe_fds) != 0) return -1;
  fflush(NULL);
  int saved_out = dup(STDOUT_FILENO);
  int saved_err = dup(STDERR_FILENO);
  if (saved_out < 0 || saved_err < 0) {
    if (saved_out >= 0) close(saved_out);
    if (saved_err >= 0) close(saved_err);
    close(pipe_fds[0]);
    close(pipe_fds[1]);
    return -1;
  }
  if (dup2(pipe_fds[1], STDOUT_FILENO) < 0 || dup2(pipe_fds[1], STDERR_FILENO) < 0) {
    (void)dup2(saved_out, STDOUT_FILENO);
    (void)dup2(saved_err, STDERR_FILENO);
    close(saved_out);
    close(saved_err);
    close(pipe_fds[0]);
    close(pipe_fds[1]);
    return -1;
  }
  close(pipe_fds[1]);
  setvbuf(stdout, NULL, _IONBF, 0);
  setvbuf(stderr, NULL, _IONBF, 0);
  capture->read_fd = pipe_fds[0];
  capture->saved_stdout = saved_out;
  capture->saved_stderr = saved_err;
  if (pthread_create(&capture->thread, NULL, mt_output_reader_main, capture) != 0) {
    (void)dup2(saved_out, STDOUT_FILENO);
    (void)dup2(saved_err, STDERR_FILENO);
    close(saved_out);
    close(saved_err);
    close(pipe_fds[0]);
    capture->read_fd = -1;
    capture->saved_stdout = -1;
    capture->saved_stderr = -1;
    return -1;
  }
  capture->active = 1;
  return 0;
}

static void mt_output_finish(mt_output_capture* capture) {
  if (!capture->active) return;
  fflush(NULL);
  if (capture->saved_stdout >= 0) {
    (void)dup2(capture->saved_stdout, STDOUT_FILENO);
    close(capture->saved_stdout);
    capture->saved_stdout = -1;
  }
  if (capture->saved_stderr >= 0) {
    (void)dup2(capture->saved_stderr, STDERR_FILENO);
    close(capture->saved_stderr);
    capture->saved_stderr = -1;
  }
  (void)pthread_join(capture->thread, NULL);
  if (capture->read_fd >= 0) {
    close(capture->read_fd);
    capture->read_fd = -1;
  }
  capture->active = 0;
}

static const int mt_crash_signals[5] = { SIGABRT, SIGSEGV, SIGBUS, SIGFPE, SIGILL };
static struct sigaction mt_old_actions[5];
static struct sigaction mt_crash_action;
static int mt_crash_installed = 0;

static const char* mt_crash_signal_name(int signal_number) {
  switch (signal_number) {
    case SIGABRT: return "SIGABRT";
    case SIGSEGV: return "SIGSEGV";
    case SIGBUS: return "SIGBUS";
    case SIGFPE: return "SIGFPE";
    case SIGILL: return "SIGILL";
    default: return "SIGNAL";
  }
}

static void mt_crash_handler(int signal_number) {
  char message[128];
  int length = snprintf(
      message,
      sizeof(message),
      "MTAPP_CRASH signal=%d name=%s",
      signal_number,
      mt_crash_signal_name(signal_number));
  if (length > 0) {
    __android_log_write(ANDROID_LOG_FATAL, MT_RUNTIME_TAG, message);
  }
  (void)raise(signal_number);
}

static void mt_install_crash_handler(void) {
  if (mt_crash_installed) return;
  memset(&mt_crash_action, 0, sizeof(mt_crash_action));
  mt_crash_action.sa_handler = mt_crash_handler;
  sigemptyset(&mt_crash_action.sa_mask);
  mt_crash_action.sa_flags = SA_RESETHAND | SA_NODEFER;
  for (int index = 0; index < 5; index++) {
    int signal_number = mt_crash_signals[index];
    (void)sigaction(signal_number, &mt_crash_action, &mt_old_actions[index]);
  }
  mt_crash_installed = 1;
}

static void mt_uninstall_crash_handler(void) {
  if (!mt_crash_installed) return;
  for (int index = 0; index < 5; index++) {
    (void)sigaction(mt_crash_signals[index], &mt_old_actions[index], NULL);
  }
  mt_crash_installed = 0;
}
CRUNTIME

public const JNI_SHIM_SOURCE: str = <<-CSHIM

extern int main(int argc, char** argv);

typedef struct mt_jni_output_context {
  JNIEnv* env;
  jobject activity;
  jmethodID on_output;
} mt_jni_output_context;

static void mt_jni_output_sink(void* context, const char* line) {
  mt_jni_output_context* ctx = (mt_jni_output_context*)context;
  if (ctx == NULL || ctx->activity == NULL || ctx->on_output == NULL) {
    if (line != NULL && line[0] != '\0') __android_log_write(ANDROID_LOG_INFO, MT_RUNTIME_TAG, line);
    return;
  }
  if (ctx->env == NULL) {
    if (mt_java_vm == NULL) return;
    if ((*mt_java_vm)->AttachCurrentThread(mt_java_vm, &ctx->env, NULL) != JNI_OK) {
      ctx->env = NULL;
      if (line != NULL && line[0] != '\0') __android_log_write(ANDROID_LOG_INFO, MT_RUNTIME_TAG, line);
      return;
    }
  }
  jstring text = (*ctx->env)->NewStringUTF(ctx->env, line != NULL ? line : "");
  if (text != NULL) {
    (*ctx->env)->CallVoidMethod(ctx->env, ctx->activity, ctx->on_output, text);
    if ((*ctx->env)->ExceptionCheck(ctx->env)) (*ctx->env)->ExceptionClear(ctx->env);
    (*ctx->env)->DeleteLocalRef(ctx->env, text);
  }
}

static void mt_jni_output_done(void* context) {
  mt_jni_output_context* ctx = (mt_jni_output_context*)context;
  if (ctx != NULL && ctx->env != NULL && mt_java_vm != NULL) {
    (*mt_java_vm)->DetachCurrentThread(mt_java_vm);
    ctx->env = NULL;
  }
}

JNIEXPORT jint JNICALL Java_org_mtlang_runtime_ConsoleActivity_nativeRun(
    JNIEnv* env, jobject thiz, jstring j_files_dir, jobjectArray j_args) {
  const char* raw_dir = (*env)->GetStringUTFChars(env, j_files_dir, NULL);
  if (raw_dir == NULL) return 127;
  char files_dir[3072];
  size_t dir_len = strlen(raw_dir);
  if (dir_len == 0 || dir_len >= sizeof(files_dir)) {
    (*env)->ReleaseStringUTFChars(env, j_files_dir, raw_dir);
    return 127;
  }
  memcpy(files_dir, raw_dir, dir_len + 1);
  (*env)->ReleaseStringUTFChars(env, j_files_dir, raw_dir);

  jsize java_argc = j_args == NULL ? 0 : (*env)->GetArrayLength(env, j_args);
  int argc = 1 + (int)java_argc;
  char** argv = (char**)calloc((size_t)argc + 1, sizeof(char*));
  if (argv == NULL) return 127;
  bool arg_ok = true;
  argv[0] = strdup("mtapp");
  if (argv[0] == NULL) arg_ok = false;
  for (int index = 0; arg_ok && index < (int)java_argc; index++) {
    jstring item = (jstring)(*env)->GetObjectArrayElement(env, j_args, index);
    if (item == NULL) {
      argv[index + 1] = calloc(1, 1);
      if (argv[index + 1] == NULL) arg_ok = false;
      continue;
    }
    const char* text = (*env)->GetStringUTFChars(env, item, NULL);
    if (text == NULL) {
      argv[index + 1] = calloc(1, 1);
      if (argv[index + 1] == NULL) arg_ok = false;
    } else {
      argv[index + 1] = strdup(text);
      (*env)->ReleaseStringUTFChars(env, item, text);
      if (argv[index + 1] == NULL) arg_ok = false;
    }
    (*env)->DeleteLocalRef(env, item);
  }
  if (!arg_ok) {
    for (int index = 0; index < argc; index++) free(argv[index]);
    free(argv);
    return 127;
  }

  char tmp_dir[3072];
  if (snprintf(tmp_dir, sizeof(tmp_dir), "%s/tmp", files_dir) >= (int)sizeof(tmp_dir)) {
    for (int index = 0; index < argc; index++) free(argv[index]);
    free(argv);
    return 127;
  }
  if (mkdir(tmp_dir, 0700) != 0 && errno != EEXIST) {
    __android_log_print(
        ANDROID_LOG_ERROR,
        MT_RUNTIME_TAG,
        "MTAPP_STORAGE_ERROR cannot create %s: %s",
        tmp_dir,
        strerror(errno));
    for (int index = 0; index < argc; index++) free(argv[index]);
    free(argv);
    return 127;
  }
  if (chdir(files_dir) != 0) {
    __android_log_print(
        ANDROID_LOG_ERROR,
        MT_RUNTIME_TAG,
        "MTAPP_STORAGE_ERROR cannot enter %s: %s",
        files_dir,
        strerror(errno));
    for (int index = 0; index < argc; index++) free(argv[index]);
    free(argv);
    return 127;
  }
  (void)setenv("HOME", files_dir, 1);
  (void)setenv("TMPDIR", tmp_dir, 1);

  mt_set_java_activity(env, thiz);
  jmethodID on_output = NULL;
  jclass activity_class = (*env)->GetObjectClass(env, thiz);
  if (activity_class != NULL) {
    on_output = (*env)->GetMethodID(env, activity_class, "onNativeOutput", "(Ljava/lang/String;)V");
    if ((*env)->ExceptionCheck(env)) {
      (*env)->ExceptionClear(env);
      on_output = NULL;
    }
    (*env)->DeleteLocalRef(env, activity_class);
  }
  mt_jni_output_context output_context;
  output_context.env = NULL;
  output_context.activity = mt_activity;
  output_context.on_output = on_output;

  mt_install_crash_handler();
  mt_output_capture capture;
  int capture_started = mt_output_start(&capture, mt_jni_output_sink, mt_jni_output_done, &output_context) == 0;
  if (!capture_started) {
    __android_log_write(ANDROID_LOG_WARN, MT_RUNTIME_TAG, "MTAPP_OUTPUT_ERROR stdout capture unavailable");
  }

  int code = main(argc, argv);
  fflush(NULL);
  if (capture_started) mt_output_finish(&capture);
  mt_uninstall_crash_handler();
  mt_clear_java_activity(env);

  for (int index = 0; index < argc; index++) free(argv[index]);
  free(argv);
  return (jint)code;
}
CSHIM

public const NATIVE_SHIM_HEAD: str = <<-CNATIVE
#include <android/asset_manager.h>
#include <android/native_activity.h>
#include <android_native_app_glue.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

extern void __real_android_main(struct android_app* app);
CNATIVE

public const NATIVE_SHIM_TAIL: str = <<-CNATIVE
static void mt_native_output_sink(void* context, const char* line) {
  (void)context;
  if (line == NULL || line[0] == '\0') return;
  __android_log_write(ANDROID_LOG_INFO, MT_RUNTIME_TAG, line);
}

static void mt_attach_native_activity(struct android_app* app) {
  if (app == NULL || app->activity == NULL || app->activity->vm == NULL || app->activity->clazz == NULL) {
    return;
  }
  JavaVM* vm = app->activity->vm;
  JNIEnv* env = NULL;
  int attached = 0;
  jint status = (*vm)->GetEnv(vm, (void**)&env, JNI_VERSION_1_6);
  if (status == JNI_EDETACHED) {
    if ((*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) return;
    attached = 1;
  } else if (status != JNI_OK) {
    return;
  }
  mt_java_vm = vm;
  if (mt_activity != NULL) (*env)->DeleteGlobalRef(env, mt_activity);
  mt_activity = (*env)->NewGlobalRef(env, app->activity->clazz);
  if (attached) (*vm)->DetachCurrentThread(vm);
}

static bool mt_mkdir_p(const char* path) {
  if (path == NULL || path[0] == '\0') return false;
  size_t len = strlen(path);
  if (len >= 3072) return false;
  char buffer[3072];
  memcpy(buffer, path, len + 1);
  for (size_t index = 1; index < len; index++) {
    if (buffer[index] == '/') {
      buffer[index] = '\0';
      if (mkdir(buffer, 0700) != 0 && errno != EEXIST) return false;
      buffer[index] = '/';
    }
  }
  if (mkdir(buffer, 0700) != 0 && errno != EEXIST) return false;
  return true;
}

static void mt_asset_error(const char* detail, const char* path, int code) {
  char message[1024];
  int length = snprintf(
      message,
      sizeof(message),
      "MTAPP_ASSET_ERROR %s path=%s errno=%d (%s)",
      detail,
      path != NULL ? path : "?",
      code,
      strerror(code));
  if (length > 0) __android_log_write(ANDROID_LOG_ERROR, MT_RUNTIME_TAG, message);
}

static bool mt_read_file_equals(const char* path, const char* expected) {
  int descriptor = open(path, O_RDONLY);
  if (descriptor < 0) return false;
  size_t expected_len = strlen(expected);
  if (expected_len > 240) {
    close(descriptor);
    return false;
  }
  char buffer[256];
  size_t total = 0;
  bool ok = true;
  while (total < expected_len) {
    ssize_t count = read(descriptor, buffer + total, expected_len - total);
    if (count <= 0) {
      ok = false;
      break;
    }
    total += (size_t)count;
  }
  if (ok) {
    char extra = 0;
    if (read(descriptor, &extra, 1) > 0) ok = false;
  }
  close(descriptor);
  return ok && memcmp(buffer, expected, expected_len) == 0;
}

static bool mt_write_file_atomic(const char* path, const char* content) {
  char temp[3072];
  if (snprintf(temp, sizeof(temp), "%s.mt-tmp", path) >= (int)sizeof(temp)) return false;
  int descriptor = open(temp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (descriptor < 0) {
    mt_asset_error("cannot open temporary stamp", temp, errno);
    return false;
  }
  size_t len = strlen(content);
  size_t offset = 0;
  bool ok = true;
  while (offset < len) {
    ssize_t written = write(descriptor, content + offset, len - offset);
    if (written <= 0) {
      ok = false;
      break;
    }
    offset += (size_t)written;
  }
  int saved_errno = errno;
  if (ok && fsync(descriptor) != 0) {
    ok = false;
    saved_errno = errno;
  }
  if (close(descriptor) != 0) {
    ok = false;
    saved_errno = errno;
  }
  if (!ok) {
    unlink(temp);
    if (saved_errno == 0) saved_errno = EIO;
    mt_asset_error("cannot write asset stamp", temp, saved_errno);
    return false;
  }
  if (rename(temp, path) != 0) {
    saved_errno = errno;
    unlink(temp);
    mt_asset_error("cannot publish asset stamp", path, saved_errno);
    return false;
  }
  return true;
}

static bool mt_extract_asset(AAssetManager* manager, const char* data_dir, const char* asset_path) {
  if (manager == NULL || asset_path == NULL) return false;
  char destination[3072];
  char temp[3072];
  char parent[3072];
  if (snprintf(destination, sizeof(destination), "%s/%s", data_dir, asset_path) >= (int)sizeof(destination) ||
      snprintf(temp, sizeof(temp), "%s.mt-tmp", destination) >= (int)sizeof(temp)) {
    mt_asset_error("path too long", asset_path, ENAMETOOLONG);
    return false;
  }
  if (snprintf(parent, sizeof(parent), "%s", destination) >= (int)sizeof(parent)) {
    mt_asset_error("path too long", asset_path, ENAMETOOLONG);
    return false;
  }
  char* slash = strrchr(parent, '/');
  if (slash != NULL) {
    *slash = '\0';
    if (!mt_mkdir_p(parent)) {
      int code = errno == 0 ? EIO : errno;
      mt_asset_error("cannot create asset directory", parent, code);
      return false;
    }
  }
  AAsset* asset = AAssetManager_open(manager, asset_path, AASSET_MODE_UNKNOWN);
  if (asset == NULL) {
    mt_asset_error("cannot open APK asset", asset_path, errno == 0 ? ENOENT : errno);
    return false;
  }
  int output = open(temp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (output < 0) {
    int code = errno;
    AAsset_close(asset);
    mt_asset_error("cannot create temporary asset", temp, code);
    return false;
  }
  char buffer[8192];
  int count = 0;
  bool ok = true;
  int saved_errno = 0;
  while ((count = AAsset_read(asset, buffer, sizeof(buffer))) > 0) {
    const char* cursor = buffer;
    int remaining = count;
    while (remaining > 0) {
      ssize_t written = write(output, cursor, (size_t)remaining);
      if (written <= 0) {
        ok = false;
        saved_errno = errno;
        break;
      }
      cursor += written;
      remaining -= (int)written;
    }
    if (!ok) break;
  }
  if (count < 0) {
    ok = false;
    saved_errno = errno;
  }
  if (ok && fsync(output) != 0) {
    ok = false;
    saved_errno = errno;
  }
  if (close(output) != 0) {
    ok = false;
    saved_errno = errno;
  }
  AAsset_close(asset);
  if (!ok) {
    unlink(temp);
    if (saved_errno == 0) saved_errno = EIO;
    mt_asset_error("cannot write extracted asset", temp, saved_errno);
    return false;
  }
  if (rename(temp, destination) != 0) {
    saved_errno = errno;
    unlink(temp);
    mt_asset_error("cannot publish extracted asset", destination, saved_errno);
    return false;
  }
  return true;
}

static bool mt_prepare_native_environment(const char* data_dir, AAssetManager* manager) {
  if (data_dir == NULL || data_dir[0] == '\0') return false;
  if (!mt_mkdir_p(data_dir)) {
    mt_asset_error("cannot create data directory", data_dir, errno == 0 ? EIO : errno);
    return false;
  }
  char tmp_dir[2048];
  if (snprintf(tmp_dir, sizeof(tmp_dir), "%s/tmp", data_dir) >= (int)sizeof(tmp_dir)) {
    mt_asset_error("data path too long", data_dir, ENAMETOOLONG);
    return false;
  }
  if (!mt_mkdir_p(tmp_dir)) {
    mt_asset_error("cannot create temporary directory", tmp_dir, errno == 0 ? EIO : errno);
    return false;
  }
  if (chdir(data_dir) != 0) {
    mt_asset_error("cannot enter data directory", data_dir, errno);
    return false;
  }
  if (setenv("HOME", data_dir, 1) != 0 || setenv("TMPDIR", tmp_dir, 1) != 0) {
    mt_asset_error("cannot set environment", data_dir, errno);
    return false;
  }
  char stamp_path[3072];
  if (snprintf(stamp_path, sizeof(stamp_path), "%s/.mt-assets.stamp", data_dir) >= (int)sizeof(stamp_path)) {
    mt_asset_error("stamp path too long", data_dir, ENAMETOOLONG);
    return false;
  }
  if (mt_read_file_equals(stamp_path, MT_ANDROID_ASSET_DIGEST)) return true;
  for (size_t index = 0; index < MT_ANDROID_ASSET_COUNT; index++) {
    if (!mt_extract_asset(manager, data_dir, MT_ANDROID_ASSETS[index])) return false;
  }
  return mt_write_file_atomic(stamp_path, MT_ANDROID_ASSET_DIGEST);
}

void __wrap_android_main(struct android_app* app) {
  mt_attach_native_activity(app);
  mt_install_crash_handler();
  bool prepared = false;
  if (app != NULL && app->activity != NULL) {
    prepared = mt_prepare_native_environment(app->activity->internalDataPath, app->activity->assetManager);
  }
  if (!prepared) {
    __android_log_write(ANDROID_LOG_ERROR, MT_RUNTIME_TAG, "MTAPP_ASSET_ERROR android storage/assets unavailable");
    if (app != NULL && app->activity != NULL) ANativeActivity_finish(app->activity);
    mt_uninstall_crash_handler();
    return;
  }
  mt_output_capture capture;
  int capture_started = mt_output_start(&capture, mt_native_output_sink, NULL, NULL) == 0;
  if (!capture_started) {
    __android_log_write(ANDROID_LOG_WARN, MT_RUNTIME_TAG, "MTAPP_OUTPUT_ERROR stdout capture unavailable");
  }
  __real_android_main(app);
  fflush(NULL);
  if (capture_started) mt_output_finish(&capture);
  mt_uninstall_crash_handler();
}
CNATIVE

public const ANDROID_PLATFORM_JAVA_SOURCE: str = <<-JAVA
package org.mtlang.runtime;

import android.app.Activity;
import android.content.pm.PackageManager;
import android.os.Build;
import android.widget.Toast;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

final class AndroidPlatform {
    private static final int PERMISSION_REQUEST_CODE = 0x4D54;

    private final Activity activity;
    private PendingPermission pending;

    private static final class PendingPermission {
        final CountDownLatch latch = new CountDownLatch(1);
        volatile boolean granted = false;
    }

    AndroidPlatform(Activity activity) {
        this.activity = activity;
    }

    boolean hasPermission(String permission) {
        if (permission == null || permission.isEmpty()) {
            return false;
        }
        if (Build.VERSION.SDK_INT < 23) {
            return true;
        }
        try {
            return activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED;
        } catch (RuntimeException error) {
            return false;
        }
    }

    boolean requestPermission(String permission, final long timeoutMs) {
        if (!hasPermission(permission)) {
            if (permission == null || permission.isEmpty()) {
                return false;
            }
        } else {
            return true;
        }
        final PendingPermission request = new PendingPermission();
        synchronized (this) {
            pending = request;
        }
        activity.runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (hasPermission(permission)) {
                    complete(request, true);
                    return;
                }
                try {
                    activity.requestPermissions(new String[] { permission }, PERMISSION_REQUEST_CODE);
                } catch (RuntimeException error) {
                    complete(request, false);
                }
            }
        });
        try {
            if (!request.latch.await(timeoutMs, TimeUnit.MILLISECONDS)) {
                complete(request, false);
            }
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            complete(request, false);
        }
        synchronized (this) {
            if (pending == request) {
                pending = null;
            }
        }
        return request.granted;
    }

    private void complete(PendingPermission request, boolean granted) {
        request.granted = granted;
        request.latch.countDown();
    }

    void onPermissionResult(int requestCode, String[] permissions, int[] grantResults) {
        if (requestCode != PERMISSION_REQUEST_CODE) {
            return;
        }
        boolean granted = grantResults != null
                && grantResults.length > 0
                && grantResults[0] == PackageManager.PERMISSION_GRANTED;
        PendingPermission request;
        synchronized (this) {
            request = pending;
        }
        if (request != null) {
            complete(request, granted);
        }
    }

    boolean toast(final String message) {
        if (message == null) {
            return false;
        }
        activity.runOnUiThread(new Runnable() {
            @Override
            public void run() {
                try {
                    Toast.makeText(activity.getApplicationContext(), message, Toast.LENGTH_SHORT).show();
                } catch (RuntimeException error) {
                    // Best effort UI feedback.
                }
            }
        });
        return true;
    }
}
JAVA

public const CONSOLE_JAVA_SOURCE: str = <<-JAVA
package org.mtlang.runtime;

import android.app.Activity;
import android.content.res.AssetManager;
import android.graphics.Typeface;
import android.os.Bundle;
import android.system.ErrnoException;
import android.system.Os;
import android.text.method.ScrollingMovementMethod;
import android.util.Log;
import android.widget.ScrollView;
import android.widget.TextView;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;

public class ConsoleActivity extends Activity {
    private static final String TAG = "MilkTea";
    private static final String ASSET_DIGEST = "@MT_ASSET_DIGEST@";
    private static final String ASSET_STAMP = ".mt-assets.stamp";
    private static final Object STATE_LOCK = new Object();
    private static final StringBuilder TRANSCRIPT = new StringBuilder();
    private static boolean started = false;
    private static boolean finished = false;
    private static int exitCode = 0;
    private static ConsoleActivity foreground = null;

    private TextView output;
    private ScrollView scroll;
    private AndroidPlatform platform;

    static {
        System.loadLibrary("mtapp");
    }

    private native int nativeRun(String filesDir, String[] args);

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        output = new TextView(this);
        output.setTypeface(Typeface.MONOSPACE);
        output.setTextSize(14.0f);
        output.setTextIsSelectable(true);
        output.setPadding(32, 32, 32, 32);
        output.setMovementMethod(new ScrollingMovementMethod());
        scroll = new ScrollView(this);
        scroll.addView(output);
        setContentView(scroll);
        synchronized (STATE_LOCK) {
            foreground = this;
            if (!started) {
                started = true;
                startNative(getAssets(), getFilesDir());
            }
        }
        refreshUi();
    }

    @Override
    protected void onResume() {
        super.onResume();
        synchronized (STATE_LOCK) {
            foreground = this;
        }
        refreshUi();
    }

    @Override
    protected void onPause() {
        synchronized (STATE_LOCK) {
            if (foreground == this) {
                foreground = null;
            }
        }
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        synchronized (STATE_LOCK) {
            if (foreground == this) {
                foreground = null;
            }
        }
        super.onDestroy();
    }

    private synchronized AndroidPlatform platform() {
        if (platform == null) {
            platform = new AndroidPlatform(this);
        }
        return platform;
    }

    public boolean hasPermissionBlocking(String permission) {
        ConsoleActivity active;
        synchronized (STATE_LOCK) {
            active = foreground;
        }
        return (active != null ? active : this).platform().hasPermission(permission);
    }

    public boolean requestPermissionBlocking(String permission) {
        ConsoleActivity active;
        synchronized (STATE_LOCK) {
            active = foreground;
        }
        return (active != null ? active : this).platform().requestPermission(permission, 60000L);
    }

    public boolean toastBlocking(String message) {
        ConsoleActivity active;
        synchronized (STATE_LOCK) {
            active = foreground;
        }
        return (active != null ? active : this).platform().toast(message);
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        platform().onPermissionResult(requestCode, permissions, grantResults);
    }

    public void onNativeOutput(String line) {
        appendOutputLine(line);
    }

    private static void appendOutputLine(String line) {
        if (line == null) {
            line = "";
        }
        if (!line.isEmpty()) {
            Log.i(TAG, line);
        }
        synchronized (STATE_LOCK) {
            if (TRANSCRIPT.length() > 0) {
                TRANSCRIPT.append('\n');
            }
            TRANSCRIPT.append(line);
        }
        refreshForeground();
    }

    private static void finishRun(int code) {
        synchronized (STATE_LOCK) {
            finished = true;
            exitCode = code;
        }
        Log.i(TAG, "MTAPP_EXIT " + code);
        refreshForeground();
    }

    private static String transcriptText() {
        StringBuilder builder = new StringBuilder();
        synchronized (STATE_LOCK) {
            builder.append(TRANSCRIPT);
            if (finished) {
                if (builder.length() > 0) {
                    builder.append('\n');
                }
                builder.append("[exit code ").append(exitCode).append("]").append('\n');
            } else if (builder.length() == 0) {
                builder.append("Starting Milk Tea app...\n");
            }
        }
        return builder.toString();
    }

    private static void refreshForeground() {
        final ConsoleActivity target;
        synchronized (STATE_LOCK) {
            target = foreground;
        }
        if (target != null) {
            target.runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    target.applyTranscript();
                }
            });
        }
    }

    private void refreshUi() {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                applyTranscript();
            }
        });
    }

    private void applyTranscript() {
        synchronized (STATE_LOCK) {
            if (foreground != this) {
                return;
            }
        }
        final String text = transcriptText();
        if (output != null) {
            output.setText(text);
        }
        if (scroll != null) {
            scroll.post(new Runnable() {
                @Override
                public void run() {
                    scroll.fullScroll(ScrollView.FOCUS_DOWN);
                }
            });
        }
    }

    private void startNative(final AssetManager assets, final File filesDir) {
        int extraArgCount = getIntent() == null ? 0 : getIntent().getIntExtra("mtc_argc", 0);
        if (extraArgCount < 0) {
            extraArgCount = 0;
        }
        final String[] args = new String[extraArgCount];
        for (int index = 0; index < extraArgCount; index++) {
            String value = getIntent() == null ? null : getIntent().getStringExtra("mtc_arg" + index);
            args[index] = value == null ? "" : value;
        }
        new Thread(new Runnable() {
            @Override
            public void run() {
                Log.i(TAG, "MTAPP_START");
                int code;
                try {
                    extractAssets(assets, filesDir);
                    code = nativeRun(filesDir.getAbsolutePath(), args);
                } catch (Throwable error) {
                    appendOutputLine("[fatal: " + error.toString() + "]");
                    Log.e(TAG, "MTAPP_FATAL", error);
                    code = 1;
                }
                finishRun(code);
            }
        }, "mt-main").start();
    }

    private static void extractAssets(AssetManager assets, File filesDir) throws IOException {
        File stamp = new File(filesDir, ASSET_STAMP);
        if (stamp.isFile() && ASSET_DIGEST.equals(readSmallFile(stamp))) {
            return;
        }
        copyAssetDir(assets, "", filesDir);
        writeStamp(filesDir, stamp);
    }

    private static String readSmallFile(File file) {
        StringBuilder builder = new StringBuilder();
        try (BufferedReader reader = new BufferedReader(
                new InputStreamReader(new FileInputStream(file), "UTF-8"))) {
            int value;
            while ((value = reader.read()) != -1) {
                builder.append((char) value);
                if (builder.length() > 256) {
                    break;
                }
            }
        } catch (IOException error) {
            return null;
        }
        return builder.toString();
    }

    private static void copyAssetDir(AssetManager assets, String assetPath, File outDir)
            throws IOException {
        String[] names = assets.list(assetPath);
        if (names == null) {
            throw new IOException("cannot list assets/" + assetPath);
        }
        for (String name : names) {
            String child = assetPath.isEmpty() ? name : assetPath + "/" + name;
            File target = new File(outDir, name);
            String[] nested = assets.list(child);
            if (nested != null && nested.length > 0) {
                if (!target.isDirectory() && !target.mkdirs()) {
                    throw new IOException("cannot create directory " + target);
                }
                copyAssetDir(assets, child, target);
            } else {
                File parent = target.getParentFile();
                if (parent != null && !parent.isDirectory() && !parent.mkdirs()) {
                    throw new IOException("cannot create directory " + parent);
                }
                copyAssetFile(assets, child, target);
            }
        }
    }

    private static void copyAssetFile(AssetManager assets, String assetPath, File target)
            throws IOException {
        File temp = new File(target.getParentFile(), target.getName() + ".mt-tmp");
        if (temp.exists() && !temp.delete()) {
            throw new IOException("cannot remove stale temporary file " + temp);
        }
        try (InputStream input = assets.open(assetPath);
             FileOutputStream output = new FileOutputStream(temp)) {
            byte[] buffer = new byte[8192];
            int count;
            while ((count = input.read(buffer)) != -1) {
                output.write(buffer, 0, count);
            }
            output.flush();
            output.getFD().sync();
        } catch (IOException error) {
            if (temp.exists()) {
                temp.delete();
            }
            throw new IOException("cannot extract asset " + assetPath + " to " + target + ": " + error.getMessage(), error);
        }
        try {
            Os.rename(temp.getAbsolutePath(), target.getAbsolutePath());
        } catch (ErrnoException error) {
            if (temp.exists()) {
                temp.delete();
            }
            throw new IOException("cannot publish asset " + target + ": " + error.getMessage(), error);
        }
    }

    private static void writeStamp(File filesDir, File stamp) throws IOException {
        File temp = new File(filesDir, ASSET_STAMP + ".mt-tmp");
        try (FileOutputStream output = new FileOutputStream(temp)) {
            output.write(ASSET_DIGEST.getBytes("UTF-8"));
            output.flush();
            output.getFD().sync();
        } catch (IOException error) {
            if (temp.exists()) {
                temp.delete();
            }
            throw error;
        }
        try {
            Os.rename(temp.getAbsolutePath(), stamp.getAbsolutePath());
        } catch (ErrnoException error) {
            if (temp.exists()) {
                temp.delete();
            }
            throw new IOException("cannot publish asset stamp: " + error.getMessage(), error);
        }
    }
}
JAVA

public const NATIVE_ACTIVITY_JAVA_SOURCE: str = <<-JAVA
package org.mtlang.runtime;

import android.app.NativeActivity;
import android.os.Bundle;

public class NativeShellActivity extends NativeActivity {
    private AndroidPlatform platform;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
    }

    private synchronized AndroidPlatform platform() {
        if (platform == null) {
            platform = new AndroidPlatform(this);
        }
        return platform;
    }

    public boolean hasPermissionBlocking(String permission) {
        return platform().hasPermission(permission);
    }

    public boolean requestPermissionBlocking(String permission) {
        return platform().requestPermission(permission, 60000L);
    }

    public boolean toastBlocking(String message) {
        return platform().toast(message);
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        platform().onPermissionResult(requestCode, permissions, grantResults);
    }
}
JAVA

public const ANDROID_ICON_XML: str = <<-ICON
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="48dp"
    android:height="48dp"
    android:viewportWidth="48"
    android:viewportHeight="48">
    <path
        android:fillColor="#1B5E20"
        android:pathData="M0,0h48v48h-48z" />
    <path
        android:fillColor="#E8F5E9"
        android:pathData="M12,16h20v10c0,5.5 -4.5,10 -10,10h-1c-5.5,0 -9,-4.5 -9,-10z" />
    <path
        android:fillColor="#FFFFFF"
        android:pathData="M32,18h4c3,0 5,2 5,5s-2,5 -5,5h-4v-3h4c1.2,0 2,-0.8 2,-2s-0.8,-2 -2,-2h-4z" />
    <path
        android:fillColor="#A5D6A7"
        android:pathData="M17,8h3v5h-3zM23,6h3v7h-3zM29,9h3v4h-3z" />
</vector>
ICON

## Android packaging settings passed from the manifest / CLI defaults.  All
## string fields are borrowed for the duration of a package call.
public struct PackageConfig:
    package_name: str
    label: str
    min_sdk: int
    target_sdk: int
    version_code: int
    version_name: str
    abis: span[string.String]
    ## Canonical output format: `apk` or `aab`.
    format: str
    ## Canonical screen orientation (`unspecified` omits the attribute).
    orientation: str
    activity: str
    signing: str
    keystore: str
    key_alias: str
    keystore_password_env: str
    key_password_env: str
    permissions: span[string.String]

## One ABI's compiled shared library staged into an APK or App Bundle.
public struct NativeLibrary:
    abi: str
    path: str


public function default_package_name(project_name: str) -> string.String:
    var suffix = string.String.create()
    defer: suffix.release()
    var index: ptr_uint = 0
    var last_underscore = false
    while index < project_name.len:
        let raw = project_name.byte_at(index)
        var value = raw
        if value >= 65 and value <= 90:
            value = value + 32
        let valid = (
            (value >= 97 and value <= 122)
            or (value >= 48 and value <= 57)
            or value == 95
        )
        if valid:
            if value == 95:
                if suffix.len > 0 and not last_underscore:
                    suffix.push_byte(95)
                    last_underscore = true
            else:
                suffix.push_byte(value)
                last_underscore = false
        else:
            if suffix.len > 0 and not last_underscore:
                suffix.push_byte(95)
                last_underscore = true
        index += 1
    while suffix.len > 0 and suffix.as_str().byte_at(suffix.len - 1) == 95:
        suffix.truncate(suffix.len - 1)
    var result = string.String.from_str("com.mtlang.")
    if suffix.len == 0:
        result.append("app")
    else:
        let first = suffix.as_str().byte_at(0)
        if first >= 48 and first <= 57:
            result.append("app_")
        result.append(suffix.as_str())
    return result


## Deterministic short key for the active NDK (path plus source.properties
## contents), used to key vendored Android libraries and build directories.
public function ndk_cache_key() -> Result[string.String, string.String]:
    var ndk = (try ndk_root())
    defer: ndk.release()
    var source_path = path_ops.join(ndk.as_str(), "source.properties")
    defer: source_path.release()
    var material = string.String.create()
    defer: material.release()
    material.append("ndk:")
    material.append(ndk.as_str())
    material.push_byte(10)
    match fs.read_text(source_path.as_str()):
        Result.success as payload:
            var text_value = payload.value
            defer: text_value.release()
            material.append(text_value.as_str())
        Result.failure as failure:
            var error = failure.error
            error.release()
            material.append("source.properties missing")
    var digest = crypto.sha256_to_str(str_ops.as_byte_span(material.as_str()))
    defer: digest.release()
    return Result[string.String, string.String].success(
        value = string.String.from_str(digest.as_str().slice(0, 16))
    )


public function write_jni_shim(path: str) -> Result[bool, string.String]:
    var source = string.String.create()
    defer: source.release()
    source.append(ANDROID_RUNTIME_C_SOURCE)
    source.append(JNI_SHIM_SOURCE)
    match fs.write_text(path, source.as_str()):
        Result.success:
            return Result[bool, string.String].success(value = true)
        Result.failure as failure:
            var error = failure.error
            var message = string.String.from_str("could not write Android JNI shim: ")
            message.append(error.message.as_str())
            error.release()
            return Result[bool, string.String].failure(error = message)


function append_c_string_literal(output: ref[string.String], text: str) -> void:
    read(output).push_byte(34)
    var index: ptr_uint = 0
    while index < text.len:
        let byte_value = text.byte_at(index)
        if byte_value == 34:
            read(output).append("\\\"")
        else if byte_value == 92:
            read(output).append("\\\\")
        else if byte_value == 10:
            read(output).append("\\n")
        else if byte_value == 13:
            read(output).append("\\r")
        else if byte_value == 9:
            read(output).append("\\t")
        else:
            read(output).push_byte(byte_value)
        index += 1
    read(output).push_byte(34)


function collect_native_asset_paths(
    assets: span[string.String],
    result: ref[vec.Vec[string.String]],
) -> Result[bool, string.String]:
    var ai: ptr_uint = 0
    while ai < assets.len:
        let asset_ptr = unsafe: read(assets.data + ai)
        let asset_path = asset_ptr.as_str()
        let base = path_ops.basename(asset_path)
        if fs.is_file(asset_path):
            result.push(string.String.from_str(base))
        else if fs.is_directory(asset_path):
            match fs.list_files_recursive(asset_path):
                Result.failure as failure:
                    return Result[bool, string.String].failure(
                        error = fs_error_message("could not list Android asset directory", failure.error)
                    )
                Result.success as files_payload:
                    var files = files_payload.value
                    var fi: ptr_uint = 0
                    while fi < files.len():
                        match files.get(fi):
                            Option.none:
                                pass
                            Option.some as file_name:
                                match path_ops.relative_path(file_name.value, asset_path):
                                    Option.some as relative:
                                        var joined = string.String.from_str(base)
                                        joined.push_byte('/')
                                        joined.append(relative.value.as_str())
                                        result.push(joined)
                                        relative.value.release()
                                    Option.none:
                                        pass
                        fi += 1
                    files.release()
        ai += 1
    return Result[bool, string.String].success(value = true)


public function write_native_shim(
    path: str,
    assets: span[string.String],
) -> Result[bool, string.String]:
    var asset_paths = vec.Vec[string.String].create()
    defer: release_owned_string_list(ref_of(asset_paths))
    match collect_native_asset_paths(assets, ref_of(asset_paths)):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    var asset_digest = assets_fingerprint(assets)
    defer: asset_digest.release()

    var source = string.String.create()
    defer: source.release()
    source.append(ANDROID_RUNTIME_C_SOURCE)
    source.append(NATIVE_SHIM_HEAD)
    source.append("static const char* const MT_ANDROID_ASSETS[] = {\n")
    if asset_paths.len() == 0:
        source.append("  NULL,\n")
    else:
        var ai: ptr_uint = 0
        while ai < asset_paths.len():
            let item = asset_paths.get(ai) else:
                break
            source.append("  ")
            append_c_string_literal(ref_of(source), unsafe: read(item).as_str())
            source.append(",\n")
            ai += 1
    source.append("};\n")
    source.append("static const size_t MT_ANDROID_ASSET_COUNT = ")
    fmt.append_ptr_uint(ref_of(source), if asset_paths.len() == 0: 0 else: asset_paths.len())
    source.append(";\n")
    source.append("static const char* const MT_ANDROID_ASSET_DIGEST = ")
    append_c_string_literal(ref_of(source), asset_digest.as_str())
    source.append(";\n")
    source.append(NATIVE_SHIM_TAIL)
    match fs.write_text(path, source.as_str()):
        Result.success:
            return Result[bool, string.String].success(value = true)
        Result.failure as failure:
            var error = failure.error
            var message = string.String.from_str("could not write Android native shim: ")
            message.append(error.message.as_str())
            error.release()
            return Result[bool, string.String].failure(error = message)


public function render_console_java(asset_digest: str) -> string.String:
    var template = string.String.from_str(CONSOLE_JAVA_SOURCE)
    defer: template.release()
    var rendered = template.replace("@MT_ASSET_DIGEST@", asset_digest)
    defer: rendered.release()
    return string.String.from_str(rendered.as_str())


function release_owned_string_list(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    values.release()


function env_directory(name: str) -> Option[string.String]:
    match env.get(name):
        Option.some as value:
            if value.value.len > 0 and fs.is_directory(value.value):
                return Option[string.String].some(value = string.String.from_str(value.value))
        Option.none:
            pass
    return Option[string.String].none


public function sdk_root() -> Result[string.String, string.String]:
    match env_directory("ANDROID_HOME"):
        Option.some as value:
            return Result[string.String, string.String].success(value = value.value)
        Option.none:
            pass
    match env_directory("ANDROID_SDK_ROOT"):
        Option.some as value:
            return Result[string.String, string.String].success(value = value.value)
        Option.none:
            pass
    match env.get("HOME"):
        Option.some as home:
            var candidate = path_ops.join(home.value, "Android/Sdk")
            if fs.is_directory(candidate.as_str()):
                return Result[string.String, string.String].success(value = candidate)
            candidate.release()
        Option.none:
            pass
    return Result[string.String, string.String].failure(
        error = string.String.from_str("Android SDK not found; set ANDROID_HOME to your Android SDK directory")
    )


function highest_child_directory(parent: str, required_file: str) -> Option[string.String]:
    var entries: fs.Entries
    match fs.list_entries(parent):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none
        Result.success as payload:
            entries = payload.value
    defer: entries.release()

    var best = string.String.create()
    var index: ptr_uint = 0
    while index < entries.len():
        match entries.get(index):
            Option.none:
                pass
            Option.some as name:
                if name.value.len > 0 and name.value.byte_at(0) != 46:
                    var candidate = path_ops.join(parent, name.value)
                    var marker = path_ops.join(candidate.as_str(), required_file)
                    let valid = fs.is_directory(candidate.as_str()) and fs.is_file(marker.as_str())
                    marker.release()
                    if valid and (best.len == 0 or path_ops.compare_version_names(name.value, best.as_str()) > 0):
                        best.release()
                        best = string.String.from_str(name.value)
                    candidate.release()
        index += 1
    if best.len == 0:
        best.release()
        return Option[string.String].none
    var result = path_ops.join(parent, best.as_str())
    best.release()
    return Option[string.String].some(value = result)


public function ndk_root() -> Result[string.String, string.String]:
    match env_directory("ANDROID_NDK_HOME"):
        Option.some as value:
            return Result[string.String, string.String].success(value = value.value)
        Option.none:
            pass
    match env_directory("ANDROID_NDK_ROOT"):
        Option.some as value:
            return Result[string.String, string.String].success(value = value.value)
        Option.none:
            pass
    match env_directory("ANDROID_NDK"):
        Option.some as value:
            return Result[string.String, string.String].success(value = value.value)
        Option.none:
            pass

    var sdk = ndk_sdk_root() else:
        return Result[string.String, string.String].failure(
            error = string.String.from_str(
                "Android NDK not found; set ANDROID_NDK_HOME or install an NDK with sdkmanager \"ndk;<version>\""
            ),
        )
    defer: sdk.release()
    var ndk_dir = path_ops.join(sdk.as_str(), "ndk")
    defer: ndk_dir.release()
    match highest_child_directory(ndk_dir.as_str(), "source.properties"):
        Option.some as found:
            return Result[string.String, string.String].success(value = found.value)
        Option.none:
            pass
    return Result[string.String, string.String].failure(
        error = string.String.from_str(
            "Android NDK not found under the Android SDK; install one with sdkmanager \"ndk;<version>\" or set ANDROID_NDK_HOME"
        ),
    )


function ndk_sdk_root() -> Option[string.String]:
    match sdk_root():
        Result.success as value:
            return Option[string.String].some(value = value.value)
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none


function host_prebuilt_dir(ndk: str) -> Result[string.String, string.String]:
    let tags = array[str, 4]("linux-x86_64", "linux-aarch64", "darwin-x86_64", "darwin-arm64")
    var index: ptr_uint = 0
    while index < 4:
        var candidate = path_ops.join(ndk, "toolchains/llvm/prebuilt")
        defer: candidate.release()
        var full = path_ops.join(candidate.as_str(), tags[index])
        if fs.is_directory(full.as_str()):
            return Result[string.String, string.String].success(value = full)
        full.release()
        index += 1
    return Result[string.String, string.String].failure(
        error = string.String.from_str(
            "Android NDK has no supported host LLVM prebuilt toolchain (supported hosts: Linux x86_64/aarch64, macOS x86_64/arm64; Windows hosts are not supported yet)"
        ),
    )


public function resolve_ndk_ar() -> Result[string.String, string.String]:
    var ndk = (try ndk_root())
    defer: ndk.release()
    var prebuilt = (try host_prebuilt_dir(ndk.as_str()))
    defer: prebuilt.release()
    var bin_dir = path_ops.join(prebuilt.as_str(), "bin")
    defer: bin_dir.release()
    var ar = path_ops.join(bin_dir.as_str(), "llvm-ar")
    if fs.is_file(ar.as_str()):
        return Result[string.String, string.String].success(value = ar)
    var message = string.String.from_str("Android NDK archiver not found: ")
    message.append(ar.as_str())
    ar.release()
    return Result[string.String, string.String].failure(error = message)


public function native_app_glue_dir() -> Result[string.String, string.String]:
    var ndk = (try ndk_root())
    defer: ndk.release()
    var glue_dir = path_ops.join(ndk.as_str(), "sources/android/native_app_glue")
    if fs.is_directory(glue_dir.as_str()):
        return Result[string.String, string.String].success(value = glue_dir)
    var message = string.String.from_str("Android NDK native_app_glue sources not found: ")
    message.append(glue_dir.as_str())
    glue_dir.release()
    return Result[string.String, string.String].failure(error = message)


public function ndk_cmake_toolchain_file() -> Result[string.String, string.String]:
    var ndk = (try ndk_root())
    defer: ndk.release()
    var toolchain = path_ops.join(ndk.as_str(), "build/cmake/android.toolchain.cmake")
    if fs.is_file(toolchain.as_str()):
        return Result[string.String, string.String].success(value = toolchain)
    var message = string.String.from_str("Android NDK CMake toolchain file not found: ")
    message.append(toolchain.as_str())
    toolchain.release()
    return Result[string.String, string.String].failure(error = message)


function android_abi_supported(abi: str) -> bool:
    return abi == "arm64-v8a" or abi == "x86_64"


public function resolve_ndk_compiler(min_sdk: int, abi: str) -> Result[string.String, string.String]:
    var target: str = ""
    if abi == "arm64-v8a":
        target = "aarch64-linux-android"
    else if abi == "x86_64":
        target = "x86_64-linux-android"
    else:
        var unsupported = string.String.from_str("unsupported Android ABI ")
        unsupported.append(abi)
        unsupported.append("; expected arm64-v8a|x86_64")
        return Result[string.String, string.String].failure(error = unsupported)

    var ndk = (try ndk_root())
    defer: ndk.release()
    var prebuilt = (try host_prebuilt_dir(ndk.as_str()))
    defer: prebuilt.release()

    var bin_dir = path_ops.join(prebuilt.as_str(), "bin")
    defer: bin_dir.release()
    var min_sdk_text = fmt.to_string_int(min_sdk)
    defer: min_sdk_text.release()
    var compiler_name = string.String.from_str(target)
    compiler_name.append(min_sdk_text.as_str())
    compiler_name.append("-clang")
    defer: compiler_name.release()
    var compiler = path_ops.join(bin_dir.as_str(), compiler_name.as_str())
    if fs.is_file(compiler.as_str()):
        return Result[string.String, string.String].success(value = compiler)
    var message = string.String.from_str("Android NDK compiler not found: ")
    message.append(compiler.as_str())
    compiler.release()
    return Result[string.String, string.String].failure(error = message)


public function find_build_tools() -> Result[string.String, string.String]:
    var sdk = (try sdk_root())
    defer: sdk.release()
    var root = path_ops.join(sdk.as_str(), "build-tools")
    defer: root.release()
    let entries_result = fs.list_entries(root.as_str())
    var entries: fs.Entries
    match entries_result:
        Result.failure as failure:
            var error = failure.error
            var message = string.String.from_str("Android build-tools not found under ")
            message.append(root.as_str())
            error.release()
            return Result[string.String, string.String].failure(error = message)
        Result.success as payload:
            entries = payload.value
    defer: entries.release()

    var best = string.String.create()
    var index: ptr_uint = 0
    while index < entries.len():
        match entries.get(index):
            Option.none:
                pass
            Option.some as name:
                if name.value.len > 0 and name.value.byte_at(0) != 46:
                    var candidate = path_ops.join(root.as_str(), name.value)
                    let valid = is_build_tools_dir(candidate.as_str())
                    if valid and (best.len == 0 or path_ops.compare_version_names(name.value, best.as_str()) > 0):
                        best.release()
                        best = string.String.from_str(name.value)
                    candidate.release()
        index += 1
    if best.len == 0:
        best.release()
        return Result[string.String, string.String].failure(
            error = string.String.from_str("Android build-tools not found; install build-tools with sdkmanager")
        )
    if path_ops.compare_version_names(best.as_str(), ANDROID_MIN_BUILD_TOOLS_VERSION) < 0:
        var message = string.String.from_str("Android build-tools ")
        message.append(best.as_str())
        message.append(" are too old; install build-tools >= ")
        message.append(ANDROID_MIN_BUILD_TOOLS_VERSION)
        message.append(" for 16 KB page alignment (zipalign -P 16)")
        best.release()
        return Result[string.String, string.String].failure(error = message)
    var result = path_ops.join(root.as_str(), best.as_str())
    best.release()
    return Result[string.String, string.String].success(value = result)


function is_build_tools_dir(path: str) -> bool:
    let required = array[str, 4]("aapt2", "d8", "zipalign", "apksigner")
    if not fs.is_directory(path):
        return false
    var index: ptr_uint = 0
    while index < 4:
        var tool = path_ops.join(path, required[index])
        let present = fs.is_file(tool.as_str())
        tool.release()
        if not present:
            return false
        index += 1
    return true


public function find_platform_jar(target_sdk: int) -> Result[string.String, string.String]:
    var sdk = (try sdk_root())
    defer: sdk.release()
    var platforms = path_ops.join(sdk.as_str(), "platforms")
    defer: platforms.release()
    var target_text = fmt.to_string_int(target_sdk)
    defer: target_text.release()
    var wanted = string.String.from_str("android-")
    wanted.append(target_text.as_str())
    defer: wanted.release()

    var direct_dir = path_ops.join(platforms.as_str(), wanted.as_str())
    defer: direct_dir.release()
    var direct_jar = path_ops.join(direct_dir.as_str(), "android.jar")
    if fs.is_file(direct_jar.as_str()):
        return Result[string.String, string.String].success(value = direct_jar)
    direct_jar.release()

    var best_name = string.String.create()
    defer: best_name.release()
    var best_jar = string.String.create()
    defer: best_jar.release()
    match fs.list_entries(platforms.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()
            var index: ptr_uint = 0
            while index < entries.len():
                match entries.get(index):
                    Option.none:
                        pass
                    Option.some as name:
                        let prefix_match = (
                            name.value.equal(wanted.as_str())
                            or (
                                name.value.len > wanted.len
                                and name.value.starts_with(wanted.as_str())
                                and name.value.byte_at(wanted.len) == 46
                            )
                        )
                        if prefix_match:
                            if best_name.len == 0 or path_ops.compare_version_names(name.value, best_name.as_str()) > 0:
                                var dir = path_ops.join(platforms.as_str(), name.value)
                                var jar = path_ops.join(dir.as_str(), "android.jar")
                                dir.release()
                                if fs.is_file(jar.as_str()):
                                    best_name.release()
                                    best_name = string.String.from_str(name.value)
                                    best_jar.release()
                                    best_jar = jar
                                else:
                                    jar.release()
                index += 1
    if best_jar.len > 0:
        return Result[string.String, string.String].success(value = best_jar)

    var message = string.String.from_str("Android platform android-")
    message.append(target_text.as_str())
    message.append(" not installed; install platforms;android-")
    message.append(target_text.as_str())
    message.append(" with sdkmanager")
    return Result[string.String, string.String].failure(error = message)


function java_home_bin() -> Option[string.String]:
    match env.get("JAVA_HOME"):
        Option.some as home:
            if home.value.len > 0:
                var bin = path_ops.join(home.value, "bin")
                var java_path = path_ops.join(bin.as_str(), "java")
                let valid = fs.is_file(java_path.as_str())
                java_path.release()
                if valid:
                    return Option[string.String].some(value = bin)
                bin.release()
        Option.none:
            pass
    return Option[string.String].none


function java_tool(name: str) -> string.String:
    match java_home_bin():
        Option.some as bin:
            var joined = path_ops.join(bin.value.as_str(), name)
            bin.value.release()
            return joined
        Option.none:
            pass
    return string.String.from_str(name)


function run_tool(command: span[str], cwd: Option[str], label: str) -> Result[bool, string.String]:
    var path_override = string.String.create()
    defer: path_override.release()
    var extra_env = vec.Vec[process.EnvironmentEntry].create()
    defer: extra_env.release()
    match java_home_bin():
        Option.some as bin:
            path_override.append(bin.value.as_str())
            path_override.push_byte(':')
            bin.value.release()
            match env.get("PATH"):
                Option.some as parent_path:
                    path_override.append(parent_path.value)
                Option.none:
                    pass
            extra_env.push(process.EnvironmentEntry(name = "PATH", value = path_override.as_str()))
        Option.none:
            pass

    match process.capture_inheriting_env(command, cwd, extra_env.as_span()):
        Result.failure as failure:
            var error = failure.error
            var message = string.String.from_str("could not launch ")
            message.append(label)
            if error.message.len > 0:
                message.append(": ")
                message.append(error.message.as_str())
            error.release()
            return Result[bool, string.String].failure(error = message)
        Result.success as captured:
            var result = captured.value
            if result.status.exit_code == 0 and result.status.term_signal == 0:
                result.stdout.release()
                result.stderr.release()
                return Result[bool, string.String].success(value = true)
            var message = string.String.from_str(label)
            message.append(" failed:")
            if result.stdout.len > 0:
                message.push_byte(10)
                message.append(result.stdout.as_str())
            if result.stderr.len > 0:
                message.push_byte(10)
                message.append(result.stderr.as_str())
            result.stdout.release()
            result.stderr.release()
            return Result[bool, string.String].failure(error = message)


function create_staging_directory(
    parent: str,
    prefix: str,
    label: str,
) -> Result[string.String, string.String]:
    match fs.create_temporary_directory(parent, prefix):
        Result.failure as failure:
            return Result[string.String, string.String].failure(
                error = fs_error_message(label, failure.error)
            )
        Result.success as payload:
            return Result[string.String, string.String].success(value = payload.value)


function remove_tree_quiet(path: str) -> void:
    match fs.remove_tree(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


function fs_error_message(prefix: str, failure: fs.Error) -> string.String:
    var error = failure
    var message = string.String.from_str(prefix)
    if error.message.len > 0:
        message.append(": ")
        message.append(error.message.as_str())
    error.release()
    return message


function xml_escape(value: str) -> string.String:
    var result = string.String.with_capacity(value.len)
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 38:
            result.append("&amp;")
        else if byte_value == 60:
            result.append("&lt;")
        else if byte_value == 62:
            result.append("&gt;")
        else if byte_value == 34:
            result.append("&quot;")
        else if byte_value == 39:
            result.append("&apos;")
        else:
            result.push_byte(byte_value)
        index += 1
    return result


public function render_manifest(config: PackageConfig) -> string.String:
    var package_name = xml_escape(config.package_name)
    defer: package_name.release()
    var label = xml_escape(config.label)
    defer: label.release()
    let config_changes = "mcc|mnc|locale|layoutDirection|fontScale|keyboard|keyboardHidden|navigation|orientation|screenLayout|screenSize|smallestScreenSize|uiMode|density|touchscreen"
    var builder = string.String.create()
    builder.append("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n")
    builder.append("<manifest xmlns:android=\"http://schemas.android.com/apk/res/android\"\n")
    builder.append("    package=\"")
    builder.append(package_name.as_str())
    builder.append("\">\n")
    builder.append("    <uses-sdk android:minSdkVersion=\"")
    fmt.append_int(ref_of(builder), config.min_sdk)
    builder.append("\" android:targetSdkVersion=\"")
    fmt.append_int(ref_of(builder), config.target_sdk)
    builder.append("\" />\n")
    if config.activity == "native":
        builder.append("    <uses-feature android:glEsVersion=\"0x00020000\" android:required=\"true\" />\n")
    var pi: ptr_uint = 0
    while pi < config.permissions.len:
        let permission_ptr = unsafe: read(config.permissions.data + pi)
        var escaped_permission = xml_escape(permission_ptr.as_str())
        defer: escaped_permission.release()
        builder.append("    <uses-permission android:name=\"")
        builder.append(escaped_permission.as_str())
        builder.append("\" />\n")
        pi += 1
    builder.append("    <application android:label=\"")
    builder.append(label.as_str())
    builder.append("\"\n")
    builder.append("        android:icon=\"@drawable/ic_launcher\"\n")
    builder.append("        android:allowBackup=\"false\"\n")
    builder.append("        android:extractNativeLibs=\"false\"\n")
    builder.append("        android:supportsRtl=\"true\">\n")
    builder.append("        <activity android:name=\"")
    if config.activity == "native":
        builder.append(ANDROID_NATIVE_ACTIVITY_CLASS)
        builder.append("\"\n")
        builder.append("            android:exported=\"true\"\n")
        builder.append("            android:launchMode=\"singleTask\"\n")
        if config.orientation != "unspecified":
            builder.append("            android:screenOrientation=\"")
            builder.append(config.orientation)
            builder.append("\"\n")
        builder.append("            android:configChanges=\"")
        builder.append(config_changes)
        builder.append("\"\n")
        builder.append("            android:theme=\"@android:style/Theme.Black.NoTitleBar.Fullscreen\">\n")
        builder.append("            <meta-data android:name=\"android.app.lib_name\" android:value=\"")
        builder.append(ANDROID_LIB_BASE)
        builder.append("\" />\n")
    else:
        builder.append(ANDROID_ACTIVITY_CLASS)
        builder.append("\"\n")
        builder.append("            android:exported=\"true\"\n")
        builder.append("            android:launchMode=\"singleTask\"\n")
        if config.orientation != "unspecified":
            builder.append("            android:screenOrientation=\"")
            builder.append(config.orientation)
            builder.append("\"\n")
        builder.append("            android:configChanges=\"")
        builder.append(config_changes)
        builder.append("\"\n")
        builder.append("            android:theme=\"@android:style/Theme.Material.Light.NoActionBar\">\n")
    builder.append("            <intent-filter>\n")
    builder.append("                <action android:name=\"android.intent.action.MAIN\" />\n")
    builder.append("                <category android:name=\"android.intent.category.LAUNCHER\" />\n")
    builder.append("            </intent-filter>\n")
    builder.append("        </activity>\n")
    builder.append("    </application>\n")
    builder.append("</manifest>\n")
    return builder


function ensure_debug_keystore() -> Result[string.String, string.String]:
    match env.get("HOME"):
        Option.none:
            return Result[string.String, string.String].failure(
                error = string.String.from_str("HOME is not set; cannot locate Android debug keystore")
            )
        Option.some as home:
            var android_dir = path_ops.join(home.value, ".android")
            defer: android_dir.release()
            match fs.create_directories(android_dir.as_str()):
                Result.failure as failure:
                    return Result[string.String, string.String].failure(
                        error = fs_error_message("could not create Android keystore directory", failure.error)
                    )
                Result.success:
                    pass
            var keystore = path_ops.join(android_dir.as_str(), "debug.keystore")
            defer: keystore.release()
            if fs.is_file(keystore.as_str()):
                return Result[string.String, string.String].success(value = string.String.from_str(keystore.as_str()))
            var stage_dir = (try create_staging_directory(
                android_dir.as_str(),
                "mtc-debug-key-",
                "could not create Android debug keystore staging directory",
            ))
            defer: stage_dir.release()
            defer: remove_tree_quiet(stage_dir.as_str())
            var staged_keystore = path_ops.join(stage_dir.as_str(), "debug.keystore")
            defer: staged_keystore.release()
            var keytool = java_tool("keytool")
            defer: keytool.release()
            var command = vec.Vec[str].create()
            defer: command.release()
            command.push(keytool.as_str())
            command.push("-genkeypair")
            command.push("-keystore")
            command.push(staged_keystore.as_str())
            command.push("-storepass")
            command.push("android")
            command.push("-alias")
            command.push("androiddebugkey")
            command.push("-keypass")
            command.push("android")
            command.push("-dname")
            command.push("CN=Android Debug,O=Android,C=US")
            command.push("-keyalg")
            command.push("RSA")
            command.push("-keysize")
            command.push("2048")
            command.push("-validity")
            command.push("10000")
            match run_tool(command.as_span(), Option[str].none, "Android debug keystore generation"):
                Result.failure as failure:
                    return Result[string.String, string.String].failure(error = failure.error)
                Result.success:
                    pass
            if fs.is_file(keystore.as_str()):
                return Result[string.String, string.String].success(value = string.String.from_str(keystore.as_str()))
            match fs.rename(staged_keystore.as_str(), keystore.as_str()):
                Result.success:
                    return Result[string.String, string.String].success(
                        value = string.String.from_str(keystore.as_str())
                    )
                Result.failure as failure:
                    return Result[string.String, string.String].failure(
                        error = fs_error_message("could not publish Android debug keystore", failure.error)
                    )


function strings_join_sidecar(name: str, suffix: str) -> string.String:
    var result = string.String.from_str(name)
    result.append(suffix)
    return result


function copy_file_or_error(source: str, target: str, label: str) -> Result[bool, string.String]:
    match fs.copy_entry(source, target):
        Result.success:
            return Result[bool, string.String].success(value = true)
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message(label, failure.error)
            )


function hash_text_into(hasher: ref[crypto.Sha256], value: str) -> void:
    let _ = read(hasher).update(str_ops.as_byte_span(value))


function hash_file_into(hasher: ref[crypto.Sha256], path: str) -> bool:
    match fs.metadata(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success as metadata:
            var offset: ptr_uint = 0
            while offset < metadata.value.size:
                var remaining = metadata.value.size - offset
                let chunk_len = if remaining > 65536: 65536 else: remaining
                match fs.read_range(path, offset, chunk_len):
                    Result.failure as failure:
                        var error = failure.error
                        error.release()
                        return false
                    Result.success as chunk_payload:
                        var chunk = chunk_payload.value
                        let updated = read(hasher).update(chunk.as_span())
                        chunk.release()
                        if not updated:
                            return false
                offset += chunk_len
            return true


public function file_fingerprint(path: str) -> string.String:
    var hasher = crypto.Sha256.create()
    if not hasher.is_valid():
        return string.String.from_str("unavailable")
    let ok = hash_file_into(ref_of(hasher), path)
    if not ok:
        hasher.release()
        return string.String.from_str("unreadable")
    return hasher.finalize_str()


## Deterministic fingerprint of all files the Android packager will place under
## `assets/` (logical destination paths plus file contents).
public function assets_fingerprint(assets: span[string.String]) -> string.String:
    var hasher = crypto.Sha256.create()
    if not hasher.is_valid():
        return string.String.from_str("unavailable")
    var ai: ptr_uint = 0
    while ai < assets.len:
        let asset_ptr = unsafe: read(assets.data + ai)
        let asset_path = asset_ptr.as_str()
        let base = path_ops.basename(asset_path)
        if fs.is_file(asset_path):
            hash_text_into(ref_of(hasher), "file:")
            hash_text_into(ref_of(hasher), base)
            hash_text_into(ref_of(hasher), "\n")
            if not hash_file_into(ref_of(hasher), asset_path):
                hash_text_into(ref_of(hasher), "unreadable")
            hash_text_into(ref_of(hasher), "\n")
        else if fs.is_directory(asset_path):
            match fs.list_files_recursive(asset_path):
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    hash_text_into(ref_of(hasher), "dir-unreadable:")
                    hash_text_into(ref_of(hasher), base)
                    hash_text_into(ref_of(hasher), "\n")
                Result.success as files_payload:
                    var files = files_payload.value
                    var fi: ptr_uint = 0
                    while fi < files.len():
                        match files.get(fi):
                            Option.none:
                                pass
                            Option.some as file_name:
                                match path_ops.relative_path(file_name.value, asset_path):
                                    Option.some as relative:
                                        var logical = string.String.from_str(base)
                                        logical.push_byte('/')
                                        logical.append(relative.value.as_str())
                                        hash_text_into(ref_of(hasher), "file:")
                                        hash_text_into(ref_of(hasher), logical.as_str())
                                        hash_text_into(ref_of(hasher), "\n")
                                        if not hash_file_into(ref_of(hasher), file_name.value):
                                            hash_text_into(ref_of(hasher), "unreadable")
                                        hash_text_into(ref_of(hasher), "\n")
                                        logical.release()
                                        relative.value.release()
                                    Option.none:
                                        pass
                        fi += 1
                    files.release()
        else:
            hash_text_into(ref_of(hasher), "missing:")
            hash_text_into(ref_of(hasher), base)
            hash_text_into(ref_of(hasher), "\n")
        ai += 1
    return hasher.finalize_str()


function append_identity_field(builder: ref[string.String], name: str, value: str) -> void:
    read(builder).append(name)
    read(builder).append(":")
    read(builder).append(value)
    read(builder).push_byte('\n')


## Key material for a cached Android APK: every packaging input the compiler
## binary does not already fingerprint through the module sources.
public function package_key_material(
    config: PackageConfig,
    assets: span[string.String],
) -> string.String:
    var builder = string.String.create()
    builder.append("android-package-v3\n")
    append_identity_field(ref_of(builder), "package", config.package_name)
    append_identity_field(ref_of(builder), "label", config.label)
    var min_sdk = fmt.to_string_int(config.min_sdk)
    defer: min_sdk.release()
    append_identity_field(ref_of(builder), "min_sdk", min_sdk.as_str())
    var target_sdk = fmt.to_string_int(config.target_sdk)
    defer: target_sdk.release()
    append_identity_field(ref_of(builder), "target_sdk", target_sdk.as_str())
    var version_code = fmt.to_string_int(config.version_code)
    defer: version_code.release()
    append_identity_field(ref_of(builder), "version_code", version_code.as_str())
    append_identity_field(ref_of(builder), "version_name", config.version_name)
    append_identity_field(ref_of(builder), "format", config.format)
    append_identity_field(ref_of(builder), "orientation", config.orientation)
    var abi_index: ptr_uint = 0
    while abi_index < config.abis.len:
        let abi_ptr = unsafe: read(config.abis.data + abi_index)
        let abi_value = abi_ptr.as_str()
        append_identity_field(ref_of(builder), "abi", abi_value)
        abi_index += 1
    append_identity_field(ref_of(builder), "activity", config.activity)
    append_identity_field(ref_of(builder), "signing", config.signing)
    append_identity_field(ref_of(builder), "key_alias", config.key_alias)
    append_identity_field(ref_of(builder), "keystore_password_env", config.keystore_password_env)
    append_identity_field(ref_of(builder), "key_password_env", config.key_password_env)
    if config.signing == "release" and config.keystore.len > 0:
        append_identity_field(ref_of(builder), "keystore", config.keystore)
        var digest = file_fingerprint(config.keystore)
        defer: digest.release()
        append_identity_field(ref_of(builder), "keystore_sha256", digest.as_str())
    else if config.signing == "debug":
        match env.get("HOME"):
            Option.some as home:
                if home.value.len > 0:
                    var debug_keystore = path_ops.join(home.value, ".android/debug.keystore")
                    defer: debug_keystore.release()
                    var debug_digest = file_fingerprint(debug_keystore.as_str())
                    defer: debug_digest.release()
                    append_identity_field(ref_of(builder), "debug_keystore_sha256", debug_digest.as_str())
            Option.none:
                pass
    var asset_digest = assets_fingerprint(assets)
    defer: asset_digest.release()
    append_identity_field(ref_of(builder), "assets_sha256", asset_digest.as_str())
    var pi: ptr_uint = 0
    while pi < config.permissions.len:
        let permission_ptr = unsafe: read(config.permissions.data + pi)
        append_identity_field(ref_of(builder), "permission", permission_ptr.as_str())
        pi += 1
    return builder


function resolve_android_keystore(config: PackageConfig) -> Result[string.String, string.String]:
    if config.signing == "debug":
        return ensure_debug_keystore()
    if config.signing != "release":
        var unsupported = string.String.from_str("unsupported Android signing mode ")
        unsupported.append(config.signing)
        unsupported.append("; expected debug|release")
        return Result[string.String, string.String].failure(error = unsupported)
    if config.keystore.len == 0:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("Android release signing requires android.keystore")
        )
    if not fs.is_file(config.keystore):
        var missing = string.String.from_str("Android release keystore not found: ")
        missing.append(config.keystore)
        return Result[string.String, string.String].failure(error = missing)
    if config.key_alias.len == 0:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("Android release signing requires android.key_alias")
        )
    if config.keystore_password_env.len == 0:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("Android release signing requires android.keystore_password_env")
        )
    match env.get(config.keystore_password_env):
        Option.some as value:
            if value.value.len == 0:
                var empty = string.String.from_str("Android signing environment variable is empty: ")
                empty.append(config.keystore_password_env)
                return Result[string.String, string.String].failure(error = empty)
        Option.none:
            var missing = string.String.from_str("Android signing environment variable is not set: ")
            missing.append(config.keystore_password_env)
            return Result[string.String, string.String].failure(error = missing)
    if config.key_password_env.len == 0:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("Android release signing requires android.key_password_env")
        )
    if not config.key_password_env.equal(config.keystore_password_env):
        match env.get(config.key_password_env):
            Option.some as value:
                if value.value.len == 0:
                    var empty = string.String.from_str("Android signing environment variable is empty: ")
                    empty.append(config.key_password_env)
                    return Result[string.String, string.String].failure(error = empty)
            Option.none:
                var missing = string.String.from_str("Android signing environment variable is not set: ")
                missing.append(config.key_password_env)
                return Result[string.String, string.String].failure(error = missing)
    return Result[string.String, string.String].success(value = string.String.from_str(config.keystore))


public function validate_signing(config: PackageConfig) -> Result[bool, string.String]:
    match resolve_android_keystore(config):
        Result.success as resolved:
            var keystore = resolved.value
            keystore.release()
            return Result[bool, string.String].success(value = true)
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)


function android_orientation_supported(value: str) -> bool:
    if value == "unspecified":
        return true
    return (
        value == "portrait"
        or value == "landscape"
        or value == "sensor"
        or value == "sensorLandscape"
        or value == "sensorPortrait"
        or value == "reverseLandscape"
        or value == "reversePortrait"
        or value == "fullSensor"
        or value == "user"
        or value == "userPortrait"
        or value == "userLandscape"
        or value == "behind"
        or value == "nosensor"
        or value == "locked"
    )


function validate_package_config(config: PackageConfig) -> Result[bool, string.String]:
    if config.package_name.len == 0:
        return Result[bool, string.String].failure(
            error = string.String.from_str("android package name must not be empty")
        )
    if config.label.len == 0:
        return Result[bool, string.String].failure(
            error = string.String.from_str("android app label must not be empty")
        )
    if config.version_name.len == 0:
        return Result[bool, string.String].failure(
            error = string.String.from_str("android version name must not be empty")
        )
    if config.min_sdk < 21 or config.target_sdk < config.min_sdk:
        return Result[bool, string.String].failure(
            error = string.String.from_str("invalid Android min_sdk/target_sdk configuration")
        )
    if config.abis.len == 0:
        return Result[bool, string.String].failure(
            error = string.String.from_str("android package must contain at least one ABI")
        )
    var abi_index: ptr_uint = 0
    while abi_index < config.abis.len:
        let abi_ptr = unsafe: read(config.abis.data + abi_index)
        let abi = abi_ptr.as_str()
        if not android_abi_supported(abi):
            var unsupported = string.String.from_str("unsupported Android ABI ")
            unsupported.append(abi)
            unsupported.append("; expected arm64-v8a|x86_64")
            return Result[bool, string.String].failure(error = unsupported)
        var previous: ptr_uint = 0
        while previous < abi_index:
            let previous_ptr = unsafe: read(config.abis.data + previous)
            if previous_ptr.as_str().equal(abi):
                var duplicate = string.String.from_str("duplicate Android ABI ")
                duplicate.append(abi)
                return Result[bool, string.String].failure(error = duplicate)
            previous += 1
        abi_index += 1
    if config.format != "apk" and config.format != "aab":
        var unsupported = string.String.from_str("unsupported Android format ")
        unsupported.append(config.format)
        unsupported.append("; expected apk|aab")
        return Result[bool, string.String].failure(error = unsupported)
    if not android_orientation_supported(config.orientation):
        var unsupported = string.String.from_str("unsupported Android orientation ")
        unsupported.append(config.orientation)
        return Result[bool, string.String].failure(error = unsupported)
    if config.activity != "console" and config.activity != "native":
        var unsupported = string.String.from_str("unsupported Android activity mode ")
        unsupported.append(config.activity)
        unsupported.append("; expected console|native")
        return Result[bool, string.String].failure(error = unsupported)
    if config.signing != "debug" and config.signing != "release":
        var unsupported = string.String.from_str("unsupported Android signing mode ")
        unsupported.append(config.signing)
        unsupported.append("; expected debug|release")
        return Result[bool, string.String].failure(error = unsupported)
    return Result[bool, string.String].success(value = true)


function stage_android_assets(
    work: str,
    assets: span[string.String],
    assets_root: str,
) -> Result[bool, string.String]:
    if assets.len == 0:
        return Result[bool, string.String].success(value = true)
    match fs.create_directories(assets_root):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android APK assets directory", failure.error)
            )
        Result.success:
            pass
    var ai: ptr_uint = 0
    while ai < assets.len:
        let asset_ptr = unsafe: read(assets.data + ai)
        let asset_path = asset_ptr.as_str()
        var staged_asset = path_ops.join(assets_root, path_ops.basename(asset_path))
        match fs.copy_entry(asset_path, staged_asset.as_str()):
            Result.failure as failure:
                var message = fs_error_message("could not stage Android asset", failure.error)
                staged_asset.release()
                return Result[bool, string.String].failure(error = message)
            Result.success:
                pass
        staged_asset.release()
        ai += 1
    return Result[bool, string.String].success(value = true)


function write_android_shell_sources(
    work: str,
    is_native: bool,
    asset_digest: str,
) -> Result[bool, string.String]:
    var source_dir = path_ops.join(work, "java/org/mtlang/runtime")
    defer: source_dir.release()
    match fs.create_directories(source_dir.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android Java source directory", failure.error)
            )
        Result.success:
            pass
    var platform_java_path = path_ops.join(source_dir.as_str(), "AndroidPlatform.java")
    defer: platform_java_path.release()
    match fs.write_text(platform_java_path.as_str(), ANDROID_PLATFORM_JAVA_SOURCE):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not write Android platform source", failure.error)
            )
        Result.success:
            pass
    var activity_class_name = if is_native: "NativeShellActivity.java" else: "ConsoleActivity.java"
    var activity_java_path = path_ops.join(source_dir.as_str(), activity_class_name)
    defer: activity_java_path.release()
    if is_native:
        match fs.write_text(activity_java_path.as_str(), NATIVE_ACTIVITY_JAVA_SOURCE):
            Result.failure as failure:
                return Result[bool, string.String].failure(
                    error = fs_error_message("could not write Android native Activity source", failure.error)
                )
            Result.success:
                pass
    else:
        var console_java = render_console_java(asset_digest)
        defer: console_java.release()
        match fs.write_text(activity_java_path.as_str(), console_java.as_str()):
            Result.failure as failure:
                return Result[bool, string.String].failure(
                    error = fs_error_message("could not write Android console Activity source", failure.error)
                )
            Result.success:
                pass
    return Result[bool, string.String].success(value = true)


function compile_android_shell_dex(
    work: str,
    dex_output: str,
    is_native: bool,
    asset_digest: str,
    android_jar: str,
    build_tools: str,
    min_sdk: int,
) -> Result[bool, string.String]:
    var source_result = write_android_shell_sources(work, is_native, asset_digest)
    match source_result:
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    var source_dir = path_ops.join(work, "java/org/mtlang/runtime")
    defer: source_dir.release()
    var activity_class_name = if is_native: "NativeShellActivity.java" else: "ConsoleActivity.java"
    var platform_java_path = path_ops.join(source_dir.as_str(), "AndroidPlatform.java")
    defer: platform_java_path.release()
    var activity_java_path = path_ops.join(source_dir.as_str(), activity_class_name)
    defer: activity_java_path.release()

    var classes_dir = path_ops.join(work, "classes")
    defer: classes_dir.release()
    var dex_dir = path_ops.join(work, "dex")
    defer: dex_dir.release()
    match fs.create_directories(classes_dir.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android classes directory", failure.error)
            )
        Result.success:
            pass
    match fs.create_directories(dex_dir.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android dex directory", failure.error)
            )
        Result.success:
            pass

    var javac = java_tool("javac")
    defer: javac.release()
    var javac_cmd = vec.Vec[str].create()
    defer: javac_cmd.release()
    javac_cmd.push(javac.as_str())
    javac_cmd.push("-encoding")
    javac_cmd.push("UTF-8")
    javac_cmd.push("-source")
    javac_cmd.push("8")
    javac_cmd.push("-target")
    javac_cmd.push("8")
    javac_cmd.push("-Xlint:-options")
    javac_cmd.push("-classpath")
    javac_cmd.push(android_jar)
    javac_cmd.push("-d")
    javac_cmd.push(classes_dir.as_str())
    javac_cmd.push(platform_java_path.as_str())
    javac_cmd.push(activity_java_path.as_str())
    let _ = (try run_tool(javac_cmd.as_span(), Option[str].none, "javac Android shell"))

    match fs.list_files_recursive(classes_dir.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not list compiled Android Java classes", failure.error)
            )
        Result.success as compiled:
            var classes = compiled.value
            defer: classes.release()
            if classes.len() == 0:
                return Result[bool, string.String].failure(
                    error = string.String.from_str("javac produced no Android Java class files")
                )
            var d8 = path_ops.join(build_tools, "d8")
            defer: d8.release()
            var min_sdk_text = fmt.to_string_int(min_sdk)
            defer: min_sdk_text.release()
            var d8_cmd = vec.Vec[str].create()
            defer: d8_cmd.release()
            d8_cmd.push(d8.as_str())
            d8_cmd.push("--min-api")
            d8_cmd.push(min_sdk_text.as_str())
            d8_cmd.push("--lib")
            d8_cmd.push(android_jar)
            d8_cmd.push("--output")
            d8_cmd.push(dex_dir.as_str())
            var class_index: ptr_uint = 0
            while class_index < classes.len():
                match classes.get(class_index):
                    Option.some as class_path:
                        d8_cmd.push(class_path.value)
                    Option.none:
                        pass
                class_index += 1
            let _ = (try run_tool(d8_cmd.as_span(), Option[str].none, "d8 Android dex compilation"))

    var dex_path = path_ops.join(dex_dir.as_str(), "classes.dex")
    defer: dex_path.release()
    if not fs.is_file(dex_path.as_str()):
        return Result[bool, string.String].failure(
            error = string.String.from_str("d8 did not produce classes.dex")
        )
    match copy_file_or_error(dex_path.as_str(), dex_output, "could not stage Android classes.dex"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    if not fs.is_file(dex_output):
        return Result[bool, string.String].failure(
            error = string.String.from_str("could not stage Android classes.dex")
        )
    return Result[bool, string.String].success(value = true)


function compile_android_resources(
    work: str,
    build_tools: str,
    res_root: str,
    compiled_res: str,
) -> Result[bool, string.String]:
    var drawable_dir = path_ops.join(res_root, "drawable")
    defer: drawable_dir.release()
    match fs.create_directories(drawable_dir.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android resource directory", failure.error)
            )
        Result.success:
            pass
    var icon_path = path_ops.join(drawable_dir.as_str(), "ic_launcher.xml")
    defer: icon_path.release()
    match fs.write_text(icon_path.as_str(), ANDROID_ICON_XML):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not write Android launcher icon", failure.error)
            )
        Result.success:
            pass
    var aapt2 = path_ops.join(build_tools, "aapt2")
    defer: aapt2.release()
    var compile_res_cmd = vec.Vec[str].create()
    defer: compile_res_cmd.release()
    compile_res_cmd.push(aapt2.as_str())
    compile_res_cmd.push("compile")
    compile_res_cmd.push("--dir")
    compile_res_cmd.push(res_root)
    compile_res_cmd.push("-o")
    compile_res_cmd.push(compiled_res)
    let _ = (try run_tool(compile_res_cmd.as_span(), Option[str].none, "aapt2 Android resource compilation"))
    if not fs.is_file(compiled_res):
        return Result[bool, string.String].failure(
            error = string.String.from_str("aapt2 did not produce compiled Android resources")
        )
    return Result[bool, string.String].success(value = true)


function link_android_base_apk(
    build_tools: str,
    android_jar: str,
    manifest_path: str,
    output_apk: str,
    config: PackageConfig,
    assets_root: str,
    have_assets: bool,
    compiled_res: str,
    proto_format: bool,
) -> Result[bool, string.String]:
    var aapt2 = path_ops.join(build_tools, "aapt2")
    defer: aapt2.release()
    var min_sdk_text = fmt.to_string_int(config.min_sdk)
    defer: min_sdk_text.release()
    var target_sdk_text = fmt.to_string_int(config.target_sdk)
    defer: target_sdk_text.release()
    var version_code_text = fmt.to_string_int(config.version_code)
    defer: version_code_text.release()
    var aapt2_cmd = vec.Vec[str].create()
    defer: aapt2_cmd.release()
    aapt2_cmd.push(aapt2.as_str())
    aapt2_cmd.push("link")
    if proto_format:
        aapt2_cmd.push("--proto-format")
    aapt2_cmd.push("-o")
    aapt2_cmd.push(output_apk)
    aapt2_cmd.push("-I")
    aapt2_cmd.push(android_jar)
    aapt2_cmd.push("--manifest")
    aapt2_cmd.push(manifest_path)
    aapt2_cmd.push("--min-sdk-version")
    aapt2_cmd.push(min_sdk_text.as_str())
    aapt2_cmd.push("--target-sdk-version")
    aapt2_cmd.push(target_sdk_text.as_str())
    aapt2_cmd.push("--version-code")
    aapt2_cmd.push(version_code_text.as_str())
    aapt2_cmd.push("--version-name")
    aapt2_cmd.push(config.version_name)
    if have_assets:
        aapt2_cmd.push("-A")
        aapt2_cmd.push(assets_root)
    aapt2_cmd.push(compiled_res)
    let _ = (try run_tool(aapt2_cmd.as_span(), Option[str].none, "aapt2 Android manifest link"))
    if not fs.is_file(output_apk):
        return Result[bool, string.String].failure(
            error = string.String.from_str("aapt2 did not produce the base APK")
        )
    return Result[bool, string.String].success(value = true)


function validate_native_libraries(
    config: PackageConfig,
    libraries: span[NativeLibrary],
) -> Result[bool, string.String]:
    if libraries.len != config.abis.len:
        return Result[bool, string.String].failure(
            error = string.String.from_str("Android native library list does not match the configured ABIs")
        )
    var index: ptr_uint = 0
    while index < libraries.len:
        let library = unsafe: read(libraries.data + index)
        if not android_abi_supported(library.abi):
            var unsupported = string.String.from_str("unsupported Android ABI ")
            unsupported.append(library.abi)
            return Result[bool, string.String].failure(error = unsupported)
        var previous: ptr_uint = 0
        while previous < index:
            let other = unsafe: read(libraries.data + previous)
            if other.abi.equal(library.abi):
                var duplicate = string.String.from_str("duplicate Android native library for ABI ")
                duplicate.append(library.abi)
                return Result[bool, string.String].failure(error = duplicate)
            if other.abi.equal(library.abi):
                pass
            previous += 1
        var configured = false
        var abi_index: ptr_uint = 0
        while abi_index < config.abis.len:
            if unsafe: read(config.abis.data + abi_index).as_str().equal(library.abi):
                configured = true
                break
            abi_index += 1
        if not configured:
            var unknown = string.String.from_str("Android native library has unconfigured ABI ")
            unknown.append(library.abi)
            return Result[bool, string.String].failure(error = unknown)
        index += 1
    return Result[bool, string.String].success(value = true)


function stage_android_native_libraries(
    destination_root: str,
    config: PackageConfig,
    libraries: span[NativeLibrary],
) -> Result[bool, string.String]:
    match validate_native_libraries(config, libraries):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    var lib_root = path_ops.join(destination_root, "lib")
    defer: lib_root.release()
    var index: ptr_uint = 0
    while index < libraries.len:
        let library = unsafe: read(libraries.data + index)
        if not fs.is_file(library.path):
            var missing = string.String.from_str("Android native library not found for ")
            missing.append(library.abi)
            missing.append(": ")
            missing.append(library.path)
            return Result[bool, string.String].failure(error = missing)
        var abi_dir = path_ops.join(lib_root.as_str(), library.abi)
        defer: abi_dir.release()
        match fs.create_directories(abi_dir.as_str()):
            Result.failure as failure:
                return Result[bool, string.String].failure(
                    error = fs_error_message("could not create Android library staging directory", failure.error)
                )
            Result.success:
                pass
        var staged_lib = path_ops.join(abi_dir.as_str(), ANDROID_LIBRARY_NAME)
        defer: staged_lib.release()
        match copy_file_or_error(library.path, staged_lib.as_str(), "could not stage Android native library"):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass
        index += 1
    return Result[bool, string.String].success(value = true)


function sign_and_publish_android_apk(
    aligned_apk: str,
    output_path: str,
    build_tools: str,
    config: PackageConfig,
    keystore: str,
) -> Result[bool, string.String]:
    var output_dir = string.String.from_str(path_ops.dirname(output_path))
    defer: output_dir.release()
    match fs.create_directories(output_dir.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android output directory", failure.error)
            )
        Result.success:
            pass

    var output_name = path_ops.basename(output_path)
    var stage_dir = (try create_staging_directory(
        output_dir.as_str(),
        "mtc-android-out-",
        "could not create Android output staging directory",
    ))
    defer: stage_dir.release()
    defer: remove_tree_quiet(stage_dir.as_str())
    var staged_output = path_ops.join(stage_dir.as_str(), output_name)
    defer: staged_output.release()
    var idsig_name = strings_join_sidecar(output_name, ".idsig")
    defer: idsig_name.release()
    var staged_idsig = path_ops.join(stage_dir.as_str(), idsig_name.as_str())
    defer: staged_idsig.release()
    var final_idsig = path_ops.join(output_dir.as_str(), idsig_name.as_str())
    defer: final_idsig.release()

    var apksigner = path_ops.join(build_tools, "apksigner")
    defer: apksigner.release()
    var sign_cmd = vec.Vec[str].create()
    defer: sign_cmd.release()
    sign_cmd.push(apksigner.as_str())
    sign_cmd.push("sign")
    sign_cmd.push("--ks")
    sign_cmd.push(keystore)
    var ks_pass = string.String.from_str("env:")
    defer: ks_pass.release()
    var key_pass = string.String.from_str("env:")
    defer: key_pass.release()
    if config.signing == "release":
        ks_pass.append(config.keystore_password_env)
        key_pass.append(config.key_password_env)
        sign_cmd.push("--ks-pass")
        sign_cmd.push(ks_pass.as_str())
        sign_cmd.push("--ks-key-alias")
        sign_cmd.push(config.key_alias)
        sign_cmd.push("--key-pass")
        sign_cmd.push(key_pass.as_str())
    else:
        sign_cmd.push("--ks-pass")
        sign_cmd.push("pass:android")
        sign_cmd.push("--ks-key-alias")
        sign_cmd.push("androiddebugkey")
        sign_cmd.push("--key-pass")
        sign_cmd.push("pass:android")
    sign_cmd.push("--out")
    sign_cmd.push(staged_output.as_str())
    sign_cmd.push(aligned_apk)
    let _ = (try run_tool(sign_cmd.as_span(), Option[str].none, "apksigner Android APK signing"))

    if not fs.is_file(staged_output.as_str()):
        return Result[bool, string.String].failure(
            error = string.String.from_str("apksigner did not produce the signed APK")
        )

    var verify_cmd = vec.Vec[str].create()
    defer: verify_cmd.release()
    verify_cmd.push(apksigner.as_str())
    verify_cmd.push("verify")
    verify_cmd.push(staged_output.as_str())
    let _ = (try run_tool(verify_cmd.as_span(), Option[str].none, "apksigner verify"))
    var zipalign = path_ops.join(build_tools, "zipalign")
    defer: zipalign.release()
    var align_verify = vec.Vec[str].create()
    defer: align_verify.release()
    align_verify.push(zipalign.as_str())
    align_verify.push("-c")
    align_verify.push("-P")
    align_verify.push("16")
    align_verify.push("4")
    align_verify.push(staged_output.as_str())
    let _ = (try run_tool(align_verify.as_span(), Option[str].none, "zipalign verification"))

    match fs.rename(staged_output.as_str(), output_path):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not replace existing Android APK", failure.error)
            )
        Result.success:
            pass
    if fs.is_file(staged_idsig.as_str()):
        match fs.rename(staged_idsig.as_str(), final_idsig.as_str()):
            Result.failure as failure:
                return Result[bool, string.String].failure(
                    error = fs_error_message("could not publish Android APK idsig", failure.error)
                )
            Result.success:
                pass
    else if fs.exists(final_idsig.as_str()):
        match fs.remove(final_idsig.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass
    return Result[bool, string.String].success(value = true)


function package_android_apk_impl(
    libraries: span[NativeLibrary],
    output_path: str,
    config: PackageConfig,
    assets: span[string.String],
) -> Result[bool, string.String]:
    let is_native = config.activity == "native"
    var build_tools = (try find_build_tools())
    defer: build_tools.release()
    var android_jar = (try find_platform_jar(config.target_sdk))
    defer: android_jar.release()
    var keystore = string.String.create()
    match resolve_android_keystore(config):
        Result.success as resolved:
            keystore.release()
            keystore = resolved.value
        Result.failure as failure:
            keystore.release()
            return Result[bool, string.String].failure(error = failure.error)
    defer: keystore.release()

    var work = string.String.create()
    match fs.create_temporary_directory_in_system_temp("mtc_android_pack_"):
        Result.failure as failure:
            work.release()
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android packaging directory", failure.error)
            )
        Result.success as payload:
            work.release()
            work = payload.value
    defer: work.release()
    defer:
        match fs.remove_tree(work.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass

    var manifest_path = path_ops.join(work.as_str(), "AndroidManifest.xml")
    defer: manifest_path.release()
    var manifest = render_manifest(config)
    defer: manifest.release()
    match fs.write_text(manifest_path.as_str(), manifest.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not write AndroidManifest.xml", failure.error)
            )
        Result.success:
            pass

    var apk_root = path_ops.join(work.as_str(), "apk_root")
    defer: apk_root.release()
    match fs.create_directories(apk_root.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android APK staging directory", failure.error)
            )
        Result.success:
            pass

    var asset_digest = assets_fingerprint(assets)
    defer: asset_digest.release()
    var staged_dex = path_ops.join(apk_root.as_str(), "classes.dex")
    defer: staged_dex.release()
    match compile_android_shell_dex(
        work.as_str(), staged_dex.as_str(), is_native, asset_digest.as_str(),
        android_jar.as_str(), build_tools.as_str(), config.min_sdk,
    ):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    match stage_android_native_libraries(apk_root.as_str(), config, libraries):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var assets_root = path_ops.join(work.as_str(), "assets")
    defer: assets_root.release()
    let have_assets = assets.len > 0
    if have_assets:
        match stage_android_assets(work.as_str(), assets, assets_root.as_str()):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    var res_root = path_ops.join(work.as_str(), "res")
    defer: res_root.release()
    var compiled_res = path_ops.join(work.as_str(), "compiled-res.zip")
    defer: compiled_res.release()
    match compile_android_resources(work.as_str(), build_tools.as_str(), res_root.as_str(), compiled_res.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var base_apk = path_ops.join(work.as_str(), "base.apk")
    defer: base_apk.release()
    match link_android_base_apk(
        build_tools.as_str(), android_jar.as_str(), manifest_path.as_str(), base_apk.as_str(),
        config, assets_root.as_str(), have_assets, compiled_res.as_str(), false,
    ):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var unsigned_apk = path_ops.join(work.as_str(), "unsigned.apk")
    defer: unsigned_apk.release()
    match copy_file_or_error(base_apk.as_str(), unsigned_apk.as_str(), "could not prepare unsigned APK"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var relative_libs = vec.Vec[string.String].create()
    defer: release_owned_string_list(ref_of(relative_libs))
    var abi_index: ptr_uint = 0
    while abi_index < config.abis.len:
        var relative = string.String.from_str("lib/")
        relative.append(unsafe: read(config.abis.data + abi_index).as_str())
        relative.push_byte('/')
        relative.append(ANDROID_LIBRARY_NAME)
        relative_libs.push(relative)
        abi_index += 1
    var zip_cmd = vec.Vec[str].create()
    defer: zip_cmd.release()
    zip_cmd.push("zip")
    zip_cmd.push("-0")
    zip_cmd.push("-q")
    zip_cmd.push(unsigned_apk.as_str())
    zip_cmd.push("classes.dex")
    var lib_index: ptr_uint = 0
    while lib_index < relative_libs.len():
        let entry = relative_libs.get(lib_index) else:
            break
        zip_cmd.push(unsafe: read(entry).as_str())
        lib_index += 1
    let _ = (try run_tool(
        zip_cmd.as_span(),
        Option[str].some(value = apk_root.as_str()),
        "zip APK payload",
    ))

    var aligned_apk = path_ops.join(work.as_str(), "aligned.apk")
    defer: aligned_apk.release()
    var zipalign = path_ops.join(build_tools.as_str(), "zipalign")
    defer: zipalign.release()
    var align_cmd = vec.Vec[str].create()
    defer: align_cmd.release()
    align_cmd.push(zipalign.as_str())
    align_cmd.push("-f")
    align_cmd.push("-P")
    align_cmd.push("16")
    align_cmd.push("4")
    align_cmd.push(unsigned_apk.as_str())
    align_cmd.push(aligned_apk.as_str())
    let _ = (try run_tool(align_cmd.as_span(), Option[str].none, "zipalign APK"))

    return sign_and_publish_android_apk(
        aligned_apk.as_str(), output_path, build_tools.as_str(), config, keystore.as_str(),
    )


function append_protobuf_varint(output: ref[string.String], value: ptr_uint) -> void:
    var remaining = value
    while true:
        let low = remaining & 127
        remaining = remaining >> 7
        if remaining != 0:
            read(output).push_byte(ubyte<-(low + 128))
        else:
            read(output).push_byte(ubyte<-low)
            return


function append_protobuf_message(
    output: ref[string.String],
    field_number: ptr_uint,
    payload: str,
) -> void:
    read(output).push_byte(ubyte<-((field_number << 3) + 2))
    append_protobuf_varint(output, payload.len)
    read(output).append(payload)


function append_protobuf_string(
    output: ref[string.String],
    field_number: ptr_uint,
    value: str,
) -> void:
    append_protobuf_message(output, field_number, value)


function append_protobuf_varint_field(
    output: ref[string.String],
    field_number: ptr_uint,
    value: ptr_uint,
) -> void:
    read(output).push_byte(ubyte<-((field_number << 3) + 0))
    append_protobuf_varint(output, value)


function write_bundle_config_pb(path: str) -> Result[bool, string.String]:
    var bundletool = string.String.create()
    defer: bundletool.release()
    append_protobuf_string(ref_of(bundletool), 2, "1.18.1")

    var uncompress_native = string.String.create()
    defer: uncompress_native.release()
    append_protobuf_varint_field(ref_of(uncompress_native), 1, 1)
    append_protobuf_varint_field(ref_of(uncompress_native), 2, 2)

    var optimizations = string.String.create()
    defer: optimizations.release()
    append_protobuf_message(ref_of(optimizations), 2, uncompress_native.as_str())

    var bytes_builder = string.String.create()
    defer: bytes_builder.release()
    append_protobuf_message(ref_of(bytes_builder), 1, bundletool.as_str())
    append_protobuf_message(ref_of(bytes_builder), 2, optimizations.as_str())

    match fs.write_bytes(path, str_ops.as_byte_span(bytes_builder.as_str())):
        Result.success:
            return Result[bool, string.String].success(value = true)
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not write Android BundleConfig.pb", failure.error)
            )


function sign_and_publish_android_aab(
    unsigned_aab: str,
    output_path: str,
    config: PackageConfig,
    keystore: str,
) -> Result[bool, string.String]:
    var output_dir = string.String.from_str(path_ops.dirname(output_path))
    defer: output_dir.release()
    match fs.create_directories(output_dir.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android output directory", failure.error)
            )
        Result.success:
            pass

    var output_name = path_ops.basename(output_path)
    var stage_dir = (try create_staging_directory(
        output_dir.as_str(),
        "mtc-android-out-",
        "could not create Android output staging directory",
    ))
    defer: stage_dir.release()
    defer: remove_tree_quiet(stage_dir.as_str())
    var staged_output = path_ops.join(stage_dir.as_str(), output_name)
    defer: staged_output.release()

    var jarsigner = java_tool("jarsigner")
    defer: jarsigner.release()
    var sign_cmd = vec.Vec[str].create()
    defer: sign_cmd.release()
    sign_cmd.push(jarsigner.as_str())
    sign_cmd.push("-keystore")
    sign_cmd.push(keystore)
    sign_cmd.push("-sigalg")
    sign_cmd.push("SHA256withRSA")
    sign_cmd.push("-digestalg")
    sign_cmd.push("SHA-256")
    sign_cmd.push("-signedjar")
    sign_cmd.push(staged_output.as_str())
    if config.signing == "release":
        sign_cmd.push("-storepass:env")
        sign_cmd.push(config.keystore_password_env)
        sign_cmd.push("-keypass:env")
        sign_cmd.push(config.key_password_env)
        sign_cmd.push(unsigned_aab)
        sign_cmd.push(config.key_alias)
    else:
        sign_cmd.push("-storepass")
        sign_cmd.push("android")
        sign_cmd.push("-keypass")
        sign_cmd.push("android")
        sign_cmd.push(unsigned_aab)
        sign_cmd.push("androiddebugkey")
    let _ = (try run_tool(sign_cmd.as_span(), Option[str].none, "jarsigner Android App Bundle signing"))

    if not fs.is_file(staged_output.as_str()):
        return Result[bool, string.String].failure(
            error = string.String.from_str("jarsigner did not produce the signed Android App Bundle")
        )
    var verify_cmd = vec.Vec[str].create()
    defer: verify_cmd.release()
    verify_cmd.push(jarsigner.as_str())
    verify_cmd.push("-verify")
    verify_cmd.push(staged_output.as_str())
    let _ = (try run_tool(verify_cmd.as_span(), Option[str].none, "jarsigner Android App Bundle verification"))

    match fs.rename(staged_output.as_str(), output_path):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not replace existing Android App Bundle", failure.error)
            )
        Result.success:
            pass
    return Result[bool, string.String].success(value = true)


function package_android_aab_impl(
    libraries: span[NativeLibrary],
    output_path: str,
    config: PackageConfig,
    assets: span[string.String],
) -> Result[bool, string.String]:
    let is_native = config.activity == "native"
    var build_tools = (try find_build_tools())
    defer: build_tools.release()
    var android_jar = (try find_platform_jar(config.target_sdk))
    defer: android_jar.release()
    var keystore = string.String.create()
    match resolve_android_keystore(config):
        Result.success as resolved:
            keystore.release()
            keystore = resolved.value
        Result.failure as failure:
            keystore.release()
            return Result[bool, string.String].failure(error = failure.error)
    defer: keystore.release()

    var work = string.String.create()
    match fs.create_temporary_directory_in_system_temp("mtc_android_bundle_"):
        Result.failure as failure:
            work.release()
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android bundle directory", failure.error)
            )
        Result.success as payload:
            work.release()
            work = payload.value
    defer: work.release()
    defer:
        match fs.remove_tree(work.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass

    var manifest_path = path_ops.join(work.as_str(), "AndroidManifest.xml")
    defer: manifest_path.release()
    var manifest = render_manifest(config)
    defer: manifest.release()
    match fs.write_text(manifest_path.as_str(), manifest.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not write AndroidManifest.xml", failure.error)
            )
        Result.success:
            pass

    var bundle_root = path_ops.join(work.as_str(), "bundle")
    defer: bundle_root.release()
    var base_root = path_ops.join(bundle_root.as_str(), "base")
    defer: base_root.release()
    match fs.create_directories(base_root.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android bundle staging directory", failure.error)
            )
        Result.success:
            pass

    var asset_digest = assets_fingerprint(assets)
    defer: asset_digest.release()
    var dex_path = path_ops.join(base_root.as_str(), "dex/classes.dex")
    defer: dex_path.release()
    match compile_android_shell_dex(
        work.as_str(), dex_path.as_str(), is_native, asset_digest.as_str(),
        android_jar.as_str(), build_tools.as_str(), config.min_sdk,
    ):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    match stage_android_native_libraries(base_root.as_str(), config, libraries):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var assets_root = path_ops.join(work.as_str(), "assets")
    defer: assets_root.release()
    let have_assets = assets.len > 0
    if have_assets:
        match stage_android_assets(work.as_str(), assets, assets_root.as_str()):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    var res_root = path_ops.join(work.as_str(), "res")
    defer: res_root.release()
    var compiled_res = path_ops.join(work.as_str(), "compiled-res.zip")
    defer: compiled_res.release()
    match compile_android_resources(work.as_str(), build_tools.as_str(), res_root.as_str(), compiled_res.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var proto_apk = path_ops.join(work.as_str(), "proto.apk")
    defer: proto_apk.release()
    match link_android_base_apk(
        build_tools.as_str(), android_jar.as_str(), manifest_path.as_str(), proto_apk.as_str(),
        config, assets_root.as_str(), have_assets, compiled_res.as_str(), true,
    ):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var proto_dir = path_ops.join(work.as_str(), "proto_extracted")
    defer: proto_dir.release()
    match fs.create_directories(proto_dir.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(
                error = fs_error_message("could not create Android proto staging directory", failure.error)
            )
        Result.success:
            pass
    var jar = java_tool("jar")
    defer: jar.release()
    var extract_cmd = array[str, 3](jar.as_str(), "xf", proto_apk.as_str())
    match run_tool(extract_cmd.as_span(), Option[str].some(value = proto_dir.as_str()), "jar extract proto APK"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var proto_manifest = path_ops.join(proto_dir.as_str(), "AndroidManifest.xml")
    defer: proto_manifest.release()
    var proto_resources = path_ops.join(proto_dir.as_str(), "resources.pb")
    defer: proto_resources.release()
    if not fs.is_file(proto_manifest.as_str()) or not fs.is_file(proto_resources.as_str()):
        return Result[bool, string.String].failure(
            error = string.String.from_str("aapt2 proto APK is missing AndroidManifest.xml or resources.pb")
        )
    var base_manifest = path_ops.join(base_root.as_str(), "manifest/AndroidManifest.xml")
    defer: base_manifest.release()
    match copy_file_or_error(
        proto_manifest.as_str(), base_manifest.as_str(), "could not stage bundle manifest"
    ):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    var base_resources = path_ops.join(base_root.as_str(), "resources.pb")
    defer: base_resources.release()
    match copy_file_or_error(
        proto_resources.as_str(), base_resources.as_str(), "could not stage bundle resources"
    ):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    var proto_res_dir = path_ops.join(proto_dir.as_str(), "res")
    defer: proto_res_dir.release()
    if fs.is_directory(proto_res_dir.as_str()):
        var base_res_dir = path_ops.join(base_root.as_str(), "res")
        defer: base_res_dir.release()
        match fs.copy_entry(proto_res_dir.as_str(), base_res_dir.as_str()):
            Result.failure as failure:
                return Result[bool, string.String].failure(
                    error = fs_error_message("could not stage bundle resources", failure.error)
                )
            Result.success:
                pass
    if have_assets:
        var proto_assets_dir = path_ops.join(proto_dir.as_str(), "assets")
        defer: proto_assets_dir.release()
        if not fs.is_directory(proto_assets_dir.as_str()):
            return Result[bool, string.String].failure(
                error = string.String.from_str("aapt2 proto APK is missing staged assets")
            )
        var base_assets_dir = path_ops.join(base_root.as_str(), "assets")
        defer: base_assets_dir.release()
        match fs.copy_entry(proto_assets_dir.as_str(), base_assets_dir.as_str()):
            Result.failure as failure:
                return Result[bool, string.String].failure(
                    error = fs_error_message("could not stage bundle assets", failure.error)
                )
            Result.success:
                pass

    var bundle_config = path_ops.join(bundle_root.as_str(), "BundleConfig.pb")
    defer: bundle_config.release()
    match write_bundle_config_pb(bundle_config.as_str()):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var unsigned_aab = path_ops.join(work.as_str(), "unsigned.aab")
    defer: unsigned_aab.release()
    var zip_cmd = vec.Vec[str].create()
    defer: zip_cmd.release()
    zip_cmd.push("zip")
    zip_cmd.push("-D")
    zip_cmd.push("-q")
    zip_cmd.push("-r")
    zip_cmd.push(unsigned_aab.as_str())
    zip_cmd.push(".")
    let _ = (try run_tool(
        zip_cmd.as_span(),
        Option[str].some(value = bundle_root.as_str()),
        "zip Android App Bundle",
    ))
    if not fs.is_file(unsigned_aab.as_str()):
        return Result[bool, string.String].failure(
            error = string.String.from_str("zip did not produce the unsigned Android App Bundle")
        )

    return sign_and_publish_android_aab(unsigned_aab.as_str(), output_path, config, keystore.as_str())


## Package staged ABI libraries into a signed APK or Android App Bundle.
public function package_artifact(
    libraries: span[NativeLibrary],
    output_path: str,
    config: PackageConfig,
    assets: span[string.String],
) -> Result[bool, string.String]:
    match validate_package_config(config):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    if config.format == "aab":
        if not output_path.ends_with(".aab"):
            var message = string.String.from_str("Android App Bundle output path must end with .aab: ")
            message.append(output_path)
            return Result[bool, string.String].failure(error = message)
        return package_android_aab_impl(libraries, output_path, config, assets)
    if not output_path.ends_with(".apk"):
        var message = string.String.from_str("Android APK output path must end with .apk: ")
        message.append(output_path)
        return Result[bool, string.String].failure(error = message)
    return package_android_apk_impl(libraries, output_path, config, assets)


public function adb_path() -> Result[string.String, string.String]:
    match env.get("ADB"):
        Option.some as value:
            if value.value.len > 0:
                return Result[string.String, string.String].success(value = string.String.from_str(value.value))
        Option.none:
            pass
    match sdk_root():
        Result.success as sdk:
            var candidate = path_ops.join(sdk.value.as_str(), "platform-tools/adb")
            sdk.value.release()
            if fs.is_file(candidate.as_str()):
                return Result[string.String, string.String].success(value = candidate)
            candidate.release()
        Result.failure as failure:
            var error = failure.error
            error.release()
    return Result[string.String, string.String].success(value = string.String.from_str("adb"))


function capture_tool_inheriting(
    command: span[str],
    label: str,
) -> Result[string.String, string.String]:
    match process.capture_inheriting_env(command, Option[str].none, span[process.EnvironmentEntry]()):
        Result.failure as failure:
            var error = failure.error
            var message = string.String.from_str("could not launch ")
            message.append(label)
            if error.message.len > 0:
                message.append(": ")
                message.append(error.message.as_str())
            error.release()
            return Result[string.String, string.String].failure(error = message)
        Result.success as captured:
            var result = captured.value
            if result.status.exit_code != 0 or result.status.term_signal != 0:
                var message = string.String.from_str(label)
                message.append(" failed")
                if result.stdout.len > 0:
                    message.append(": ")
                    message.append(result.stdout.as_str())
                if result.stderr.len > 0:
                    message.append(": ")
                    message.append(result.stderr.as_str())
                result.stdout.release()
                result.stderr.release()
                return Result[string.String, string.String].failure(error = message)
            result.stderr.release()
            return Result[string.String, string.String].success(value = result.stdout)


## Quote one argument for the remote Android shell (`adb shell` joins its
## arguments into a shell command line, so a runtime argument with spaces or
## shell metacharacters must survive that extra parsing layer).
function shell_quote_argument(value: str) -> string.String:
    var result = string.String.with_capacity(value.len + 2)
    result.push_byte(39)
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 39:
            result.append("'\\''")
        else:
            result.push_byte(byte_value)
        index += 1
    result.push_byte(39)
    return result


public function deploy_apk(
    apk_path: str,
    package_name: str,
    activity: str,
    program_args: span[str],
) -> Result[bool, string.String]:
    var adb = (try adb_path())
    defer: adb.release()
    var state_cmd = vec.Vec[str].create()
    defer: state_cmd.release()
    state_cmd.push(adb.as_str())
    state_cmd.push("get-state")
    match capture_tool_inheriting(state_cmd.as_span(), "adb get-state"):
        Result.failure as failure:
            var message = string.String.from_str("no usable Android device: ")
            message.append(failure.error.as_str())
            failure.error.release()
            return Result[bool, string.String].failure(error = message)
        Result.success as state_payload:
            var state = state_payload.value
            defer: state.release()
            if not state.as_str().trim_ascii_whitespace().equal("device"):
                var message = string.String.from_str("no usable Android device (adb state: ")
                message.append(state.as_str().trim_ascii_whitespace())
                message.append("); connect a device/emulator or set ANDROID_SERIAL")
                return Result[bool, string.String].failure(error = message)

    var install_cmd = vec.Vec[str].create()
    defer: install_cmd.release()
    install_cmd.push(adb.as_str())
    install_cmd.push("install")
    install_cmd.push("-r")
    install_cmd.push(apk_path)
    match run_tool(install_cmd.as_span(), Option[str].none, "adb install"):
        Result.failure as failure:
            var message = failure.error
            if (
                message.as_str().contains_substring("INSTALL_FAILED_USER_RESTRICTED")
                or message.as_str().contains_substring("INSTALL_FAILED_VERIFICATION_FAILURE")
            ):
                message.append(" (confirm the install prompt on the device or enable Install via USB)")
            return Result[bool, string.String].failure(error = message)
        Result.success:
            pass

    var force_cmd = vec.Vec[str].create()
    defer: force_cmd.release()
    force_cmd.push(adb.as_str())
    force_cmd.push("shell")
    force_cmd.push("am")
    force_cmd.push("force-stop")
    force_cmd.push(package_name)
    match capture_tool_inheriting(force_cmd.as_span(), "adb force-stop"):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success as ignored:
            var output = ignored.value
            output.release()

    var component = string.String.from_str(package_name)
    defer: component.release()
    component.push_byte('/')
    if activity == "native":
        component.append(ANDROID_NATIVE_ACTIVITY_CLASS)
    else:
        component.append(ANDROID_ACTIVITY_CLASS)
    var start_cmd = vec.Vec[str].create()
    defer: start_cmd.release()
    start_cmd.push(adb.as_str())
    start_cmd.push("shell")
    start_cmd.push("am")
    start_cmd.push("start")
    start_cmd.push("-W")
    start_cmd.push("-n")
    start_cmd.push(component.as_str())
    var arg_keys = vec.Vec[string.String].create()
    defer:
        var ki: ptr_uint = 0
        while ki < arg_keys.len():
            let key_ptr = arg_keys.get(ki) else:
                break
            unsafe: read(key_ptr).release()
            ki += 1
        arg_keys.release()
    var quoted_values = vec.Vec[string.String].create()
    defer:
        var qi: ptr_uint = 0
        while qi < quoted_values.len():
            let value_ptr = quoted_values.get(qi) else:
                break
            unsafe: read(value_ptr).release()
            qi += 1
        quoted_values.release()
    var arg_count = string.String.create()
    defer: arg_count.release()
    if activity == "console" and program_args.len > 0:
        start_cmd.push("--ei")
        start_cmd.push("mtc_argc")
        arg_count = fmt.to_string_ptr_uint(program_args.len)
        start_cmd.push(arg_count.as_str())
        var ai: ptr_uint = 0
        while ai < program_args.len:
            var key = string.String.from_str("mtc_arg")
            fmt.append_ptr_uint(ref_of(key), ai)
            var value = unsafe: read(program_args.data + ai)
            var quoted = shell_quote_argument(value)
            start_cmd.push("--es")
            start_cmd.push(key.as_str())
            start_cmd.push(quoted.as_str())
            arg_keys.push(key)
            quoted_values.push(quoted)
            ai += 1
    match capture_tool_inheriting(start_cmd.as_span(), "adb start activity"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success as started:
            var output = started.value
            defer: output.release()
            if output.contains_substring("Error:") or output.contains_substring("Error type"):
                var message = string.String.from_str("adb start activity failed: ")
                message.append(output.as_str().trim_ascii_whitespace())
                return Result[bool, string.String].failure(error = message)
    return Result[bool, string.String].success(value = true)
