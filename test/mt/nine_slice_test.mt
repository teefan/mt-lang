## Nine-slice decomposition, tiled fill, and the non-square draw item.
## Run via `mtc test test/mt/`.
##
## The decomposition is pure geometry over a fake texture (nothing here reads
## pixels), so these run with no window.  What they pin is the property that makes
## nine-slice worth having: the corners keep their authored size while the
## destination grows.
import std.raylib as rl
import std.render.draw_list as dl
import std.render.nine_slice as ns


function fake_texture(width: int, height: int) -> rl.Texture:
    return rl.Texture(id = 1u, width = width, height = height, mipmaps = 1, format = 0)


# ── the fit predicate ──
@[test]
function test_fits_requires_room_for_both_margins() -> void:
    let frame = ns.create(
        fake_texture(64, 64), rl.Rectangle(x = 0.0, y = 0.0, width = 32.0, height = 32.0), 8.0, 8.0, 8.0, 8.0
    )
    expect(frame.fits(rl.Rectangle(x = 0.0, y = 0.0, width = 100.0, height = 100.0)), "plenty of room")
    expect(frame.fits(rl.Rectangle(x = 0.0, y = 0.0, width = 16.0, height = 16.0)), "exactly the margins")
    expect(not frame.fits(rl.Rectangle(x = 0.0, y = 0.0, width = 15.0, height = 16.0)), "1px too narrow")
    expect(not frame.fits(rl.Rectangle(x = 0.0, y = 0.0, width = 16.0, height = 15.0)), "1px too short")


# ── decomposition ──
@[test]
function test_a_large_panel_emits_nine_pieces() -> void:
    var list = dl.DrawList.create(16)
    defer:
        list.release()
    var frame = ns.create(
        fake_texture(64, 64), rl.Rectangle(x = 0.0, y = 0.0, width = 32.0, height = 32.0), 8.0, 8.0, 8.0, 8.0
    )
    let pushed = frame.push(
        ref_of(list),
        list.key(0, 0.0),
        rl.Rectangle(x = 100.0, y = 100.0, width = 200.0, height = 120.0),
        rl.Color(r = 255, g = 255, b = 255, a = 255),
    )
    expect_eq(pushed, 9, "a 3x3 grid of nine pieces")
    expect_eq(int<-list.len(), 9)


@[test]
function test_a_panel_too_small_degrades_to_one_piece() -> void:
    # A destination narrower than the two margins cannot hold a middle column.  It
    # must fall back rather than emit an inverted quad.
    var list = dl.DrawList.create(16)
    defer:
        list.release()
    var frame = ns.create(
        fake_texture(64, 64), rl.Rectangle(x = 0.0, y = 0.0, width = 32.0, height = 32.0), 8.0, 8.0, 8.0, 8.0
    )
    let pushed = frame.push(
        ref_of(list),
        list.key(0, 0.0),
        rl.Rectangle(x = 0.0, y = 0.0, width = 10.0, height = 100.0),
        rl.Color(r = 255, g = 255, b = 255, a = 255),
    )
    expect_eq(pushed, 1, "one stretched quad")
    expect_eq(int<-list.len(), 1)


@[test]
function test_corners_keep_their_size_when_the_destination_grows() -> void:
    # The whole point: a wider panel must not stretch its corners.  Two different
    # widths must produce the same corner item sizes.
    var small = dl.DrawList.create(16)
    defer:
        small.release()
    var large = dl.DrawList.create(16)
    defer:
        large.release()
    var frame = ns.create(
        fake_texture(64, 64), rl.Rectangle(x = 0.0, y = 0.0, width = 32.0, height = 32.0), 8.0, 8.0, 8.0, 8.0
    )
    let key = small.key(0, 0.0)
    let _ = frame.push(
        ref_of(small),
        key,
        rl.Rectangle(x = 0.0, y = 0.0, width = 100.0, height = 100.0),
        rl.Color(r = 255, g = 255, b = 255, a = 255),
    )
    let _ = frame.push(
        ref_of(large),
        key,
        rl.Rectangle(x = 0.0, y = 0.0, width = 400.0, height = 100.0),
        rl.Color(r = 255, g = 255, b = 255, a = 255),
    )
    # Unsorted, the list is in push order: item 0 is the top-left corner of the
    # 3x3 walk.  (Sorting would reorder by the packed key, which is the same for
    # every piece here.)
    let a = small.get(0) else:
        expect(false, "no small corner")
        return
    let b = large.get(0) else:
        expect(false, "no large corner")
        return
    let ca = a
    let cb = b
    # An 8 px margin is a half-extent of 4.
    expect(ca.half_w == 4.0 and ca.half_h == 4.0, "small top-left is a margin square")
    expect(cb.half_w == 4.0 and cb.half_h == 4.0, "large top-left is the same size")
    # And the wide panel is genuinely wider: their second-column items differ.
    let a1 = small.get(1) else:
        expect(false, "no small edge")
        return
    let b1 = large.get(1) else:
        expect(false, "no large edge")
        return
    expect(b1.half_w > a1.half_w, "the middle column grew")


@[test]
function test_a_zero_margin_emits_fewer_pieces() -> void:
    # A margin of 0 collapses that row/column, so a "nine-slice" with no top or
    # bottom inset is really a three-column horizontal slice.  The count must
    # reflect what is actually drawable.
    var list = dl.DrawList.create(16)
    defer:
        list.release()
    var frame = ns.create(
        fake_texture(64, 64), rl.Rectangle(x = 0.0, y = 0.0, width = 32.0, height = 32.0), 8.0, 8.0, 0.0, 0.0
    )
    let pushed = frame.push(
        ref_of(list),
        list.key(0, 0.0),
        rl.Rectangle(x = 0.0, y = 0.0, width = 100.0, height = 100.0),
        rl.Color(r = 255, g = 255, b = 255, a = 255),
    )
    # Middle row only: three columns.
    expect_eq(pushed, 3, "a horizontal three-slice")
    expect_eq(int<-list.len(), 3)


