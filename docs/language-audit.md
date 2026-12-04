# Milk Tea Language Audit

Date: 2026-11-29
Commit: `0d859397` (`release: 0.7.2`)
Scope: `docs/language-design.md`, `docs/language-manual.md`, `projects/mtc`,
`std/`, `examples/`, and the language tests.

This is an implementation-backed audit, not a feature wish list. Each point is
marked:

- **Confirmed** — directly supported by the manual/source/tests/probe.
- **Qualified** — true with an important boundary or exception.
- **Judgment** — an evaluative conclusion, with the evidence stated.

## Verdict

**As a language core, Milk Tea is sufficient for a broad class of systems
software and games.** It is self-hosting, has a substantial standard library,
and has real game/audio/physics/network bindings.

**It is not literally “all features needed” for every kind of software or
game.** The remaining language-level gaps are automatic value-local
lifetimes/affine borrowing, enforced encapsulation defaults, stronger
concurrent-safety guarantees, and platform reach. Explicit `own[T]`/`drop()`
RAII is implemented.
Missing engines, editors, asset stores, console SDKs, and hot-reload state
preservation are ecosystem/tooling gaps, not language primitives.

**The syntax is mostly simple and readable, but it is not “no confusing
syntax.”** The main issues are overlapping surfaces, not a large grammar.

## Evidence summary

Measured at this commit:

```text
projects/mtc/src/mtc:  197 .mt files, 182,063 lines
std:                   194 .mt modules
examples:              313 .mt files
  raylib examples:     219
  SDL3 examples:        34
  Box2D examples:       30
  Box3D examples:       14
test/mt:               114 test files
projects/mtc/test:      23 test files
conformance:            27 cases
```

The self-host contains the compiler, lexer, parser, semantic analyzer, loader,
IR verifier, C backend, LSP, DAP, formatter, linter, package manager, CLI, and
docs server. Feature use is substantial, not ceremonial: for example, a
textual count over `projects/mtc/src/mtc` finds `ref[` 4,033 times, `span[`
1,896 times, `defer` 2,143 times, `unsafe` 7,096 times, and `match` 4,024
times. These are textual counts, not semantic call counts, but they show the
language is used at scale.

Game-facing evidence is not just “the language can print”:

- `std/raylib.mt` is a generated imported-binding surface with windowing,
  drawing, models, audio, input, and asset APIs.
- `std/input.mt`, `std/linear_algebra.mt`, `std/raygui.mt`, `std/sdl3.mt`,
  `std/box2d.mt`, `std/box3d.mt`, `std/miniaudio.mt`, and `std/flecs.mt` cover
  input mapping, math, UI, physics, audio, and ECS.
- `examples/raylib/` contains 219 programs spanning windows, cameras, input,
  audio, models, shaders, rendering, and file loading.
- `examples/box2d/` and `examples/box3d/` contain 44 physics examples.

## Observations and verification

### O1. The language is self-hosting at real scale

**Status: Confirmed.**

`projects/mtc/src/mtc` is 197 `.mt` files and 182,063 lines. The self-host
implements the full compiler pipeline and developer tooling without a second
implementation language.

Evidence:

- File counts: `find projects/mtc/src/mtc -type f -name '*.mt' | wc -l`
  and `find ... | xargs wc -l`.
- Module inventory: `projects/mtc/src/mtc/` contains `lexer/`, `parser/`,
  `semantic/`, `lowering/`, `c_backend/`, `lsp/`, `dap/`, `linter/`,
  `formatter/`, `packages/`, `loader/`, and `bindgen/`.
- The repository's own build contract is the native self-host; there is no
  Ruby host compiler in the active tree.

This is the strongest evidence that the language is expressive enough for
large, low-level, long-lived software.

### O2. Game and systems coverage is broad enough to be credible

**Status: Confirmed, with the ecosystem caveat below.**

The standard library and examples cover the core systems a game needs:
windowing, input, 2D/3D math, sprites/models/shaders, audio, UI, physics, ECS,
assets, files, networking, jobs, and debugging.

Evidence:

- `std/raylib.mt` exposes the raylib API through `foreign function`
  declarations; `std/raygui.mt`, `std/sdl3.mt`, `std/box2d.mt`,
  `std/box3d.mt`, `std/miniaudio.mt`, and `std/flecs.mt` cover the other major
  game-facing surfaces.
- Example counts: 219 raylib, 34 SDL3, 30 Box2D, 14 Box3D.
- `docs/language-design.md` §FFI defines the C interop model that makes these
  bindings possible; `std/raylib.mt` is generated from it.

This does **not** prove a complete game engine or asset pipeline exists. Those
are ecosystem products, not language features.

### O3. The core language has the expected general-purpose mechanisms

**Status: Confirmed.**

The manual defines and the self-host uses:

- static primitive, struct, array, span, pointer, and nullable types;
- variants, enums, flags, unions, opaque handles, and exhaustive `match`;
- generic structs, variants, functions, methods, interfaces, and `dyn`;
- `Result`/`Option`, `let ... else`, and `?` propagation;
- modules, packages, imports, circular imports, and platform variants;
- `async`/`await`, `parallel for`, `parallel:`, `detach`/`gather`, atomics,
  threads, and events;
- C FFI, bindgen, imported foreign declarations, and explicit ABI layout.

Evidence:

- `docs/language-manual.md` §§3–11.
- `docs/language-design.md` §§Type system, Memory model, FFI design.
- Self-host imports: `std.vec` 159 references, `std.string` 145, `std.str`
  136, `std.map` 56, `std.fmt` 51, `std.json` 44, `std.fs` 43.
- Self-host feature usage includes `async function` (35 textual occurrences),
  `detach` (82), `dyn[` (26), `foreign function` (35), `event` (119), and
  `simd[` (13).

### O4. Language destructors and automatic resource cleanup

**Status: Resolved for automatically managed `own[T]`; fields remain manual.**

**At audit time**, cleanup was manual: `defer`, explicit `release`/free calls,
and allocator choice. There was no `drop` or automatic RAII surface.

The current implementation resolves the explicit RAII gap:

- `drop()` is the compiler-recognized hook; `release()` is manual teardown and
  the `own[T]` fallback.
- `own[T]` locals/parameters auto-release, moves null sources, and direct
  `heap.release(own_binding)` is rejected.
- Value elements and fields drop through `drop()`; `std.ownership.drop_fields`
  provides reflective field teardown, and `Vec` plus the standard containers
  implement `drop()` recursively.
- Own fields remain container-owned, and plain value locals still require
  explicit teardown; automatic value-local lifetime management and affine
  borrowing remain open.

Evidence:

- `docs/language-manual.md` §3.6a defines the `drop`/`release` split and
  rejects `destroy()` as a hook; §6.2 defines `own[T]` cleanup and container
  drops.
- `docs/language-design.md` §Explicit allocation describes automatic
  `own[T]` cleanup and the raw-pointer escape.
- `docs/language-manual.md` §12.2 has linter warnings
  `owning-release-leak` and `owning-release-double`; these remain hints for
  explicitly managed values.

The remaining lifetime gap is automatic value-local cleanup and borrow
checking, not the absence of RAII hooks.

### O5. Encapsulation was weak: private fields are now enforced

**Status: Resolved in session 262.**

Top-level declarations and methods already had export visibility (`public` or
module-local). Struct and union fields now also support explicit `private`:
private fields are emitted only in the declaring module's analysis, never in
the imported `ModuleBinding`, so imported construction and member access
cannot reach them. Default field visibility remains public for source
compatibility. `private` is contextual and can still be used as a field name
with `private: T`.

### O6. `ref[T]` is safe but deliberately non-escaping

**Status: Confirmed.**

`ref[T]` is a non-null, writable alias to one live object. It cannot be stored,
returned, nested in containers, captured by `proc`, or used in raw external
declarations. That prevents dangling references, but limits library design.

