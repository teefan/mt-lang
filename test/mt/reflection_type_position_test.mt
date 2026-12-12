# Reflection meta-variables in type position stay valid inside an inline for.
# The qualifier (`field`) is not an import alias; the per-element compile-time
# pass resolves it, so the missing-import diagnostic must not fire.


struct Pair:
    left: int
    right: float


function read_fields[T](value: const_ptr[T]) -> void:
    unsafe:
        inline for field in fields_of (T):
            let offset = offset_of (T, field)
            let field_ptr = const_ptr[field.type]<-(ptr[ubyte]<-value + offset)
            let _ = field_ptr


@[test]
function test_reflection_meta_variables_in_type_position() -> void:
    var pair = Pair(left = 1, right = 2.0)
    read_fields[Pair](const_ptr_of(pair))
