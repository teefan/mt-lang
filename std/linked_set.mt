import std.linked_map as linked_map

public struct LinkedSet[T]:
    values: linked_map.LinkedMap[T, bool]


extending LinkedSet[T]:
    public static function create() -> LinkedSet[T]:
        return LinkedSet[T](values = linked_map.LinkedMap[T, bool].create())


    public static function with_capacity(capacity: ptr_uint) -> LinkedSet[T]:
        var result = LinkedSet[T].create()
        result.reserve(capacity)
        return move_value(result)


    public function len() -> ptr_uint:
        return this.values.len()


    public function capacity() -> ptr_uint:
        return this.values.capacity()


    public function is_empty() -> bool:
        return this.values.is_empty()


    public function get(value: T) -> const_ptr[T]?:
        return this.values.get_key(value)


    public function at(value: T) -> Option[T]:
        let p = this.get(value) else:
            return Option[T].none

        unsafe:
            return Option[T].some(value = read(ptr[T]<-p))


    public function contains(value: T) -> bool:
        return this.values.contains(value)


    public function get_ref(value: ref[T]) -> const_ptr[T]?:
        return this.values.get_key_ref(value)


    public function contains_ref(value: ref[T]) -> bool:
        return this.values.contains_ref(value)


    public editable function remove_ref(value: ref[T]) -> bool:
        return this.values.remove_ref(value).is_some()


    public editable function insert_owned(value: T) -> bool:
        return this.values.set_owned(move_value(value), true).is_none()


    public function iter() -> linked_map.Keys[T, bool]:
        return this.values.keys()


    public function is_subset(other: LinkedSet[T]) -> bool:
        if this.len() > other.len():
            return false

        for value in this:
            unsafe:
                if not other.contains(read(ptr[T]<-value)):
                    return false

        return true


    public function union_with(other: LinkedSet[T]) -> LinkedSet[T]:
        var result = LinkedSet[T].with_capacity(this.len() + other.len())

        for value in this:
            unsafe:
                result.insert(read(ptr[T]<-value))

        for value in other:
            unsafe:
                result.insert(read(ptr[T]<-value))

        return result


    public function intersection(other: LinkedSet[T]) -> LinkedSet[T]:
        var result = LinkedSet[T].with_capacity(this.len())

        for value in this:
            unsafe:
                let current = read(ptr[T]<-value)
                if other.contains(current):
                    result.insert(current)

        return result


    public function difference(other: LinkedSet[T]) -> LinkedSet[T]:
        var result = LinkedSet[T].with_capacity(this.len())

        for value in this:
            unsafe:
                let current = read(ptr[T]<-value)
                if not other.contains(current):
                    result.insert(current)

        return result


    public editable function clear() -> void:
        this.values.clear()


    public editable function release() -> void:
        this.values.release()


    public editable function release_owned() -> void:
        this.values.release_owned()


    public editable function reserve(min_capacity: ptr_uint) -> void:
        this.values.reserve(min_capacity)


    public editable function insert(value: T) -> bool:
        return this.values.set(value, true).is_none()


    public editable function remove(value: T) -> bool:
        return this.values.remove(value).is_some()


extending LinkedSet[T]:
    public editable function drop() -> void:
        this.release_owned()