Evidence:

- `docs/language-manual.md` §3.3 (lines 284–294) and §13.4.
- `docs/language-design.md` §Pointers and references (lines 927–939).
- The manual explicitly states that `ref` is not a general ownership/borrowing
  solution: references are non-escaping and cannot be returned.

This is a real tradeoff, not a bug. It means intrusive structures and
long-lived borrowed views generally use `ptr[T]`, `own[T]`, or a handle index
instead.

### O7. There is no user-defined operator overloading

**Status: Confirmed.**

The design explicitly excludes it. Built-in numeric vectors, matrices, and
SIMD values have operators, but a user-defined type cannot define arithmetic
operators of its own.

Evidence:

- `docs/language-design.md` §Non-goals, line 26: “No operator overloading
  beyond the built-in operators.”
- `docs/language-manual.md` §5.3–5.4 lists built-in operators only; no operator
  declaration form exists.
- `docs/language-manual.md` §6.1 defines native `vecN`, `matN`, and `quat`
  operators.

For game code this is mostly fine because the built-in vector/matrix/quaternion
types cover common math. It is a limit for fixed-point, color, fixed-size
decimal, or custom engine math types.

### O8. Concurrency is expressive but not a complete safety model

**Status: Qualified.**

Milk Tea has real structured concurrency, but not a `Send`/`Sync`-style
type-level model. The compiler rejects some unsafe captures; raw pointers,
shared globals, and manually shared state can still race.

Evidence:

- `docs/language-manual.md` §4.3a–c defines `parallel for`, `parallel:`, and
  `detach`/`gather`, including `ref[T]` capture rejection and single-writer
  checks.
- `docs/language-design.md` §Concurrency (lines 483–505) says there is no
  hidden thread pool and captures are checked, but the checks are source-level.
- `docs/language-manual.md` §6.2 limits `atomic[T]` to primitive integers and
  `bool`.
- No `Send`/`Sync` marker types exist in the language manual, keyword list, or
  compiler source; concurrency safety is not encoded in the type system.

This is workable for disciplined game/engine code and for the self-host's
worker use, but it is not memory-safe concurrency by construction.

### O9. Interfaces are deliberately narrow

**Status: Confirmed.**

Interfaces are nominal method-set contracts. They cannot have default
implementations, async methods, or methods with their own type parameters.
Bare interface names are not storage types; runtime polymorphism requires
`dyn[Interface]`.

Evidence:

- `docs/language-design.md` §Interfaces (lines 291–364).
- `docs/language-manual.md` §3.5 and §13.1.
- `docs/language-manual.md` §6.2 defines `dyn[Interface]` as the explicit
  fat-pointer runtime form.

This keeps dispatch explicit and avoids a second object model. It also means
interfaces are less useful as a general abstraction tool than traits/type
classes in larger languages.

### O10. Platform reach is limited

**Status: Confirmed for first-class platform variants; Qualified for the C
backend.**

Source platform suffixes and build targets are Linux, Windows, and WASM. There
is no first-class macOS, mobile, or console target in the resolver or release
tooling. The release archive is Linux x86_64.

Evidence:

- `projects/mtc/src/mtc/loader/path_resolver.mt:19–54` defines exactly
  `linux`, `windows`, and `wasm` suffixes.
- `docs/build-guide.md` §§platform/variants lists the same three.
- `README.md` installation instructions name a Linux x86_64 archive.
- `docs/language-manual.md` §3.4 notes that `packed`/`align` currently use
  GNU-style attributes and `cl.exe` is not supported; Clang/MinGW are the
  Windows path.

The C backend could be extended to other targets, but that is not the current
language/toolchain contract.

### O11. Text is UTF-8 but byte-indexed

**Status: Confirmed.**

`str` is a UTF-8 string view, but `s[i]` reads a byte and slices use byte
offsets; the language checks UTF-8 boundaries on slices, not grapheme
boundaries. This is efficient and explicit, but internationalized UI/text code
needs care.

Evidence:

- `docs/language-manual.md` §8 (lines 1341–1345): `s[i]` reads the byte at
  `i` as `ubyte`; `s[start..stop]` uses byte offsets and checks UTF-8
  code-unit boundaries.
- `docs/language-design.md` §Primitive types (lines 547–553) states that every
  `str` must be valid UTF-8 and that indexing is byte-oriented.
- `docs/language-design.md` §Composite types (line 603) repeats the UTF-8
  boundary rule.

This is a reasonable systems-language choice, but “simple text handling” for
non-ASCII UI is not automatic.

### O12. `?` has one meaning after the `try` migration

**Status: Confirmed in the original audit; resolved in session 224.**

`T?` remains nullable; propagation is now `try expr`. The original audit found
the two meanings sharing the same punctuation.

Evidence:

- The original manual defined postfix `expr?`; `T?` was separately defined as
  nullability.
- The source now uses `try expr` for propagation and `T?` only for nullability.
- The parser, formatter, completion list, docs, examples, and tests were
  migrated in session 224.

The previous documentation claim that arbitrary matching-arm variants worked
with `?` was false; only `Option`/`Result` are accepted. That claim was removed.

### O13. Compile-time conditional surfaces overlap

**Status: Confirmed.**

`when`, `inline for`, and
`const function` all participate in compile-time evaluation or branch
elimination. There are meaningful differences, but the user has several
related forms to choose from.

Evidence:

- `docs/language-manual.md` §4.7 (`when`), §4.8 (`inline for`), and §3.7a (`const function`).
- `docs/language-design.md` §Generics (lines 722–758) cites the same
  compile-time surface.
- The keyword list contains both `when` and `inline`.

A smaller language would have one compile-time conditional plus one
constant-evaluation function form, not four adjacent branch-elimination
spellings.

### O14. There are two documented method placements

**Status: Resolved in session 260.**

`extending` is the only method placement. Inline method declarations inside
struct bodies are a parse error, and the `prefer-inline-methods` lint/fix rule
was removed.

### O15. Text, memory, initialization, and concurrency surfaces are broad

**Status: Confirmed.**

Each surface is justified individually, but together they create a large
learning surface:

- **Text:** `str`, `cstr`, `str_buffer[N]`, `std.string.String`,
  `array[char, N]`, `span[char]`.
- **Memory:** `ref[T]`, `own[T]`, `ptr[T]`, `const_ptr[T]`, `span[T]`,
  `dyn[I]`, and nullable pointer forms.
- **Initialization/absence:** `zero[T]`, `default[T]`, `Type()`, `null`,
  `Option[T]`, `Result[T, E]`.
- **Concurrency:** `async`/`await`, `parallel for`, `parallel:`,
  `detach`/`gather`, `std.jobs`, events, atomics, mutexes/conditions.

Evidence:

- Text: `docs/language-design.md` “One job, one canonical surface” lines 67–75;
  manual §8.
- Memory: design lines 913–968; manual §6.2.
- Initialization: design lines 187–191; manual §7.
- Concurrency: manual §4.3a–c, §10, §11; `std/jobs.mt`, `std/async.mt`,
  `std/sync.mt`.

This is the opposite failure mode from “too many features”: the grammar is
small, but the number of named surfaces is large.

### O16. The cast syntax is unusual

**Status: Resolved — keep `T<-expr`.**

The target-first spelling is intentional: the type appears where a declared type
would, and the left arrow reads as "turn this value into `T`." History:
`cast[T](expr)` was the original call-like form; `T<-expr` was added as a
shorthand (`32fc1c02`) and became canonical (`b9a72de0`). It was kept because
nested casts remain compact and because `as` is already used for match
bindings and foreign boundaries. No migration is planned.

### O17. The design and manual disagreed on line continuation and tabs

**Status: Confirmed; fixed in this pass.**

