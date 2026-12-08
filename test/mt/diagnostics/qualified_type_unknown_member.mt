# expect-error: module inp has no type NoSuchType
## A qualified type name must name something the imported module exports.
##
## Before this diagnostic, `resolve_named` returned `ty_error` for any dotted
## name it could not resolve, without reporting.  The generated C then typed the
## value as `void *`, so:
##
##   - `check` was silent;
##   - the only failure was the C compiler, and it pointed at the *call* site
##     (`incompatible pointer type`), not at the typo;
##   - a plain `build` of a project that never referenced the symbol again
##     compiled fine, because dead-code elimination dropped it first.
##
## This is a local annotation, so the resolution cannot be deferred to a
## function that is never emitted.
import std.input as inp

function main() -> int:
    var slot: ref[inp.NoSuchType]
    let _ = slot
    return 0
