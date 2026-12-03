import std.mem.heap as heap

## Explicit single-value heap storage.
##
## This is the intended escape hatch for shared mutable proc state.
## Allocation stays visible at the call site via `box.alloc(...)`.
public struct Box[T]:
    storage: own[T]?


public function alloc[T](consuming value: T) -> Box[T]:
    let storage = heap.must_alloc[T](1)
    read(storage) = move_value(value)
    return Box[T](storage = storage)


extending Box[T]:
    public function as_ptr() -> ptr[T]:
        let storage = this.storage else:
            fatal(c"box.Box.as_ptr released box")

        return storage


    public function get() -> T:
        let storage = this.storage else:
            fatal(c"box.Box.get released box")

        return read(storage)


    public function set(value: T) -> void:
        let storage = this.storage else:
            fatal(c"box.Box.set released box")

        read(storage) = move_value(value)


    public function replace(value: T) -> T:
        let storage = this.storage else:
            fatal(c"box.Box.replace released box")

        let previous = read(storage)
        read(storage) = move_value(value)
        return previous


    public function update(body: proc(value: T) -> T) -> T:
        let next = body(this.get())
        this.set(next)
        return next


    public function is_released() -> bool:
        return this.storage == null


    ## Move the value out and free the box allocation without dropping it.
    ## The caller becomes responsible for the returned value.
    public editable function take() -> Option[T]:
        let storage = this.storage else:
            return Option[T].none

        let value = read(storage)
        this.storage = null
        heap.release(storage)
        return Option[T].some(value = value)


    public editable function release() -> void:
        let storage = this.storage else:
            return
        drop_element(ptr[T]<-storage)
        heap.release(this.storage)
        this.storage = null


    public editable function drop() -> void:
        this.release()