The design previously said operator-led continuation is supported, while the
manual says a physical line beginning with an operator is a hard error. The
design examples also used tabs, while the manual and lexer reject tabs.

Evidence of the prior conflict:

- The old `docs/language-design.md` line 143 said “Operator-led continuation
  is supported.”
- `docs/language-manual.md` lines 88–96: starting a new physical line with an
  operator is a hard error; continue by ending the previous line with the
  operator.
- The old design example used tab indentation.
- `docs/language-manual.md` line 63: tabs are rejected.
- Probe: a file with a tab indentation fails with
  `error[lex/error]: tabs are not allowed; use 4 spaces for indentation`.

Fix applied: the design now says “Trailing-operator continuation is
supported,” and its examples use spaces. This is a documentation fix; the
manual was authoritative, as `README.md` states.

### O18. There is no language-level hot reload or runtime reflection

**Status: Qualified.**

`mtc watch` rebuilds on source changes and can run the rebuilt binary, but it
does not preserve live game state or hot-swap code. Reflection builtins are
compile-time (field/member/attribute handles), not a runtime type system.

Evidence:

- `README.md` line 1317: `mtc watch` polls source files, re-parses/re-analyzes,
  forks a build child, and `--run` executes the rebuilt binary after a
  successful build. This is rebuild-and-restart, not live state migration.
- `projects/mtc/src/mtc/main/watch_cli.mt` implements file snapshot/diff
  polling.
- `docs/language-manual.md` §7.0 is titled “Compile-time reflection builtins”;
  the API is `fields_of`, `members_of`, `attributes_of`, `field_of`, etc.
- The design's non-goals exclude a general macro system, but `emit` and the
  compile-time surface provide bounded code generation.

These are tooling/ecosystem boundaries rather than core language omissions.

### O19. “All features needed for all software/games” is not true

**Status: Judgment.**

The language has the general-purpose mechanisms needed for a large class of
systems and game code, and the self-host proves that. It does not have every
capability that every software/game project needs.

The remaining gaps are:

- automatic value-local lifetime management and affine/borrow checking
  (explicit `own[T]`/`drop()` RAII is implemented);
- enforced encapsulation and visibility;
- type-level concurrency safety;
- operator overloading for user math types;
- first-class macOS/mobile/console targets;
- engine/editor/asset pipeline/console SDKs (ecosystem, explicitly outside
  the “language only” question).

The first four are language/semantics questions. The last three are tooling,
platform, or ecosystem questions.

### O20. “No confusing syntax” is not achieved

**Status: Judgment.**

The broad syntax is calm and readable, but the overlapping surfaces above
create avoidable ambiguity. The strongest examples are:

1. `?` meaning both nullable and propagation.
2. `when` is the single compile-time branch selection form; `inline match` and `inline if` were removed in sessions 232–234.
3. `extending` is the only method placement; inline struct methods were removed in session 260.
4. `<-` casts versus `->` returns and `as` patterns/boundaries; `<-` is the documented cast-into-type form.
5. four text categories and six pointer-like memory forms.
6. `private` fields are enforced; default field visibility stays public.

This does not make Milk Tea hard to read. It makes it harder to learn than the
design document claims.

### O21. `?` propagation was not checked against the enclosing return type

**Status: Confirmed defect; fixed in this pass.**

The manual requires `expr?` to return `Option[_]` or `Result[_, E]` from an
enclosing function with a compatible result type. Before the fix, the checker
accepted an incompatible enclosing return type and the C backend emitted
invalid C.

Evidence of the prior defect:

- Manual rule: `docs/language-manual.md` §3.2 (lines 265–272): “the enclosing
  function or proc must return a compatible type — `Option[_]` or
  `Result[_, E]` with the same error type `E`.”
- The parser represents `expr?` as an ordinary unary operator:
  `projects/mtc/src/mtc/parser/expressions.mt:346`.
- A probe with `function main() -> int: let b = fallible()?` returned
  `mtc check` success (`rc=0`).
- Building the same probe failed in the generated C, which contained a return
  of a `Result` initializer from an `int32_t` function:
  `error: field name not in record or union initializer` /
  `int32_t_kind_failure undeclared`.
- The valid shape — a non-`main` function returning
  `Result[int, int]`, with `main` handling it through `else:` — checks and
  builds successfully. (`main` itself cannot return `Result`; the entrypoint
  must return `int` or `void`.)

Fix applied: the analyzer records the enclosing function/method/proc return
type in `Context.current_return_type`, and `infer_unary` checks both the
wrapper kind and the `Result` error type. New compile-fail fixtures:

- `test/mt/diagnostics/propagate_incompatible_return.mt`
- `test/mt/diagnostics/propagate_error_mismatch.mt`

The `mtc test test/mt` suite now reports **114 test files, 0 failed** (including the move-only regression).

### O22. `?` inside `defer` was accepted despite the documented restriction

**Status: Confirmed; fixed in this pass.**

The manual says `expr?` is not allowed inside `defer`. The checker previously
accepted it; this pass adds `Context.inside_defer_block`, set from `CheckFlags`
for every body check, and rejects `?` there. Nested procs created inside a
`defer` still reset the flag, so their own bodies can legally use `?`.

Evidence:

- Manual rule: `docs/language-manual.md` §3.2, “`expr?` is not allowed inside
  `defer` blocks.”
- Before the fix, a probe with `defer: let value = fallible()?` checked
  successfully.
- After the fix it reports
  `propagation is not allowed inside a defer block`.
- A nested `proc() -> Result[int, int]` created inside the same defer still
  checks successfully, confirming the new callable boundary.
- Fixture: `test/mt/diagnostics/propagate_in_defer.mt`.

## What is genuinely strong

- The C FFI story is excellent for a young language. Raw `external` files,
  `foreign function` declarations, boundary projections, `out`/`inout`,
  `consuming`, bindgen, and layout controls are a coherent system.
- Data-oriented design is not just rhetoric: value structs, arrays, spans,
  SoA, SIMD, arenas, pools, and explicit allocation are all first-class or
  standard-library-supported.
- The generated C is intended to be inspectable; the self-host's C backend and
  tests enforce that direction.
- The language avoids the biggest game-language footguns: hidden GC pauses,
  hidden allocation in ordinary values, implicit truthiness, and hidden
  dispatch. `dyn` and captured `proc` environments are explicit exceptions.
- Structured concurrency is visible in source. `parallel for`, `parallel:`,
  and `detach`/`gather` are comprehensible and compile to real OS threads.
- The self-host and 219 raylib examples are much stronger evidence than a
  feature table.

## Recommended priorities

If the goal is “simple, readable, game-capable language,” I would prioritize:

1. **Keep the `?` regressions green.** The checker now rejects an incompatible
   failure return, a mismatched Result error type, and use inside `defer`;
   retain those compile-fail fixtures. This was a soundness bug, not a style
   issue.
2. **Finish value-local lifetimes.** Explicit RAII (`drop()`, automatic
   `own[T]` release, container drops) is implemented; what remains is automatic
   cleanup for ordinary value locals plus affine ownership and a borrow
   checker. `defer` is still required for non-`own` value locals.
3. **Decide whether visibility is advisory or enforced.** Add `private` and
   enforce exported fields/methods, or document plainly that all exported
   data is open.
4. **Keep `?` for nullability only.** The `try expr` migration is complete;
   do not reintroduce postfix propagation.
5. **Collapse compile-time conditionals.** `when` is now the only compile-time branch form; `const function` remains the constant-evaluation primitive.
6. **Pick one canonical method placement.** Keep the other as editor-only
   sugar or delete it.
7. **Review `<-`.** Decision: keep `T<-expr`; it is target-first, compact for
   nested casts, and keeps `as` for match/boundary roles.
8. **Reduce the named surface count before adding features.** The language is
   already expressive; its main risk is accumulating parallel spellings.
