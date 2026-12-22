## Android platform integration APIs.
##
## Android builds route logging to logcat, report the device SDK/model, and
## bridge runtime permissions and toasts through the activity shell.  Other
## targets provide safe fallbacks (stderr logging, unknown device, no-op
## permission/toast calls).

import std.c.android as c
import std.str as str_ops
import std.string as string

public enum LogPriority: int
    verbose = 2
    debug = 3
    info = 4
    warn = 5
    error = 6
    fatal = 7


foreign function raw_log(priority: int, tag: str as cstr, message: str as cstr) -> void = c.mt_android_log


public function log(priority: LogPriority, tag: str, message: str) -> void:
    raw_log(int<-priority, tag, message)


public function log_info(tag: str, message: str) -> void:
    log(LogPriority.info, tag, message)


public function log_warn(tag: str, message: str) -> void:
    log(LogPriority.warn, tag, message)


public function log_error(tag: str, message: str) -> void:
    log(LogPriority.error, tag, message)


public function sdk_int() -> int:
    return c.mt_android_sdk_int()


foreign function raw_device_model() -> cstr = c.mt_android_device_model


public function device_model() -> str:
    return str_ops.cstr_as_str(raw_device_model())


function normalize_permission(permission: str) -> string.String:
    if permission.contains_substring("."):
        return string.String.from_str(permission)
    var qualified = string.String.from_str("android.permission.")
    qualified.append(permission)
    return qualified


foreign function raw_has_permission(permission: str as cstr) -> bool = c.mt_android_has_permission
foreign function raw_request_permission(permission: str as cstr) -> bool = c.mt_android_request_permission
foreign function raw_toast(message: str as cstr) -> bool = c.mt_android_toast


public function has_permission(permission: str) -> bool:
    if permission.len == 0:
        return false
    var qualified = normalize_permission(permission)
    defer: qualified.release()
    return raw_has_permission(qualified.as_str())


public function request_permission(permission: str) -> bool:
    if permission.len == 0:
        return false
    var qualified = normalize_permission(permission)
    defer: qualified.release()
    return raw_request_permission(qualified.as_str())


public function toast(message: str) -> bool:
    return raw_toast(message)
