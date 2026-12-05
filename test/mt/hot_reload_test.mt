import std.hot_reload as hot_reload


@[test]
function test_plugin_reload_keeps_symbol_lookup_available() -> void:
    var plugin = hot_reload.Plugin.open("libc.so.6") else as message:
        var error = message
        error.release()
        expect(false, "open libc")
        return
    defer: plugin.release()

    expect(plugin.symbol("getpid").is_success())
    expect(plugin.reload().is_success())
    expect(plugin.symbol("getpid").is_success())
