external

include "android_support.h"


external function mt_android_log(priority: int, tag: cstr, message: cstr) -> void
external function mt_android_sdk_int() -> int
external function mt_android_device_model() -> cstr
external function mt_android_has_permission(permission: cstr) -> bool
external function mt_android_request_permission(permission: cstr) -> bool
external function mt_android_toast(message: cstr) -> bool
