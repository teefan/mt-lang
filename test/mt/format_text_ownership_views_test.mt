# Preserved alias/slice and deferred-read semantics for async format locals.
#
# These views intentionally keep the original heap allocation alive past a
# reassignment and an await.  The compiler must not free it (no UAF); the
# original escaping allocation remains conservatively retained.

import std.async as aio
import std.str as text_ops

var g_defer_len: int = 0
var g_defer_first: int = 0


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
        alias[0] == ubyte<-98 and alias[1] == ubyte<-97 and
        alias[2] == ubyte<-115 and alias[3] == ubyte<-101 and
        alias[4] == ubyte<-45 and alias[5] == ubyte<-(48 + (n % 10))


async function async_defer_alias_case(n: int) -> bool:
    let _ = await aio.sleep(0)
    var s = f"defer-#{n}"
    let alias = s
    let part = s.slice(2, 3)
    defer: g_defer_len = int<-alias.len
    defer: g_defer_first = int<-part[0]
    s = "changed"
    let _ = await aio.sleep(0)
    var churn = f"churn-#{n}"
    churn = "x"
    return s == "changed" and churn == "x" and part[0] == ubyte<-102 and alias.len == 7


async function async_defer_current_case(n: int) -> bool:
    let _ = await aio.sleep(0)
    var s = f"defer-#{n}"
    defer: g_defer_len = int<-s.len
    s = "changed"
    let _ = await aio.sleep(0)
    return s == "changed"


@[test]
function test_async_alias_and_slice_survive_reassignment_and_await() -> void:
    var i = 0
    while i < 64:
        expect(aio.wait[bool](async_alias_slice_case(i % 10)))
        i += 1


@[test]
function test_async_deferred_alias_reads_original_bytes() -> void:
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