9. **Add platform targets deliberately.** macOS/mobile/console are not language
   semantics, but they determine whether “games” means indie desktop/web or a
   broader production target.

## Bottom line

Milk Tea is **already a real language for real games and systems software**.
The self-host, standard library, and example corpus support that conclusion.

It is **not “all features”** in the absolute sense, and it is **not free of
confusing syntax**. Its core is strong; its next round should be subtraction
and lifetime completion, not more surface area.

## Post-audit implementation

### Session 223 — move-only `own[T]`

The first ownership slice landed: direct `own[T]` locals/parameters/returns and
`own` call arguments are move-only, and using a moved binding is a semantic
error. Borrowing through `ptr[T]`/`const_ptr[T]` remains legal. Automatic scope
release and user-defined drop hooks are still pending; `heap.release` remains
explicit. Tests: `own_test.mt`, `own_use_after_move.mt`, and
`own_argument_move.mt`; automatic cleanup and release hooks are covered by the session-226 lifetime tests. The `?` syntax replacement is now complete: `try expr` is the only propagation form.

### Session 224 — `try` propagation and seed transition

The postfix `expr?` spelling was removed. `try expr` is now the only
propagation form, while `T?` remains nullability. The parser/formatter/
completion/docs/examples/tests were migrated, and the try-aware compiler was
used to refresh the bootstrap seed so the old seed is no longer required to
parse the tree.

### Session 226 — automatic `own[T]` scope release and release hooks

Plain own locals and own parameters now auto-release when the pointee is primitive or a
concrete type with a no-argument `release()` hook. The generated cleanup runs
the hook and then frees through `std.mem.heap.release_bytes`; moves null the
source, so cleanup cannot double-free a transferred value. Own fields remain
container-owned, and plain structs without a `release()` hook remain manual.

### Session 228 — guard and `try` lifetime completion

A nullable guard's hidden storage and a `try` success binding from a fresh call
now receive the same automatic cleanup as plain own locals. The cleanup is
suppressed when the value is transferred to a raw field, avoiding the
double-free case that requires a source null at the transfer.

### Session 230 — generic own release hooks

Concrete generic pointees such as `own[GenericDrop[int]]` now resolve and emit
their monomorphized `release()` method before freeing. Generic containers now
drop their live `own[T]` elements through `drop_element`; value-typed elements
remain the container’s responsibility.

### Session 232 — remove `inline match`

The overlapping `inline match` statement form was removed. Its examples now
use `when`; `inline for` remained at that point. Parser, AST,
lowering, formatter, LSP, and documentation paths were removed, and the
compile-time surface is one branch form smaller.

### Session 234 — remove `inline if`

`when` is now the only compile-time branch form. `inline if` was migrated to
`when` with `true`/`false` arms across std, examples, stress fixtures, and
parser tests. Inline loops remain.

### Session 236 — own binding cleanup

Destructured own elements (including `_` discards) and fresh match-expression
locals now get automatic scope cleanup. Provenance stays conservative: only
fresh calls/specializations/null and fresh aggregate literals own their
elements; borrowed identifiers, member reads, and casts remain manual.

### Session 238 — remove `inline while`

The `inline while` form was removed. `while` with a single-line body is now
ordinary runtime syntax again; the previous shared `is_inline` flag had made
it compile-time unrolling. `inline for` remains the only compile-time loop.

### Session 240 — conditional own cleanup

Fresh branches of a conditional initializer now participate in automatic
`own[T]` cleanup; a conditional with any borrowed branch stays manual.

### Session 242 — match-arm own transfer

Unguarded synchronous variant struct patterns transfer own fields into their
bindings, null the source payload field, and release at arm exit. Pattern
fields now carry real payload types, fixing move tracking. Guarded patterns,
whole-payload aliases, async arms, and recursive fields remain manual.

### Session 244 — guarded and aliased match-arm transfer

All pattern guards are evaluated before any arm field moves, enabling transfer
for guarded arms without moving on a failed guard. Field patterns with
`as payload` null the alias field as well as the source. Async arms, recursive
fields, and alias-only arms remain manual.

### Session 246 — discard match-arm own fields

`_` fields in synchronous variant patterns now transfer and release own values
through a hidden cleanup local. Async arms, recursive fields, and alias-only
arms remain manual.

### Session 248 — whole-payload match-arm ownership

Synchronous `as payload` aliases with own fields now own and release them at
arm exit; the source fields are nulled, and moving an own field out of the
alias is rejected. Async arms and recursive fields remain manual.

### Session 250 — async match-arm ownership

Async match arms without awaits now transfer and release own fields. CPS/await
arms and recursive fields remain manual.

### Session 252 — CPS match-arm ownership

Async named-field match arms transfer through CPS/await lowering, using
frame-backed payload references and frame-field cleanup. Async `_` discards,
async alias-only arms, and recursive fields remain manual.

### Session 254 — async discard match-arm ownership

Async `_` discards now use frame-backed hidden cleanup locals and release after
awaits. Async alias-only arms and recursive fields remain manual.

### Session 256 — async alias match-arm ownership

CPS/await whole-payload aliases are frame-backed and own their own fields,
releasing after awaits. Recursive fields remain manual.

### Session 258 — recursive own match-arm fields

Recursive own payload fields transfer and release through the normal path;
non-own recursive payload fields remain manual.

### Session 260 — `extending` is the only method placement

Inline struct-body methods were removed and are now a parse error. Existing
uses were migrated; `prefer-inline-methods` lint/fix support was deleted.

### Session 262 — private fields and methods

Private fields are filtered out of every imported `ModuleBinding`, so imported
construction and member access reject them while same-module access works.
Private methods and top-level declarations accept the explicit `private`
spelling; default field visibility remains public.

### Session 266 — generic own element hooks

`Vec`, `Deque`, `RingBuffer`, and `Box` now release live `own[T]` elements
through a compiler `drop_element(ptr[T])` intrinsic before freeing backing
storage. `move_value(value)` marks container store sites as ownership transfers
so generic own parameters are not cleaned twice. Value-typed elements remain
the container’s responsibility. `test/mt` 115/0, self-host 23/0, examples
311/311.

### Session 268 — explicit drop hook

Added an opt-in `drop()` destructor hook. Owned values prefer `drop()` then
fall back to `release()`; container value elements are auto-dropped only when
they declare `drop()`. Existing `release()`-based value types and manual
container loops are unchanged. Copyable value locals without `own` remain
manual. A prototype that made `String` opt in was reverted: compiler code
shallow-copies `Vec[String]` elements, so container auto-drop freed live
copies and broke LSP outline results.

### Session 268 — explicit move-out storage release

Added `Vec.release_storage()`: it frees the vector's backing allocation without
dropping live elements, for transfers where elements are shallow-copied into
another owner. The LSP symbol outline uses it for field/method child transfer.
This is the ownership primitive the reverted `String.drop()` adoption needed.

### Session 269 — String adopts the drop hook

`String` implements `drop()`, so owning containers release `Vec[String]`
elements automatically. All manual `Vec[String]` element loops in the compiler,
FS, tar, HTTP, OAuth scopes, asset packs, and tests were removed or reduced to
`vec.release()`. The LSP symbol-child transfer uses `Vec.release_storage()` so
shallow-copied elements are not dropped by the source container. Full suites,
examples, LSP conformance, and recorded oracles pass.

### Session 270 — HttpHeader adopts the drop hook

`HttpHeader` now implements `drop()`; request and response header vectors
release their elements through the container instead of explicit loops.
`test/mt` 115/0, self-host 23/0, LSP 38/38.

### Session 271 — QueryParam adopts the drop hook

`url.QueryParam` implements `drop()`; `release_params` now delegates to
`vec.release()`, so parsed query vectors drop their elements through the
container. `test/mt` 115/0, self-host 23/0, LSP 38/38.

### Session 272 — destruction-hook rule

