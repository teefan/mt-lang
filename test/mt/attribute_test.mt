# In-language tests for compile-time attribute reflection (`has_attribute`).

attribute [struct] marked()

attribute [field] spawn(count: ubyte)

@[marked]
struct Tagged:
    value: int


struct Plain:
    value: int


struct Enemy:
    @[spawn(count = 44)]
    hp: int
    @[spawn(count = 255)]
    mp: int

const TAGGED_HAS: bool = has_attribute (Tagged, marked)
const PLAIN_HAS: bool = has_attribute (Plain, marked)


@[test]
function test_has_attribute_true_and_false() -> void:
    expect(TAGGED_HAS, "has_attribute sees @[marked]")
    expect(not PLAIN_HAS, "has_attribute is false without the attribute")


@[test]
function test_typed_attribute_values_roundtrip() -> void:
    let hp = attribute_arg [ubyte](attribute_of (field_of (Enemy, hp), spawn), count)
    let mp = attribute_arg [ubyte](attribute_of (field_of (Enemy, mp), spawn), count)
    expect_eq(hp, 44ub)
    expect_eq(mp, 255ub)
    expect_eq(int<-hp, 44)
    expect_eq(int<-mp, 255)
