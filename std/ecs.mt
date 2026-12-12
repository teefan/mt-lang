## Multi-component queries over sparse entity-index component tables.
##
## Two styles, because games need both:
##
## **Callback joins** (`join`, `join3`) visit every matching row and cannot stop
## early.  They are the right shape for a whole-table pass that must reach the
## end, and their pointers never outlive the callback, so they are safe against
## the resize hazard documented in `std.component_table`.
##
## **Cursor queries** (`Query1`/`Query2`/`Query3`) hand back one row at a time.
## They exist because the three shipped games needed `break` and early exit, and
## a callback cannot express that — so every one of them hand-rolled the
## `next_present` offset loop instead (14 copies across three games).  A cursor
## is that loop, once.
##
##   var q = ecs.Query2[Pos, Vel].create(w.positions, w.velocities)
##   while true:
##       let row = q.next() else:
##           break
##       unsafe: read(row.a).x += read(row.b).dx * dt
##
## `next` skips rows missing any component, so a query reports only complete
## rows.  The caller supplies the entity generation check when it needs one;
## these helpers only join rows present in every table.
##
## **Pointer lifetime.**  `row.a`/`row.b`/`row.c` point into the table's backing
## storage, exactly like `ComponentTable.get`.  A `set` or `remove` on that table
## can grow or move it, so a row pointer must not be held across one.  Collect
## the rows you intend to destroy into a list and apply it after the loop — the
## pattern `projects/arena` already uses for bullet expiry.
import std.component_table as component_table

## One matched row from a single-table query.
public struct Row1[T]:
    index: uint
    a: ptr[T]

## One matched row from a two-table query.
public struct Row2[T, U]:
    index: uint
    a: ptr[T]
    b: ptr[U]

## One matched row from a three-table query.
public struct Row3[T, U, V]:
    index: uint
    a: ptr[T]
    b: ptr[U]
    c: ptr[V]

## A resumable cursor over one table.
public struct Query1[T]:
    table: ptr[component_table.ComponentTable[T]]
    offset: ptr_uint

## A resumable cursor over rows present in both tables.
public struct Query2[T, U]:
    first: ptr[component_table.ComponentTable[T]]
    second: ptr[component_table.ComponentTable[U]]
    offset: ptr_uint

## A resumable cursor over rows present in all three tables.
public struct Query3[T, U, V]:
    first: ptr[component_table.ComponentTable[T]]
    second: ptr[component_table.ComponentTable[U]]
    third: ptr[component_table.ComponentTable[V]]
    offset: ptr_uint


extending Query1[T]:
    public static function create(table: ref[component_table.ComponentTable[T]]) -> Query1[T]:
        return Query1[T](table = ptr_of(table), offset = 0)

    public editable function start() -> void:
        ## Rewind.  A query is reusable, so a per-frame pass needs no new cursor.
        this.offset = 0

    public editable function next() -> Option[Row1[T]]:
        while true:
            let index = unsafe: read(this.table).next_present(this.offset) else:
                return Option[Row1[T]].none
            this.offset = index + 1
            let slot = uint<-index
            let a = unsafe: read(this.table).get(slot) else:
                continue
            return Option[Row1[T]].some(value = Row1[T](index = slot, a = a))
        return Option[Row1[T]].none


extending Query2[T, U]:
    public static function create(
        first: ref[component_table.ComponentTable[T]],
        second: ref[component_table.ComponentTable[U]],
    ) -> Query2[T, U]:
        return Query2[T, U](first = ptr_of(first), second = ptr_of(second), offset = 0)

    public editable function start() -> void:
        this.offset = 0

    public editable function next() -> Option[Row2[T, U]]:
        while true:
            let index = unsafe: read(this.first).next_present(this.offset) else:
                return Option[Row2[T, U]].none
            this.offset = index + 1
            let slot = uint<-index
            let a = unsafe: read(this.first).get(slot) else:
                continue
            let b = unsafe: read(this.second).get(slot) else:
                continue
            return Option[Row2[T, U]].some(value = Row2[T, U](index = slot, a = a, b = b))
        return Option[Row2[T, U]].none


extending Query3[T, U, V]:
    public static function create(
        first: ref[component_table.ComponentTable[T]],
        second: ref[component_table.ComponentTable[U]],
        third: ref[component_table.ComponentTable[V]],
    ) -> Query3[T, U, V]:
        return Query3[T, U, V](first = ptr_of(first), second = ptr_of(second), third = ptr_of(third), offset = 0)

    public editable function start() -> void:
        this.offset = 0

    public editable function next() -> Option[Row3[T, U, V]]:
        while true:
            let index = unsafe: read(this.first).next_present(this.offset) else:
                return Option[Row3[T, U, V]].none
            this.offset = index + 1
            let slot = uint<-index
            let a = unsafe: read(this.first).get(slot) else:
                continue
            let b = unsafe: read(this.second).get(slot) else:
                continue
            let c = unsafe: read(this.third).get(slot) else:
                continue
            return Option[Row3[T, U, V]].some(value = Row3[T, U, V](index = slot, a = a, b = b, c = c))
        return Option[Row3[T, U, V]].none


public function join[T, U](
    left: ref[component_table.ComponentTable[T]],
    right: ref[component_table.ComponentTable[U]],
    visit: fn(index: uint, left_value: ptr[T], right_value: ptr[U]) -> void,
) -> void:
    var offset: ptr_uint = 0
    while true:
        let index = left.next_present(offset) else:
            break
        let left_value = left.get(uint<-index) else:
            offset = index + 1
            continue
        let right_value = right.get(uint<-index) else:
            offset = index + 1
            continue
        visit(uint<-index, left_value, right_value)
        offset = index + 1


public function join3[T, U, V](
    first: ref[component_table.ComponentTable[T]],
    second: ref[component_table.ComponentTable[U]],
    third: ref[component_table.ComponentTable[V]],
    visit: fn(index: uint, first_value: ptr[T], second_value: ptr[U], third_value: ptr[V]) -> void,
) -> void:
    var offset: ptr_uint = 0
    while true:
        let index = first.next_present(offset) else:
            break
        let first_value = first.get(uint<-index) else:
            offset = index + 1
            continue
        let second_value = second.get(uint<-index) else:
            offset = index + 1
            continue
        let third_value = third.get(uint<-index) else:
            offset = index + 1
            continue
        visit(uint<-index, first_value, second_value, third_value)
        offset = index + 1