Documented the three names: `drop()` is the compiler-recognized RAII hook,
`release()` is the manual teardown hook and `own[T]` fallback, and `destroy()`
has no compiler meaning (foreign names and explicit callbacks only). Added
`drop()` to `bytes.Bytes` and `http.Header`; response/header vectors now drop
elements through the container. `test/mt` 115/0, self-host 23/0, LSP 38/38.

### Session 273 — CLI match ownership fix

`OptionMatch` adopts `drop()` and `Match.release()` now delegates both
`options` and `positionals` to their vectors. The old explicit loops
double-freed `Vec[String]` positionals after String adopted drop. Added a
regression test with a non-empty option and positional set. `test/mt` 115/0,
self-host 23/0, LSP 38/38.

### Session 274 — SocketAddress adopts the drop hook

`net.SocketAddress` implements `drop()`, and `release_socket_addresses` now
delegates to `vec.release()`. Resolved-address vectors drop their sockaddr
storage through the container. `test/mt` 115/0, self-host 23/0, LSP 38/38.

### Session 275 — lobby ownership fix

`LobbyInfo`, `LobbyEvent`, and `PlayerSlot` implement `drop()`. Lobby
host/client release now delegates event deques and slot vectors instead of
manually releasing elements. `LobbyInfo.release` no longer double-frees its
`Vec[String]` player names. `test/mt` 115/0, self-host 23/0, LSP 38/38.

### Session 276 — discovery and punch result drops

`net.discovery.ServerInfo`, `net.punch.Candidate`, and `net.punch.PunchResult`
implement `drop()`. Releasing a discovery result vector now frees each server
address and game name; punch result vectors and owned results do the same.
`test/mt` 115/0, self-host 23/0, LSP 38/38.

### Session 277 — JSON/TOML entry drops

`json.Entry` and `toml.Entry` implement `drop()`; their object-release
methods now delegate to `entries.release()`. Recursive `Value` auto-drop stays
disabled because `Value` is still returned as a shallow copy by `at`/`get`
APIs and requires a separate clone-vs-borrow audit. `test/mt` 115/0,
self-host 23/0, LSP 38/38.

### Session 279 — recursive JSON/TOML value drops

`json.Value` and `toml.Value` implement recursive `drop()`. Array release
delegates `values` to the vector; TOML `Object`, `Table`, `ArrayTable`, and
`Document` release through their containers. `Value.at`/`Array.at` remain
borrowed-style shallow copies, documented as non-owning. `test/mt` 115/0,
self-host 23/0, examples 311/311, LSP 38/38.

### Session 280 — private variant-arm payload fields

Variant arm fields accept `private`/`public`. The binder omits private payload
fields from imported arm payloads; lowering omits them from imported arm member
tables; and an unknown field on a payload binding is now diagnosed instead of
silently returning the error type. Local access remains clean. `test/mt` 115/0,
self-host 23/0, examples 311/311, LSP 38/38.

### Session 281 — move-out storage for Deque and RingBuffer

`Deque.release_storage()` and `RingBuffer.release_storage()` mirror the Vec
primitive: free backing storage without dropping transferred elements. Added
drop-hook transfer tests for both containers. `test/mt` 115/0, self-host 23/0.

### Session 282 — free nested JSON/TOML allocations

`release_value` and `Value.drop` now free the heap `Array`/`Object` allocation
after releasing its contents, closing the nested-value allocation leak. Shallow
`at()` copies remain borrowed and must not be released. `test/mt` 115/0,
self-host 23/0, LSP 38/38.

### Session 283 — JSON/TOML deep clone

Added `json.clone_value`, `toml.clone_value`, and object/array `clone()`
methods for independently owned deep copies. This gives callers a safe
alternative to the borrowed `at()` shallow copies. Added JSON round-trip and
TOML object-clone ownership tests. `test/mt` 116 files / 0 failed, self-host
23/0, LSP 38/38.

### Session 284 — Box move-out

`Box.take()` moves the boxed value out, frees the box allocation without
dropping the value, and transfers responsibility to the caller. Added a
drop-hook transfer test. `test/mt` 116 files / 0 failed, self-host 23/0.

### Session 285 — owned at() copies

`json.Object.at`, `json.Array.at`, and `toml.ArrayTable.at` now return deep
clones; callers release them. `get` remains the borrowed-pointer API. Added
JSON object/array tests that release the original before rendering the clone.
`test/mt` 116 files / 0 failed, self-host 23/0, LSP 38/38.

### Session 286 — String deep clone

`String.clone()` returns an independently owned deep copy, so a user can
snapshot a borrowed or owned `String` without sharing storage. Added a test
that releases the original before reading the clone. `test/mt` 116/0,
self-host 23/0, LSP 38/38.

### Session 288 — TOML document cloning

`Table.clone`, `ArrayTable.clone`, and `Document.clone` produce independent
recursive copies. Added a full-document test that releases the original before
reading the clone. `test/mt` 116 files / 0 failed, self-host 23/0, LSP 38/38.

### Session 289 — map remove key ownership

`Map.remove` now drops the owned stored key (via `drop_element`) before
returning the value; `Set.remove` inherits the fix. `remove_entry` still
transfers the key and value to the caller. `Map.clear`/`release` still leave
key/value cleanup to callers pending a full container-ownership migration.
Added a string-key removal test. `test/mt` 116/0, self-host 23/0, LSP 38/38.

### Session 290 — owned map release

Added `Map.clear_owned()`/`release_owned()`, which drop every stored key and
value through `drop_element` before freeing nodes, and `Set.release_owned()`
delegating to the map. Existing `clear`/`release` keep caller-managed
semantics. Added a string-key/value release test. `test/mt` 116/0, self-host
23/0, LSP 38/38.

### Session 291 — owned release for linked/ordered maps

`LinkedMap` and `OrderedMap` gain `clear_owned`/`release_owned`; their sets
gain `release_owned`. Ordered teardown drops each node's key/value through
`drop_element`; plain clear/release remain caller-managed. `test/mt` 116/0,
self-host 23/0, LSP 38/38.

### Session 292 — owned release for map-backed wrappers

`Counter`, `MultiSet`, and `LruCache` gain `release_owned`, delegating to the
underlying linked map so stored keys/values drop through ownership hooks.
`test/mt` 116/0, self-host 23/0, LSP 38/38.

### Session 293 — owned map set

Added `Map/LinkedMap/OrderedMap.set_owned` and `Set.insert_owned`: on a
duplicate key these drop the incoming key through its ownership hook, while
plain `set`/`insert` retain caller-retained-key semantics on replacement.
Added a duplicate-key test. `test/mt` 116/0, self-host 23/0, LSP 38/38.

### Session 294 — owned get-or-insert

Added `Map/LinkedMap/OrderedMap.get_or_insert_owned`: when the key already
exists it drops both incoming key and value and returns the stored value
pointer; on insert it uses `set_owned`. Added a duplicate-key test.
`test/mt` 116/0, self-host 23/0, LSP 38/38.

### Session 295 — LSP cache owned teardown

Added `drop()` to `ParseCacheEntry`, `AnalysisCacheEntry`,
`DiagnosticCacheEntry`, `TextCacheEntry`, and `SemanticTokenCacheEntry`. The
corresponding cache release helpers now use `Map.release_owned`, dropping map
keys and entry fields through ownership hooks instead of manual loops.
`test/mt` 116/0, self-host 23/0, LSP 38/38.

### Session 296 — definition index owned teardown

`SymbolEntry` and `DocumentIndex` implement `drop()`. The definition index
releases its document map and warm-seen map with `release_owned`; vector-valued
candidate/name maps stay explicit because `Vec` has no drop hook. LSP 38/38,
`test/mt` 116/0, self-host 23/0.

### Session 297 — reference index owned maps

