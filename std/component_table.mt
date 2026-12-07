## Sparse-index component table for generational entity handles.
##
## Rows are dense by entity index; holes keep a default value and a false
## presence flag.  The table does not validate generations itself; pair it
## with EntityAllocator.is_alive.
##
## Pointer lifetime: `get` returns a pointer into the table's backing `Vec`,
## so it is valid only until the next `set` or `remove` on this table.  A `set`
## can grow the backing storage, which frees the old block — reading a pointer
## held across that call is a use-after-free (reproduced under valgrind).  Copy
## the value out, or call `get` again after mutating.  This is the shape to
## watch for:
##
##     let p = table.get(e.index) else: return
##     table.set(other.index, value)   # may grow; p is now dangling
##     unsafe: read(p)                 # use-after-free
##
## `for_each` and `ecs.join` are safe because their pointers live only for the
## callback.  Reserve capacity up front with `reserve` to make growth (and so
## the hazard) unlikely during a pass.

import std.vec as vec


public struct ComponentTable[T]:
    values: vec.Vec[T]
    present: vec.Vec[bool]
    live_count: ptr_uint


extending ComponentTable[T]:
    public static function create() -> ComponentTable[T]:
        return ComponentTable[T](
            values = vec.Vec[T].create(),
            present = vec.Vec[bool].create(),
            live_count = 0
        )


    public editable function set(index: uint, value: T) -> void:
        let slot = ptr_uint<-index
        while this.values.len() <= slot:
            this.values.push(zero[T])
            this.present.push(false)
        let present_ptr = this.present.get(slot) else:
            return
        if not unsafe: read(present_ptr):
            this.live_count += 1
            unsafe: read(present_ptr) = true
        let value_ptr = this.values.get(slot) else:
            return
        unsafe: read(value_ptr) = value


    public function get(index: uint) -> ptr[T]?:
        let slot = ptr_uint<-index
        if slot >= this.values.len():
            return null
        let present_ptr = this.present.get(slot) else:
            return null
        if not unsafe: read(present_ptr):
            return null
        return this.values.get(slot)


    public function has(index: uint) -> bool:
        return this.get(index) != null


    public editable function remove(index: uint) -> bool:
        let slot = ptr_uint<-index
        if slot >= this.values.len():
            return false
        let present_ptr = this.present.get(slot) else:
            return false
        if not unsafe: read(present_ptr):
            return false
        unsafe: read(present_ptr) = false
        this.live_count -= 1
        return true


    public function count() -> ptr_uint:
        return this.live_count


    public function for_each(visit: fn(index: uint, value: ptr[T]) -> void) -> void:
        var i: ptr_uint = 0
        while i < this.values.len():
            let present_ptr = this.present.get(i) else:
                break
            if unsafe: read(present_ptr):
                let value_ptr = this.values.get(i) else:
                    break
                visit(uint<-i, value_ptr)
            i += 1


    public function next_present(start: ptr_uint) -> Option[ptr_uint]:
        var i = start
        while i < this.values.len():
            let present_ptr = this.present.get(i) else:
                return Option[ptr_uint].none
            if unsafe: read(present_ptr):
                return Option[ptr_uint].some(value = i)
            i += 1
        return Option[ptr_uint].none


    ## Reserve room for `capacity` rows so a pass that spawns into this table
    ## does not grow the backing storage mid-iteration.  Holes are marked
    ## absent, so a reserved row still reads as not present.
    public editable function reserve(capacity: ptr_uint) -> void:
        this.values.reserve(capacity)
        this.present.reserve(capacity)


    public editable function release() -> void:
        this.values.release()
        this.present.release()
        # Reset the count too: `values.len()` returning to zero while
        # `live_count` kept its old value made `count()` report rows that no
        # longer exist (caught by `test_world_release_all_releases_registered_tables`).
        this.live_count = 0
