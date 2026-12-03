import std.ownership as ownership

# In-language tests for opt-in affine value locals.

var affine_drop_count: int = 0


@[affine]
struct AffineValue:
    value: int


extending AffineValue:
    public editable function drop() -> void:
        affine_drop_count += 1


function make_affine(value: int) -> AffineValue:
    return AffineValue(value = value)


@[affine]
struct AffineHolder:
    inner: AffineValue

extending AffineHolder:
    public editable function drop() -> void:
        ownership.drop_fields(this)


function consume_affine(value: AffineValue) -> int:
    return value.value


function return_affine(value: int) -> AffineValue:
    let owned = make_affine(value)
    return owned


function inspect_affine(value: ref[AffineValue]) -> int:
    return value.value


@[test]
function test_affine_attribute_is_reflected() -> void:
    expect(has_attribute(AffineValue, affine))


@[test]
function test_affine_local_auto_drop() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let value = make_affine(1)
        expect_eq(value.value, 1)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_move_drops_once() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let source = make_affine(2)
        let destination = source
        expect_eq(destination.value, 2)
        expect_eq(affine_drop_count, 0)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_return_transfers_ownership() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let value = return_affine(3)
        expect_eq(value.value, 3)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_parameter_is_consumed() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let value = make_affine(4)
        expect_eq(consume_affine(value), 4)
        expect_eq(affine_drop_count, 1)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_borrow_does_not_move() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let value = make_affine(5)
        expect_eq(inspect_affine(ref_of(value)), 5)
        expect_eq(affine_drop_count, 0)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_assignment_replaces_owner() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var value = make_affine(6)
        value = make_affine(7)
        expect_eq(value.value, 7)
        expect_eq(affine_drop_count, 1)

        let next = make_affine(8)
        value = next
        expect_eq(value.value, 8)
        expect_eq(affine_drop_count, 2)
    expect_eq(affine_drop_count, 3)

@[test]
function test_affine_field_is_dropped_by_owner() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let holder = AffineHolder(inner = make_affine(9))
        expect_eq(affine_drop_count, 0)
    expect_eq(affine_drop_count, 1)
