import std.c.env as c
import std.mem.arena as arena
import std.str as text


public function get(name: str) -> Option[str]:
    var storage = arena.create(name.len + 1)
    defer: storage.release()
    let raw = c.mt_win_getenv(storage.to_cstr(name)) else:
        return Option[str].none
    return Option[str].some(value = text.cstr_as_str(raw))


public function set(name: str, value: str, overwrite: int) -> bool:
    var name_storage = arena.create(name.len + 1)
    defer: name_storage.release()
    var value_storage = arena.create(value.len + 1)
    defer: value_storage.release()
    return c.mt_win_setenv(name_storage.to_cstr(name), value_storage.to_cstr(value), overwrite) == 0


public function remove(name: str) -> bool:
    var storage = arena.create(name.len + 1)
    defer: storage.release()
    return c.mt_win_unsetenv(storage.to_cstr(name)) == 0


public function home() -> Option[str]:
    return get("HOME")


public function temp_directory() -> Option[str]:
    match get("TMPDIR"):
        Option.some as payload:
            return Option[str].some(value = payload.value)
        Option.none:
            pass
    match get("TMP"):
        Option.some as payload:
            return Option[str].some(value = payload.value)
        Option.none:
            pass
    match get("TEMP"):
        Option.some as payload:
            return Option[str].some(value = payload.value)
        Option.none:
            pass
    return Option[str].none
