# Text ownership and escaping formatted strings

Status: **Option 1 implemented; mandatory diagnostic and no implicit retention
(released in 0.41.0)**.
Escaping compiler-owned formatted text is now rejected at compile time with
`error[temp-string-escape]`. The compiler no longer retains escaping formatted
locals for process lifetime, persistent text uses explicit owners or caller
storage, and the remaining loop-hint scratch temporaries are cleaned up. The
original leak probes remain intact as diagnostic fixtures and now fail the
mandatory compile check.

## Problem

Plain `str` and dynamic `f"..."` values are borrowed `{data, len}` views. A
root local `let s = f"..."` allocates a heap buffer (`mt_format_str_make`), and
the compiler releases it at scope exit. Before Option 1 was completed, views
that escaped were conservatively retained for process lifetime; this is
documented in §8 of the language manual and kept existing programs from
dangling, but every escaping allocation grew the heap. Option 1 now rejects
those escaping views at compile time instead of retaining them.

Two probes show the categories (running one `MTP_CASE` per process with
`test/mt/fixtures/format_escape_leak_probe.mt`):

```mt
# sync_slice: a saved slice keeps the whole allocation alive
var g_saved_view: str = ""
function save_view(value: str) -> void:
    g_saved_view = value
function make_sync_slice(n: int) -> void:
    let wide = f"sync-#{n}"
    save_view(wide.slice(0, wide.len))

# async_return: the coroutine returns a borrowed view of its heap buffer
async function async_return_format(n: int) -> str:
    let _ = await aio.sleep(0)
    let s = f"async-#{n}"
    return s
```

The reviewed compiler leaked the full allocation in both cases; overwriting a
global only dropped the view, not the heap owner (there was no owner). Under
the final Option 1 implementation both original probes are rejected at compile
time with `error[temp-string-escape]`; their source remains intact in
`test/mt/fixtures/format_escape_leak_probe.mt` as diagnostic fixtures.

## Options against identical examples

### Option 1 (preferred): keep `str` borrowed; diagnose escaping compiler-owned locals and require an explicit owner or caller storage

The compiler keeps the current `str` representation and stops creating
process-lifetime owners silently. An escaping compiler-owned formatted local is
diagnosed; persistent results use an explicit `string.String` owner (or a
`str_buffer[N]`/caller-provided storage when the capacity and lifetime are
known).

Sync slice rewrite using `std.fmt.format`:

```mt
var g_owner: string.String = string.String.create()
var g_view: str = ""

function replace_saved(n: int) -> void:
    g_view = ""
    g_owner.release()                         # release old owner before replacement
    g_owner = fmt.format(f"sync-#{n}")       # heap owner; copies into String
    g_view = g_owner.as_str().slice(0, g_owner.as_str().len)

function clear_saved() -> void:
    g_view = ""                               # drop view before owner release
    g_owner.release()
```

- **Owner / release point:** caller-owned `g_owner`, released explicitly by
  `clear_saved` or before replacement. The compiler inserts no hidden release.
- **Slice lifetime:** `g_view` is valid while `g_owner` is alive and unchanged;
  replacing/releasing `g_owner` after clearing the view is safe. Reading an
  older view is only safe while its owner remains alive; a `String`'s buffer is
  invalidated by `.release()` and mutation growth.
- **Async behavior:** return the owner (`string.String`) across the task
  boundary, not a view of a released owner:

```mt
async function make_owned(n: int) -> string.String:
    let _ = await aio.sleep(0)
    var owner = string.String.create()
    owner.append("async-")
    fmt.append_int(ref_of(owner), n)
    return owner

function read_owned(n: int) -> bool:
    var owner = aio.wait[string.String](make_owned(n))
    let view = owner.as_str()                 # borrowed from owner
    let ok = view.len > 0
    owner.release()                           # caller releases; view dead here
    return ok
```

  For an async function that must write into caller-owned storage, pass a
  `ref[string.String]` or a `str_buffer[N]` owned by the caller; the callee
  copies into it and returns no view.
- **C ABI / cross-module:** unchanged `str = {data, len}` ABI; `string.String`
  is already an ordinary struct value with explicit `.release()`. Cross-module
  functions remain callable with the current ABI; ownership is explicit at the
  boundary. Foreign `str as cstr` calls still borrow for the call duration.
