## Generational resource handles and slot map.
##
## `Handle[T]` packs `[index:32 | generation:24 | tag:8]` in a 64-bit value.
## `SlotMap[T]` provides O(1) insert/get/set/remove with stale-handle rejection.
## A slot's generation starts at 1 and advances on removal, wrapping past
## 0xFFFFFF back to 1 so a stale handle never becomes valid again.
##
## Pointers returned by `get` point into the map's backing vector and are valid
## only until the next insert/set/remove/clear/release on that map. `SlotMap`
## does not manage the lifetime of `T`'s resources: release them from the value
## returned by `remove`/`at` before dropping it.
##
## Pure module: no SDL3 dependency.

import std.vec as vec

public const HANDLE_INDEX_BITS: ptr_uint = 32
public const HANDLE_GENERATION_BITS: ptr_uint = 24
public const HANDLE_TAG_BITS: ptr_uint = 8
public const MAX_GENERATION: uint = 0xFFFFFFu

const INDEX_MASK: ulong = 0xFFFFFFFF
const GENERATION_MASK: ulong = 0xFFFFFF
const GENERATION_MASK_U32: uint = 0xFFFFFFu
const SLOT_INDEX_LIMIT: ptr_uint = 0xFFFFFFFF

public struct Handle[T]:
    raw: ulong


extending Handle[T]:
    public static function invalid() -> Handle[T]:
        return Handle[T](raw = 0)

    public static function from_parts(index: uint, generation: uint, tag: ubyte = 0) -> Handle[T]:
        let raw = (ulong<-tag << 56) | (ulong<-(generation & GENERATION_MASK_U32) << 32) | ulong<-index
        return Handle[T](raw = raw)

    public function raw_id() -> ulong:
        return this.raw

    public function is_valid() -> bool:
        return this.raw != 0 and this.generation() != 0u

    public function index() -> uint:
        return uint<-(this.raw & INDEX_MASK)

    public function generation() -> uint:
        return uint<-((this.raw >> 32) & GENERATION_MASK)

    public function tag() -> ubyte:
        return ubyte<-(this.raw >> 56)


## Advance a slot generation, skipping 0 on wrap.
function next_generation(current: uint) -> uint:
    var next = current + 1u
    if next > MAX_GENERATION:
        return 1u
    return next

public struct SlotMap[T]:
    items: vec.Vec[T]
    generations: vec.Vec[uint]
    occupied: vec.Vec[bool]
    free_list: vec.Vec[uint]
    tag: ubyte
    live_count: ptr_uint


extending SlotMap[T]:
    public static function create(tag: ubyte = 0) -> SlotMap[T]:
        return SlotMap[T](
            items = vec.Vec[T].create(),
            generations = vec.Vec[uint].create(),
            occupied = vec.Vec[bool].create(),
            free_list = vec.Vec[uint].create(),
            tag = tag,
            live_count = 0,
        )

    public static function with_capacity(capacity: ptr_uint, tag: ubyte = 0) -> SlotMap[T]:
        var result = SlotMap[T].create(tag)
        result.items.reserve(capacity)
        result.generations.reserve(capacity)
        result.occupied.reserve(capacity)
        result.free_list.reserve(capacity)
        return result

    public function len() -> ptr_uint:
        return this.live_count

    public function is_empty() -> bool:
        return this.live_count == 0

    public function slot_count() -> ptr_uint:
        return this.items.len()

    public editable function insert(value: T) -> Handle[T]:
        var slot: ptr_uint = 0
        var generation: uint = 1u
        let reused = this.free_list.pop()
        match reused:
            Option.some as payload:
                slot = ptr_uint<-payload.value
                let generation_ptr = this.generations.get(slot) else:
                    fatal(c"slot_map.insert missing generation slot")
                generation = unsafe: read(generation_ptr)
                if generation == 0u:
                    generation = 1u
                let occupied_ptr = this.occupied.get(slot) else:
                    fatal(c"slot_map.insert missing occupancy slot")
                unsafe: read(occupied_ptr) = true
                let item_ptr = this.items.get(slot) else:
                    fatal(c"slot_map.insert missing item slot")
                unsafe: read(item_ptr) = move_value(value)
            Option.none:
                slot = this.items.len()
                if slot > SLOT_INDEX_LIMIT:
                    fatal(c"slot_map.insert slot index overflow")
                this.items.push(move_value(value))
                this.generations.push(generation)
                this.occupied.push(true)
        this.live_count += 1
        return Handle[T].from_parts(uint<-slot, generation, this.tag)

    public function get(handle: Handle[T]) -> ptr[T]?:
        if handle.raw_id() == 0 or handle.tag() != this.tag:
            return null
        let slot = ptr_uint<-handle.index()
        if slot >= this.items.len():
            return null
        let occupied_ptr = this.occupied.get(slot) else:
            return null
        if not unsafe: read(occupied_ptr):
            return null
        let generation_ptr = this.generations.get(slot) else:
            return null
        if unsafe: read(generation_ptr) != handle.generation():
            return null
        return this.items.get(slot)

    public function at(handle: Handle[T]) -> Option[T]:
        let item_ptr = this.get(handle) else:
            return Option[T].none
        unsafe:
            return Option[T].some(value = read(item_ptr))

    public function contains(handle: Handle[T]) -> bool:
        return this.get(handle) != null

    public editable function set(handle: Handle[T], value: T) -> bool:
        let item_ptr = this.get(handle) else:
            return false
        unsafe:
            read(item_ptr) = move_value(value)
        return true

    public editable function remove(handle: Handle[T]) -> Option[T]:
        let item_ptr = this.get(handle) else:
            return Option[T].none
        let slot = ptr_uint<-handle.index()
        let value = unsafe: read(item_ptr)
        unsafe: read(item_ptr) = zero[T]
        let occupied_ptr = this.occupied.get(slot) else:
            fatal(c"slot_map.remove missing occupancy slot")
        unsafe: read(occupied_ptr) = false
        let generation_ptr = this.generations.get(slot) else:
            fatal(c"slot_map.remove missing generation slot")
        unsafe: read(generation_ptr) = next_generation(handle.generation())
        this.free_list.push(uint<-slot)
        if this.live_count > 0:
            this.live_count -= 1
        return Option[T].some(value = value)

    public editable function clear() -> void:
        this.free_list.clear()
        var slot = this.items.len()
        while slot > 0:
            slot -= 1
            let occupied_ptr = this.occupied.get(slot) else:
                continue
            if unsafe: read(occupied_ptr):
                let item_ptr = this.items.get(slot) else:
                    fatal(c"slot_map.clear missing item slot")
                unsafe: read(item_ptr) = zero[T]
                let generation_ptr = this.generations.get(slot) else:
                    fatal(c"slot_map.clear missing generation slot")
                let current = unsafe: read(generation_ptr)
                unsafe: read(generation_ptr) = next_generation(current)
                unsafe: read(occupied_ptr) = false
            this.free_list.push(uint<-slot)
        this.live_count = 0

    public editable function release() -> void:
        this.items.release()
        this.generations.release()
        this.occupied.release()
        this.free_list.release()
        this.live_count = 0
