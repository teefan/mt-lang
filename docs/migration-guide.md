# Milk Tea Overhaul Migration Guide

This guide records the user-visible changes from the foundation overhaul. Most
programs continue to compile unchanged; the items below are the cases where a
previously accepted source pattern now needs a small update.

## Destructured `let` bindings are immutable

`let (a, b)` and `let Type(a, b)` bindings now follow the same mutability rule
as plain `let` bindings, including editable-method receivers.

```mt
# Before: mutation through a destructured let was accidentally allowed
let (left, right) = pair
left = 1
left.bump()

# After
var (left, right) = pair
left = 1
left.bump()
```

Use `var (a, b) = ...` or `var Type(a, b) = ...` for mutable destructured
bindings. `match ... as name` arm bindings keep their existing mutable
behavior.

## Variant payload patterns participate in exhaustiveness

Payload-struct patterns such as `Entity.player(hp, position):` now count as a
covered variant arm. An incomplete match reports the missing arms as the manual
already required; add the missing arms or a `_:` wildcard.

## Explicit function-pointer and closure types

`proc` (a capturing procedure, 32-byte value) is no longer assignable to `fn`
(an 8-byte C function pointer). Non-capturing `fn` values can still lift to a
matching `proc` type. Change callback types that receive closures to `proc`, or
pass a plain function where `fn` is required.

## `char` does not implicitly accept other string-like values

Assigning `str`, `cstr`, or `bool` to `char` is now a type error; integer
constants in `char` range and explicit `char<-...` casts remain available.

```mt
let c: char = 'a'              # OK
let bad: char = "a" + "b"      # error: expected char
```

## `own[T]` is not implicitly created from a raw C pointer

A foreign pointer parameter no longer converts implicitly to an owning `own[T]`.
Construct ownership explicitly at the boundary (`own[T]<-raw`, `take_owned(...)`,
or a boundary wrapper) so ownership transfer is visible.

## Guards and non-void returns are stricter

- A `let`/`var ... else:` branch must exit control flow (`return`, `break`,
  `continue`, or `fatal`).
- The `else` branch cannot reference the success binding being declared.
- A bare `return` in a function with a non-`void` return type is an error;
  return a value or use `fatal`.
- `break`/`continue` inside `defer` are rejected (defer bodies are not loop
  bodies); restructure the cleanup or perform the jump after cleanup.

## Standard-library behavior fixes

- `Vec.binary_search` and `Vec.binary_search_by` return `Option.none` for an
  empty vector instead of trapping.
- `String.split("")` returns a one-element vector; `String.replace("", x)`
  returns a copy of the original string instead of looping forever.
- `Pool.release()` clears its storage pointer and capacity; a released pool
  returns `None` from `get` and reports zero available objects.
- New convenience helpers: `Bytes.is_empty()`, `asset_pack.Reader.release()`,
  `heap.Region.release()`, `json.Value.release()`, and `toml.Value.release()`.
- `json` conversion failure paths free their temporary array/object boxes;
  `tracking.report()` uses direct format sinks without leaking temporary
  strings.

## Diagnostics and cache notes

- Editable-method errors now name the immutable binding and suggest `var`;
  interface conformance errors print expected and found signatures; compound
  assignment errors include the operator and operand types.
- Lowering errors are written to stderr instead of stdout.
- `.mti` interface cache files are now path-qualified and include compiler
  identity, target platform, and dependency digests/source hashes; stale
  importers are rejected when a dependency's declaration surface changes.
  `mtc cache status` reports unit-source and interface counts as well. Old
  cache entries are ignored automatically; run `mtc cache purge` after
  upgrading if you want to reclaim their disk space.
- `mtc test --mem` applies its address-space cap with `prlimit` directly to the
  test runner; the sandbox no longer shells through `bash -c 'ulimit -v ...'`.