- **Migration cost:** mechanical but type-changing at APIs that persist text:
  replace stable `str` owners with `String`/caller buffers, add `.as_str()`
  at read sites, `defer: owner.release()`, and clear views before release. The
  3 stdlib and 6 compiler/example sites listed below are small; callers of
  functions returning formatted `str` need call-site updates.
- **Failure modes:** forgetting `.release()` leaks (visible under sanitizers);
  releasing while a view is used is a manual use-after-free (same as today's
  explicit `String` contract); `String` growth invalidates borrowed views.
  A compiler diagnostic/migration period is needed if the compiler stops
  retaining implicitly, otherwise existing escaping programs would UAF.

### Option 2: propagate ownership through return values and async frames with compiler-generated cleanup

The compiler treats a root formatted local as owning a hidden allocation and
propagates an owner token alongside `str` on returns, assignments, and async
frame fields; generated cleanup releases at task completion/cancel or scope
exit.

- **Owner / release point:** compiler-owned; released at the end of the
  proven lifetime (task release/cancel for frame fields, return cleanup for
  escaped values if ownership transfers).
- **Slices:** a slice is a view of the buffer; freeing the owner while a slice
  survives is invalid. The compiler must either keep the owner alive until all
  views die (requires alias tracking across locals/fields/casts/FFI) or reject
  escaping slices.
- **Async behavior:** ownership can cross `await` in a frame field, but on task
  completion the caller receives a borrowed `str` while the frame is released
  by `aio.wait`/`task.release`; `take_result` copies the `{data,len}` view and
  then `release` frees the frame. Fixing this needs an ownership-transfer result
  representation (or caller-owned destination) plus cancel/early-return cleanup.
- **Global / field aliases:** a view stored into a module `str`, struct field,
  container, or `ref` outlives the compiler's lexical cleanup; without changing
  those types to owners, the compiler cannot free the original buffer. Aliases
  can survive through `let alias = s`, slices, variant payloads, callback
  captures, and external calls; missing one creates a dangling view.
- **C ABI / cross-module:** returning an owner alongside `str` changes the
  representation or adds hidden out-parameters; C callers receiving the `str`
  cannot run Milk Tea cleanup and would need an explicit release API. `.mti`
  interfaces must carry ownership/escape summaries, and every cross-module
  caller must agree; interface-stubbed bodies cannot be analyzed.
- **Migration cost:** high; representation/ABI and all callers/FFI wrappers
  change; programs using `str` fields/globals need type migration anyway.
- **Failure modes:** conservative false positives leak; false negatives UAF or
  double free (especially branch joins, `defer`, cancellation, async aliases,
  and FFI). Existing code that stores a formatted view in a global while
  expecting process lifetime would become invalid.

### Option 3: preserve current behavior with a targeted diagnostic and an explicit migration period

Keep process-lifetime retention for escaping compiler-owned locals; add a
precise opt-in diagnostic (the existing `temp-string-escape` lint extended
below) and migrate callers to Option 1 over a release. This was the migration
policy; it is superseded by the final mandatory diagnostic below.

- **Owner / release point:** none for escaping compiler-owned buffers (process
  lifetime); explicit `String`/caller storage for migrated code.
- **Slices / async behavior / C ABI:** unchanged from today; all escaping views
  remain valid process-wide, including sync slices and views returned from
  async tasks. No ABI change.
- **Migration cost:** incremental; existing builds keep working, new code can
  adopt explicit owners. The original probes continue to leak.
- **Failure modes:** unbounded process-lifetime heap growth for escaping
  formatted locals in loops, per-request servers, and frame callbacks; the
  diagnostic must be precise enough to find them.

## Inventory of affected uses

Ran the existing opt-in lint (`mtc lint --select temp-string-escape -I .`) over
each tree. The lint reports the first escaping use per local; `loop hint` is a
direct temporary in a loop (compiler-temporary arena or scratch high-water, not
necessarily a heap leak), and `call arg` is an unknown/non-builtin call
argument (the lint does not know retention summaries; inspection below shows
the concrete cases). Counts are warning sites, not runtime bytes.

