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

`proc` (a capturing procedure, a fat closure value) is no longer assignable to
`fn` (a C function pointer). Non-capturing `fn` values can still lift to a
matching `proc` type. Change callback types that receive closures to `proc`, or
pass a plain function where `fn` is required.

The emitted representation is target-C layout, not a host constant:
`fn` is one pointer (`sizeof=8`, align 8 on 64-bit native; `sizeof=4`, align 4
on wasm32), and `proc` is the four-pointer closure struct
`{ env, invoke, release, retain }` (`sizeof=32`, align 8 on 64-bit native;
`sizeof=16`, align 4 on wasm32). Use `size_of`/`align_of`/`offset_of` or a C
`sizeof`/`_Alignof` fixture rather than hardcoded 8/32 in cross-platform code.
Native 64-bit execution and wasm32 compile+node execution are verified for
the C fixture; wasm32 numbers apply when cross-compiling with
`--platform wasm` and are not inferred from the host.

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

## Scratch mark layout and generated-runtime C ABI

`std.mem.scratch.Mark` now includes a `token: ptr_uint` field, and the emitted
C helpers take it explicitly under versioned names:

```c
void mt_scratch_mark_state_v2(uintptr_t* block_index, uintptr_t* offset,
                              uintptr_t* token);
void mt_scratch_reset_v2(uintptr_t block_index, uintptr_t offset,
                         uintptr_t token);
```

The `_v2` suffix is deliberate: C does not encode argument counts in symbol
names, so keeping the old two-argument names would let a precompiled external
shim or stale runtime object silently link against the three-argument
definition and corrupt memory. With versioned names an old object fails the
link instead. Rebuild external C shims and runtime/cache artifacts against the
updated `std/c/scratch_support.h`; code that reads or writes `Mark` fields or
calls the C helpers directly must carry the token. `scratch.mark()`/
`scratch.reset(mark)` source call sites are unchanged. A mark from before
`scratch.release()`, from another thread, or a forward mark that would advance
the cursor now traps before mutating scratch state.

## Automatic formatting lifetime and normal shutdown

Direct dynamic `f"..."` arguments in simple synchronous statements to a proven
non-retaining ordinary function or borrowed `str as cstr` foreign call now use
a separate compiler-temporary arena that is reclaimed at the end of the
statement. Those views are valid only until the statement completes (for
example through the call), not until the next public `scratch.reset`. Public
scratch is still used for `str + str`, stored/retained views, unknown or
indirect calls, methods/generics, async/proc contexts, lazy `if`/tuple/`and`/
`or` positions, and interface-only callees; keep explicit marks for those.

Normal native `main` return releases the current thread's scratch and
compiler-temporary arenas after user defers; runtime-owned worker threads
release only their own arenas on exit, and wasm/browser builds skip this
cleanup. Explicit `scratch.release()` remains safe and reusable, and abnormal
termination does not run cleanup.

## Async formatted locals and escaping text

Async formatted locals are now owned separately from their current `str` view
when they are proven non-escaping. Overwriting such a local with a literal,
another formatted value, or borrowed input releases the previous allocation
exactly once; aliases, slices, returns, stores, call arguments, captures, and
deferred reads detach the owner without freeing, so existing views stay valid.
No source change is required for this compatible fix.

Option 1 is implemented: keep `str` as a borrowed view and give persistent
text an explicit owner. Escaping formatted locals in both sync and async code
are now rejected at compile time with `error[temp-string-escape]` instead of
conservatively retaining their heap buffers for process lifetime. If an
existing program reports this error, return an owned `std.string.String`, copy
the text into caller-owned `string.String`/`str_buffer` storage, or use
`std.fmt.format(f"...")` and release the owner at the right scope boundary;
never return or store a view of a released owner. The original leak probes
(`sync_slice` and `async_return` in
`test/mt/fixtures/format_escape_leak_probe.mt`) remain intact and now fail the
mandatory compile check. The full comparison of explicit owners,
compiler-propagated ownership, and the migration policy is in
`docs/text-ownership-design.md`.

