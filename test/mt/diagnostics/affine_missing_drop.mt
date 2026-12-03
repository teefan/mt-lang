# expect-error: affine type MissingDrop must declare a no-argument drop()

@[affine]
struct MissingDrop:
    value: int
