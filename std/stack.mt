import std.deque as deque

public struct Stack[T]:
    values: deque.Deque[T]


extending Stack[T]:
    public static function create() -> Stack[T]:
        return Stack[T](values = deque.Deque[T].create())


    public static function with_capacity(capacity: ptr_uint) -> Stack[T]:
        var result = Stack[T].create()
        result.reserve(capacity)
        return move_value(result)


    public function len() -> ptr_uint:
        return this.values.len()


    public function capacity() -> ptr_uint:
        return this.values.capacity()


    public function is_empty() -> bool:
        return this.values.is_empty()


    public function iter() -> deque.Iter[T]:
        return this.values.iter()


    public function peek() -> ptr[T]?:
        return this.values.last()


    public editable function clear() -> void:
        this.values.clear()


    public editable function release() -> void:
        this.values.release()


    public editable function reserve(min_capacity: ptr_uint) -> void:
        this.values.reserve(min_capacity)


    public editable function shrink_to_fit() -> void:
        this.values.shrink_to_fit()


    public editable function push(value: T) -> void:
        this.values.push_back(move_value(value))


    public editable function pop() -> Option[T]:
        let result = this.values.pop_back()
        return move_value(result)


extending Stack[T]:
    public editable function drop() -> void:
        this.release()