The LSP reference index releases its content-hash and stamp maps with
`release_owned`, dropping String keys instead of leaking them. Values are
primitive stamps. LSP 38/38, `test/mt` 116/0, self-host 23/0.

### Session 298 — module cache owned teardown

`ModuleCacheEntry` implements `drop()` for immediate final teardown: module
strings, regions, import paths, dependency versions and analysis/binding nodes.
`release_module_cache` uses `Map.release_owned`; eviction keeps the
quarantine/retirement path. LSP 38/38, `test/mt` 116/0, self-host 23/0.

### Session 299 — workspace map owned teardown

Workspace `open_docs` and `document_contexts` maps use `release_owned`.
Closing a document now releases the removed String value as well as the key.
LSP 38/38, `test/mt` 116/0, self-host 23/0.

### Session 300 — reference index owned-key updates

Reference index stamp and hash maps use `set_owned`, so replacing an existing
entry drops the fresh duplicate key. Other cache set sites remove stale entries
first and do not need owned replacement. LSP 38/38, `test/mt` 116/0.

### Session 301 — declaration-name set owned teardown

The temporary `Map[String, bool]` declaration-name set in the definition index
uses `release_owned`, dropping its keys on the local teardown path. LSP 38/38,
`test/mt` 116/0, self-host 23/0.

### Session 302 — definition-index URI lists

Added a drop-capable `UriList` for candidate and names-by-URI map values. The
definition index now releases documents, candidates, names-by-URI, warm order,
and warm-seen through owned teardown; only the per-document token map keeps a
manual Vec loop. LSP 38/38, `test/mt` 116/0, self-host 23/0.

### Session 303 — definition token lists

Added a drop-capable `TokenList` for the definition index's per-name token
vectors. `DocumentIndex.drop` now releases tokens, names, and symbols through
owned teardown. LSP 38/38, `test/mt` 116/0, self-host 23/0.

### Session 304 — DAP breakpoint map owned teardown

Added drop-capable `BreakpointList` and `Breakpoint.drop`. The DAP
source-breakpoint map uses `release_owned`; replacing a source releases the
previous list through the hook. DAP smoke, LSP 38/38, `test/mt` 116/0.

### Session 305 — single-entry cache drops

`TokenCacheEntry` and `BindingCacheEntry` implement `drop()`; replacement and
teardown paths share the hook. LSP 38/38, `test/mt` 116/0, self-host 23/0.

### Session 306 — DAP session vector ownership

Added `FunctionBreakpoint.drop`; DAP session release delegates program args,
function breakpoints, and temporary directories to their vectors. Removed the
per-entry String release in `cleanup_tmp_dirs` to avoid double-dropping now that
`Vec.clear` drops String elements. DAP smoke, LSP 38/38, `test/mt` 116/0.

### Session 307 — Bytes deep clone

`Bytes.clone()` returns an independently owned copy via `Bytes.copy`. Added a
test that releases the source before reading the clone. `test/mt` 116/0,
self-host 23/0, LSP 38/38.

### Session 308 — document version entries

`DocumentVersionEntry` implements drop(); the workspace releases version
entries through the vector instead of a manual loop. LSP 38/38, `test/mt`
116/0, self-host 23/0.

### Session 311 — fs.Entries deep clone

`fs.Entries` gains `clone()`, deep-copying its owned String names on both Linux
and Windows. Added a temporary-directory test that releases the original before
consulting the clone. `test/mt` 117/0, self-host 23/0, LSP/DAP green.

### Session 312 — fs.Entries drop hook

`fs.Entries` implements `drop()` on Linux and Windows, so an owning container
releases entry names through the vector. Added a vector-held entries test.
`test/mt` 117/0, self-host 23/0, LSP/DAP green.

### Session 313 — field-wise destruction

`fields_of` now selects the declaring analysis/module and qualifies field types
against it, fixing imported field types and same-named structs across modules.
`std.ownership.drop_fields` walks fields and invokes `drop_element`; JSON/TOML
entries, net/http/oauth errors and net result structs adopt it. `test/mt` 117/0,
self-host 23/0, DAP/LSP green.

### Session 314 — adopt reflective destruction in HTTP/OAuth/lobby structs

HTTP Request/Response/Header, OAuth2 Config, LobbyInfo, LobbyEvent, and
PlayerSlot now delegate field cleanup to `ownership.drop_fields`; container
fields (headers, scopes, player names) stay explicit. `test/mt` 117/0,
self-host 23/0, LSP/DAP green.

### Session 315 — arena and pool drop hooks

`mem.arena.Arena` and `mem.pool.Pool` implement `drop()`, delegating to their
release paths, so owning containers release allocators through the container.
Added vector-held arena/pool tests. `test/mt` 117/0, self-host 23/0.

### Session 316 — stack and object-pool drop hooks

`mem.stack.Stack` and `std.pool.Pool` implement `drop()`, delegating to their
release paths; container-owned wrappers release storage automatically. Added
vector-held tests. `test/mt` 117/0, self-host 23/0, LSP/DAP green.

### Session 317 — datagram/token/error drop hooks

`UdpDatagram`, OAuth2 `Tokens` and `PkcePair`, and the JSON/TOML/net/http/
OAuth error structs implement `drop()`, delegating to their release paths so
owning containers can release them. `test/mt` 117/0, self-host 23/0, LSP/DAP
green.

### Session 318 — remaining owning value drop hooks

HTTP server/client Request/Response, OAuth2 Config, and LobbyHost/LobbyClient
implement `drop()`, delegating to their existing release paths. `test/mt`
117/0, self-host 23/0, LSP/DAP green.

### Session 319 — OS resource drop hooks

TCP listener/stream, UDP socket, filesystem errors, and process handles/
results implement `drop()`, delegating to their release paths. `test/mt`
117/0, self-host 23/0, LSP/DAP green.

### Session 320 — synchronization, thread, TLS and terminal drop hooks

Mutex, Condition, Semaphore, AtomicUint, Thread, TLS Stream, Terminal and their
error structs implement drop, delegating to release paths. `test/mt` 117/0,
self-host 23/0, LSP/DAP green.

### Session 321 — generic value drop hooks

Option and Result implement drop, and drop_element now instantiates generic
value drops (drop only; release remains the own[T] fallback). This fixes
Vec[Option[String]]/Vec[Result[...]] leaks without auto-releasing nested
containers or pointer elements. OAuth Tokens uses drop_fields. Valgrind
reports no leaks. `test/mt` 117/0 (433 tests), self-host 23/0, LSP/DAP green.

### Session 322 — Box and Cookie recursive drops

Box[T] implements drop; Cookie uses drop_fields, so optional cookie strings
release recursively. Added a Vec[Box[String]] regression test; valgrind
reports no leaks. `test/mt` 117/0 (434 tests), self-host 23/0, LSP/DAP green.

### Session 323 — leaf value drop hooks

Added drop delegates for remaining leaf-owned values and errors: binary
Writer/Error, process CaptureResult, tar ParsedEntry/Error, HTTP parsed
URL/response head, and the base64/crypto/gzip/jobs/cli/mailbox/net/TLS
error types. Containers keep explicit teardown. `test/mt` 117/0 (434 tests),
self-host 23/0, LSP/DAP green.

### Session 324 — nested generic and JSON/TOML aggregate drops

Added nested Box/Option drop tests (valgrind clean). JSON Object/Array and
TOML Array/Table/ArrayTable/Document implement drop. `test/mt` 117/0
(435 tests), self-host 23/0, LSP/DAP green.

### Session 325 — sanitizer leak fixes

LeakSanitizer found two real leaks: String.append never released its growth
copy buffer, and JSON/TOML object lookups allocated temporary closures.
String.append now releases the buffer; lookups use allocation-free loops.
Fixed the own-to-raw test to release through its raw owner. ASAN clean for
own, option/result, JSON, TOML, arena, pool and stack tests. `test/mt`
117/0 (435 tests), self-host 23/0.

