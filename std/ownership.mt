## Ownership helpers for user-defined destructors.

import std.mem.heap as heap

## Drop every field through the compiler ownership hook. Primitive fields are
## no-ops; `own[U]` fields release their allocation; fields whose type declares
## `drop()` call it. Use from a type's `drop()` to make field destruction
## explicit and complete.
public function drop_fields[T](value: ref[T]) -> void:
    inline for field in fields_of(T):
        let offset = offset_of(T, field)
        unsafe:
            let field_ptr = ptr[field.type]<-(ptr[ubyte]<-value + offset)
            drop_element(field_ptr)
