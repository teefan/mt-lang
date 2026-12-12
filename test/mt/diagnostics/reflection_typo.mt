# expect-error: unknown module strng in type strng.String
## A reflection loop binding is exempt from the missing-import check only for
## its own name.  An ordinary typo in the same body must still be reported.


struct Pair:
    left: int
    right: float


function read_fields[T](value: const_ptr[T]) -> void:
    unsafe:
        inline for field in fields_of (T):
            let offset = offset_of (T, field)
            let pointer = const_ptr[field.type]<-(ptr[ubyte]<-value + offset)
            let _ = pointer
            var label: strng.String
            let _ = label
