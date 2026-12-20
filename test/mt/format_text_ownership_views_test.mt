# Explicit-owner views and deferred-read semantics.
#
# Under Option 1 an escaping compiler-owned format local is a compile error;
# persistent views live on a string.String owner (or caller storage) and stay
# valid while the owner remains alive.  Deferred reads of a non-escaping format
# local still observe the binding's current value.

import std.async as aio
import std.fmt as fmt
import std.string as string

var g_defer_len: int = 0
var g_defer_first: int = 0


async function async_alias_slice_case(n: int) -> bool:
    let _ = await aio.sleep(0)
    var owner = fmt.format(f"base-#{n}")
    defer: owner.release()
    let alias = owner.as_str()
    let part = alias.slice(2, 2)
    var churn = fmt.format(f"churn-#{n}")
    defer: churn.release()
    let _ = await aio.sleep(0)
    return alias.len == 6 and part == "se" and
        alias[0] == ubyte<-98 and alias[1] == ubyte<-97 and
        alias[2] == ubyte<-115 and alias[3] == ubyte<-101 and
        alias[4] == ubyte<-45 and alias[5] == ubyte<-(48 + (n % 10))


async function async_defer_alias_case(n: int) -> bool:
    let _ = await aio.sleep(0)
    var owner = fmt.format(f"defer-#{n}")
    defer: owner.release()
    let alias = owner.as_str()
    let part = alias.slice(2, 3)
    defer: g_defer_len = int<-alias.len
    defer: g_defer_first = int<-part[0]
    let _ = await aio.sleep(0)
    return part[0] == ubyte<-102 and alias.len == 7


async function async_defer_current_case(n: int) -> bool:
    let _ = await aio.sleep(0)
    var s = f"defer-#{n}"
    defer: g_defer_len = int<-s.len
    s = "changed"
    let _ = await aio.sleep(0)
    return s == "changed"


@[test]
function test_async_owned_alias_and_slice_survive_await() -> void:
    var i = 0
    while i < 64:
        expect(aio.wait[bool](async_alias_slice_case(i % 10)))
        i += 1


@[test]
function test_async_deferred_owned_alias_reads_original_bytes() -> void:
    var i = 0
    while i < 16:
        g_defer_len = 0
        g_defer_first = 0
        expect(aio.wait[bool](async_defer_alias_case(i % 10)))
        expect_eq(g_defer_len, 7)
        expect_eq(g_defer_first, 102)
        i += 1


@[test]
function test_async_deferred_read_uses_current_binding() -> void:
    var i = 0
    while i < 16:
        g_defer_len = 0
        expect(aio.wait[bool](async_defer_current_case(i % 10)))
        expect_eq(g_defer_len, 7)
        i += 1
