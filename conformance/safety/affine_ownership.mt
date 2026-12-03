# Spec: docs/language-manual.md §3.6 Affine Types

import std.box as box
import std.mem.heap as heap
import std.ownership as ownership

var drops: int = 0

@[affine]
struct Item:
    value: int

extending Item:
    public editable function drop() -> void:
        drops += 1

@[affine]
struct Holder:
    item: Item

extending Holder:
    public editable function drop() -> void:
        ownership.drop_fields(this)

function make_owned(value: int) -> own[Item]:
    let slot = heap.must_alloc[Item](1)
    unsafe:
        read(slot) = Item(value = value)
    return slot

function main() -> int:
    if drops != 0:
        return 1
    if drops == 0:
        let item = Item(value = 1)
        if drops != 0:
            return 2
    if drops != 1:
        return 3
    if drops == 1:
        let holder = Holder(item = Item(value = 2))
        if drops != 1:
            return 4
    if drops != 2:
        return 5
    if drops == 2:
        var opt = Option[own[Item]].some(value = make_owned(3))
        opt.drop()
    if drops != 3:
        return 6
    if drops == 3:
        let slot = heap.must_alloc[Item](1)
        unsafe:
            read(slot) = Item(value = 4)
        var boxed = box.alloc(slot)
        boxed.release()
    if drops != 4:
        return 7
    return 0
