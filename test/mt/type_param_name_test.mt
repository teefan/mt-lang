## A user type whose name coincides with a conventional type-parameter letter.
## Run via `mtc test test/mt/`.
##
## `is_raw_type_param_name` treats `T`/`U`/`K`/`V`/`E` as unresolved type
## parameters and maps them to `void`.  That is right for a BARE unresolved name,
## but it also fired on *resolved* user types, so `enum E { a, b }` lowered to
## `void x` and the program failed in C.  These types below are the regression.
enum E: ubyte
    zero = 0
    one = 1


struct T:
    v: int


struct U:
    v: int


struct K:
    v: int


struct V:
    v: int


@[test]
function test_enum_named_e_is_a_real_type() -> void:
    let x: E = E.one
    expect_eq(int<-x, 1)
    let y = E.zero
    expect_eq(int<-y, 0)


@[test]
function test_enum_named_e_in_a_signature() -> void:
    expect_eq(take_e(E.one), 10)


@[test]
function test_fields_named_with_parameter_letters() -> void:
    let t: T = T(v = 1)
    let u: U = U(v = 2)
    let k: K = K(v = 3)
    let v: V = V(v = 4)
    expect_eq(t.v + u.v + k.v + v.v, 10)


@[test]
function test_parameter_letter_types_in_generic_arguments() -> void:
    let box: Option[E] = Option[E].some(value = E.one)
    match box:
        Option.some as payload:
            expect_eq(int<-payload.value, 1)
        Option.none:
            expect(false, "lost the payload")


function take_e(value: E) -> int:
    return int<-value * 10
