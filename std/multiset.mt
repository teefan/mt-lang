import std.counter as counter
import std.linked_map as linked_map
import std.linked_map_view as linked_map_view

public struct Entry[T]:
    value: const_ptr[T]
    count: ptr_uint

public struct Entries[T]:
    values: linked_map_view.SnapshotEntries[T, ptr_uint]

public struct MultiSet[T]:
    values: counter.Counter[T]


extending MultiSet[T]:
    public static function create() -> MultiSet[T]:
        return MultiSet[T](values = counter.Counter[T].create())


    public static function with_capacity(capacity: ptr_uint) -> MultiSet[T]:
        var result = MultiSet[T].create()
        result.reserve(capacity)
        return result


    public function len() -> ptr_uint:
        return this.values.total_count()


    public function total_count() -> ptr_uint:
        return this.values.total_count()


    public function distinct_len() -> ptr_uint:
        return this.values.len()


    public function capacity() -> ptr_uint:
        return this.values.capacity()


    public function is_empty() -> bool:
        return this.values.is_empty()


    public function count(value: T) -> ptr_uint:
        return this.values.count(value)


    public function contains(value: T) -> bool:
        return this.values.contains(value)


    public function count_ref(value: ref[T]) -> ptr_uint:
        return this.values.count_ref(value)


    public function contains_ref(value: ref[T]) -> bool:
        return this.values.contains_ref(value)


    public function values() -> linked_map.Keys[T, ptr_uint]:
        return this.values.keys()


    public function entries() -> Entries[T]:
        return Entries[T](values = linked_map_view.SnapshotEntries[T, ptr_uint].create(this.values.values.entries()))


    public function iter() -> Entries[T]:
        return this.entries()


    public function is_subset(other: MultiSet[T]) -> bool:
        if this.total_count() > other.total_count():
            return false

        for entry in this:
            unsafe:
                let current = read(ptr[T]<-entry.value)
                if entry.count > other.count(current):
                    return false

        return true


    public function union_with(other: MultiSet[T]) -> MultiSet[T]:
        var result = MultiSet[T].with_capacity(this.distinct_len() + other.distinct_len())

        for entry in this:
            unsafe:
                let current = read(ptr[T]<-entry.value)
                var count = entry.count
                let other_count = other.count(current)
                if other_count > count:
                    count = other_count
                result.add(current, count)

        for entry in other:
            unsafe:
                let current = read(ptr[T]<-entry.value)
                if not result.contains(current):
                    result.add(current, entry.count)

        return result


    public function intersection(other: MultiSet[T]) -> MultiSet[T]:
        var result = MultiSet[T].with_capacity(this.distinct_len())

        for entry in this:
            unsafe:
                let current = read(ptr[T]<-entry.value)
                let other_count = other.count(current)
                if other_count != 0:
                    var count = entry.count
                    if other_count < count:
                        count = other_count
                    result.add(current, count)

        return result


    public function difference(other: MultiSet[T]) -> MultiSet[T]:
        var result = MultiSet[T].with_capacity(this.distinct_len())

        for entry in this:
            unsafe:
                let current = read(ptr[T]<-entry.value)
                let other_count = other.count(current)
                if entry.count > other_count:
                    result.add(current, entry.count - other_count)

        return result


    public function symmetric_difference(other: MultiSet[T]) -> MultiSet[T]:
        var result = MultiSet[T].with_capacity(this.distinct_len() + other.distinct_len())

        for entry in this:
            unsafe:
                let current = read(ptr[T]<-entry.value)
                let other_count = other.count(current)
                if entry.count != other_count:
                    if entry.count > other_count:
                        result.add(current, entry.count - other_count)
                    else:
                        result.add(current, other_count - entry.count)

        for entry in other:
            unsafe:
                let current = read(ptr[T]<-entry.value)
                if not this.contains(current):
                    result.add(current, entry.count)

        return result


    public editable function clear() -> void:
        this.values.clear()


    public editable function release() -> void:
        this.values.release()


    public editable function release_owned() -> void:
        this.values.release_owned()


    public editable function reserve(min_capacity: ptr_uint) -> void:
        this.values.reserve(min_capacity)


    public editable function insert_owned(value: T) -> ptr_uint:
        return this.values.increment_owned(move_value(value))


    public editable function add_owned(value: T, amount: ptr_uint) -> ptr_uint:
        return this.values.add_owned(move_value(value), amount)


    public editable function remove_one_ref(value: ref[T]) -> bool:
        return this.values.remove_one_ref(value)


    public editable function remove_all_ref(value: ref[T]) -> Option[ptr_uint]:
        return this.values.remove_ref(value)


    public editable function insert(value: T) -> ptr_uint:
        return this.values.increment(value)


    public editable function add(value: T, amount: ptr_uint) -> ptr_uint:
        return this.values.add(value, amount)


    public editable function remove_one(value: T) -> bool:
        return this.values.remove_one(value)


    public editable function remove_all(value: T) -> Option[ptr_uint]:
        return this.values.remove(value)


extending Entries[T]:
    public function iter() -> Entries[T]:
        return this


    public editable function next() -> bool:
        return this.values.next()


    public function current() -> Entry[T]:
        let entry = this.values.current()
        return Entry[T](value = entry.key, count = entry.value)


extending MultiSet[T]:
    public editable function drop() -> void:
        this.release_owned()
