## Multi-component joins over sparse entity-index component tables.
##
## The caller supplies the entity generation check when needed; these helpers
## only join rows that are present in every table.

import std.component_table as component_table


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
