# expect-error: expects int, got str
import std.vec as vec


function bad() -> void:
    var v = vec.Vec[int].create()
    defer: v.release()
    v.push("wrong")
