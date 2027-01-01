# M7 Behavioral Contracts - Design Review

Status: **design review only; no implementation.**  This document records the
M7 language design review required before any compiler-enforced behavioral
contracts are implemented.  It targets released **0.49.0** (`e66b608c`,
`v0.49.0`) and builds on the facts and service contracts shipped through M6.
Approval of this document is required before M7 implementation begins; nothing
in this tree implements `no_heap`, `pure`, or `no_escape`.  This review adds no
parser, compiler, runtime, CLI, golden, seed, version, or release change.

## 0. Recommendation

1. **Implement `no_heap` first, and only `no_heap`.**  The M6 allocation facts
   are the closest existing foundation; `pure` lacks a general side-effect
   model and `no_escape` lacks a sound lifetime/borrow analysis (sections 2.3,
   2.4, and 4.4).
2. **Propose `@[no_heap]` as a built-in declaration attribute** with no
   arguments, initially on body-bearing functions and methods.  Reserve the
   contract names; reject user declarations that claim them.  `pure` and
   `no_escape` are separate future approvals.
3. **Make `no_heap` fail closed.**  Unknown/unclassified calls, dynamic
   dispatch, callbacks, foreign calls, missing lowered instances, unverified
   interface bodies, unrecognized IR, and incomplete proof coverage are
   refusals, never implicit passes.  The internal proof is not truncated by
   report limits; report limits affect output only.
4. **Fix the M6 allocation facts before relying on them.**  M6 currently
   silently ignores unclassified `mt_*` runtime calls; a read-only probe showed
   `std.sync.create_atomic_uint` reported `complete:true`, `may_allocate:false`
   while `mt_atomic_uint_create` calls `malloc`.  This is a concrete
   false-negative in the shared allocation view and must be closed for both M7
   and truthful `mtc explain allocations` output.
5. **Keep enforcement in one lowered program.**  Attribute shape/target
   validation belongs in semantic loading; effect proof belongs in the lowering
   layer over the already-lowered IR and the existing snapshot/query facts.  Do
   not add a second analyzer, persistent daemon, network dependency, or
   contract-driven codegen/optimization.

The maintainer decisions are collected in section 10.  Implementation must not
start until they are approved or explicitly revised.

## 1. Scope and Baseline

The M7 roadmap (`/home/teefan/Downloads/mt-goals.md`, section 6) lists three
illustrative candidates:

| Contract | Illustrative purpose | Review recommendation |
|---|---|---|
| `no_heap` | Prevent heap allocation along supported execution paths | **First contract; approve design and staged slices.** |
| `pure` | Restrict observable side effects | **Defer.** No general effect model exists; needs its own design approval. |
| `no_escape` | Prevent references escaping their permitted lifetime | **Defer.** Existing ownership facts are descriptive, not a lifetime proof; needs prerequisites and its own design approval. |

The roadmap's `@[no_heap]` spelling is illustrative, not approved syntax.  This
review recommends keeping that spelling and making the restriction explicit
before implementation.

Relevant released contracts and sources:

- `docs/compiler-services.md` section 8 (`mtc.explain.v1`) defines the four M6
  explanation topics, completeness flags, coverage gaps and report bounds.
- `projects/mtc/src/mtc/query/explain_types.mt`,
  `explain_alloc.mt`, `explain_own.mt`, `explain_dispatch.mt` and
  `explain_lowering.mt` implement those topics.
- `projects/mtc/src/mtc/query/refs.mt` and `symbols.mt` build the shared query
  call/value edges used by dispatch and allocation paths.
- `projects/mtc/src/mtc/semantic/analyzer.mt`,
  `projects/mtc/src/mtc/lowering/format_retention.mt`,
  `format_escape.mt` and `format_temp_scope.mt` supply the ownership,
  retention, and temporary-lifetime facts that exist today.
- `projects/mtc/src/mtc/parser/parser.mt`, `inspect/attributes.mt`, and the
  semantic attribute checks define the current attribute surface.
- `projects/mtc/src/mtc/c_backend/*.mt`, `std/c/*.h` and
  `projects/mtc/src/mtc/lowering/*.mt` define the emitted allocation surfaces.

All observation below used temporary fixtures outside the repository with the
installed `mtc 0.49.0` in a sandboxed invocation (`timeout` plus a virtual
memory limit).  No project or source file was modified for the probes.

## 2. Fact Audit: What 0.49.0 Actually Proves

### 2.1 M6 explanation topics

The M6 service is a projection over one checked snapshot and the real lowering
driver.  There is no second analyzer, no daemon, and no project execution.

| Topic | What it reports | What its `complete` flag means | Can it be a contract proof as-is? |
|---|---|---|---|
| `allocations` | Direct lowered allocation primitives, allocation kind (`heap`, `scratch`, `compiler-temp`), transitive paths through query call edges into lowered callee IR, and summary `may_allocate`/`allocation_kinds` | No reported unresolved call, unclassified callee, unknown IR call, truncation, depth-limit or direct-limit gap | **No.** It has concrete false negatives (2.2), report bounds, and no contract fixed-point policy. |
| `ownership` | Syntactic parameter/local roles, AST-collected moves, transfers, implicit borrows, returned identifier views/values | Only that the report has no destructuring/row-limit gaps; `escapes.can_reference_outlive_owner` is hardcoded `false` | **No.** It is an explanatory projection of partial analyzer bookkeeping, not an escape proof (2.3). |
| `dispatch` | Every call/method_call query edge from the requested symbol, with mode, mechanism, certainty, callee and source range | No `unknown` calls, no gap truncation, no call-limit truncation | **No.** Dynamic calls are reported as `dynamic` and can still leave `complete:true`; static/proven includes external bodyless symbols (2.4). |
| `lowering` | Bounded textual lowered IR instances matched to the symbol | No omission/truncation | It shows evidence only; it is not an analysis result. |

The shared limits are deliberately report limits: 64 allocation paths, depth
8, 64 direct sites, 24 unknown entries and 24 gaps; 256 dispatch calls; 128
ownership rows.  M6 correctly marks incomplete when those limits truncate the
reported view, but a contract proof must not use a truncated traversal as
evidence that an effect is absent.  A proof over the complete finite call graph
must be separate from a bounded explanation rendering.

### 2.2 Allocation lowering facts and concrete gaps