| Tree | Files | Warnings | Definite escaping/local leaks | Unknown call arguments | Loop hints |
|---|---:|---:|---:|---:|---:|
| Compiler (`projects/mtc/src`) | 6 | 136 | 4 (1 return, 3 field/container/named) | 3 (`debug_ast` helper calls) | 129 (mostly `+` scratch temporaries in AST/lint rendering) |
| Stdlib (`std`) | 2 | 6 | 6 on inspection (3 HTTP response format locals + 3 raylib debug-console format locals; lint reports them as call arguments because `text.as_byte_span(...)`/local-to-`draw_text` are calls) | 6 lint-classified | 0 |
| Examples (`examples`) | 34 | 83 | 5 (4 returns, 1 global) | 0 | 78 (mostly direct f-string arguments to raylib/helpers; direct non-retaining FFI args use the compiler-temporary arena, unknown helpers use scratch) |
| Bundled `projects/tetris` | 0 | 0 | 0 | 0 | 0 |
| Bundled `projects/stress` | 2 | 2 | 1 return | 0 | 1 |
| Bundled `projects/mtop` | 0 | 0 | 0 | 0 | 0 |

Control functions returning an input view or a static literal remain clean:

```mt
function returns_input_view(view: str) -> str:
    return view                 # no temp allocation; valid

function returns_static_literal() -> str:
    return "static-literal"     # static .rodata; valid
```

A function returning `left + right` (two input views) is still a scratch
temporary and is reported. Existing tests pin this control in
`projects/mtc/test/linter_test.mt`.

## Compatible implementation in this milestone

- **Async formatted-local ownership:** a companion owner slot (a frame field for
  CPS async locals and a C local + defer for no-await/plain async blocks) is
  kept distinct from the current `str`. Overwriting a proven-owned local
  releases the old allocation after the RHS evaluates; proven exposure
  (alias/slice/return/global/field/call/capture/deferred escape) detaches the
  owner without freeing, preserving views. Frame release/cancel and block
  defers release the final non-escaping owner. `async_reassign` now leaks zero
  bytes; `sleep_closure` remains zero; `sync_slice` and `async_return` keep
  their documented process-lifetime behavior and leak rates.
- **Owned alternatives:** runnable sync and async alternatives are in
  `test/mt/fixtures/format_escape_leak_probe.mt` (`owned_sync_slice`,
  `owned_async_return`, `owned_async_fmt`) and compile/leak-tested in
  `test/mt/format_text_ownership_test.mt`. They copy into `string.String`,
  move the owner across the async task boundary, read views while the owner is
  alive, release explicitly, and never return a view into a released owner.
  The original probes remain intact for comparison and still leak.
- **Opt-in lint:** `temp-string-escape` now points escaping-local warnings at
  the escaping identifier's line/column/length (and expression statements get
  an expression column). `mtc lint --fix --select temp-string-escape` safely
  folds pure string-literal concatenations (e.g. `"a" + "b"` → `"ab"`) in a
  flagged declaration/global initializer; the rewrite is compile-tested by
  `fix_engine_test.mt` with parse/analysis validation. Dynamic escapes remain
  non-auto-fixable because a correct rewrite requires the ownership/API change
  in Option 1/2; the lint message directs authors to `std.fmt.format` /
  `string.String` / `str_buffer[N]`.

## Option 1 migration implemented

The maintainer accepted Option 1 and the recommended staged migration (start
with the definite-escape sites, keep the migration period until the diagnostic
is mandatory). All definite escape sites in the inventory are migrated:

- **Standard library (6 sites in 2 files).**
  `std/http/server.mt` builds `send_error` and `send_file_response` bodies and
  headers in explicit `string.String` owners with `defer: ...release()`, and
  passes `.as_str()` spans across the awaits. `std/raylib/debug_console.mt`
  passes direct `f"..."` arguments to the borrowed `str as cstr` `rl.draw_text`
  boundary, so the compiler-temporary arena marks/resets them per statement and
  no per-frame heap buffer is created.
- **Compiler (7 non-loop sites in 4 files).** `lsp/hover_docs.mt` and
  `lsp/navigation.mt` fold pure string-literal concatenations into static
  literals. `lsp/debug_ast.mt` builds the `constraint_prefix`, `member_cp`, and
  `scp` prefixes in explicit `string.String` owners released after use.
  `sexpr.mt` owns synthesized `@lifetime` strings in `SexprContext.owners` until
  the dump has rendered and releases them before returning.
- **Examples and bundled stress.** `examples/comptime.mt` folds a global
  literal concatenation; `examples/language_baseline.mt` returns a
  `std.fmt.format(...)` `string.String` from `format_demo` (released by its
  caller) and folds `str_concat_demo` literals;
  `examples/option_and_result_surface.mt` uses `fmt.format` for the mapped
  owned error text and releases it; `examples/string_test.mt` owns its formatted
  comparison text; `projects/stress/src/engine/math.mt` returns an owned
  `string.String` from `format_strings_demo`, released in `main`.
