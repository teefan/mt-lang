# Isolated regression probe for the pre-existing format-local ownership leak
# categories.  Run one case per process with MTP_CASE and MTP_N set.

import std.async as aio
import std.env as env
import std.fmt as fmt
import std.parse as parse
import test.mt.fixtures.format_escape_probe as probe

var g_saved_view: str = ""


function save_view(value: str) -> void:
    g_saved_view = value


function make_sync_slice(n: int) -> void:
    let wide = f"sync-#{n}"
    save_view(wide.slice(0, wide.len))


async function async_return_format(n: int) -> str:
    let _ = await aio.sleep(0)
    let s = f"async-#{n}"
    return s


async function async_reassign_format_to_literal(n: int) -> str:
    let _ = await aio.sleep(0)
    var s = f"async-#{n}"
    s = "static-literal"
    return s


async function sleep_closure(n: int) -> int:
    let _ = await aio.sleep(0)
    return n


function env_or(key: str, fallback: str) -> str:
    match env.get(key):
        Option.some as found:
            return found.value
        Option.none:
            return fallback


function run_sync_slice(count: int) -> bool:
    var latest: str = ""
    var i = 0
    while i < count:
        make_sync_slice(i)
        latest = g_saved_view
        var expected = fmt.format(f"sync-#{i}")
        let ok = latest == expected.as_str()
        expected.release()
        if not ok:
            return false
        if i == 0:
            probe.mt_format_probe_print(c"warmup")
        i += 1
    latest = ""
    g_saved_view = ""
    if latest.len != 0 or g_saved_view.len != 0:
        return false
    probe.mt_format_probe_print(c"dropped")
    return true


function run_async_return(count: int) -> bool:
    var latest: str = ""
    var i = 0
    while i < count:
        latest = aio.wait[str](async_return_format(i))
        var expected = fmt.format(f"async-#{i}")
        let ok = latest == expected.as_str()
        expected.release()
        if not ok:
            return false
        if i == 0:
            probe.mt_format_probe_print(c"warmup")
        i += 1
    latest = ""
    if latest.len != 0:
        return false
    probe.mt_format_probe_print(c"dropped")
    return true


function run_async_reassign(count: int) -> bool:
    var latest: str = ""
    var i = 0
    while i < count:
        latest = aio.wait[str](async_reassign_format_to_literal(i))
        if latest != "static-literal":
            return false
        if i == 0:
            probe.mt_format_probe_print(c"warmup")
        i += 1
    latest = ""
    if latest.len != 0:
        return false
    probe.mt_format_probe_print(c"dropped")
    return true


function run_sleep_closure(count: int) -> bool:
    var latest: int = 0
    var i = 0
    while i < count:
        latest = aio.wait[int](sleep_closure(i))
        if latest != i:
            return false
        if i == 0:
            probe.mt_format_probe_print(c"warmup")
        i += 1
    latest = 0
    if latest != 0:
        return false
    probe.mt_format_probe_print(c"dropped")
    return true


function main() -> int:
    probe.mt_format_probe_register_shutdown()
    let case_name = env_or("MTP_CASE", "sync_slice")
    let count_text = env_or("MTP_N", "32")
    let count = parse.parse_int(count_text, 10)
    if count <= 0:
        return 2
    probe.mt_format_probe_print(c"start")
    var ok = false
    if case_name == "sync_slice":
        ok = run_sync_slice(count)
    else if case_name == "async_return":
        ok = run_async_return(count)
    else if case_name == "async_reassign":
        ok = run_async_reassign(count)
    else if case_name == "sleep_closure":
        ok = run_sleep_closure(count)
    else:
        return 2
    if not ok:
        return 1
    return 0
