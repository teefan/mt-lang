## Thread-local growable scratch allocator shared with the compiler runtime.
##
## Scratch allocations are bump-allocated from per-thread blocks and reclaimed
## in bulk with `mark` / `reset`. `str + str` and non-escaping direct `f"..."`
## temporaries allocate from this same arena; an engine or frame loop should
## mark before the frame and reset after it.
##
##     import std.mem.scratch as scratch
##
##     let frame = scratch.mark()
##     defer: scratch.reset(frame)
##
## Views and raw pointers allocated here are valid only until the matching
## `reset`. Use `std.mem.heap` or an explicit owning type for storage that
## outlives the frame.

import std.c.scratch as scratch_c

const ptr_uint_max: ptr_uint = ~0

## A position in the current thread's scratch blocks. Save it with `mark` and
## pass it back to `reset` to reclaim every allocation made after it.
public struct Mark:
    block: ptr_uint
    offset: ptr_uint


## Capture the current scratch position for this thread.
public function mark() -> Mark:
    var block: ptr_uint = 0
    var offset: ptr_uint = 0
    unsafe:
        scratch_c.mt_scratch_mark_state(
            ptr[ptr_uint]<-ref_of(block),
            ptr[ptr_uint]<-ref_of(offset),
        )
    return Mark(block = block, offset = offset)


## Reclaim every scratch allocation made after `mark`. Blocks stay allocated
## for reuse; a mark from a released thread scratch is rejected.
public function reset(mark: Mark) -> void:
    scratch_c.mt_scratch_reset(mark.block, mark.offset)


## Release every backing block owned by this thread.
public function release() -> void:
    scratch_c.mt_scratch_release_all()


## Live bytes currently allocated in this thread's scratch arena.
public function used_bytes() -> ptr_uint:
    return scratch_c.mt_scratch_used_bytes()


## Total backing capacity currently retained by this thread's scratch arena.
public function reserved_bytes() -> ptr_uint:
    return scratch_c.mt_scratch_reserved_bytes()


## Allocate `size_bytes` bytes aligned to `alignment` (a power of two).
public function alloc_bytes(size_bytes: ptr_uint, alignment: ptr_uint) -> ptr[void]?:
    if size_bytes == 0:
        return null
    if alignment == 0 or (alignment & (alignment - 1)) != 0:
        return null
    return scratch_c.mt_scratch_alloc(size_bytes, alignment)


## Like `alloc_bytes`, but traps with `fatal` when the allocation fails.
public function must_alloc_bytes(size_bytes: ptr_uint, alignment: ptr_uint) -> ptr[void]:
    if size_bytes == 0:
        fatal(c"scratch.must_alloc_bytes requires size > 0")
    if alignment == 0 or (alignment & (alignment - 1)) != 0:
        fatal(c"scratch.must_alloc_bytes requires a power-of-two alignment")
    let memory = scratch_c.mt_scratch_alloc(size_bytes, alignment) else:
        fatal(c"scratch.must_alloc_bytes out of memory")
    return memory


## Allocate `count` values of `T` from scratch memory.
public function alloc[T](count: ptr_uint) -> ptr[T]?:
    if count == 0:
        return null
    let element_size = ptr_uint<-size_of (T)
    if element_size != 0 and count > ptr_uint_max / element_size:
        return null
    let memory = alloc_bytes(count * element_size, ptr_uint<-align_of (T)) else:
        return null
    return unsafe: ptr[T]<-memory


## Like `alloc`, but traps with `fatal` when the allocation fails.
public function must_alloc[T](count: ptr_uint) -> ptr[T]:
    if count == 0:
        fatal(c"scratch.must_alloc requires count > 0")
    let element_size = ptr_uint<-size_of (T)
    if element_size != 0 and count > ptr_uint_max / element_size:
        fatal(c"scratch.must_alloc size overflow")
    let memory = must_alloc_bytes(count * element_size, ptr_uint<-align_of (T))
    return unsafe: ptr[T]<-memory