- **Migration-period diagnostics (now resolved):** `mtc lint --select
  temp-string-escape -I .` reported no definite escape warnings in these files
  after the migration; the remaining compiler/examples reports were loop hints
  for scratch-backed `+` temporaries and direct format arguments. Those
  bounded-scratch scopes are cleaned up in the final milestone below. The
  original leak probes remained intact during migration; they now fail the
  mandatory diagnostic.

## Mandatory diagnostic, removed retention, and loop cleanup

The migration period is complete. The final Option 1 implementation keeps the
public `str` layout, syntax, and ABI unchanged while making escaping text
explicit:

- **Mandatory diagnostic:** the loader runs `temp_string_escape.check_source_file`
  after each loaded module's semantic diagnostics (`fresh`, cached, and cyclic
  module paths; `interface_only` modules are skipped). Warning-severity escape
  diagnostics are emitted as `LoadDiagnostic` entries with severity `error`,
  code `temp-string-escape`, and their original line/column/length. Loop hints
  remain advisory in the lint rule and are not compile errors. The linter's
  file walker covers functions, extending methods, module `const`/`var`
  initializers, and `when` declaration branches; its precision fixes recognize
  read-only `str` methods, named arguments to local functions/value methods,
  non-`str` local annotations, safe `reinterpret`/`size_of`/`align_of`/
  `offset_of` specializations, and `scratch.reset`-protected loops (a reset
  lowers the active loop depth for the protected body so nested loops are
  evaluated independently).
- **Implicit retention removed:** lowering no longer runs
  `collect_format_escapes`, keeps no `format_state.escaped` map, and has no
  return-ownership filter (`filter_return_format_cleanups`) or
  `format_owning_target_type` drop rule. `format_escape.mt` now contains only
  async format-local ownership analysis and `is_dynamic_format_init`. Sync
  declarations, assignments, guards, and returns all keep their dynamic-format
  release cleanups; managed async locals transfer ownership to companion owner
  slots (cleared on exposure), while non-managed async format locals use a
  frame field released at task completion/cancel. Accepted programs therefore
  have no compiler-owned formatted allocation hidden for process lifetime;
  legacy escaping programs fail compilation instead of leaking.
- **Loop-hint cleanup:** `mtc lint --select temp-string-escape -I .` is clean
  (0 warnings, including loop hints) over 774 files across `std`,
  `projects/mtc/src`, `examples`, `projects/tetris`, `projects/stress`, and
  `projects/mtop`. `lsp/debug_ast.mt` replaces its 121 scratch `+` loop
  temporaries with per-loop explicit `string.String` prefix buffers and small
  `join_prefix_*` helpers (no compiler-module `std.mem.scratch` dependency);
  `main/pack_cli.mt`, `packages/manager_cli.mt`, and stress
  `engine/compile.mt` use direct owned sinks/returns. Thirty examples across
  35 loops add `scratch.mark()` plus `defer: scratch.reset(mark)` around their
  frame/loop bodies.
- **Tests and conformance:** conformance includes `text_escape_local_return`,
  `text_escape_global_store`, and `text_escape_return_direct` (compile errors
  with code/line/column/message) plus `text_owned_reads_clean` (explicit
  `fmt.format`/`string.String` views read safely); `test/mt` and compiler tests
  now exercise non-escaping sync/async cleanup and explicit-owner views without
  relying on retention. `test/mt/fixtures/format_escape_leak_probe.mt` remains
  intact and is expected to fail mandatory compilation.

## Accepted decision and final outcome

Option 1 is implemented: `str` stays lightweight and borrowed, escaping
compiler-owned formatted locals are mandatory `temp-string-escape` errors, and
persistent text uses explicit `string.String` or caller-owned storage. Do not
adopt Option 2 without an explicit representation for owned text across returns,
globals, and FFI. **Compatibility impact:** programs that previously returned or
stored a view of an escaping `let s = f"..."` buffer and relied on implicit
process-lifetime retention must now return/own a `string.String`, copy into
caller storage, or keep the owner alive while views are used; their
return/storage API changes at call sites. Public `str` layout, syntax, and ABI
are unchanged. Released as mtc 0.41.0 (tag `v0.41.0`); release details are in
`docs/self-host-plan.md` Session 351.
