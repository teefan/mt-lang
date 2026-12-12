## Minimal hot-reload host: load a shared plugin, resolve its exported entry,
## and call it.  Set MT_HOT_PLUGIN to the shared library path.

import std.env as env
import std.hot_reload as hot_reload
import std.string as string


type PluginUpdate = fn(value: int) -> int

const PLUGIN_SYMBOL: str = "examples_hot_reload_plugin_plugin_update"


function main() -> int:
    let path = env.get("MT_HOT_PLUGIN") else:
        return 1

    var plugin = hot_reload.Plugin.open(path) else as message:
        var error = message
        error.release()
        return 2
    defer: plugin.release()

    let symbol = plugin.symbol(PLUGIN_SYMBOL) else as message:
        var error = message
        error.release()
        return 3
    let update = unsafe: PluginUpdate<-symbol
    return update(5)
