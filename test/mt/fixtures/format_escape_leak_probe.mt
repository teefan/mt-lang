# Isolated regression probe for the pre-existing format-local ownership leak
# categories.  Run one case per process with MTP_CASE and MTP_N set.

import std.async as aio
import std.env as env
import std.fmt as fmt
import std.mem.scratch as scratch
import std.parse as parse
import std.string as string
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


function sync_direct_return_format(n: int) -> str:
    let s = f"direct-#{n}"
    return s


function run_sync_direct_return(count: int) -> bool:
    var i = 0
    while i < count:
        let latest = sync_direct_return_format(i)
        var expected = fmt.format(f"direct-#{i}")
        let ok = latest == expected.as_str()
        expected.release()
        if not ok:
            return false
        if i == 0:
            probe.mt_format_probe_print(c"warmup")
        i += 1
    probe.mt_format_probe_print(c"dropped")
    return true


function save_offset_slice(n: int) -> void:
    let wide = f"xx-#{n}-yy"
    save_view(wide.slice(3, wide.len - 6))


function run_sync_slice_offset(count: int) -> bool:
    var latest: str = ""
    var i = 0
    while i < count:
        save_offset_slice(i)
        latest = g_saved_view
        var expected = fmt.format(f"#{i}")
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


function run_owned_sync_slice(count: int) -> bool:
    scratch.release()
    var owner = string.String.create()
    defer: owner.release()
    var i = 0
    while i < count:
        # Replace the previous owner explicitly; `owner` keeps the previous
        # buffer only until it is released.
        owner.release()
        owner = fmt.format(f"owned-#{i}")
        let old_view = owner.as_str()
        var replacement = fmt.format(f"replacement-#{i}")
        var expected = fmt.format(f"#{i}")
        # Allocator churn from replacement/expected must not disturb the older
        # view while its owner remains alive.
        let part = old_view.slice(6, old_view.len - 6)
        let ok = part == expected.as_str()
        expected.release()
        replacement.release()
        if not ok:
            return false
        if i == 0:
            probe.mt_format_probe_print_arena(c"warmup", scratch.used_bytes(), scratch.reserved_bytes())
        i += 1
    probe.mt_format_probe_print_arena(c"dropped", scratch.used_bytes(), scratch.reserved_bytes())
    return true


async function owned_async_return_format(n: int) -> string.String:
    let _ = await aio.sleep(0)
    var owner = string.String.create()
    owner.append("owned-async-")
    fmt.append_int(ref_of(owner), n)
    return owner


function run_owned_async_return(count: int) -> bool:
    scratch.release()
    var latest = string.String.create()
    defer: latest.release()
    var i = 0
    while i < count:
        latest.release()
        latest = aio.wait[string.String](owned_async_return_format(i))
        let old_view = latest.as_str()
        var expected = fmt.format(f"owned-async-#{i}")
        let ok = old_view == expected.as_str()
        expected.release()
        if not ok:
            return false
        if i == 0:
            probe.mt_format_probe_print_arena(c"warmup", scratch.used_bytes(), scratch.reserved_bytes())
        i += 1
    probe.mt_format_probe_print_arena(c"dropped", scratch.used_bytes(), scratch.reserved_bytes())
    return true


async function owned_async_fmt_format(n: int) -> string.String:
    let _ = await aio.sleep(0)
    let frame = scratch.mark()
    defer: scratch.reset(frame)
    return fmt.format(f"owned-fmt-#{n}")


function run_owned_async_fmt(count: int) -> bool:
    scratch.release()
    var latest = string.String.create()
    defer: latest.release()
    var i = 0
    while i < count:
        latest.release()
        latest = aio.wait[string.String](owned_async_fmt_format(i))
        var expected = fmt.format(f"owned-fmt-#{i}")
        let ok = latest.as_str() == expected.as_str()
        expected.release()
        if not ok:
            return false
        if i == 0:
            probe.mt_format_probe_print_arena(c"warmup", scratch.used_bytes(), scratch.reserved_bytes())
        i += 1
    probe.mt_format_probe_print_arena(c"dropped", scratch.used_bytes(), scratch.reserved_bytes())
    return true


async function async_alias_slice_case(n: int) -> bool:
    let _ = await aio.sleep(0)
    var s = f"base-#{n}"
    let alias = s
    let part = s.slice(2, 2)
    s = "changed"
    let _ = await aio.sleep(0)
    var churn = f"churn-#{n}"
    churn = "x"
    return s == "changed" and churn == "x" and part == "se" and alias.len == 6 and
        alias[0] == ubyte<-98 and alias[1] == ubyte<-97 and alias[2] == ubyte<-115 and
        alias[3] == ubyte<-101 and alias[4] == ubyte<-45 and
        alias[5] == ubyte<-(48 + (n % 10))


function run_async_alias_slice(count: int) -> bool:
    var i = 0
    while i < count:
        if not aio.wait[bool](async_alias_slice_case(i % 10)):
            return false
        if i == 0:
            probe.mt_format_probe_print(c"warmup")
        i += 1
    probe.mt_format_probe_print(c"dropped")
    return true

var g_probe_len: int = 0
var g_probe_first: int = 0


async function async_defer_alias_case(n: int) -> bool:
    let _ = await aio.sleep(0)
    var s = f"defer-#{n}"
    let alias = s
    let part = s.slice(2, 3)
    defer: g_probe_len = int<-alias.len
    defer: g_probe_first = int<-part[0]
    s = "changed"
    let _ = await aio.sleep(0)
    var churn = f"churn-#{n}"
    churn = "x"
    return s == "changed" and churn == "x" and part[0] == ubyte<-102 and alias.len == 7


function run_async_defer_read(count: int) -> bool:
    var i = 0
    while i < count:
        g_probe_len = 0
        g_probe_first = 0
        if not aio.wait[bool](async_defer_alias_case(i % 10)):
            return false
        if g_probe_len != 7 or g_probe_first != 102:
            return false
        if i == 0:
            probe.mt_format_probe_print(c"warmup")
        i += 1
    probe.mt_format_probe_print(c"dropped")
    return true


async function async_defer_current_case(n: int) -> bool:
    let _ = await aio.sleep(0)
    var s = f"defer-#{n}"
    defer: g_probe_len = int<-s.len
    s = "changed"
    let _ = await aio.sleep(0)
    return s == "changed"


function run_async_defer_current(count: int) -> bool:
    var i = 0
    while i < count:
        g_probe_len = 0
        if not aio.wait[bool](async_defer_current_case(i % 10)):
            return false
        if g_probe_len != 7:
            return false
        if i == 0:
            probe.mt_format_probe_print(c"warmup")
        i += 1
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
    else if case_name == "sync_direct_return":
        ok = run_sync_direct_return(count)
    else if case_name == "sync_slice_offset":
        ok = run_sync_slice_offset(count)
    else if case_name == "owned_sync_slice":
        ok = run_owned_sync_slice(count)
    else if case_name == "owned_async_return":
        ok = run_owned_async_return(count)
    else if case_name == "owned_async_fmt":
        ok = run_owned_async_fmt(count)
    else if case_name == "async_alias_slice":
        ok = run_async_alias_slice(count)
    else if case_name == "async_defer_read":
        ok = run_async_defer_read(count)
    else if case_name == "async_defer_current":
        ok = run_async_defer_current(count)
    else:
        return 2
    if not ok:
        return 1
    return 0
