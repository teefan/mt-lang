# Planning Status

Current project line: **0.34.8, released** (`main`).  The newest tag is
`v0.34.8`; the release archive and checksum are in `dist/`.  The affine, drop-hook and owned-teardown work is archived on
`archive/post-0.18`.

## Authoritative documents

- `docs/language-manual.md` and `README.md` — current language surface.
- `docs/language-design.md` — design direction and non-goals.
- `docs/self-host-plan.md` — compiler status, gates and session ledger; its
  “Status at a glance” table, the 0.26.4 sections, and the 0.28.0 handoff are
  historical; the 0.34.0 section is current.
- `docs/refactoring.md` — structural protocol and current baseline.
- `docs/language-audit.md` — historical 0.7.2 audit plus the 0.26.4 update.
- `docs/lsp-enhancement-plan.md` — LSP scope and deliberate skips.
- `docs/plan-status.md` — this file; plan and roadmap status.

## Active work

- **0.34.8 (session 315)**: second OS/kernel support release from session 314.
  Adds the `x86_64-unknown-none` target profile (`--target TARGET` and
  package.toml `[build] target`, implying freestanding and `-mno-red-zone`),
  exported C symbol attributes `@[export]` and `@[link_name("...")]` for
  top-level functions, and freestanding C generation defaults (trap-only
  `mt_fatal` without `@[panic_handler]`/libc headers, explicit memory-symbol
  prototypes instead of `<string.h>`, and `-fno-builtin`).  Adds pure-MilkTea
  `std.rt` C ABI runtime symbols (`memcpy`/`memmove`/`memset`/`memcmp`/
  `strlen`) plus `std.arch.x86_64` port I/O, interrupt/descriptor-table,
  CR3/MSR/TSC helpers backed by `std/c/x86_64_support.h`.  The QEMU/KVM smoke
  kernel is now shimless (`boot.S` + `src/main.mt` only) and links with zero
  undefined symbols under Clang and GCC, including a default-trap panic build
  without libc.  Artifact `dist/mtc-0.34.8-linux-x86_64.tar.gz`
  (13,377,467 bytes, sha256
  `e305821976552ad1686814c901a1ca4471db29ddcb7381a3efbbd84096299ea7`)
  passed release smoke and is tagged as **v0.34.8**.  Version 0.34.8; docs,
  CLI/format/lint oracles, refactor guard, and bootstrap seed updated.
- **0.34.7 (session 313)**: first OS/kernel support release, bundling the
  OS-readiness fixes (session 309), low-level language hooks and freestanding
  builds (session 311), and booted QEMU/KVM dogfooding plus ASM heredoc
  highlighting (session 312).  `atomic[T]` uses plain C values with GCC/Clang
  `__atomic_*` builtins; ordinary-module `external function` declarations emit
  `extern` prototypes; `volatile_read`/`volatile_write` provide MMIO accesses;
  debug null traps and split-link flags are restored.  `asm(...)`/`<<-ASM`
  heredoc inline assembly emits `__asm__ volatile` with literal `%` register
  escaping; `@[naked]`, `@[interrupt]`, `@[section("...")]`, function
  `@[align(N)]`, and `@[panic_handler]` lower to C attributes with validation;
  `--freestanding`/`--linker-script` and package `[build]`
  `freestanding`/`linker_script`/`sources`/`compiler_flags` drive hosted-free
  single-unit and split builds.  VS Code/LSP highlight `ASM` heredocs.  A
  freestanding Multiboot kernel was booted under QEMU/KVM and exercised
  atomics, volatile VGA MMIO, heredoc asm, `@[interrupt]`, bounds checks, and
  the panic handler under Clang and GCC.  Artifact
  `dist/mtc-0.34.7-linux-x86_64.tar.gz` (13,366,786 bytes, sha256
  `16f3f6c0d4ae90d7d84da3fbf34677037354797e087cbb9a9ed3372681647469`)
  passed release smoke and is tagged as **v0.34.7**.