For persistent text use `std.fmt.format(f"...")`/`std.string.String` with an
explicit `defer: owner.release()`, or caller-owned `string.String`/`str_buffer`
storage; never return or store a view of a released owner. The repository's
definite escape sites are migrated:

```mt
# Caller-owned response text across awaits (std/http/server.mt style).
var header = string.String.create()
defer: header.release()
header.append("HTTP/1.1 ")
header.append(code_text.as_str())
await stream.write_bytes(text.as_byte_span(header.as_str()))

# Borrowed foreign call argument (std/raylib/debug_console.mt style):
# direct f"..." uses the statement-scoped compiler-temporary arena.
rl.draw_text(f"FPS: #{fps}", x, y, size, color)

# Persistent return value: return the owner, release it at the caller.
function format_demo() -> string.String:
    return fmt.format(f"count=#{count} label=#{label}")
```

The same migration converted the compiler's non-loop concatenation sites
(`lsp/debug_ast.mt`, `lsp/hover_docs.mt`, `lsp/navigation.mt`, `sexpr.mt`) and
the example/stress definite returns and globals to explicit owners, static
literal folds, or `fmt.format` results with caller release.

The `temp-string-escape` diagnostic reports the escaping identifier's line,
column, and length. The compiler loader turns the warning-severity diagnostics
into mandatory compile errors, while `mtc lint --select temp-string-escape`
retains the rule (including advisory loop hints) and its `--fix` action folds
pure string-literal concatenations (for example `"a" + "b"` to `"ab"`). Dynamic
escaping format strings are diagnosed rather than auto-rewritten because a
correct rewrite changes the owner/return type. Loop hints can be cleared by
marking/resetting `std.mem.scratch` around the loop or switching to an explicit
owner; the repository's first-party trees are clean of both escapes and loop
hints.

## Incremental split builds and retention summaries

A split unit that calls a direct dynamic formatted-string argument into an
imported function now keys its unit cache on its direct dependencies' source
hashes, because the non-retention proof depends on the callee body even when
the `.mti` interface digest is unchanged. A dependency body edit that changes
only signature-invisible code may therefore rebuild that importer's unit;
unchanged modules without such calls still reuse their cached units. Split
builds also detect a cached root unit whose scratch-runtime surface disagrees
with the lowered program and rebuild from full sources so scratch helpers are
added or removed with the body that needs them; warm and clean builds produce
the same observable behavior in both directions.

## Package lock schema 3 and portable local paths

`package.lock` schema 3 stores local path dependencies relative to the root
manifest and derives stable package instance IDs from those portable paths.
Identical projects in different directories produce identical lockfiles, and a
moved or copied checkout resolves its own local dependency instead of a stale
absolute path. Dependencies explicitly declared with an absolute `path` keep
that absolute identity; git revisions and registry pins are unchanged.

Legacy schema 1/2 lockfiles are rejected with a migration hint because their
absolute records could silently point at another checkout. Regenerate them
from the current manifests with `mtc deps lock <package>` (remote git/registry
pins are preserved from `package.toml`); `--locked`/`--frozen` never rewrite a
lockfile.

## CLI output, watch supervision and templates

`mtc run` reserves stdout for the application byte-for-byte on cold and cached
runs; build chatter and failure diagnostics go to stderr. `mtc watch` compiles
to temporary outputs, watches before launching the first child, streams
supervised output, and supports `--run --restart` to stop/reap the managed
child before starting a rebuilt binary (plain `--run` waits for the previous
child to exit). Default watch outputs and `.mtdbg.json` maps live under
`build/`.

`mtc new NAME [--template app|empty|lib|cli|game2d]`, `mtc new --list
[--json]`, and `mtc init` replace the old single empty scaffold: the default
`app` prints `Hello, Milk Tea!`, `empty` keeps the original return-0 entry, and
`lib`/`cli`/`game2d` provide starter code and tests. Names that normalize to
invalid identifiers or keywords are rejected before touching disk; existing
nonempty targets and colliding files are refused, and failures roll back only
files created by that invocation.