The allocation view (`projects/mtc/src/mtc/query/explain_alloc.mt`) classifies
direct IR calls with `classify_alloc_helper` and walks lowered expressions and
statements.  It recognizes:

- heap: `mt_format_str_make`, `mt_async_alloc`, `mt_detach_run`,
  `mt_entry_argv_to_span_str`, `mt_foreign_str_to_cstr_temp`, `mt_heap_*`, and
  libc allocator names;
- scratch: `mt_format_str_make_scratch`, `mt_str_concat`, `mt_scratch_alloc`;
- compiler-temp: `mt_format_str_make_compiler_temp`,
  `mt_compiler_temp_alloc`.

That table is useful but not a closed effect model.  Findings:

1. **Unclassified `mt_*` calls are silently skipped.**  In
   `walk_expr_calls`, a call that is not in `by_linkage` and starts with
   `mt_` executes `pass`; an IR call not matching a known helper is neither a
   direct allocation nor an unknown.  This is not fail-closed.  Read-only
   fixture evidence:
   - `std.sync.create_atomic_uint` lowered to a call through
     `std.sync` and the C support helper `mt_atomic_uint_create`;
   - `mtc explain allocations` returned `ok:true`, `complete:true`,
     `direct_allocation:false`, `may_allocate:false`, `allocation_kinds:[]`
     and no gaps;
   - `std/c/sync_support.h` defines `mt_atomic_uint_create` with
     `malloc(sizeof(mt_atomic_uint))`.
   The same audit found allocator calls in other support headers and runtime
   helpers, including sync, thread, fs, process, TLS, crypto, zlib, durable-fs
   and terminal support; `mt_parallel_for` calls `uv_cpu_info` and creates
   worker threads, and `mt_spawn_all` creates worker threads.  None of those
   helpers may be assumed allocation-free from the `mt_` prefix.

2. **Runtime arenas are heap-backed.**  `mt_scratch_alloc_for` calls `malloc`
   and `realloc` to create/grow scratch blocks; `mt_compiler_temp_alloc` uses
   the same block allocator (in `c_backend/c_backend.mt`).  `mt_format_str_make`
   calls `malloc` directly (`c_backend/format_string.mt`), and
   `mt_async_alloc` calls `calloc` (`c_backend/c_backend.mt`).  The three M6
   kinds are semantically meaningful, but a strict "no heap traffic" guarantee
   cannot treat scratch and compiler-temp as free unless the contract explicitly
   defines that boundary.

3. **The IR walker is not exhaustive by construction.**  Statement and
   expression matches end in `_ => pass`, so a future IR statement or
   expression that contains a call or allocation can be silently skipped.
   Contract verification must treat every unrecognized IR node as an unknown
   effect, not as harmless.

4. **Lowering introduces real allocation outside source-level `heap.*` calls.**
   The viewed functions demonstrated:
   - a local dynamic format (`let s = f"value #{x}"`) emits heap
     `mt_format_str_make`;
   - an inline inferred non-retaining format argument emits compiler-temp
     `mt_format_str_make_compiler_temp`;
   - `str + str` emits scratch `mt_str_concat`;
   - a capturing `proc` emits heap `mt_async_alloc` for its environment;
   - an `async` function's matched lowered instance directly includes heap
     `mt_async_alloc` (even an async function with no user allocation);
   - `detach` emits heap `mt_detach_run`;
   - a non-capturing/indirect callback call is unresolved and makes allocation
     completeness false.

5. **Transitive calls and recursion already work for the common cases, but
   only subject to the gaps above.**  Probes showed:
   - `call_heap -> direct_heap -> std.mem.heap.must_alloc` yields a heap path;
   - a recursive allocation function reports both the heap path and the
     recursive edge, with `may_allocate:true`;
   - a recursive non-allocating function reports no allocation and complete;
   - an unused generic function has **no lowered instance** and
     `mtc explain allocations` returns `explain/no-lowered-instance`; a generic
     function used by a concrete caller does get matching instances and a
     heap path through its lowered body.

6. **Foreign/external calls are reported honestly by allocations but not by
   dispatch.**  Both raw `external function` calls and projected
   `foreign function` calls produced `explain/allocation-unclassified` with
   `complete:false`, while `explain dispatch` called them `static`,
   `direct-function`, `certainty:proven`.  Static binding identity is not
   effect transparency.

7. **Async/detach and dynamic calls need different treatment.**
   - `async_plain` and `async_fmt` both had direct heap `mt_async_alloc`;
   - `start_detach` had direct heap `mt_detach_run`;
   - `proc_call` and `dyn_call` produced `explain/unresolved-call` and
     `complete:false` for allocations;
   - `explain dispatch` on `proc_call` returned `complete:true` with a
     `dynamic`/`indirect-callable` row, while `dyn_call` returned `unknown`
     `unknown-receiver` because the dyn receiver was not resolved by the query
     edge walk.  Neither form may be accepted as a closed effect proof.

8. **M6 completeness is a useful UX contract, not an effect-proof API.**
   `complete:true` on allocations in 0.49.0 can coexist with the runtime-helper
   false negative above; `complete:true` on dispatch can coexist with dynamic
   calls or bodyless externals.  M7 must own a separate, stricter proof result.

### 2.3 Ownership facts and `no_escape` feasibility

The analyzer exposes ownership bookkeeping used by M6:

- `own_move_exprs` records identifier moves into `own` positions.
- `own_transfer_names` records known consuming APIs/manual transfers.
- `borrow_argument_sites` records identifier arguments to `ref[T]` or mutable
  `span[T]` parameters, primarily for repair/linter evidence.
- `resolved_expr_types` provides expression types used to derive roles such as
  `owned`, `borrowed-reference`, `borrowed-span`, `borrowed-text-view`,
  `borrowed-c-string`, `borrowed-interface`, `owned-text` and `value`.

`explain_ownership` walks the AST for parameters, locals and simple returns and
reports moves/transfers/borrows from those maps.  It is intentionally a
positional explanation, not a dataflow or lifetime analysis:

- `escapes.can_reference_outlive_owner` is emitted as literal `false` with the
  basis string "checked ownership rules; the snapshot has no ownership
  diagnostics"; there is no per-function escape computation behind it.
- `complete` is computed only from destructuring and row-limit gaps, not from
  unsupported expressions or unmodeled escape destinations.
- `collect_stmt_ownership` records only `return identifier` values; a returned
  slice, field, aggregate or call result is not recorded.