- **0.34.6 (session 301)**: patch release for the three open 0.34.4 tea-suite
  dogfooding defects.  Integer `match` arms using named constants fold to
  literal C case labels, mutable `str_buffer[N] as ptr[char]` foreign arguments
  keep writing through struct fields reached via `ref[T]`, and f-string
  scanning/formatting preserves literal braces and literal `#{` text.
  Regression tests cover compiler codegen, runtime matches, foreign buffer
  writes, lexer scanning, and formatter round-trips.  Artifact
  `mtc-0.34.6-linux-x86_64.tar.gz` (13,335,546 bytes, sha256
  `767db2b8c5ab9d5288c6ab6e789106f30a89ed879291889802e4b1086b33f6ec`)
  passed release smoke and is published as **v0.34.6**.
- **0.34.5 (session 300)**: patch release for the raylib vendored build and
  newcomer onboarding.  `mtc build` compiles raylib's bundled GLFW (`rglfw.c`)
  with the bundled headers and `-D_GLFW_X11` into the vendored `libraylib.a`,
  links only the Linux X11 desktop dependencies (no system GLFW package), and
  rebuilds stale archives that lack `rglfw.c.o`.  Adds the `docker/` newcomer
  image and `tools/docker_smoke.sh`, extends
  `tools/release_container_smoke.sh` with a `std.raylib` build on Ubuntu 24.04
  and Arch, and documents the Linux X11/OpenGL development prerequisites.
  Artifact `mtc-0.34.5-linux-x86_64.tar.gz` (13,333,604 bytes, sha256
  `6574b4c8a236756566ac4cd1bb263c15e0a5dd23c055a93890443b94e93013e1`)
  passed release smoke and is published as **v0.34.5**.
- **0.34.4 (session 299)**: patch release for the DiskTea v0.2 dogfooding
  findings.  `std.crypto` gains an incremental `Sha256` hasher (OpenSSL EVP
  context create/update/final/free) so files can be hashed in bounded chunks,
  and `std.fs` gains a sequential `File` handle (`fs.open`, `File.read_into`,
  `close`, `release`) over libuv on Linux and Windows.  Tests cover chunked
  digests and file streaming.  DiskTea pins 0.34.4.  Artifact
  `mtc-0.34.4-linux-x86_64.tar.gz` (sha256
  `a324ab480eaad8d8ded863810a614bafa25d909593d54148aa1dceb8307f9165`)
  passed release smoke and is published as **v0.34.4**.
- **0.34.3 (sessions 296–297)**: patch release for the 0.34.2 dogfooding and
  review findings.  Fixes `mtc test` isolation and package/parse-error
  handling, proc pointer codegen, async `Task`-root specialization, type-valued
  const export and compile-time folding, transparent match destructuring,
  top-level visibility enforcement, stdlib crypto/stdio safety, read-only
  toolchain doctor, and the parenthesized-string/reinterpret/asset-pack
  defects found by KVTea, PackTea, and BundleTea.
- **0.34.2 (sessions 292–293)**: patch release for the ImageTea and
  Mint/Sift/Pulse dogfood findings.  Generic match scrutinees (`Option[T]`)
  now go through exhaustiveness checking; guard-bound pointer method calls
  resolve through the narrowed visible type instead of the `mt_` fallback;
  `raygui.list_view_ex`/`tab_bar_ex` take `span[cstr]`; and the CLI records the
  `mtc run -- ARGS...` handoff, accepts `std.`-prefixed `std show`/`doc`
  modules, hints `read(name)` for ref writes, and reports test failures under
  the user's test file.  The owned-copy read rule is documented.  ImageTea
  can pin 0.34.2 after the release.
- **0.34.1 (session 291)**: patch release for the 0.34.0 dogfood findings.  The
  progress callback now handles the no-pending-cancel `Option.none` branch (the
  first `--progress` event previously hit `__builtin_unreachable` and aborted),
  the editor probe calls the callback with a synthetic event as a regression,
  and the release archive carries the pinned stb headers so `std.image` builds
  from an installed compiler.  The release smoke now builds and runs a
  `std.image` program.  ImageTea pins 0.34.1 and has the model browser and CLI
  progress; the editor shell remains the next milestone.