### Session 326 — container sanitizer fixes

Fixed real leaks in Vec.append_span (growth copy buffer) and
Deque.shrink_to_fit (old backing storage). Cleaned test-owned allocations in
map/heap/region/vector/binary tests. ASAN is clean for vec, deque, ring,
queue, stack, priority queue, binary heap, map/set families, string/bytes,
binary, heap and region suites. `test/mt` 117/0 (435 tests), self-host 23/0.

### Session 327 — full ASAN audit and random UB

Full `mtc test test/mt --sanitize` found a real shift-by-32 UB in
Rng.next_uint; the rotation count now masks the complement. Cleaned
fs temporary-root and serialize failure-payload test leaks. ASAN is clean
for container, map/set, string/bytes, heap/region, fs, URI, serialize,
async/sync, and runtime suites; format-buffer leaks remain.
`test/mt` 117/0 (435 tests), self-host 23/0.

### Session 328 — Vec drop hook and nested owner migration

Vec implements drop (release), so Vec fields and Vec[Vec[...]] owners now
tear down recursively. Migrated module-loader dependency paths, spatial
grid cells, HTTP headers, OAuth scopes and lobby player names off duplicate
manual releases. Full ASAN remains clean except the known format-buffer
tests. `test/mt` 117/0 (435 tests), self-host 23/0.

### Session 329 — sequence container drop hooks

Deque, RingBuffer, Queue, Stack, PriorityQueue, BinaryHeap, Bitset,
SparseSet and SpatialGrid implement drop. Their owning tests are ASAN
clean. `test/mt` 117/0 (435 tests), self-host 23/0, LSP/DAP green.

### Session 330 — map/set drop hooks

Map, Set, LinkedMap, OrderedMap, LinkedSet, OrderedSet, Counter, MultiSet
and LruCache implement drop via release_owned, so nested owning containers
drop keys and values. Their ASAN suites are clean. `test/mt` 117/0
(436 tests), self-host 23/0, LSP/DAP green.

### Session 331 — generic container drop hooks

Behavior-tree nodes/trees, blackboards, command history/recording, FSM state
machines, GOAP/HTN plans and planners, graphs, input maps, interners and
utility actions/selectors implement drop via release. Their ASAN suites are
clean. `test/mt` 117/0 (436 tests), self-host 23/0, LSP/DAP green.

### Session 332 — network/async drop hooks

Added drop hooks for async mailboxes, job pools, curl responses and the
networking message/session/owner types (RPC errors, channel messages,
manager events, mux/session connections, packet streams/listeners).
`test/mt` 117/0 (436 tests), self-host 23/0, LSP/DAP green; net/async ASAN
suites clean.

### Session 333 — CLI match and tracker drop hooks

CLI Match and mem.tracking Tracker implement drop. Their ASAN suites are
clean. `test/mt` 117/0 (436 tests), self-host 23/0.

### Session 334 — format-local escape cleanup

Dynamic format-string locals now keep their release as a scope defer when the
borrowed view is provably non-escaping. A lowering prepass follows aliases and
marks returns, field/global stores, user-call arguments, proc captures, and
async bodies as escaping; escaped buffers are retained so views cannot dangle.
Full `test/mt --sanitize` is clean. `test/mt` 117/0 (436 tests), self-host
23/0, LSP/DAP green.

### Session 335 — remaining resource drop hooks

UdpSocket, OAuth PkcePair, process PreparedCommand, raylib PackedMusic,
curl HttpError and the packet/punch errors implement drop via release.
The remaining public release-only std wrappers are closed. `test/mt` 117/0
(436 tests), self-host 23/0, net ASAN clean.

### Session 336 — sanitizer gate

Added the `sanitize_mt` tier-2 gate, running `test/mt` under ASAN/LSan with
parallel jobs. The gate is selected for std, test and codegen changes and is
green at 117 files / 0 failed. `test/mt` 117/0 (436 tests), self-host 23/0.

### Session 337 — affine type foundation

Added the opt-in `@[affine]` struct attribute, affine-type tracking in the
analysis, and the required no-argument `drop()` validation. Reflection sees
the attribute; invalid targets and missing hooks have compile-fail coverage.
Automatic affine locals/move lowering remains the next slice.
`test/mt` 120/0 (437 tests), self-host 23/0.

### Session 338 — affine value locals and moves

Implemented the first affine lowering slice: affine locals/params/returns
auto-drop through guarded moved flags; whole-value reads move; `ref_of`/
`ptr_of` borrow. Added drop-count tests for locals, moves, returns, parameters
and borrows plus a use-after-move fixture. Full ASAN is clean.
`test/mt` 121/0 (442 tests), self-host 23/0.

### Session 339 — affine assignment

Assigning an affine local now drops the old value (unless moved), stores the
new value, and resets the cleanup guard. Full ASAN is clean.
`test/mt` 121/0 (443 tests), self-host 23/0.

### Session 340 — affine boundary enforcement

Affine fields, async affine locals and value-receiver affine methods are
rejected with diagnostics. Assignment remains supported; containers are still
follow-up. `test/mt` 124/0 (443 tests), self-host 23/0.

### Session 341 — affine async/proc boundaries

Reject affine async parameters/returns, affine proc locals and captures.
Add compile-fail coverage. `test/mt` 128/0 (443 tests), self-host 23/0.

### Session 342 — affine container boundaries

Reject affine values nested in arrays, containers, tuples, nullable values and
Option/Result. Affine storage in those forms is now a compile error.
`test/mt` 130/0 (443 tests), self-host 23/0.

### Session 343 — imported affine metadata

Export `affine_types` through `ModuleBinding`; analysis and lowering resolve
imported affine structs, so moves and auto-drop work across modules.
`test/mt` 130/0 (443 tests), self-host 23/0.

### Session 344 — affine fields

Affine fields are allowed inside affine owners; the owner's `drop()` uses
`drop_fields`. Reading affine fields as values is rejected. Non-affine owners
and container storage remain errors. `test/mt` 131/0 (444 tests), self-host
23/0.

### Session 345 — owned affine container pattern

Documented and tested `Vec[own[Affine]]`: the collection owns pointers and
releases affine elements on release. Direct value storage in containers remains
rejected. `test/mt` 131/0 (445 tests), self-host 23/0.

### Session 346 — generic method own moves

Own arguments passed to unresolved generic instance-method parameters now
move (Vec.push(own_local)); module-qualified functions such as own_to_ptr keep
their manual-escape semantics. Added a Vec[own[Affine]] local-move regression.
`test/mt` 131/0 (445 tests), self-host 23/0.

### Session 347 — native consuming parameters

`consuming` on native parameters now transfers own arguments at the call site.
`box.alloc` is annotated consuming; `Box[own[Affine]]` no longer double-frees.
Added a drop-count regression. `test/mt` 131/0 (447 tests), self-host 23/0.

### Session 348 — Option/Result own affine elements

std.option and std.result import std.mem.heap so drop_element can lower own
cleanup. Added Option[own[Affine]] and Result[own[Affine], E] drop coverage.
The CLI parity gate now normalizes emscripten's randomized temp directory.
`test/mt` 131/0 (448 tests), self-host 23/0.

### Session 349 — affine conformance case

Added conformance/safety/affine_ownership.mt covering local auto-drop, affine
fields with drop_fields, Option[own[Affine]], and Box.alloc consuming
ownership. Conformance 27/27.

### Session 350 — Option.take and receiver assignment

Added Option.take() -> T, moving a present payload out and leaving none.
Fixed whole-value assignment to a pointer-lowered `this` binding to write
through the receiver. Covers Option[own[Affine]] move-out without double drop.
`test/mt` 131/0 (450 tests), self-host 23/0.

### Session 351 — direct affine Option

