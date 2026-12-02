import std.mem.heap as heap
public function drop_fields[T](value: ref[T]) -> void:
    inline for field in fields_of(T):
        let offset = offset_of(T, field)
        unsafe:
            let field_ptr = ptr[field.type]<-(ptr[ubyte]<-value + offset)
            drop_element(field_ptr)