- **0.34.0 (session 290)**: built and installed locally the image I/O layer
  (`std.image`), the typed generative-image progress/preview/cancel relay
  (`std.ml.image_progress`), the GGUF header reader (`std.ml.gguf`), the model
  library and bundle suggestions (`std.ml.model_library`), and the installer's
  `latest`/explicit-release modes.  The release smoke passed, the bootstrap seed was refreshed, and the archive
  is published as `v0.34.0`.  The ImageTea app's editor shell remains the next
  milestone.
- **2D framework removed and released in 0.33.0 (session 283)**: the framework modules, the four game
  projects, their gates, tests and design docs were removed from the tree.  The
  design record is in git history; `docs/self-host-plan.md` session 283 is the
  removal record.  The pre-period demos (`tetris`, `mtop`, `stress`) and general
  `std` modules remain.
- **Release 0.26.4 (session 274)**: a patch release for two user-visible
  defects.  `str` now rejects unknown members (`s.as_cstr()` used to pass
  `check` and fail at `build` with an implicit C declaration), and
  `workspace/diagnostic` no longer aborts the LSP server on any file that fails
  to parse (it double-freed the region-owned parse-diagnostics buffer, which
  crashed VS Code's server five times and then stopped restarting).  Also
  recorded: `projects/arena` (the second game, which justifies the sorted draw
  list) and the `arena_smoke` gate.
  The arena project and gate mentioned here were removed in session 283.
- **Compiler defect fixed (session 275)**: passing a foreign function as a
  *value* (`check_digital(id, rl.is_key_down, …)`) emitted the Milk Tea name
  into the C (`'rl' undeclared`), and typed it as `ty_error` so a `let f =
  rl.is_key_down` lowered to a `void` local.  Both fixed in
  `lower_identifier_expr`, `lower_member_access` and `try_imported_member`;
  pinned by `test/mt/foreign_fn_value_test.mt`, which the pre-fix compiler
  fails.  `test/mt` is **132/0**.
- **Member misses are now all reported (session 277)**: auditing the member
  resolution paths the `span`, `str`, enum and `as_span` fixes had opened found
  two more silent accepts — a member of a scalar (`s.a.bogus`) and of a union
  (`u.nope`).  Both reached the C as "not a structure or union" / "has no member
  named".  Fixing them also exposed a real bug in the compiler's own LSP code: a
  local `var token_mod: uint` shadowed the imported module of the same name, so
  `token_mod.token_lexeme(...)` resolved as a method on a `uint` and emitted a
  call on a `uintptr_t`.  It had been wrong for as long as the file existed.
- **`array.as_span()` had no type (session 277)**: `check_generic_member`'s
  `array` branch returned `ty_error` for it, and the branch that meant to handle
  it sat *below* an unconditional `return` — unreachable, and reading as a
  handled case.  `let s = a.as_span()` therefore bound a value of unknown type:
  `s.len` worked because the lowering recognizes the call by shape, which hid the
  defect, while `s.<anything>` was accepted by `check` and emitted a call to a
  function that does not exist.  It showed only on a local binding; a span
  received as a parameter was checked correctly, because its type is declared
  rather than inferred.  Now answers `span[T]`.
- **Compiler defects fixed (session 277)**: a user type named `T`/`U`/`K`/`V`/`E`
  lowered to `void` (`is_raw_type_param_name` fired on *resolved* types too, so
  `enum E` produced `void x`); a method name read as a value was accepted and
  reached C as a missing struct field; `span` members were unchecked, so
  `s.slice(0z, 2z)` compiled to a call to a nonexistent function.  `test/mt` is
  **145/0**.
- **Compiler defects fixed (session 276)**: four, all of the same class — `check`
  accepted the program and the C failed.  `.with(...)` on a re-exported imported
  type (`rl.Rectangle` is `type Rectangle = c.Rectangle`); `return this` in an
  `editable` method emitting `T*` where `T` was declared; an unspecialized
  generic function used as a value (illegal per manual §13.7, previously
  undiagnosed); and `ComponentTable.release` leaving `live_count` stale.
  `test/mt` is **139/0**.
- **`str` unknown-member diagnostic (session 274)**: `check_member` returned
  `ty_error` for an unknown `str` member without reporting, so `s.as_cstr()` (a
  `str_buffer` method) passed `check` and failed at `build` as an implicit C
  declaration.  `str` now resolves through the `extending str:` lookup and
  reports `unknown method str.<name>`; real methods still need `import std.str`.
  `module_loader_test.test_unknown_str_method_is_permissive` asserted the old
  behaviour and is now `_is_flagged`.  `test/mt` is **129/0**.
- **Compiler defects fixed (session 273)**: probing the language for that
  design exposed two defects, both now fixed and pinned.  A call through an
  indexed `array[fn(...)]` element did not lower (four causes: the parser read
  `fns[0](…)` as a specialization, lowering fell back to an empty statement,
  the analyzer typed the call as an error, and codegen never walked the
  indirect callee for bounds-check helpers).  `array[T, N].len` emitted `a.len`
  into the C; it is now a diagnostic.  `test/mt` is **128/0**.
- **Vertical slice**: `examples/ecs_audio_assets_smoke.mt` cooks a pack,
  loads it, joins ECS component tables, and plays/stops a SoundBank voice under
  Xvfb. The next step is a game, not another library wrapper.
- **Asset pipeline**: packed font and shader loaders, an Xvfb runtime gate, and
  `mtc assets` package cooking are landed; model loading and external generators
  are deliberately deferred until a concrete workflow exists.
- **Audio**: fixed-capacity voice/bus mixer state, a raylib sound bank
  backend, and Tetris integration are landed. Miniaudio-specific streaming is
  blocked on toolchain linkage and is not a pending std task.
- **ECS**: generational entity handles, the free-list allocator, sparse
  component tables, present-row queries, two/three-table joins, and dense
  single-component archetype storage are landed. Richer query plans are deferred
  until a game needs a specific shape.
- **`own[T]`**: manual-only ownership is landed; automatic scope cleanup and
  container auto-drop are removed.  The linter still warns about explicit
  release leaks/doubles.
- **Language contract**: integer `+`/`-`/`*` wrap two's-complement under
  `-fwrapv`; division/modulo by zero is a documented runtime fault. A
  spec-derived wrap conformance case is landed, generated C carries the
  required `-fwrapv` notice, and the explicit own-to-raw escape is
  `heap.own_to_ptr`.
- **Conformance and inference**: conformance has **81** spec-derived cases;
  strict assignability is default-on, and `--strict-inference` is implemented
  but intentionally default-off. The generic value-parameter and non-nullable
  `null` gaps are closed.

## Retired or superseded

| Plan | Status |
| --- | --- |
| `affine-value-locals.md` | Rejected; affine ownership reverted. |
| `own-lifetime-completion.md` | Superseded by manual-only `own[T]`; automatic cleanup was removed. Historical record only. |
| `language-docs-raii-sync.md` | Obsolete drop-hook premise; only the docs/index example fix was relevant and is applied. |
| `self-host-completion.md`, `finish-self-host-full-parity.md`, `finish-self-host-parity.md`, `self-host-full-parity.md`, `selfhost-full-parity.md` | Obsolete after Ruby host retirement; the self-host is the compiler. |
| `ir-typeid-arena-refactor.md` | Superseded; the TypeId layer and IR arena direction were removed or closed. |
| `box2d-3.2-migration.md` | Done. |
| `dap-vscode-parity.md` | Done; only optional manual F5 smoke remains. |
| `compact-self-host-plan.md`, `unify-self-host-planning.md` | Executed; the self-host plan is consolidated. |
| `selfhost-c4-lsp-parse-regions.md`, `selfhost-refactor-safety-suite.md` | Landed as the current LSP/refactor instrumentation. |
| `simple-line-roadmap-and-own.md`, `mtc-next-priorities.md` | Superseded by the 0.26 review state; archived. |
| `post-0.25.5-reprioritization.md` | Completed and archived; vertical slice, contract, strict inference and conformance target are closed. |
| `mtc-semantic-runtime-hardening.md` | Historical/archived; any still-reproducible low-priority items are tracked by current gate output, not this plan. |

## Other projects

These are not Milk Tea plans and are left untouched:
`hard-blockers-foundation.md`, `critter-combat-poc.md`,
`story-teller-llm-studio.md`.

`milk-tea-game-project-onboarding.md` is an adjacent plan: an onboarding pack
for a future `<game>/` repository, not a compiler plan.  Its pinned release
checksum matches the 0.26.0 record.