# ── tiled ──
@[test]
function test_tiling_covers_the_box_with_whole_and_partial_tiles() -> void:
    var list = dl.DrawList.create(64)
    defer:
        list.release()
    # 16x16 tiles across a 40x24 box: 3 columns (16,16,8) and 2 rows (16,8).
    let tex = fake_texture(16, 16)
    let src = rl.Rectangle(x = 0.0, y = 0.0, width = 16.0, height = 16.0)
    let n = ns.push_tiled(
        ref_of(list),
        list.key(0, 0.0),
        rl.Rectangle(x = 0.0, y = 0.0, width = 40.0, height = 24.0),
        tex,
        src,
        rl.Color(r = 255, g = 255, b = 255, a = 255),
    )
    expect_eq(n, 6, "3 columns by 2 rows")
    expect_eq(int<-list.len(), 6)


@[test]
function test_tiling_an_exact_multiple_has_no_partial_tile() -> void:
    var list = dl.DrawList.create(64)
    defer:
        list.release()
    let counts = ns.tiled_count(
        rl.Rectangle(x = 0.0, y = 0.0, width = 48.0, height = 32.0),
        rl.Rectangle(x = 0.0, y = 0.0, width = 16.0, height = 16.0),
    )
    expect_eq(counts, 6, "3 by 2, all whole")


@[test]
function test_the_partial_edge_tile_clips_its_source() -> void:
    # The right-hand tile in a 40-wide box is 8 px of a 16 px source.  A tile that
    # kept the full source would overhang the box.
    var list = dl.DrawList.create(64)
    defer:
        list.release()
    let tex = fake_texture(16, 16)
    let src = rl.Rectangle(x = 0.0, y = 0.0, width = 16.0, height = 16.0)
    let _ = ns.push_tiled(
        ref_of(list),
        list.key(0, 0.0),
        rl.Rectangle(x = 0.0, y = 0.0, width = 40.0, height = 16.0),
        tex,
        src,
        rl.Color(r = 255, g = 255, b = 255, a = 255),
    )
    # Columns at x 0..16, 16..32, 32..40.
    let last = list.get(2) else:
        expect(false, "no third tile")
        return
    let item = last
    expect(item.half_w == 4.0, "half of the 8 px remainder")


@[test]
function test_tiling_a_zero_area_is_a_no_op() -> void:
    var list = dl.DrawList.create(8)
    defer:
        list.release()
    let tex = fake_texture(16, 16)
    let src = rl.Rectangle(x = 0.0, y = 0.0, width = 16.0, height = 16.0)
    let n = ns.push_tiled(
        ref_of(list),
        list.key(0, 0.0),
        rl.Rectangle(x = 0.0, y = 0.0, width = 0.0, height = 10.0),
        tex,
        src,
        rl.Color(r = 255, g = 255, b = 255, a = 255),
    )
    expect_eq(n, 0, "nothing to fill")
    expect_eq(int<-list.len(), 0)


# ── the non-square draw item ──
@[test]
function test_push_rect_carries_independent_half_extents() -> void:
    # Before `half_w`/`half_h`, every item was square at the draw site, so a
    # platform bar could not be drawn from the list at all.
    var list = dl.DrawList.create(4)
    defer:
        list.release()
    list.push_rect(list.key(0, 0.0), 10.0, 20.0, 30.0, 5.0, rl.Color(r = 1, g = 2, b = 3, a = 255))
    let item_ptr = list.get(0) else:
        expect(false, "no item")
        return
    let item = item_ptr
    expect(item.half_w == 30.0, "half width kept")
    expect(item.half_h == 5.0, "half height kept")


@[test]
function test_push_atlas_stretched_keeps_both_extents() -> void:
    var list = dl.DrawList.create(4)
    defer:
        list.release()
    let tex = fake_texture(32, 32)
    let src = rl.Rectangle(x = 0.0, y = 0.0, width = 8.0, height = 8.0)
    list.push_atlas_stretched(
        list.key(0, 0.0), 0.0, 0.0, 100.0, 8.0, rl.Color(r = 255, g = 255, b = 255, a = 255), tex, src
    )
    let item_ptr = list.get(0) else:
        expect(false, "no item")
        return
    let item = item_ptr
    expect(item.half_w == 100.0, "stretched horizontally")
    expect(item.half_h == 8.0, "not stretched vertically")


@[test]
function test_centered_pivot_is_the_sprite_centre() -> void:
    # A rotation about the centre must leave the centre fixed; with a `(0, 0)`
    # origin it would orbit the top-left corner instead.
    var list = dl.DrawList.create(4)
    defer:
        list.release()
    let tex = fake_texture(32, 32)
    let src = rl.Rectangle(x = 0.0, y = 0.0, width = 16.0, height = 16.0)
    list.push_atlas_centered(
        list.key(0, 0.0), 50.0, 60.0, 8.0, rl.Color(r = 255, g = 255, b = 255, a = 255), tex, src, 1.5, false
    )
    let item_ptr = list.get(0) else:
        expect(false, "no item")
        return
    let item = item_ptr
    expect(item.origin.x == 8.0 and item.origin.y == 8.0, "pivot at the half-extent")
    expect(item.rotation == 1.5, "rotation preserved")
