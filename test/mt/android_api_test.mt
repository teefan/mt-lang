import std.android as android


@[test]
function test_android_fallback_surface() -> void:
    expect_eq(android.sdk_int(), 0)
    expect_eq(android.device_model(), "unknown")
    expect(not android.has_permission("android.permission.CAMERA"))
    expect(not android.has_permission(""))
    expect(not android.request_permission("CAMERA"))
    expect(not android.toast("hello"))
