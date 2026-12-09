# Spec: docs/language-manual.md §3.4b Struct and variant equality

# A built-in vec/mat/quat is a primitive in the type system but a C struct in
# the generated code.  The generated struct-equality helper must compare its
# components; a plain `field != field` is invalid C.

struct Marker:
    at: vec2
    weight: int

struct Orientation:
    heading: quat

struct Basis:
    frame: mat3

function main() -> int:
    let a = Marker(at = vec2(x = 1.0, y = 2.0), weight = 3)
    let b = Marker(at = vec2(x = 1.0, y = 2.0), weight = 3)
    if a != b:
        return 1
    if a == Marker(at = vec2(x = 1.0, y = 2.5), weight = 3):
        return 2
    if a == Marker(at = vec2(x = 1.0, y = 2.0), weight = 4):
        return 3

    let q1 = Orientation(heading = quat(x = 0.0, y = 0.0, z = 0.0, w = 1.0))
    let q2 = Orientation(heading = quat(x = 0.0, y = 0.0, z = 0.0, w = 1.0))
    if q1 != q2:
        return 4
    if q1 == Orientation(heading = quat(x = 0.0, y = 0.0, z = 0.0, w = 2.0)):
        return 5

    let m1 = Basis(frame = mat3(
        col0 = vec3(x = 1.0, y = 0.0, z = 0.0),
        col1 = vec3(x = 0.0, y = 1.0, z = 0.0),
        col2 = vec3(x = 0.0, y = 0.0, z = 1.0)
    ))
    let m2 = Basis(frame = mat3(
        col0 = vec3(x = 1.0, y = 0.0, z = 0.0),
        col1 = vec3(x = 0.0, y = 1.0, z = 0.0),
        col2 = vec3(x = 0.0, y = 0.0, z = 1.0)
    ))
    if m1 != m2:
        return 6
    let scaled = Basis(frame = mat3(
        col0 = vec3(x = 2.0, y = 0.0, z = 0.0),
        col1 = vec3(x = 0.0, y = 1.0, z = 0.0),
        col2 = vec3(x = 0.0, y = 0.0, z = 1.0)
    ))
    if m1 == scaled:
        return 7
    return 0