- binding state is keyed by name and line heuristics, not by a full
  path-sensitive borrow graph; shadowed names and transfer sites are not a
  proof of disjointness.
- it has no summary of writes through `ref`/`span`/raw pointers/fields/globals,
  foreign retention, callback capture, async frames or thread handoff.

Read-only fixture probes confirmed the consequence:

- `return_slice(text: str) -> str: return text[0..1]` compiled cleanly;
  `mtc explain ownership` returned `complete:true`, `escapes:false` and an
  **empty** `returned_views` list, even though the function returns a borrowed
  view.
- Returning a struct containing `str` (`return HolderView(name = text)`) was
  also reported `complete:true`, `escapes:false`, with no returned view.
- Returning a raw pointer to a local `let` (`return ptr_of(local)`) compiled
  cleanly and was reported `complete:true`, `escapes:false`.
- A concrete `function concrete_ref(x: ref[int]) -> ref[int]: return x`
  compiled cleanly and `explain ownership` described the returned view as
  "bounded by owner" with `can_reference_outlive_owner:false`.  The manual's
  section 13.4 says functions cannot return `ref[T]`; this is a live
  discrepancy between the documented restriction and the current analyzer,
  not a fact that M7 can assume away.

The closest existing analysis is `lowering/format_retention.mt`: a conservative
non-retention analysis for direct formatted `str` arguments.  It tracks resolved
binding IDs, treats stores through refs/pointers/spans/members/collections as
escaping, handles the narrow borrowed-FFI contract, and disables summaries for
unsupported forms.  It explicitly produces no entries for methods, generic
bodies, async bodies and interface-loaded modules, and tracks only `str`
parameter retention, not general references/lifetimes/out-parameters or
callbacks.  It is a good source of proof discipline, not a substitute for a
lifetime/escape system.

**Conclusion:** `no_escape` cannot be enforced soundly on top of the current
ownership explanation.  It requires a separate design for borrow provenance,
escape destinations, lifetime signatures, callback/task/FFI boundaries, and
fixing the existing lifetime restriction gaps, followed by its own approval.

### 2.4 Dispatch and call-edge facts

`mtc explain dispatch` maps query call edges to:

- static: direct/imported function, instance method, static method with
  `certainty:proven`;
- dynamic: `dynamic-dispatch`, `indirect-call`, `callable-field`;
- unknown: unresolved static/method calls, including unresolved dyn receivers.

It sets `complete:false` only for `unknown` rows and truncation; dynamic rows do
not make it incomplete.  Query facts can identify imported external/bodyless
symbols as proven static targets, and dynamic call sites carry no concrete
callee.  Contract proof therefore cannot use `dispatch.complete` or static
binding identity as its closedness test.  The proof needs its own target
resolution over lowered bodies and an explicit `unknown` state for any call
that is not a proven direct body-bearing target, a closed local/runtime
primitive, or (in a later approved slice) a verified contract.

### 2.5 Attribute machinery and validation gaps

Attributes already have a generic syntax and AST:

- `@[name]` and `@[name(arg, ...)]`, including multiple applications,
  parse via `parse_attribute_applications` into
  `ast.AttributeApplication(name, arguments, line, column)`.
- User-defined attributes are declared with `attribute[target, ...] name(...)`;
  built-ins are recognized by name in analyzer and inspect code.
- `mtc inspect` resolves every attribute, reports unknown attributes and wrong
  targets/arguments as `inspect/*` errors, and emits validated attributes with
  typed evaluated arguments in `mtc.inspect.v1`.
- `mtc check` does **not** perform the same full attribute validation for
  unknown names or arguments.  Probes showed:
  - `@[bogus]` on a function and a field: `mtc check` returned `ok:true` with no
    diagnostics while `mtc inspect` returned `inspect/unknown-attribute` errors;
  - user-declared `attribute[callable] no_heap(level: int)` followed by
    `@[no_heap(1)]` on a function: `mtc check` returned `ok:true`.
- Built-in target validation is a hand-written name list
  (`is_valid_attr_target`).  Unknown names return `true`, so an unrecognized
  contract-like attribute is silently accepted by check.
- `check_attribute_applications` checks top-level functions, structs, fields,
  consts/vars, enums, flags, unions, variants and events, but does not run
  target validation for extending-block methods; it only rejects low-level
  function attributes there.  Interface methods, external functions and
  foreign functions have AST attribute fields but no matching semantic
  validation in that loop.
- Reflection treats a separate built-in name list as valid attribute selectors
  (`is_builtin_attribute_name`); inspect has its own copy.  Adding contract
  attributes without a single registry would repeat the drift.
- Interface serialization retains declaration attributes in the canonical
  interface source, but replaces ordinary function bodies with `pass`
  (`loader/interface.mt`).  A contract verifier running on an interface-loaded
  module could therefore see a stub body and falsely "prove" it clean.  The
  interface/verification provenance boundary is a soundness requirement, not
  an optimization detail.

Adding contract attributes therefore requires an explicit attribute registry,
reserved-name rules, semantic target/arity/duplicate validation in the loader
(not only inspect), and agreement between check, inspect, reflection and
interfaces.

## 3. Candidate Evaluation

| Question | `no_heap` | `pure` | `no_escape` |
|---|---|---|---|
| Existing facts to reuse | M6 allocation kinds/paths, lowering driver, query edges, dispatch as diagnostic | Only allocation subset; no mutation/I/O/foreign/panic/concurrency summary | Ownership records/roles and narrow format-retention proof; no general loan/escape analysis |
| Sound fail-closed rule available now | Yes, after closing runtime/IR/default gaps | No; every non-allocation effect would be unknown | No; would over-reject everything or falsely accept clean snapshots |
| First-slice implementation risk | Medium: effect table, fixed point, integration/provenance | High: new effect system and callable effect polymorphism | Very high: lifetime model and callback/async/FFI lifetimes |
| Recommend for first approval | **Yes** | **Defer** | **Defer** |

`no_heap` is a bounded, mechanically checkable slice of behavior.  It does not
require solving general purity or all ownership lifetimes, and the existing M6
allocations projection proves the lowering/query plumbing is already ready to
be formalized.  The missing pieces are known and enumerable.

## 4. Proposed Contract Design

### 4.1 Syntax, names, and declaration targets

Proposed spelling:

```mt
@[no_heap]
public function update_game(dt: float) -> void:
    update_physics(dt)
    update_entities(dt)
```

