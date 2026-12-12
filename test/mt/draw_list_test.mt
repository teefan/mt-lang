## DrawList tests — the packed-key ordering that docs/game-framework.md §4.3
## specifies, and the sort invariant a gate asserts.
## Run via `mtc test test/mt/`.
import std.raylib as rl
import std.render.draw_list as dl

const RED: rl.Color = rl.Color(r = 255, g = 0, b = 0, a = 255)
const BLUE: rl.Color = rl.Color(r = 0, g = 0, b = 255, a = 255)


function make() -> dl.DrawList:
    return dl.DrawList.create(16)


@[test]
function test_key_orders_layer_before_position() -> void:
    var list = make()
    defer:
        list.release()
    # A high y on a low layer must still sort before a low y on a high layer.
    expect(list.key(0, 1000.0) < list.key(1, 0.0), "layer dominates position")
    expect(list.key(1, 0.0) < list.key(2, 0.0), "higher layer sorts later")


@[test]
function test_key_orders_y_within_a_layer() -> void:
    var list = make()
    defer:
        list.release()
    expect(list.key(1, 10.0) < list.key(1, 20.0), "larger y draws later")


@[test]
function test_key_negative_y_saturates() -> void:
    var list = make()
    defer:
        list.release()
    # A negative y must not borrow from the layer band.
    expect(list.key(1, -50.0) >= list.key(1, 0.0), "negative clamps to zero")
    expect(list.key(1, -50.0) < list.key(2, 0.0), "still beneath layer 2")


@[test]
function test_key_huge_y_does_not_carry_into_layer() -> void:
    var list = make()
    defer:
        list.release()
    # The saturating clamp is what stops a wild coordinate reordering layers.
    expect(list.key(1, 1.0e30) < list.key(2, 0.0), "huge y stays in its layer")


@[test]
function test_sorted_output_is_ascending() -> void:
    var list = make()
    defer:
        list.release()
    # Push out of order.
    list.push(list.key(2, 0.0), 0.0, 0.0, 1.0, RED)
    list.push(list.key(0, 500.0), 0.0, 500.0, 1.0, BLUE)
    list.push(list.key(1, 100.0), 0.0, 100.0, 1.0, RED)
    list.push(list.key(1, 10.0), 0.0, 10.0, 1.0, BLUE)
    list.sort()
    expect(list.is_ordered(), "ascending after sort")
    # Walk and confirm the y order inside layer 1.
    expect(list.next())
    let first = list.current()
    expect_eq(int<-first.y, 500)  # layer 0, y=500
    expect(list.next())
    let second = list.current()
    expect_eq(int<-second.y, 10)  # layer 1, smaller y
    expect(list.next())
    let third = list.current()
    expect_eq(int<-third.y, 100)  # layer 1, larger y
    expect(list.next())
    expect_eq(int<-list.current().y, 0)  # layer 2


@[test]
function test_equal_y_items_keep_a_total_order() -> void:
    # This is why the key is packed: `Vec.sort_by` is not stable, so a
    # comparator over y alone leaves equal-y actors in an unspecified order.
    # A packed key makes ties compare equal as *keys*, so the sort is
    # deterministic for a given input order, and `is_ordered` holds.
    var list = make()
    defer:
        list.release()
    var i = 0
    while i < 8:
        list.push(list.key(1, 42.0), float<-i, 42.0, 1.0, RED)
        i += 1
    list.sort()
    expect(list.is_ordered(), "ties still ordered")
    expect_eq(int<-list.len(), 8)


@[test]
function test_cursor_walks_every_item_once() -> void:
    var list = make()
    defer:
        list.release()
    list.push(list.key(0, 3.0), 0.0, 3.0, 1.0, RED)
    list.push(list.key(0, 1.0), 0.0, 1.0, 1.0, RED)
    list.push(list.key(0, 2.0), 0.0, 2.0, 1.0, RED)
    list.sort()
    var seen = 0
    while list.next():
        seen += 1
    expect_eq(seen, 3)
    expect(not list.next(), "cursor is exhausted")


@[test]
function test_clear_resets_the_cursor() -> void:
    var list = make()
    defer:
        list.release()
    list.push(list.key(0, 1.0), 0.0, 1.0, 1.0, RED)
    while list.next():
        pass
    list.clear()
    expect_eq(int<-list.len(), 0)
    list.push(list.key(0, 2.0), 0.0, 2.0, 1.0, RED)
    list.sort()
    expect(list.next(), "cursor restarts after clear")


@[test]
function test_rotated_rect_pivots_about_its_centre() -> void:
    ## `push_rect_rotated` is what a tumbling physics crate draws through, and
    ## `submit` hands raylib an `origin` measured from the rect's top-left.  A
    ## pivot left at zero would swing the box about its corner instead of
    ## spinning it in place, so the origin is the property worth pinning.
    var list = make()
    defer:
        list.release()
    list.push_rect_rotated(list.key(1, 50.0), 100.0, 50.0, 16.0, 6.0, 0.5, RED)
    let item = list.get(0) else:
        expect(false, "the item was pushed")
        return
    expect_eq(item.half_w, 16.0, "non-square width is kept")
    expect_eq(item.half_h, 6.0, "non-square height is kept")
    expect_eq(item.origin.x, 16.0, "pivot x is the centre, not the corner")
    expect_eq(item.origin.y, 6.0, "pivot y is the centre, not the corner")
    expect_eq(item.rotation, 0.5, "the angle reaches the item")


@[test]
function test_ordering_survives_many_items() -> void:
    # Pseudo-random pushes (a fixed LCG, so the test is deterministic).
    var list = dl.DrawList.create(256)
    defer:
        list.release()
    var seed: uint = 12345u
    var i = 0
    while i < 200:
        seed = seed * 1103515245u + 12345u
        let layer = int<-(seed % 3u)
        let y = float<-(seed % 1000u)
        list.push(list.key(layer, y), 0.0, y, 1.0, RED)
        i += 1
    list.sort()
    expect(list.is_ordered(), "200 pseudo-random items stay ordered")