Option[Affine] is affine: construction, returns, auto-drop, is_some/is_none,
and take are supported. match, else guards, and copying accessors are
rejected. Result[Affine, E] remains rejected. `test/mt` 133/0 (453 tests),
conformance 27/27. The test runner now reports parse-error files instead of
silently skipping them.

### Session 352 — affine Option fields and parameters

Option[Affine] works as an affine field (drop_fields) and parameter. Added
coverage. `test/mt` 133/0 (455 tests), conformance 27/27.

### Session 353 — first std affine adopter

std.mem.tracking.Tracker is @[affine]; its read-only methods are editable and
tests rely on scope cleanup instead of defer release. `test/mt` 133/0
(455 tests), self-host 23/0, conformance 27/27.

### Session 354 — release 0.21.0

Released 0.21.0 (`3,840,361 B`, sha256 `7a85866c…`); refreshed seed
`c5af4de9…`; release smoke and full gates green.

### Session 355 — OAuth2 Config affine

std.oauth2.Config is @[affine]; build_authorization_url consumes it, while
exchange_code/refresh_access_token borrow ref[Config]. Added URL coverage.
`test/mt` 134/0 (456 tests), self-host 23/0, conformance 27/27.

### Session 356 — AffineResult

Added std.result.AffineResult[T, E]: affine success/failure storage with a
taken state, take_success/take_error, and drop_fields cleanup. Tested with
affine success and error payloads. `test/mt` 134/0 (459 tests), self-host
23/0, conformance 27/27.

### Session 357 — direct affine Vec

Vec[Affine] is affine: push/insert/pop/remove/get and auto-release work;
copying accessors (at/as_span/append_span/sort/search) are rejected. Added
push/pop, auto-release, and at-rejection coverage. `test/mt` 135/0
(461 tests), self-host 23/0, conformance 27/27.

### Session 358 — affine Deque/RingBuffer

Deque[Affine]/RingBuffer[Affine] auto-release and expose move-out APIs;
copying at accessors are rejected. RingBuffer overwrite now drops the
displaced element; Deque rotate uses Option.take. `test/mt` 137/0
(463 tests), self-host 23/0, conformance 27/27.

### Session 359 — affine Queue/Stack

Queue[Affine]/Stack[Affine] auto-release and support enqueue/dequeue and
push/pop; iter bindings are rejected. `test/mt` 137/0 (465 tests),
self-host 23/0, conformance 27/27.

### Session 360 — affine heaps

BinaryHeap[Affine]/PriorityQueue[Affine] auto-release and support
push/pop or enqueue/dequeue with peek borrows. `test/mt` 137/0 (467 tests),
self-host 23/0, conformance 27/27.

### Session 361 — direct affine Map and generic cleanup

Map[copyable K, Affine V] supports set/remove and borrowed get; copying
accessors and iterators are rejected. Fixed generic affine cleanup: lowering
now recognizes conditional container affinity, generic drops use
monomorphized methods, move_value marks affine returns, and Vec.swap marks
its temporary moved. `test/mt` 139/0 (469 tests), self-host 23/0,
conformance 27/27.

### Session 362 — affine linked/ordered maps

LinkedMap/OrderedMap support affine values with set/remove and borrowed get.
Lookup helpers now borrow their container, and both modules import std.hash
so integer/primitive keys hash by value. Added set/remove and at-rejection
coverage. `test/mt` 141/0 (471 tests), self-host 23/0, conformance 27/27.

### Session 363 — affine SparseSet

SparseSet[Affine] supports insert_owned/remove and borrowed get. drop_element
on a local pointer now marks its affine moved flag, allowing duplicate-insert
cleanup without double drops. `test/mt` 142/0 (473 tests), self-host 23/0,
conformance 27/27.

### Session 364 — affine Set

Set[Affine] supports insert_owned/remove_ref/contains_ref/get_ref with
borrowed key lookup and value-based hash/equal. Map lookup keys are now
borrowed, eliminating stray key drops. `test/mt` 143/0 (475 tests),
self-host 23/0, conformance 27/27.

### Session 365 — affine linked/ordered sets

LinkedSet/OrderedSet support affine keys with inserted-owned and borrowed
lookup/removal. OrderedSet deletion now drops removed values and moves
successor values without double drops. `test/mt` 145/0 (479 tests),
self-host 23/0, conformance 27/27.

### Session 366 — affine Counter/MultiSet

Counter/MultiSet support affine keys through add_owned/increment_owned and
borrowed count_ref/contains_ref/removal. Fixed new-key forwarding and
MultiSet move forwarding. `test/mt` 146/0 (481 tests), self-host 23/0,
conformance 27/27.

### Session 367 — affine LruCache

LruCache[K, Affine] moves values through get/set and drops replaced/evicted/
removed values. Container with_capacity constructors mark their local result
moved, fixing dangling affine returns. `test/mt` 147/0 (483 tests),
self-host 23/0, conformance 27/27.

### Session 368 — affine Blackboard

Blackboard[Affine] supports set_owned/take/get_ref and owned clear/release;
overwrites and removals drop replaced values. `test/mt` 148/0 (485 tests),
self-host 23/0, conformance 27/27.

### Session 369 — release 0.22.0

Released 0.22.0 (`3,857,786 B`, sha256 `e124fe42…`); seed
`294b6730…`; release smoke and full gates green.

### Session 370 — IR teardown in compiler tests

The test harness and lowering-test helper now release lowered IR programs;
compile-fail probes release the IR before returning. Local lowering-test
string bindings were renamed so the canonical `mtc.ir as ir` alias does not
shadow String.release. `test/mt`
148/0 (485 tests), self-host 23/0, conformance 27/27.

### Session 371 — affine TOML Document

Document is affine; parse returns AffineResult[Document, ParseError] and
render borrows. Package manifest, lock, editor, and loader callers use
take_success/take_error and rely on scope cleanup. `test/mt` 148/0
(485 tests), self-host 23/0, conformance 27/27.

### Session 372 — affine PkcePair and AffineResult

OAuth2 PkcePair is affine; generate_pkce returns AffineResult[PkcePair, Error]
and callers take the pair. Added PKCE coverage. `test/mt` 148/0
(486 tests), self-host 23/0, conformance 27/27.

### Session 373 — async affine locals

Affine locals now live in async frame fields with hidden moved flags.
Normal scope cleanup and frame release/cancel cleanup share the flags, so
moves and cancellation cannot double-drop. Async affine params/returns remain
rejected. `test/mt` 147/0 (488 tests), self-host 23/0, conformance 27/27.

### Session 374 — async affine parameters

Async frame parameters carry hidden moved flags and are dropped by frame
release/cancel unless moved. Added parameter move/cleanup coverage. Async
affine returns remain rejected. `test/mt` 146/0 (489 tests), self-host 23/0,
conformance 27/27.

### Session 375 — async affine returns

Async frames store affine results with result-taken flags; take_result marks
the transfer and release drops an untaken result. Await consumption is
covered. `test/mt` 145/0 (490 tests), self-host 23/0, conformance 27/27.

### Session 376 — affine OAuth2 Tokens

Tokens is affine; exchange/refresh and token parsing return
AffineResult[Tokens, Error]. Error stays non-affine to avoid same-name
module collisions but is owned by AffineResult through its drop hook.
Added generate_state coverage. `test/mt` 145/0 (491 tests), self-host 23/0,
conformance 27/27.

### Session 377 — affine cli.Match

Match is affine; cli.parse returns AffineResult[Match, Error]. CLI tests
and mtop use take_success and borrowed helpers. `test/mt` 145/0 (491 tests),
self-host 23/0, conformance 27/27.

### Session 378 — release 0.23.0

Released 0.23.0 (`3,861,559 B`, sha256 `9bd7d5da…`); seed `a88709d6…`;
release smoke and full gates green.