and on extension methods:

```mt
extending World:
    @[no_heap]
    public editable function update(dt: float) -> void:
        ...
```

Rules:

- `@[no_heap]` is a compiler built-in attribute, takes no arguments, and must be
  unique on a declaration (duplicate application is an error).  `@[no_heap(x)]`
  and `@[no_heap = ...]` are errors.  It becomes a reserved attribute name:
  user attribute declarations with that name are rejected.
- Initially the checked target is a **body-bearing top-level function or
  extension method** whose declaration has no type parameters and whose owner
  type has no type parameters (this includes plain, `editable`, `static`, and
  primitive/`str` extension methods).  Interface methods, external/foreign
  declarations, structs/fields, constants, variables and other declarations are
  invalid targets in the checked-contract surface.  Proc expressions cannot
  carry declaration attributes.
- Async non-generic callables are syntactically valid targets, but section 4.2
  explains that their lowered task frame is a heap allocation, so `no_heap`
  fails with a concrete allocation violation unless a later approval changes
  the semantics.
- `pure` and `no_escape` remain reserved names for future approvals; if written
  in an implementation that has reserved them, they should produce an explicit
  "contract not implemented/approved" diagnostic rather than silently becoming
  unknown attributes.  No implementation is authorized by this review.
- Contracts are proof annotations, not runtime mechanisms.  They do not alter
  C ABI, layout, linkage, dispatch, inlining, cleanup or generated code.  An
  unannotated function remains unaffected unless it is reachable from a
  contracted declaration's proof.

### 4.2 Semantics of `no_heap`

**Recommended strict definition:** `@[no_heap]` promises that execution of the
annotated callable and all callables transitively reached through its lowered
body performs **no allocation request in any of the three engine allocation
classes**:

- `heap`: owned/general heap allocation, format heap locals, async frames,
  detach handles, foreign `str as cstr` temporary copies, `mt_heap_*`, libc
  allocators, and recognized foreign allocator requests;
- `scratch`: public scratch arena (`mt_scratch_alloc`, `mt_str_concat`,
  scratch-backed format);
- `compiler-temp`: statement compiler-temporary arena
  (`mt_compiler_temp_alloc`, `mt_format_str_make_compiler_temp`).

Rationale: the runtime implements scratch and compiler-temp blocks with
`malloc`/`realloc`; exempting them would make "no heap" false at the machine
boundary and would allow a loop to consume the shared scratch arena while
claiming the contract.  The three classes remain distinct in diagnostics and
in `mtc explain allocations`.  If maintainers prefer a narrower contract that
permits compiler/scratch arenas and forbids only `heap`, that is a semantic
weakening that must be documented as such; it is not the recommended default
(section 10, decision 2).

Consequences that must be documented in the manual:

- `let s = f"..."` in a contracted call path is a heap violation; direct
  non-retaining formatting uses compiler-temp and still violates the strict
  contract; `str + str` is scratch and violates; literal concatenation folded at
  compile time has no runtime allocation and is fine.
- `async` functions/tasks allocate task frames with `mt_async_alloc`, so an
  async declaration cannot satisfy `no_heap` and a contracted function that
  creates/awaits such a task cannot pass.  There is no runtime-frame exemption.
- Capturing `proc` creation allocates its environment with `mt_async_alloc`;
  a call through a proc/fn value/callable field is dynamic and refused
  (section 4.3).  A non-capturing proc that is never invoked may still have a
  static creation site; only actual classified lowered effects count, while any
  invocation is unknown.
- `detach` allocates its handle with `mt_detach_run` and makes detached target
  effects part of the proof; detached target calls are traversed when statically
  identified.
- `heap.release`/manual frees are not allocations and are not themselves
  violations; `no_heap` is not "no deallocation", "no mutation", "no I/O" or
  "no locking".  However a function that frees or mutates while also calling an
  unknown effect fails the closedness requirement.
- A `std.mem.heap` call through an active custom region still counts as an
  allocation request at the `mt_heap_*` gateway; the contract reports generated
  allocation requests, not whether the current runtime backing is an arena.
- Allocator wrappers reached through raw external declarations are unknown
  unless the compiler's audited runtime effect table classifies them; a user
  foreign function's hidden `malloc` cannot be inferred.
- Proof is over lowered behavior for the selected platform/target and compiler
  version.  Source branches eliminated during lowering have no generated
  behavior; remaining lowered branches are conservatively treated as possible
  execution paths regardless of runtime condition values.  The proof does not
  require termination or bounded recursion.

### 4.3 Fail-closed proof and refusal rules

Define an effect summary per lowered callable instance:

```text
AllocationEffect =
    direct bits { heap, scratch, compiler_temp }
    union callee summaries
    plus unknown(reason)
```

- Direct effects come from an exhaustive traversal of every lowered statement
  and expression of every matched instance, including cleanup/defer code and
  synthesized async `__resume` code.  Direct calls to classified allocation
  primitives set their kind; calls to explicitly audited allocation-free
  compiler runtime primitives contribute nothing; every other call contributes
  `unknown` with a deterministic reason.
- Call edges are followed through lowered body-bearing targets and their
  matched instances.  The summary is the least fixed point of the monotone
  equation (`Effect(f) = direct(f) union all Effect(callees)`) over the finite
  instance graph.  Recursive SCCs terminate by worklist/stamps: a reachable
  allocation propagates to every caller on the cycle and above; a clean
  recursive cycle stabilizes clean.  There is no call-depth cutoff in the
  proof itself (unlike `explain`'s depth-8 rendering limit).
- A contract passes only when the target's summary has **no allocation bit and
  no unknown bit**, every required instance was found and analyzed, and every
  interface/cache boundary is covered by verified provenance.  A zero-instance
  target is not a vacuous pass; it is a coverage refusal.

The following are always refusals (never inferred clean):

1. **Unresolved or indirect calls**: proc/fn values, callable fields, indirect
   function pointers, `dyn[Interface]` method calls, dynamic dispatch, and any
   call whose target is not a statically identified body-bearing lowered
   function.  The current M6 `proc_call` dispatch `complete:true` is not
   sufficient.
2. **External/foreign/raw calls**: `external function`, `foreign function`,
   unresolved C symbols, and any non-audited runtime helper.  Static dispatch
   identity does not make a bodyless foreign call effect-free.
3. **Unknown/unclassified runtime calls**: any `mt_*` call not present in the
   authoritative effect table, including helpers discovered in the runtime
   audit (sync/thread/fs/process/TLS/crypto/zlib/durable/terminal), and
   `mt_parallel_for`/`mt_spawn_all` concurrency helpers unless explicitly
   classified.  Unknown `mt_*` is never silently skipped.
4. **Unrecognized IR nodes or missing lowering**: an exhaustive match that has
   no contract case is `unknown`; no `_ => pass` default is allowed in the
   proof.  Missing matched instance, missing lowered body, unsupported target
   platform lowering, or unavailable callable metadata is a coverage refusal.
5. **Interface-only / unverified bodies**: an imported module loaded only from
   a serialized interface whose ordinary body is a `pass` stub cannot be
   proven clean.  Interfaces may carry verified contract metadata only if it is
   tied to the defining module digest/source and produced by an executed
   contract proof; without that provenance the edge is unknown.  Split builds
   and cached interfaces must enforce the same rule.
6. **Higher-order/concurrency effects**: callbacks, proc captures/invocations,
   async task creation/awaiting, detach handles, parallel/spawn workers and
   foreign callbacks are either definite allocation sites or unknown effects;
   no callback is assumed pure/clean because it has no visible body.
7. **Unknown attribute/target/argument forms**: malformed, duplicated,
   reserved-name or misplaced contract attributes are errors before proof;
   typoed/unknown attributes must not silently pass semantic check.

Resolution of generics and higher-order boundaries for this first slice:

- A contracted **non-generic** declaration may call a generic helper; all
  concrete specializations reached by its lowered call graph are checked as
  instances.  If any required specialization cannot be lowered/matched, the
  call is unknown; if every reached instance is clean, the non-generic
  contract holds for this target build.  This is sound because callers of the
  non-generic function cannot supply new type arguments to it.
- A **generic declaration itself** is not an eligible checked contract target
  in the initial slice.  Its public contract would have to hold for downstream
  instantiations not present in the current build; the current lowered-instance
  fact cannot prove that.  The compiler rejects the annotation with a stable
  "generic contract not supported yet" error rather than checking only the
  currently emitted instances.  A later slice may admit generic declarations
  only with a symbolic/parametric proof approved separately.
- Interface method declarations cannot carry checked contracts initially;
  dynamic dispatch is refused.  Later work may add effect-carrying callable
  types/interface contracts after a separate design decision.

Report bounds and resource limits:

- The proof engine computes the full fixed point and does not stop at 64
  paths, depth 8, 24 gaps or 256 calls.  Those are for rendered explanations.
- If an implementation ever caps work (for example a hard resource emergency),
  hitting the cap is `unknown/report-limit-incomplete` and refuses the
  contract.  It must never become a pass or silently omit an edge.
- Bounded witness rendering may truncate a long path; the verdict comes from
  the unbounded summary.  A truncated explanation marks `complete:false` while
  still reporting the verdict.

### 4.4 `pure` and `no_escape` directions (not approved for implementation)

**`pure`.**  The current compiler has no general side-effect model.  M6 can
prove only allocation classes; it has no modular summaries for writes through
`ref`/`span`/raw pointers/fields/globals, volatile operations, `asm`, atomics
and synchronization, I/O/process/network calls, nondeterminism (time/random),
panics/fatals/assertions, async scheduling, or FFI.  Ownership facts are
descriptive AST bookkeeping, not a mutation summary.  Before `pure` can be
implemented it needs its own design for:

- an explicit effect lattice (at least allocation, memory mutation, I/O,
  nondeterminism, control/panic, concurrency/async, `asm` and foreign);
- reads of mutable globals/volatile memory and aliasing through refs/spans;
- callable values, callbacks, interfaces and generic effect polymorphism;
- foreign boundary assumptions;
- what `pure` means for returning owned values, provenance and partial
  evaluation.

Until then, any `pure` checker would either reject almost every useful function
or silently accept unknown effects.  **Defer `pure` beyond the first M7
contract.**

**`no_escape`.**  A future `@[no_escape]` could mean: no borrowed
reference/view derived from the receiver, parameters or local storage escapes
its permitted call lifetime.  Escapes to reject would include returns of
borrowed views/aggregates containing them, stores to module/global/foreign or
heap storage, writes through `ref`/`span`/out-pointers that may outlive the
call, proc/closure captures, async frames and detached/thread/parallel work,
and passing borrowed data to unknown/retaining callees.  Returning an owned
`own[T]`/`string.String` or a fresh owned value would be allowed; whether
`unsafe` raw-pointer formations are rejected or explicitly exempted is a
separate decision.

There is no sound existing basis for that guarantee:

- `explain ownership` has hardcoded escape output and misses returned slices,
  aggregate views and raw pointers (2.3);
- the analyzer currently accepts concrete `ref[T]` returns and local raw-pointer
  returns despite documented restrictions; those must be reconciled first;
- explicit lifetime annotations on struct fields are not a complete
  call-site lifetime system, and callbacks/tasks/FFI need lifetime signatures;
- `format_retention` proves only a narrow `str` retention property for
  synchronous non-generic top-level functions; it does not generalize to all
  borrow types, methods, generics, out-parameters or async.

**Defer `no_escape` to a separate design/approval after the lifetime
prerequisites are fixed and a borrow/escape summary is designed.**

## 5. Diagnostics and Enforcement Surface

### 5.1 Stable diagnostics

All contract failures are compile errors (never warning-only and never
suppressed by `unsafe`).  Proposed stable codes, following the existing
slash/hyphen code style:

| Code | Meaning | Primary location |
|---|---|---|
| `contract/target` | Contract applied to an ineligible declaration/kind (interface/external/foreign/struct/etc.), or a known contract not supported there | Contract attribute line/column |
| `contract/arguments` | Wrong argument shape/count; `@[no_heap(...)]` is invalid | Contract attribute |
| `contract/duplicate` | Same contract applied more than once to one declaration | Duplicate attribute |
| `contract/reserved-name` | User attribute declaration claims a compiler contract name | User attribute declaration |
| `contract/unsupported-generic` | Checked contract on a generic declaration/specialization not yet supported | Contract attribute |
| `contract/no-heap` | Definite allocation reachable on a proof path; message includes allocation kind (`heap`/`scratch`/`compiler-temp`), direct or transitive path and site | Violating source call/expression when source span exists; otherwise contract declaration plus synthesized-site detail |
| `contract/unknown-effect` | Proof cannot close because of unresolved/dynamic/callback/foreign/unclassified runtime/unsupported IR/unknown effect | Call/expression causing the unknown, or contract declaration if synthesized |
| `contract/coverage` | Missing lowered instance/body, interface-only stub without provenance, generic coverage gap, target/interface boundary missing | Contract attribute or missing callee location |
| `contract/proof-limit` | Internal proof resource/report bound prevented a verdict (must fail closed) | Contract declaration |

Diagnostics report one deterministic primary error per failing contract
declaration (shortest/source-ordered witness merged from the proof result) to
avoid cascading call-chain floods; `mtc explain contracts` can render the
bounded supporting paths/reasons.  Messages must include the contract name,
qualified declaration, effect kind and path chain, with no absolute host paths.
Synthesized runtime sites (`mt_async_alloc`, format heap sites with line 0 in
M6) must map to the nearest source call/declaration span or explicitly say the
site is compiler-generated; diagnostics must not point at line 0.

### 5.2 Enforcement points

- **Semantic/loader validation** (all commands, including LSP/inspect): contract
  attribute target/arity/duplicate/reserved/name validation and the chosen
  unknown-attribute policy.  This does not need lowering.
- **Contract proof** runs on the real lowered program.  Recommended behavior:
  - `mtc check` runs the proof automatically **when the checked program
    contains contract declarations**; contract-free programs retain today's
    quick check behavior and do not lower.  `mtc check --format json` carries
    the contract codes through the existing `mtc.check.v1` diagnostics array.
  - `mtc build`, `mtc run`, `mtc test`, `mtc lower`, `emit-c` and `mtc explain`
    use the same lowering-side proof result.  Build/run/test/lower/emit-c refuse
    on proof errors before C emission/execution.  `mtc explain contracts` may
    render the proof result/refusal read-only; existing allocation/lowering
    explanations keep their own error contract.
  - `mtc inspect` validates/attribute-serializes contract declarations but does
    not lower or certify the proof; its JSON records `builtin:true` contract
    attributes with no arguments.
  - Caching and split/interface lowering: only reuse a proof/summary when its
    source/interface digest, compiler identity and platform match and it was
    produced by a verified defining-module check; otherwise fail closed with
    `contract/coverage`.  An interface stub body is never proof.
- **Reflection**: contract attributes are built-in attribute metadata and should
  be visible to `has_attribute`/`attributes_of`/`mtc inspect` consistently with
  existing built-ins (subject to decision 3).  Reflection can query declaration
  metadata but never substitutes for a proof result.
- **No new daemon/cache/network**: one snapshot, one lowering pass, one proof
  result per request.  Contract-free check performance is unchanged.

## 6. Optional `mtc explain` Integration

Recommended addition after the proof core is stable: a fifth read-only topic,
`mtc explain contracts NAME [PATH_OR_PACKAGE] [existing options]`, reusing
`mtc.explain.v1` with `topic: "contracts"`.

It should:

- resolve the same target callable and snapshot as the other explain topics;
- report each declared contract on the symbol (`no_heap`, future contracts),
  its proof status (`proven`, `violated`, `unknown`), allocation kinds,
  deterministic bounded witness path(s), unknown reasons and proof coverage;
- preserve the common envelope fields (`schema`, `ok`, `complete`, `compiler`,
  `scope`, `query`, `resolved`, `symbol`, `explanation`, `coverage_gaps`,
  `diagnostics`);
- set `complete:false` and emit explicit `explain/contract-limit` or
  `explain/contract-unknown` gaps when output/report bounds truncate evidence;
  the proof verdict itself is never derived from truncated rendering;
- return `ok:true` when the target is valid and the explanation was produced
  (including a `violated` contract status), with `ok:false` for unsupported
  target/no-lowered-instance/target failures following existing failure
  envelopes;
- never execute project code, write files, start a daemon, cache persistently,
  or add a second analyzer.  The implementation should place the shared effect
  classifier/proof in the lowering layer and have query/explain import it, not
  make `lowering` depend on `query`.

Existing four topics remain stable and continue to report their own
completeness.  Fixing the shared allocation false negatives will intentionally
make some previously `complete:true` allocations outputs become `complete:false`
or `may_allocate:true`; those corrections are required for truthfulness and
must be reviewed when golden outputs are refreshed.  `mtc explain allocations`
must not be documented as a contract proof; `explain contracts` is the proof
projection.

## 7. Staged Implementation Plan

Slices are for the follow-on implementation goal after approval; this review
does not perform them.

### Slice 1 - Shared effect/attribute foundation

- Add one compiler-owned attribute/effect metadata registry for contract names,
  targets, arity, reserved names, reflection and inspect serialization.
- Extend semantic/loader attribute validation (including methods/declaration
  kinds) and align `mtc check`/`mtc inspect`; decide and implement the
  unknown-attribute policy from section 10.
- Introduce an allocation-effect classifier and exhaustive IR traversal:
  explicit allocation classes, audited compiler runtime primitives,
  `unknown` for every unclassified/external/unsupported form, no `mt_` prefix
  default pass.
- Audit the runtime helper/support-header table (including sync/thread/fs/
  process/TLS/crypto/zlib/durable/terminal and parallel/spawn helpers).  Keep a
  single source of truth shared by the contract pass and `mtc explain
  allocations`.
- Add native regression tests for the atomic/runtime false negative and
  exhaustive-node unknown behavior.  Fix M6 explanation gaps exposed by the
  shared classifier only where required for truthfulness, with reviewed
  expected changes.

Verification for this slice: compiler test suite additions pass; existing
allocation/explain tests still pass or show only reviewed tightened results;
strict-types and refactor guards remain clean; no parser grammar change.

### Slice 2 - `no_heap` proof, diagnostics, and check/build enforcement

- Implement the fixed-point effect summary per lowered callable instance,
  initialized from all matched instances, including recursion SCCs, cleanup,
  async/resume, proc env and detach lowering facts.
- Add checked `@[no_heap]` targets for non-generic body-bearing functions and
  methods; fail closed for generic declarations, interface/external/foreign,
  dynamic/callback/foreign/interface-only calls and missing instances under the
  rules of section 4.3.
- Implement the `contract/*` diagnostics, one-witness deterministic reporting,
  synthesized-site span mapping, and check/build/run/test/lower/emit-c wiring.
  `mtc check` runs proof only when contracts are present; contract-free paths
  stay unchanged.
- Add the `mtc explain contracts` topic if the maintainer approves it in the
  same slice; otherwise keep it as the next read-only service slice.  Ensure no
  persistent service is introduced.
- Validate interface/cache/split behavior by refusing unverified stubs and
  recording provenance only for verified defining-module lowering.

Verification for this slice: new native contract tests and conformance cases;
`mtc check`/`build`/`run`/`test` fail on violations and pass clean cases;
recursive/transitive/generic-instance/async/detach/proc/dyn/foreign/runtime
cases behave fail-closed; interface/split tests refuse stub proofs; reviewed
golden CLI and services-smoke updates; docs manual/compiler-services update in
the implementation goal only.

### Slice 3 - Approved coverage expansion, then separate contracts

Only after separately approved semantics:

- Generic declaration symbolic proofs or an approved all-public-specialization
  policy; callable/interface effect contracts for higher-order code; explicit
  trusted foreign boundary declarations distinct from checked contracts; LSP
  diagnostic/report surfaces and any cross-package provenance protocol.
- A separate design and approval for `pure` (effect lattice and callable
  polymorphism).
- A separate design and approval for `no_escape` (borrow/lifetime model,
  callback/task/FFI escape boundaries, prerequisite analyzer/manual fixes).

Do not bundle `pure` or `no_escape` into the `no_heap` implementation goal.

## 8. Test and Conformance Plan

Permanent tests should be added with the implementation (not this review);
they must pin behavior, failure modes and fail-closed boundaries:

### Native compiler tests (`projects/mtc/test/`)

Add a focused contract test module (for example `contract_test.mt`) covering:

- `@[no_heap]` passes on arithmetic/direct/transitive clean functions and
  methods, including primitive/string extension methods.
- Definite heap, scratch, compiler-temp, format-local and inline-format sites
  fail with `contract/no-heap` and the kind in the message.
- Transitive allocation through project functions and stdlib bodies reports a
  path; recursion with allocation propagates through the SCC; recursion without
  allocation passes; recursive cycles terminate.
- Async frame `mt_async_alloc`, detach `mt_detach_run`, proc capture env,
  proc/fn callbacks, callable fields and dyn interface calls fail with the
  correct definite/unknown code.
- Raw external and projected foreign calls fail closed with
  `contract/unknown-effect`; dispatch's static classification cannot override
  this.
- Unclassified runtime helper regression: `std.sync.create_atomic_uint` and an
  audited runtime allocating helper cannot return clean; an unknown `mt_*`
  call is unknown; an explicit unknown IR node future fixture is unknown.
- Generic declaration rejection (`contract/unsupported-generic`), unused
  generic/no lowered instance (`contract/coverage`), concrete generic call
  instances checked individually, and a public generic boundary not falsely
  certified.
- Attribute validation: wrong target, arguments, duplicates, reserved user
  declaration, unknown attribute consistency between check and inspect;
  reflection/inspect serialization for `no_heap`.
- Interface-only stub/no-provenance refusal; split/cache verification tests.
- Report-bound tests with more than the rendering caps (many paths/sites/unknown
  entries): proof verdict never turns into pass and `explain contracts` marks
  output incomplete.
- Diagnostic location determinism, no absolute paths, one-witness stability,
  error severity, JSON `mtc.check.v1` code/message fields.

### Conformance suite (`conformance/`)

The existing conformance runner supports `run`, `check` and `verify-ir` cases;
add spec-derived cases (for example under `conformance/contracts/` or
`conformance/memory/`, with a header referencing the manual section) for:

- a clean `@[no_heap]` function that runs with exit 0;
- direct, transitive and recursive allocation compile failures with exact
  `contract/no-heap` code and message substring;
- scratch/compiler-temp strict failure;
- callback/dynamic/foreign/interface/generic/runtime unknown compile failures;
- invalid target/argument/duplicate/reserved attribute compile failures;
- `strict: true` builds demonstrate no strict-type regression from the new
  attribute metadata.

`check` mode runs `mtc check` without `--lower`; therefore the auto-proof rule
for contract-bearing programs must be in effect for these cases to be
meaningful.  Keep expected errors to the exact count/code/substring the runner
supports.

### CLI, service, and gate evidence

- Extend `tools/mtc_tools/services_smoke.mt` for `mtc explain contracts`
  read-only behavior, JSON/human completeness/gaps, target failures and no
  file writes.
- Add reviewed `mtc explain contracts` and `check`/`build` contract diagnostic
  cases to the golden CLI data (`tools/mtc_tools/golden_cli_data.json` /
  `tools/golden/` per current mechanism).  Do not re-record existing rows
  unless a reviewed intentional classifier fix changes them.
- Run the established implementation gates in the implementation goal:
  seed dev build, compiler tests, `test/mt`, conformance, golden
  CLI/diag/lint/format, services/docs smokes, split-build interface test,
  strict-types 0 and strict/ratchet refactor guard.  No version bump, seed
  refresh, release or commit belongs to this design review.

## 9. Compatibility, Boundaries, and Non-Goals

- **Compatibility decision:** `mtc check` currently accepts unknown attribute
  applications; stricter semantic validation will reject previously accepted
  typos/placeholder attributes.  This aligns check with `mtc inspect` and the
  manual's attribute restrictions but is a visible behavior change requiring
  approval and migration documentation.  Existing user-defined attributes keep
  working except names reserved for compiler contracts.
- **Existing code:** code without contract declarations should retain current
  behavior and performance.  Adding `@[no_heap]` is opt-in and proof-only; it
  does not change generated C, ABI, layout, dispatch or runtime behavior.
- **Explain changes:** fixing the shared allocation classifier will make
  previously false-clean runtime helper explanations stricter.  This is an
  intentional correctness fix to review; existing `mtc.explain.v1` fields stay
  compatible.  The new `contracts` topic is additive.
- **Interfaces/caches/splits:** attributes serialize into interfaces, but
  interface stub bodies are never accepted as proof.  A contract implementation
  must establish verified provenance or refuse; cached proof reuse must key on
  source/interface digest, compiler identity and target platform.
- **Platforms:** proof is tied to the selected target's lowering and runtime
  helper table.  Building for another platform requires checking again; this
  review does not claim a universal cross-platform guarantee.
- **Non-goals for the first contract:** no `pure`/`no_escape` implementation,
  no full effect/lifetime system, no contract-driven optimization/dead-code
  elimination, no allocation-free refactoring/fix tool, no runtime enforcement,
  no termination/stack-bound/real-time/no-syscall/no-locking/no-mutation
  guarantee, no implicit trust of arbitrary FFI, no `dyn`/callback assumption
  by enumerating implementations, no persistent daemon/cache/network/MCP/LLM
  integration, and no change to parser grammar, ABI, seed, version or release.
- **Explicitly out of scope for approval now:** numeric thresholds/perf
  benchmarks; persistent compiler service; binding-discovery optimization;
  broader refactoring forms; contract syntax sugar; cross-package generic
  contract certificates; trusted foreign promise syntax (needs separate
  naming/security decision).

## 10. Maintainer Decisions Required

Please approve or revise these before implementation:

1. **First contract and name:** Approve `no_heap` as the only first M7 contract,
   with `@[no_heap]` (no arguments) and reserved compiler-owned names for
   `no_heap`, `pure`, `no_escape`.  Defer `pure` and `no_escape` to separate
   designs/approvals.  *Recommendation: approve.*
2. **Allocation boundary:** Make `no_heap` strictly forbid all three engine
   classes (`heap`, `scratch`, `compiler-temp`) because arenas are
   malloc/realloc-backed, with diagnostics naming the kind; alternatively
   permit scratch/compiler-temp explicitly with a documented weakening.
   *Recommendation: strict all classes.*
3. **Attribute compatibility/namespace:** Add one registry, validate contract
   attributes in semantic check as well as inspect, reject unknown attributes
   (or approve an explicit staged alternative), reject user declarations that
   shadow reserved contract names, and expose contract attributes as built-in
   metadata to inspect/reflection.  *Recommendation: unify validation and
   reserve names; this is a deliberate check strictness change.*
4. **Checked targets/generics/async:** Allow checked `@[no_heap]` on
   non-generic body-bearing functions and extension methods only; reject
   generic declarations with a clear unsupported-generic error; interface/
   external/foreign declarations are not checked targets; async declarations
   are legal targets but fail because their lowered frames allocate.  Approve
   or revise this target matrix.  *Recommendation: as stated.*
5. **Fail-closed boundaries:** Approve refusal (not best-effort/approximation)
   for dynamic dispatch, callbacks/proc values, foreign/raw externals,
   unclassified runtime helpers, unknown IR, missing instances and unverified
   interface/cache bodies.  Approve the separate future trusted-foreign
   boundary concept rather than implicit FFI trust.  *Recommendation: approve
   fail-closed now; foreign trust later as a distinct design.*
6. **Enforcement/explain behavior:** Run proof automatically in `mtc check`
   only when contract declarations are present; fail build/run/test/lower/
   emit-c before codegen/execution; add optional read-only
   `mtc explain contracts` topic using the same one-snapshot/one-lowering
   pipeline with no daemon or second analyzer.  Approve the additive topic or
   defer it to a later slice.  *Recommendation: approve enforcement; add the
   topic in the same implementation goal if capacity allows.*
7. **Interface/cache/split provenance:** Fail closed whenever a contract proof
   reaches an interface-only/stub body or a cached result without verified
   defining-module provenance tied to digests/platform/compiler identity.
   *Recommendation: fail closed first; design provenance only when split/
   package workflows need it.*
8. **Diagnostic/report contract:** Approve the `contract/*` diagnostic
   namespace (section 5), all-error severity, one-witness-per-failing-declaration
   reporting with deterministic synthesized-site handling, and the rule that
   proof computation is unbounded while report rendering may be bounded with
   `complete:false`.  *Recommendation: approve.*
9. **Lifetime prerequisite for `no_escape`:** Approve deferring `no_escape`
   and require reconciliation of the existing manual/analyzer discrepancies
   (for example concrete `ref[T]` returns and raw-pointer local escapes) plus
   a separate borrow/escape analysis design before implementation.  *Recommendation:
   approve deferral; do not claim M7 `no_escape` from M6 ownership output.*
10. **`pure` prerequisite:** Approve deferring `pure` until a general effect
    model/callable effect polymorphism design is approved; do not let
    `no_heap` stand in for purity.  *Recommendation: approve deferral.*

No implementation should begin until the maintainer records decisions on the
above points.  After approval, the next implementation goal should implement
only the approved first-contract slices and stop before any separate `pure` or
`no_escape` work.

## Appendix A - Read-only Probe Evidence Summary

Temporary fixtures (not committed) against installed `mtc 0.49.0`:

| Probe | Observed 0.49.0 behavior | Design consequence |
|---|---|---|
| Arithmetic function | allocations `complete:true`, no allocation | Positive baseline |
| Direct/transitive heap function | heap direct/path via `std.mem.heap` | Reusable summary source |
| Recursive pure/heap | clean recursion complete; heap cycle reports allocation | Fixed-point SCC requirement |
| Scratch concat / inline format / local format | `scratch` / `compiler-temp` / `heap` direct sites | Explicit allocation-kind decision |
| Capturing proc / async / detach | `mt_async_alloc` / `mt_async_alloc` / `mt_detach_run` direct sites | Count frames/env/handles; async cannot pass strict `no_heap` |
| Proc callback / dyn dispatch | allocations `complete:false` unresolved; dispatch dynamic/unknown can be `complete:true` | Contract needs separate closedness, refuses both |
| Raw external / projected foreign | allocations `explain/allocation-unclassified`; dispatch static/proven | Static binding is not effect proof |
| Unused generic | `explain/no-lowered-instance` | No vacuous pass; generic policy needed |
| `std.sync.create_atomic_uint` | allocations `complete:true`, `may_allocate:false`; lowering reaches `mt_*`; C support `malloc` | Must closed-world classify `mt_*` and runtime helpers |
| `return_slice` | ownership `complete:true`, `escapes:false`, empty returned views | Ownership output is not an escape proof |
| Struct-contained returned view / ptr to local | ownership `complete:true`, `escapes:false` | `no_escape` needs a new analysis |
| `@[bogus]`, `@[no_heap(1)]` user attr | `mtc check` accepts; `mtc inspect` rejects unknown | Attribute validation must move into semantic check |
| Interface-loaded stub source | interface formatter retains attrs, bodies replaced by `pass` | Never prove contracts from interface stubs |
